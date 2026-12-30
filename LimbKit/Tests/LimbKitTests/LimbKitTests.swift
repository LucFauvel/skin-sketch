import Foundation
import XCTest
@testable import LimbKit

final class LimbKitTests: XCTestCase {
    /// Tube along +y with radius `radius(t)`; the texture's red is the angle and green the height.
    private func tube(length: Float = 0.2, sector: Float = 1, noise: Float = 0, flipWinding: Bool = false,
                      radius: (Float) -> Float) -> ScannedMesh.Part {
        let columns = 200, rows = 150
        var rng = SystemRandomNumberGenerator()
        var p: [Vec3] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        for r in 0...rows {
            let t = Float(r) / Float(rows)
            for c in 0...columns {
                let f = Float(c) / Float(columns)
                let a = f * sector * 2 * Float.pi
                let d = radius(t) + (noise > 0 ? Float.random(in: -noise...noise, using: &rng) : 0)
                p.append(Vec3(d * sin(a), t * length, d * cos(a)))
                uv.append(SIMD2(f, t))
            }
        }
        for r in 0..<UInt32(rows) {
            for c in 0..<UInt32(columns) {
                let a = r * UInt32(columns + 1) + c, b = a + UInt32(columns + 1)
                idx += flipWinding ? [a, b, a + 1, b, b + 1, a + 1] : [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        var texture = RGBAImage(width: 256, height: 256)
        for y in 0..<256 { for x in 0..<256 { texture[x, y] = SIMD4(UInt8(x), UInt8(y), 0, 255) } }
        return .init(positions: p, uvs: uv, indices: idx, texture: texture)
    }

    private func unwrap(_ part: ScannedMesh.Part, _ options: UnwrapOptions = .init()) throws -> UnwrapResult {
        try LimbUnwrapper(mesh: ScannedMesh(parts: [part])).unwrap(options)
    }

    func testCylinderKeepsRealSize() throws {
        for flipped in [false, true] {
            let out = try unwrap(tube(flipWinding: flipped) { _ in 0.04 })
            XCTAssertEqual(out.surface.widthMM, 2 * .pi * 40, accuracy: 1.5)
            XCTAssertEqual(out.surface.heightMM, 200, accuracy: 1.5)
            XCTAssertGreaterThan(out.coverage, 0.98)
        }
    }

    func testNoiseDoesNotInflateMeasurements() throws {
        let out = try unwrap(tube(noise: 0.0005) { _ in 0.04 })
        XCTAssertEqual(out.surface.widthMM, 2 * .pi * 40, accuracy: 4)
        XCTAssertEqual(out.surface.heightMM, 200, accuracy: 4)
    }

    func testConeRingsNarrowTowardsTheThinEnd() throws {
        let s = try unwrap(tube { 0.03 + 0.02 * $0 }).surface
        func ring(_ r: Int) -> Float { s.canvas[(r + 1) * s.columns - 1].x - s.canvas[r * s.columns].x }
        XCTAssertEqual(ring(0), 2 * .pi * 50, accuracy: 3)
        XCTAssertEqual(ring(s.rows - 1), 2 * .pi * 30, accuracy: 3)
    }

    /// A mirrored canvas would tattoo lettering backwards.
    func testCanvasIsNotMirrored() throws {
        for (flip, front) in [(false, Float(1)), (true, 1), (false, 2.5), (true, 2.5), (false, -1.5), (true, -1.5)] {
            // Front angles keep clear of 0, where the test texture's red wraps from 255 to 0.
            var options = UnwrapOptions()
            options.flipUp = flip
            options.frontAngle = front
            let skin = try unwrap(tube { _ in 0.04 }, options).skin
            func world(_ x: Int, _ y: Int) -> Vec3 {
                let c = skin[x, y]
                let a = Float(c.x) / 255 * 2 * .pi
                return Vec3(0.04 * sin(a), Float(c.y) / 255 * 0.2, 0.04 * cos(a))
            }
            let cx = skin.width / 2, cy = skin.height / 2
            let middle = world(cx, cy)
            let rightward = world(cx + 60, cy) - middle, upward = world(cx, cy - 60) - middle
            let outward = Vec3(middle.x, 0, middle.z)
            XCTAssertGreaterThan(rightward.cross(upward).dot(outward), 0, "flip \(flip) front \(front)")
        }
    }

    func testSurfaceNormalsAndTrianglesFaceOutwards() throws {
        let s = try unwrap(tube { _ in 0.04 }).surface
        for (p, n) in zip(s.points, s.normals) { XCTAssertGreaterThan(Vec3(p.x, 0, p.z).dot(n), 0) }
        let i = s.triangleIndices.prefix(3).map { s.points[Int($0)] }
        XCTAssertGreaterThan((i[1] - i[0]).cross(i[2] - i[0]).dot(Vec3(i[0].x, 0, i[0].z)), 0)
    }

    func testMissingUndersideIsBridged() throws {
        let out = try unwrap(tube(sector: 0.7) { _ in 0.04 })
        XCTAssertEqual(out.coverage, 0.7, accuracy: 0.04)
        XCTAssertEqual(out.surface.widthMM, 2 * .pi * 40, accuracy: 10)
        XCTAssertTrue(out.surface.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    func testRotatedAndMovedScanMeasuresTheSame() throws {
        var part = tube { 0.03 + 0.02 * $0 }
        let original = try unwrap(part).surface
        let c = cos(Float(1.1)), s = sin(Float(1.1))
        part.positions = part.positions.map { p in
            let q = Vec3(p.x, c * p.y - s * p.z, s * p.y + c * p.z)
            return Vec3(c * q.x - s * q.y, s * q.x + c * q.y, q.z) + Vec3(3, -1, 2)
        }
        let moved = try unwrap(part).surface
        XCTAssertEqual(moved.widthMM, original.widthMM, accuracy: 2)
        XCTAssertEqual(moved.heightMM, original.heightMM, accuracy: 2)
    }

    func testCropShortensTheCanvas() throws {
        var options = UnwrapOptions()
        options.cropBottom = 0.25
        options.cropTop = 0.75
        XCTAssertEqual(try unwrap(tube { _ in 0.03 }, options).surface.heightMM, 100, accuracy: 1.5)
    }

    func testTextureOrientationIsFoundFromSeams() {
        // Two charts showing the same colours along a shared edge, laid out asymmetrically in v.
        var texture = RGBAImage(width: 64, height: 64)
        for y in 0..<64 { for x in 0..<64 { texture[x, y] = SIMD4(UInt8(x < 32 ? y * 4 : max(y - 16, 0) * 4), 90, 60, 255) } }
        var p: [Vec3] = [], uv: [SIMD2<Float>] = []
        for i in 0..<30 {
            let v = (Float(i) + 4) / 64
            p += [Vec3(0, Float(i) * 0.01, 0), Vec3(0, Float(i) * 0.01, 0)]
            uv += [SIMD2(0.25, v), SIMD2(0.75, v + 0.25)]
        }
        let down = ScannedMesh.Part(positions: p, uvs: uv, indices: [], texture: texture)
        var up = down
        up.uvs = uv.map { SIMD2($0.x, 1 - $0.y) }
        for part in [down, up] {
            for (a, b) in zip(part.normalizingTextureOrientation().uvs, uv) { XCTAssertEqual(a.y, b.y, accuracy: 1e-5) }
        }
    }

    func testRemovingWhiteKeepsInk() {
        let image = RGBAImage(width: 4, height: 1, pixels: [255, 255, 255, 255, 0, 0, 0, 255, 128, 128, 128, 255, 0, 0, 0, 0])
        XCTAssertEqual(image.removingWhite().pixels, [0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 127, 0, 0, 0, 0])
    }

    func testEmptyMeshThrows() {
        XCTAssertThrowsError(try LimbUnwrapper(mesh: ScannedMesh(parts: [])))
    }

    func testSampleForearm() throws {
        let start = Date()
        let out = try LimbUnwrapper(mesh: SampleLimb.forearm()).unwrap()
        print("sample: \(out.surface.widthMM) x \(out.surface.heightMM) mm in \(Date().timeIntervalSince(start)) s")
        XCTAssertGreaterThan(out.coverage, 0.98)
        if let path = ProcessInfo.processInfo.environment["SKIN_DUMP"] {
            var data = Data("P6 \(out.skin.width) \(out.skin.height) 255\n".utf8)
            for i in stride(from: 0, to: out.skin.pixels.count, by: 4) { data.append(contentsOf: out.skin.pixels[i..<i + 3]) }
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    func testWrappedSkinLiesOnTheScan() throws {
        let mesh = SampleLimb.forearm()
        var options = UnwrapOptions()
        options.frontAngle = 1
        options.flipUp = true
        let out = try LimbUnwrapper(mesh: mesh).unwrap(options)
        let skin = mesh.parts[0].positions
        for i in stride(from: 0, to: out.scanPoints.count, by: 997) {
            let p = out.scanPoints[i]
            XCTAssertLessThan(skin.map { ($0 - p).norm }.min()!, 0.003)
        }
    }
}
