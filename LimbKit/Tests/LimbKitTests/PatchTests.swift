import Foundation
import XCTest
@testable import LimbKit

final class PatchTests: XCTestCase {
    private func sheet(_ n: Int = 120, noise: Float = 0, texture: RGBAImage? = nil, keep: (Float, Float) -> Bool = { _, _ in true },
                       _ f: (Float, Float) -> Vec3) -> ScannedMesh.Part {
        var p: [Vec3] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        for r in 0...n {
            for c in 0...n {
                let u = Float(c) / Float(n), v = Float(r) / Float(n)
                p.append(f(u, v) + (noise > 0 ? Vec3.random(in: -noise...noise) : .zero))
                uv.append([u, v])
            }
        }
        for r in 0..<UInt32(n) {
            for c in 0..<UInt32(n) where keep((Float(c) + 0.5) / Float(n), (Float(r) + 0.5) / Float(n)) {
                let a = r * UInt32(n + 1) + c, b = a + UInt32(n + 1)
                idx += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        return .init(positions: p, uvs: uv, indices: idx, texture: texture)
    }

    /// Red grows to the right and green upwards.
    private var ramp: RGBAImage {
        var t = RGBAImage(width: 256, height: 256)
        for y in 0..<256 { for x in 0..<256 { t[x, y] = SIMD4(UInt8(x), UInt8(y), 0, 255) } }
        return t
    }

    private func plane(_ u: Float, _ v: Float) -> Vec3 { Vec3((u - 0.5) * 0.3, (v - 0.5) * 0.3, 0) }

    func testFlatSkinIsUnchanged() throws {
        let mesh = ScannedMesh(parts: [sheet(texture: ramp, plane)])
        for outward in [Vec3(0, 0, 1), Vec3(0, 0, -1)] {
            let out = try PatchFlattener.flatten(mesh, PatchOptions(center: .zero, outward: outward, radius: 0.06))
            XCTAssertEqual(out.surface.widthMM, 120, accuracy: 1)
            XCTAssertEqual(out.surface.heightMM, 120, accuracy: 1)
            XCTAssertLessThan(out.distortion, 0.01)
            let w = out.skin.width, h = out.skin.height
            // Not mirrored, seen from outside, and the right way up.
            let left = out.skin[w / 4, h / 2], rightSide = out.skin[w * 3 / 4, h / 2]
            XCTAssertEqual(Int(rightSide.x) - Int(left.x), outward.z > 0 ? 51 : -51, accuracy: 3)
            XCTAssertEqual(Int(out.skin[w / 2, h / 4].y) - Int(out.skin[w / 2, h * 3 / 4].y), 51, accuracy: 3)
            XCTAssertEqual(out.skin[1, 1].w, 0, "outside the round patch")
            for n in out.surface.normals { XCTAssertGreaterThan(n.z, 0.99) }
        }
    }

    func testTurnRotatesTheCanvas() throws {
        let mesh = ScannedMesh(parts: [sheet(texture: ramp, plane)])
        let out = try PatchFlattener.flatten(mesh, PatchOptions(center: .zero, outward: [0, 0, 1], radius: 0.06, turn: .pi / 2))
        let w = out.skin.width, h = out.skin.height
        XCTAssertGreaterThan(abs(Int(out.skin[w / 2, h / 4].x) - Int(out.skin[w / 2, h * 3 / 4].x)), 45)
    }

    func testNoisyArmKeepsRealSize() throws {
        // The texture's seam is at the back, away from where the colours are read.
        let arm = sheet(noise: 0.0005, texture: ramp) { u, v in
            Vec3(-0.045 * sin(u * 2 * .pi), v * 0.3, -0.045 * cos(u * 2 * .pi))
        }
        let out = try PatchFlattener.flatten(ScannedMesh(parts: [arm]), PatchOptions(center: [0, 0.15, 0.045], outward: [0, 0, 1], radius: 0.07))
        XCTAssertLessThan(out.distortion, 0.06)
        // 35 mm along the skin to the right is 35 / (2 pi 45) of the way round.
        let s = out.skin, moved = Float(s[s.width * 3 / 4, s.height / 2].x) - Float(s[s.width / 2 + 2, s.height / 2].x)
        XCTAssertEqual(moved, 35 / (2 * .pi * 45) * 255, accuracy: 3)
    }

    func testChestInARoomIgnoresTheRoom() throws {
        // A broad, gently domed chest with a wall behind and a floor below.
        let chest = sheet { u, v in
            let x = (u - 0.5) * 0.4, y = (v - 0.5) * 0.4
            return Vec3(x, y + 1.2, 0.3 - x * x * 1.2 - y * y * 0.6)
        }
        let wall = sheet(40) { u, v in Vec3((u - 0.5) * 4, v * 3, -0.5) }
        let floor = sheet(40) { u, v in Vec3((u - 0.5) * 4, 0, (0.5 - v) * 4) }
        let out = try PatchFlattener.flatten(ScannedMesh(parts: [wall, chest, floor]),
                                             PatchOptions(center: [0, 1.2, 0.3], outward: [0, 0, 1], radius: 0.12))
        XCTAssertEqual(out.surface.widthMM, 240, accuracy: 3)
        XCTAssertLessThan(out.distortion, 0.08)
        XCTAssertLessThan(out.scanPoints.map { abs($0.x) }.max()!, 0.125)
    }

    func testShoulderReportsItsDistortion() throws {
        let ball = sheet(160) { u, v in
            let a = (u - 0.5) * 2 * .pi, e = (v - 0.5) * .pi * 0.98
            return Vec3(0.07 * cos(e) * sin(a), 0.07 * sin(e), 0.07 * cos(e) * cos(a))
        }
        func distortion(_ radius: Float) throws -> Float {
            try PatchFlattener.flatten(ScannedMesh(parts: [ball]), PatchOptions(center: [0, 0, 0.07], outward: [0, 0, 1], radius: radius)).distortion
        }
        XCTAssertEqual(try distortion(0.07), 1 - sin(Float(1)), accuracy: 0.05)
        XCTAssertLessThan(try distortion(0.03), 0.06)
    }

    func testBridgesSmallHolesAndStopsAtEdges() throws {
        func inHole(_ u: Float, _ v: Float) -> Bool { abs(u - 0.6) < 0.012 && abs(v - 0.5) < 0.012 }
        let mesh = ScannedMesh(parts: [sheet(keep: { u, v in !inHole(u, v) && u < 0.75 }, plane)])
        let out = try PatchFlattener.flatten(mesh, PatchOptions(center: .zero, outward: [0, 0, 1], radius: 0.1))
        let x = out.scanPoints.map(\.x)
        XCTAssertEqual(x.max()!, 0.075, accuracy: 0.008)
        XCTAssertEqual(x.min()!, -0.1, accuracy: 0.002)
        XCTAssertThrowsError(try PatchFlattener.flatten(mesh, PatchOptions(center: [0, 0, 0.5], outward: [0, 0, 1])))
    }

    func testHugeAreasStayWithinMemory() {
        for (w, h) in [(Float(20_000), Float(9_000)), (3_000, 3_000), (300, 240)] {
            let size = LimbUnwrapper.skinSize(widthMM: w, heightMM: h)
            XCTAssertLessThanOrEqual(max(size.width, size.height), 4096)
            XCTAssertLessThanOrEqual(size.width * size.height, 6_010_000)
        }
    }

    func testCropKeepsOnlyTheSpot() {
        let mesh = ScannedMesh(parts: [sheet(120, plane)]).cropped(around: .zero, radius: 0.05)
        let used = mesh.parts[0].indices.map { mesh.parts[0].positions[Int($0)].norm }
        XCTAssertLessThan(used.max()!, 0.054)
    }

    func testTapHitsTheNearSideOfTheArm() throws {
        let mesh = SampleLimb.forearm()
        for (eye, sign) in [(Vec3(0, 0.12, 1), Float(1)), (Vec3(0, 0.12, -1), -1)] {
            let hit = try XCTUnwrap(mesh.hit(from: eye, towards: [0, 0.12, 0]))
            XCTAssertEqual(hit.point.z * sign, 0.045, accuracy: 0.005)
            XCTAssertGreaterThan(hit.normal.z * sign, 0.9)
            XCTAssertNoThrow(try PatchFlattener.flatten(mesh, PatchOptions(center: hit.point, outward: hit.normal, radius: 0.05)))
        }
        XCTAssertNil(mesh.hit(from: [0, 0.12, 1], towards: [1, 0.12, 0]))
    }
}
