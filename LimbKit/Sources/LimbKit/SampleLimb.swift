#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum SampleLimb {
    /// A made-up forearm for trying the editor without a LiDAR scan.
    public static func forearm() -> ScannedMesh {
        let columns = 160, rows = 180
        let length: Float = 0.24
        var positions: [Vec3] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        for r in 0...rows {
            let t = Float(r) / Float(rows) // 0 at the wrist
            let size = 0.027 + 0.018 * sinf(min(t * 1.25, 1) * .pi / 2) - 0.004 * max(t - 0.8, 0) * 5
            for c in 0...columns {
                let a = Float(c) / Float(columns) * 2 * .pi
                let squash = 1.18 - 0.14 * t
                positions.append(Vec3(size * squash * sinf(a) + 0.006 * sinf(t * .pi), t * length, size * cosf(a)))
                uvs.append(SIMD2(Float(c) / Float(columns), 1 - t))
            }
        }
        let stride = UInt32(columns + 1)
        for r in 0..<UInt32(rows) {
            for c in 0..<UInt32(columns) {
                let a = r * stride + c, b = a + stride
                indices += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        var texture = RGBAImage(width: 512, height: 512)
        var seed: UInt32 = 7
        func random() -> Float {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24)
        }
        let freckles = (0..<60).map { _ in SIMD3<Float>(random() * 512, random() * 512, 1 + random() * 2) }
        for y in 0..<512 {
            for x in 0..<512 {
                let warm = 6 * sinf(Float(x) / 512 * 2 * .pi) + 4 * (random() - 0.5)
                texture[x, y] = SIMD4(UInt8(218 + warm), UInt8(176 + warm), UInt8(150 + warm), 255)
            }
        }
        for f in freckles {
            for y in max(Int(f.y - f.z), 0)...min(Int(f.y + f.z), 511) {
                for x in max(Int(f.x - f.z), 0)...min(Int(f.x + f.z), 511) {
                    let dx = Float(x) - f.x, dy = Float(y) - f.y
                    if dx * dx + dy * dy < f.z * f.z { texture[x, y] = SIMD4(168, 118, 92, 255) }
                }
            }
        }
        return ScannedMesh(parts: [.init(positions: positions, uvs: uvs, indices: indices, texture: texture)])
    }
}
