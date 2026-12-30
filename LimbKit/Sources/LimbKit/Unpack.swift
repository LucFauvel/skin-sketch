import Foundation

public enum UnpackError: Error { case damaged, notAnArchive, missing(String) }

/// Reads bytes in order and throws instead of running off the end of a damaged file.
struct ByteReader {
    let bytes: UnsafeRawBufferPointer
    var at = 0

    init(_ bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

    mutating func byte() throws -> UInt8 {
        guard at < bytes.count else { throw UnpackError.damaged }
        defer { at += 1 }
        return bytes[at]
    }
    mutating func u16() throws -> Int { Int(try byte()) | Int(try byte()) << 8 }
    mutating func u32() throws -> Int { try u16() | (try u16()) << 16 }
    mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, count <= bytes.count - at else { throw UnpackError.damaged }
        defer { at += count }
        return UnsafeRawBufferPointer(rebasing: bytes[at..<(at + count)])
    }
}

/// Output of a decompressor, which may repeat what it has already written but never grow past `limit`.
struct Unpacked {
    private(set) var bytes: [UInt8] = []
    let limit: Int

    init(limit: Int) {
        self.limit = limit
        bytes.reserveCapacity(min(limit, 1 << 20))
    }

    mutating func append(_ new: UnsafeRawBufferPointer) throws {
        guard new.count <= limit - bytes.count else { throw UnpackError.damaged }
        bytes.append(contentsOf: new)
    }
    mutating func append(_ new: UInt8) throws {
        guard bytes.count < limit else { throw UnpackError.damaged }
        bytes.append(new)
    }
    mutating func `repeat`(back distance: Int, count: Int) throws {
        guard distance > 0, distance <= bytes.count, count >= 0, count <= limit - bytes.count else { throw UnpackError.damaged }
        for _ in 0..<count { bytes.append(bytes[bytes.count - distance]) }
    }
}

/// Just enough of the zip format to pull single files out.
struct ZipArchive {
    private struct Entry { var method: Int, packed: Int, size: Int, offset: Int }
    private let bytes: UnsafeRawBufferPointer
    private var entries: [String: Entry] = [:]

    init(_ bytes: UnsafeRawBufferPointer) throws {
        self.bytes = bytes
        // The index is announced at the very end, behind a comment of up to 64 KB.
        var end = bytes.count - 22
        let stop = max(end - 65_535, 0)
        func isEnd(_ i: Int) -> Bool { bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 5 && bytes[i + 3] == 6 }
        while end >= stop, !isEnd(end) { end -= 1 }
        guard end >= stop else { throw UnpackError.notAnArchive }
        var reader = ByteReader(bytes)
        reader.at = end + 16
        reader.at = try reader.u32()
        // Big documents overflow the 16-bit count, so go by the signatures instead.
        while reader.at + 46 <= bytes.count, try reader.u32() == 0x0201_4B50 {
            reader.at += 6
            let method = try reader.u16()
            reader.at += 8
            let packed = try reader.u32(), size = try reader.u32()
            let name = try reader.u16(), extra = try reader.u16(), comment = try reader.u16()
            reader.at += 8
            let offset = try reader.u32()
            entries[String(decoding: try reader.take(name), as: UTF8.self)] =
                Entry(method: method, packed: packed, size: size, offset: offset)
            _ = try reader.take(extra + comment)
        }
    }

    func files(in folder: String) -> [String] { entries.keys.filter { $0.hasPrefix(folder + "/") } }

    func read(_ name: String, limit: Int) throws -> [UInt8] {
        guard let entry = entries[name] else { throw UnpackError.missing(name) }
        guard entry.size <= limit else { throw UnpackError.damaged }
        var reader = ByteReader(bytes)
        reader.at = entry.offset
        guard try reader.u32() == 0x0403_4B50 else { throw UnpackError.damaged }
        reader.at += 22
        let nameLength = try reader.u16(), extra = try reader.u16()
        _ = try reader.take(nameLength + extra)
        let packed = try reader.take(entry.packed)
        switch entry.method {
        case 0: return Array(packed)
        case 8: return try inflate(packed, size: entry.size)
        default: throw UnpackError.damaged
        }
    }
}

// MARK: - Deflate

private struct Huffman {
    private var counts = [Int](repeating: 0, count: 16)
    private var symbols: [Int] = []

    init(_ lengths: ArraySlice<Int>) {
        for l in lengths { counts[l] += 1 }
        counts[0] = 0
        var starts = [Int](repeating: 0, count: 17)
        for i in 1..<16 { starts[i + 1] = starts[i] + counts[i] }
        symbols = [Int](repeating: 0, count: starts[16])
        for (symbol, l) in lengths.enumerated() where l > 0 {
            symbols[starts[l]] = symbol
            starts[l] += 1
        }
    }

    func next(_ bits: inout BitReader) throws -> Int {
        var code = 0, first = 0, index = 0
        for l in 1..<16 {
            code |= try bits.read(1)
            if code - counts[l] < first {
                let i = index + code - first
                guard i >= 0, i < symbols.count else { break }
                return symbols[i]
            }
            index += counts[l]
            first = (first + counts[l]) << 1
            code <<= 1
        }
        throw UnpackError.damaged
    }
}

private struct BitReader {
    var reader: ByteReader
    private var buffer = 0, held = 0

    init(_ bytes: UnsafeRawBufferPointer) { reader = ByteReader(bytes) }

    mutating func read(_ count: Int) throws -> Int {
        while held < count {
            buffer |= Int(try reader.byte()) << held
            held += 8
        }
        defer { buffer >>= count; held -= count }
        return buffer & ((1 << count) - 1)
    }
    mutating func skipToByte() { buffer = 0; held = 0 }
}

func inflate(_ packed: UnsafeRawBufferPointer, size: Int) throws -> [UInt8] {
    let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                        4097, 6145, 8193, 12289, 16385, 24577]
    let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    var bits = BitReader(packed), out = Unpacked(limit: size), isLast = false
    while !isLast {
        isLast = try bits.read(1) == 1
        let codes: Huffman, distances: Huffman
        switch try bits.read(2) {
        case 0:
            bits.skipToByte()
            let count = try bits.reader.u16()
            guard count ^ 0xFFFF == (try bits.reader.u16()) else { throw UnpackError.damaged }
            try out.append(bits.reader.take(count))
            continue
        case 1:
            codes = Huffman((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 }[...])
            distances = Huffman([Int](repeating: 5, count: 30)[...])
        case 2:
            let literals = try bits.read(5) + 257, far = try bits.read(5) + 1, short = try bits.read(4) + 4
            var lengths = [Int](repeating: 0, count: 19)
            for i in 0..<short { lengths[order[i]] = try bits.read(3) }
            let meta = Huffman(lengths[...])
            lengths = []
            while lengths.count < literals + far {
                let symbol = try meta.next(&bits)
                switch symbol {
                case 0..<16: lengths.append(symbol)
                case 16:
                    guard let last = lengths.last else { throw UnpackError.damaged }
                    lengths += [Int](repeating: last, count: 3 + (try bits.read(2)))
                case 17: lengths += [Int](repeating: 0, count: 3 + (try bits.read(3)))
                default: lengths += [Int](repeating: 0, count: 11 + (try bits.read(7)))
                }
            }
            guard lengths.count == literals + far else { throw UnpackError.damaged }
            codes = Huffman(lengths[..<literals])
            distances = Huffman(lengths[literals...])
        default: throw UnpackError.damaged
        }
        while true {
            let symbol = try codes.next(&bits)
            if symbol < 256 { try out.append(UInt8(symbol)); continue }
            if symbol == 256 { break }
            guard symbol - 257 < lengthBase.count else { throw UnpackError.damaged }
            let count = lengthBase[symbol - 257] + (try bits.read(lengthExtra[symbol - 257]))
            let d = try distances.next(&bits)
            guard d < distanceBase.count else { throw UnpackError.damaged }
            try out.repeat(back: distanceBase[d] + (try bits.read(max(d / 2 - 1, 0))), count: count)
        }
    }
    return out.bytes
}

// MARK: - LZ4 and LZO

/// LZ4 in the block chain that Apple's Compression framework writes.
func unpackLZ4(_ packed: UnsafeRawBufferPointer, size: Int) throws -> [UInt8] {
    var reader = ByteReader(packed), out = Unpacked(limit: size)
    while true {
        switch try reader.u32() {
        case 0x2434_7662: return out.bytes // bv4$
        case 0x2D34_7662: // bv4-
            _ = try reader.u32()
            let count = try reader.u32()
            try out.append(reader.take(count))
        case 0x3134_7662: // bv41
            _ = try reader.u32()
            let count = try reader.u32()
            var block = ByteReader(try reader.take(count))
            func length(_ start: Int) throws -> Int {
                var total = start
                if start == 15 {
                    var more: UInt8
                    repeat { more = try block.byte(); total += Int(more) } while more == 255
                }
                return total
            }
            while block.at < count {
                let token = Int(try block.byte())
                let literals = try length(token >> 4)
                try out.append(block.take(literals))
                if block.at == count { break } // a block ends on literals
                let distance = try block.u16()
                try out.repeat(back: distance, count: length(token & 15) + 4)
            }
        default: throw UnpackError.damaged
        }
    }
}

/// LZO1X, used by older Procreate versions.
func unpackLZO(_ packed: UnsafeRawBufferPointer, size: Int) throws -> [UInt8] {
    var reader = ByteReader(packed), out = Unpacked(limit: size)
    /// A length that didn't fit its instruction: each zero byte adds 255.
    func long(_ base: Int) throws -> Int {
        var total = base
        while true {
            let next = Int(try reader.byte())
            if next != 0 { return total + next }
            total += 255
        }
    }
    var literals = 0 // copied just before this instruction; 4 stands for a long run
    if let first = packed.first, first > 17 {
        reader.at = 1
        try out.append(reader.take(Int(first) - 17))
        literals = min(Int(first) - 17, 4)
    }
    while true {
        let code = Int(try reader.byte())
        let distance: Int, count: Int, tail: Int
        switch code {
        case 64...:
            count = code >> 5 + 1
            distance = Int(try reader.byte()) << 3 + (code >> 2) & 7 + 1
            tail = code & 3
        case 32...:
            count = (code & 31 == 0 ? try long(31) : code & 31) + 2
            let word = try reader.u16()
            distance = word >> 2 + 1
            tail = word & 3
        case 16...:
            count = (code & 7 == 0 ? try long(7) : code & 7) + 2
            let word = try reader.u16()
            distance = 16_384 + (code & 8) << 11 + word >> 2
            tail = word & 3
            if distance == 16_384 { return out.bytes }
        default:
            if literals == 0 {
                try out.append(reader.take((code == 0 ? long(15) : code) + 3))
                literals = 4
                continue
            }
            count = literals == 4 ? 3 : 2
            distance = Int(try reader.byte()) << 2 + code >> 2 + (literals == 4 ? 2049 : 1)
            tail = code & 3
        }
        try out.repeat(back: distance, count: count)
        try out.append(reader.take(tail))
        literals = tail
    }
}
