import Foundation

/// The finished picture inside a .procreate file: every visible layer blended together, at full size.
///
/// The file is a zip. `Document.archive` describes the canvas, and one hidden "composite" layer holds the
/// blended result as square tiles, stored bottom row first and before the canvas was turned.
public struct ProcreateFile {
    public let image: RGBAImage
    /// What the colours mean; often Display P3.
    public let colorProfile: Data?

    /// `maxSide` caps the memory needed: larger canvases are shrunk while reading.
    public init(_ data: Data, maxSide: Int = 4096) throws {
        (image, colorProfile) = try data.withUnsafeBytes { bytes in
            let zip = try ZipArchive(bytes)
            let document = try ProcreateDocument.read(Data(zip.read("Document.archive", limit: 64 << 20)))
            return (try Self.canvas(document, zip, maxSide: maxSide), document.colorProfile)
        }
    }

    private static func canvas(_ document: ProcreateDocument, _ zip: ZipArchive, maxSide: Int) throws -> RGBAImage {
        let width = document.width, height = document.height, tile = document.tileSize
        guard (1...32_768).contains(width), (1...32_768).contains(height), (16...4096).contains(tile) else { throw UnpackError.damaged }
        var shrink = 1
        while max(width, height) / shrink > maxSide, tile % (shrink * 2) == 0 { shrink *= 2 }
        let w = (width + shrink - 1) / shrink, h = (height + shrink - 1) / shrink
        var stored = RGBAImage(width: w, height: h)

        let files = zip.files(in: document.composite)
        guard !files.isEmpty else { throw UnpackError.missing("composite") }
        for file in files {
            // Named column~row, with the packing as the extension.
            let name = file.split(separator: "/").last ?? "", parts = name.split(separator: ".")
            let place = (parts.first ?? "").split(separator: "~").compactMap { Int($0) }
            guard parts.count == 2, place.count == 2 else { continue }
            guard (0..<(width + tile - 1) / tile).contains(place[0]), (0..<(height + tile - 1) / tile).contains(place[1]) else {
                throw UnpackError.damaged
            }
            let left = place[0] * tile, bottom = place[1] * tile
            let tw = min(tile, width - left), th = min(tile, height - bottom), size = tw * th * 4
            let pixels = try zip.read(file, limit: size * 2 + 1024).withUnsafeBytes {
                try parts[1] == "lz4" ? unpackLZ4($0, size: size) : unpackLZO($0, size: size)
            }
            guard pixels.count == size else { throw UnpackError.damaged }
            for y in stride(from: 0, to: th, by: shrink) {
                for x in stride(from: 0, to: tw, by: shrink) {
                    var sum = SIMD4<UInt32>.zero, count: UInt32 = 0
                    for v in y..<min(y + shrink, th) {
                        for u in x..<min(x + shrink, tw) {
                            let i = (v * tw + u) * 4
                            sum = sum &+ SIMD4(UInt32(pixels[i]), UInt32(pixels[i + 1]), UInt32(pixels[i + 2]), UInt32(pixels[i + 3]))
                            count += 1
                        }
                    }
                    stored[(left + x) / shrink, (bottom + y) / shrink] = SIMD4(truncatingIfNeeded: sum / count)
                }
            }
        }

        let sideways = document.orientation == 3 || document.orientation == 4
        var out = RGBAImage(width: sideways ? h : w, height: sideways ? w : h)
        for y in 0..<out.height {
            for x in 0..<out.width {
                var from: (x: Int, y: Int)
                switch document.orientation {
                case 2: from = (w - 1 - x, h - 1 - y)
                case 3: from = (w - 1 - y, x)
                case 4: from = (y, h - 1 - x)
                default: from = (x, y)
                }
                if document.isFlippedAcross { from.x = w - 1 - from.x }
                if !document.isFlippedDown { from.y = h - 1 - from.y } // rows run upwards
                out[x, y] = stored[from.x, from.y]
            }
        }
        return out
    }
}

/// The few parts of `Document.archive` that matter here. Everything else in it stays unread.
final class ProcreateDocument: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let width: Int, height: Int, tileSize: Int, orientation: Int
    let isFlippedAcross: Bool, isFlippedDown: Bool
    let composite: String
    let colorProfile: Data?

    static func read(_ data: Data) throws -> ProcreateDocument {
        let archive = try NSKeyedUnarchiver(forReadingFrom: data)
        defer { archive.finishDecoding() }
        archive.decodingFailurePolicy = .setErrorAndReturn // the default is to crash on a damaged file
        archive.setClass(ProcreateDocument.self, forClassName: "SilicaDocument")
        archive.setClass(ProcreateLayer.self, forClassName: "SilicaLayer")
        for name in ["SiColorProfile", "ValkyrieColorProfile"] { archive.setClass(ProcreateColorProfile.self, forClassName: name) }
        guard let document = archive.decodeObject(of: ProcreateDocument.self, forKey: NSKeyedArchiveRootObjectKey) else {
            throw archive.error ?? UnpackError.damaged
        }
        return document
    }

    init?(coder: NSCoder) {
        let size = (coder.decodeObject(of: NSString.self, forKey: "size") as String? ?? "")
            .split { "{}, ".contains($0) }.compactMap { Double($0) }
        guard size.count == 2, size.allSatisfy({ $0 >= 1 && $0 < 1e6 }),
              let layer = coder.decodeObject(of: ProcreateLayer.self, forKey: "composite") else { return nil }
        width = Int(size[0])
        height = Int(size[1])
        tileSize = coder.decodeInteger(forKey: "tileSize")
        orientation = coder.decodeInteger(forKey: "orientation")
        isFlippedAcross = coder.decodeBool(forKey: "flippedHorizontally")
        isFlippedDown = coder.decodeBool(forKey: "flippedVertically")
        composite = layer.id
        colorProfile = coder.decodeObject(of: ProcreateColorProfile.self, forKey: "colorProfile")?.icc
    }
    func encode(with _: NSCoder) {}
}

final class ProcreateLayer: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let id: String
    init?(coder: NSCoder) {
        guard let id = coder.decodeObject(of: NSString.self, forKey: "UUID") as String? else { return nil }
        self.id = id
    }
    func encode(with _: NSCoder) {}
}

final class ProcreateColorProfile: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let icc: Data?
    init?(coder: NSCoder) {
        #if canImport(Darwin)
        var count = 0
        icc = coder.decodeBytes(forKey: "SiColorProfileArchiveICCDataKey", returnedLength: &count).map { Data(bytes: $0, count: count) }
        #else
        icc = nil // no such call here, and only the app needs it
        #endif
    }
    func encode(with _: NSCoder) {}
}
