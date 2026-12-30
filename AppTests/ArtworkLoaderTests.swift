@testable import SkinSketch
import UIKit
import XCTest

final class ArtworkLoaderTests: XCTestCase {
    private func load(_ name: String) async throws -> UIImage {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: nil))
        return try await ArtworkLoader.load(Data(contentsOf: file))
    }

    /// Colour at a place given as fractions of the picture, from the top left.
    private func pixel(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var out = [UInt8](repeating: 0, count: 4)
        let w = CGFloat(image.cgImage!.width), h = CGFloat(image.cgImage!.height)
        out.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image.cgImage!, in: CGRect(x: -(x * w).rounded(.down), y: -((1 - y) * h).rounded(.down), width: w, height: h))
        }
        return out.map(Int.init)
    }

    private func assert(_ image: UIImage, _ x: CGFloat, _ y: CGFloat, is wanted: [Int], line: UInt = #line) {
        let got = pixel(image, x, y)
        XCTAssertTrue(zip(got, wanted).allSatisfy { abs($0 - $1) <= 8 }, "\(got) is not \(wanted)", line: line)
    }

    private let red = [200, 30, 10, 255], blue = [20, 40, 180, 255], clear = [0, 0, 0, 0]

    func testPhotoshop() async throws {
        let image = try await load("art.psd")
        XCTAssertEqual(image.size, CGSize(width: 60, height: 40))
        assert(image, 0.25, 0.5, is: red)
        assert(image, 0.75, 0.5, is: blue)
    }

    func testIllustratorAndPDF() async throws {
        let image = try await load("art.ai")
        XCTAssertEqual(image.size, CGSize(width: 3000, height: 2000))
        assert(image, 0.1, 0.25, is: blue)
        assert(image, 0.1, 0.75, is: red)
        assert(image, 0.8, 0.5, is: clear)
    }

    func testSVG() async throws {
        let image = try await load("art.svg")
        XCTAssertEqual(image.size, CGSize(width: 3000, height: 2000))
        assert(image, 0.1, 0.25, is: blue)
        assert(image, 0.1, 0.75, is: red)
        assert(image, 0.8, 0.5, is: clear)
    }

    func testProcreate() async throws {
        let image = try await load("old.procreate")
        XCTAssertEqual(image.size, CGSize(width: 512, height: 256))
        // Saved in Display P3, where this is (207, 80, 0): a little more vivid in sRGB.
        let orange = pixel(image, 0.5, 0.5)
        XCTAssertGreaterThan(orange[0], 212)
        XCTAssertEqual(orange[3], 255)
        assert(image, 0.1, 0.9, is: clear)
        let page = try await load("new.procreate")
        assert(page, 0.1, 0.1, is: [255, 255, 255, 255])
        assert(page, 0.5, 0.5, is: [0, 0, 0, 255])
    }

    func testUnknownFilesSaySo() async {
        for text in ["hello", "PK but not really", "%!PS-Adobe-3.0", "<svg", ""] {
            do {
                _ = try await ArtworkLoader.load(Data(text.utf8))
                XCTFail("\(text) should not open")
            } catch { XCTAssertTrue(error is ArtworkLoader.Failure, "\(error)") }
        }
    }
}
