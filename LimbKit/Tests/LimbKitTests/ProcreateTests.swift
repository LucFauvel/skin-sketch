import Foundation
import XCTest
@testable import LimbKit

/// The expected pixels were checked by eye and against the thumbnails Procreate saved with the originals.
final class ProcreateTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "procreate", subdirectory: "Fixtures")))
    }

    func testCurrentFormat() throws {
        let image = try ProcreateFile(fixture("new")).image
        XCTAssertEqual([image.width, image.height], [2048, 2048])
        XCTAssertEqual(image[204, 204], SIMD4(255, 255, 255, 255))
        XCTAssertEqual(image[1024, 1024], SIMD4(0, 0, 0, 255))
    }

    func testOlderFormatOnATurnedCanvas() throws {
        let image = try ProcreateFile(fixture("old")).image
        XCTAssertEqual([image.width, image.height], [512, 256], "stored upright, shown sideways")
        XCTAssertEqual(image[51, 25], SIMD4(172, 184, 18, 255))
        XCTAssertEqual(image[256, 128], SIMD4(207, 80, 0, 255))
        XCTAssertEqual(image[51, 230].w, 0, "see-through where nothing was drawn")
    }

    func testHugeCanvasesShrink() throws {
        let image = try ProcreateFile(fixture("new"), maxSide: 700).image
        XCTAssertEqual([image.width, image.height], [512, 512])
        XCTAssertEqual(image[51, 51], SIMD4(255, 255, 255, 255))
    }

    func testDamagedFilesFailCleanly() throws {
        XCTAssertThrowsError(try ProcreateFile(Data()))
        XCTAssertThrowsError(try ProcreateFile(Data("not a zip, but long enough to look for one".utf8)))
        let good = try fixture("old")
        XCTAssertThrowsError(try ProcreateFile(good.prefix(good.count / 2)))
        // Any outcome but a crash is fine.
        var seed: UInt32 = 1
        for _ in 0..<150 {
            var bad = good
            for _ in 0..<8 {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                bad[Int(seed >> 8) % bad.count] ^= UInt8(truncatingIfNeeded: seed >> 3) | 1
            }
            _ = try? ProcreateFile(bad)
        }
    }
}
