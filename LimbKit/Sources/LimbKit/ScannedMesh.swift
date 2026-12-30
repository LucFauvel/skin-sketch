/// A raw textured triangle mesh from a scan, in metres.
public struct ScannedMesh: Sendable {
    public struct Part: Sendable {
        public var positions: [Vec3]
        /// `y` = 0 is the top of `texture`.
        public var uvs: [SIMD2<Float>]
        public var indices: [UInt32]
        public var texture: RGBAImage?

        public init(positions: [Vec3], uvs: [SIMD2<Float>], indices: [UInt32], texture: RGBAImage?) {
            precondition(uvs.isEmpty || uvs.count == positions.count)
            self.positions = positions
            self.uvs = uvs
            self.indices = indices
            self.texture = texture
        }

        /// File formats and loaders disagree about whether v runs up or down. A scan's texture is cut
        /// into many charts, and colours only agree on both sides of a cut when v is read the right way,
        /// so the seams tell us. With too few seams, assume v runs up, as USD specifies.
        public func normalizingTextureOrientation() -> Part {
            guard let texture, !uvs.isEmpty else { return self }
            func flip(_ uv: SIMD2<Float>) -> SIMD2<Float> { SIMD2(uv.x, 1 - uv.y) }

            var first: [SIMD3<Int32>: Int] = [:]
            var pairs = 0
            var errorAsIs: Float = 0, errorFlipped: Float = 0
            for i in positions.indices {
                let p = positions[i] * 20_000 // 0.05 mm buckets
                guard abs(p).max() < 1e9 else { continue }
                let key = SIMD3<Int32>(p, rounding: .toNearestOrAwayFromZero)
                guard let j = first[key] else { first[key] = i; continue }
                guard abs(uvs[i] - uvs[j]).max() > 0.001 else { continue }
                pairs += 1
                func difference(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
                    abs(texture.sample(a.x, a.y) - texture.sample(b.x, b.y)).sum()
                }
                errorAsIs += difference(uvs[i], uvs[j])
                errorFlipped += difference(flip(uvs[i]), flip(uvs[j]))
            }
            if pairs >= 16, errorAsIs < errorFlipped { return self }
            var out = self
            out.uvs = uvs.map(flip)
            return out
        }
    }

    public var parts: [Part]
    public init(parts: [Part]) { self.parts = parts }

    /// First triangle hit going from `start` towards `end`, with its normal turned towards `start`.
    public func hit(from start: Vec3, towards end: Vec3) -> (point: Vec3, normal: Vec3)? {
        let ray = (end - start).unit
        var nearest = Float.infinity, normal = Vec3.zero
        for part in parts {
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let a = part.positions[Int(part.indices[t])]
                let ab = part.positions[Int(part.indices[t + 1])] - a, ac = part.positions[Int(part.indices[t + 2])] - a
                let p = ray.cross(ac), det = ab.dot(p)
                guard det != 0 else { continue }
                let s = start - a, u = s.dot(p) / det
                guard u >= 0, u <= 1 else { continue }
                let q = s.cross(ab), v = ray.dot(q) / det
                guard v >= 0, u + v <= 1 else { continue }
                let distance = ac.dot(q) / det
                if distance > 0, distance < nearest {
                    nearest = distance
                    normal = ab.cross(ac).unit
                }
            }
        }
        guard nearest.isFinite else { return nil }
        return (start + ray * nearest, normal.dot(ray) > 0 ? -normal : normal)
    }
}

private func abs<V: SIMD>(_ v: V) -> V where V.Scalar == Float {
    v.replacing(with: -v, where: v .< 0)
}
