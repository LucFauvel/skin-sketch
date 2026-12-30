#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct PatchOptions: Equatable, Codable, Sendable {
    /// Where the artist tapped, in the scan's own coordinates.
    public var center: Vec3
    /// Roughly out of the skin; only picks which side of the surface is the outside.
    public var outward: Vec3
    /// How far the patch reaches from the centre, measured along the skin.
    public var radius: Float
    /// Rotates the canvas, in radians.
    public var turn: Float

    public init(center: Vec3, outward: Vec3, radius: Float = 0.08, turn: Float = 0) {
        self.center = center
        self.outward = outward
        self.radius = radius
        self.turn = turn
    }
}

public struct PatchResult: Sendable {
    /// Rows are rings around the centre, columns are directions.
    public let surface: LimbSurface
    public let skin: RGBAImage
    /// The surface's points where they lie on the scan.
    public let scanPoints: [Vec3]
    /// How wrong sizes get in the worst parts of the patch: 0.1 is 10 %.
    public let distortion: Float
}

/// Peels a patch off any body part. Straight lines are walked over the skin in every direction from the
/// centre and laid flat at their real length, so sizes are exact there and drift slowly outwards.
public enum PatchFlattener {
    private static let step: Float = 0.0025
    private static let columns = 129
    private static let maxGap = 5 // steps walked straight on over a hole

    public static func flatten(_ mesh: ScannedMesh, _ options: PatchOptions) throws -> PatchResult {
        let radius = max(options.radius, 0.01)
        let skin = SkinIndex(mesh, center: options.center, radius: radius + 0.02)
        guard let start = skin.nearestTriangle(to: options.center, within: 0.02) else { throw UnwrapError.tooLittleSurface }
        // The scan may be wound either way round.
        let side: Float = start.normal.dot(options.outward) < 0 ? -1 : 1
        guard let seed = skin.settle(options.center, normal: start.normal * side, side: side) else {
            throw UnwrapError.tooLittleSurface
        }

        let front = seed.normal
        let vertical = abs(front.y) < 0.95 ? Vec3(0, 1, 0) : Vec3(0, 0, -1)
        let up0 = (vertical - front * front.dot(vertical)).unit
        let up = up0 * cosf(options.turn) + front.cross(up0) * sinf(options.turn)
        let right = up.cross(front)

        // Walk outwards, always straight ahead on the surface.
        let steps = max(Int((radius / step).rounded()), 4)
        let rays = columns - 1
        var walks: [[Vec3]] = []
        for c in 0..<rays {
            let angle = Float(c) / Float(rays) * 2 * .pi
            var heading = up * cosf(angle) - right * sinf(angle)
            var here = seed
            var walk = [seed.position]
            var gap = 0
            for _ in 0..<steps {
                let ahead = here.position + heading * step
                if let next = skin.settle(ahead, normal: here.normal, side: side) {
                    let moved = next.position - here.position
                    // Keeps every step the same length after settling back on the skin.
                    here = (here.position + moved.unit * step, next.normal)
                    gap = 0
                } else {
                    gap += 1
                    if gap > maxGap { break }
                    here.position = ahead
                }
                heading = (heading - here.normal * heading.dot(here.normal)).unit
                walk.append(here.position)
            }
            walks.append(Array(walk.dropLast(gap > 0 ? min(gap - (gap > maxGap ? 1 : 0), walk.count - 1) : 0)))
        }

        // Rays stop at the scan's edge; even their ends out so the outline has no spikes.
        var reach = walks.map { Float($0.count - 1) }
        let full = reach
        for c in 0..<rays { reach[c] = min(full[c], (full[(c + rays - 1) % rays] + full[c] + full[(c + 1) % rays]) / 3) }
        guard reach.reduce(0, +) / Float(rays) > 3 else { throw UnwrapError.tooLittleSurface }

        let rows = steps + 1
        var world: [Vec3] = [], flat: [SIMD2<Float>] = []
        for r in 0..<rows {
            for c in 0..<columns {
                let walk = walks[c % rays]
                let along = reach[c % rays] * Float(r) / Float(rows - 1)
                let i = min(Int(along), max(walk.count - 2, 0)), f = along - Float(i)
                world.append(walk.count > 1 ? walk[i] + (walk[i + 1] - walk[i]) * f : walk[0])
                let angle = Float(c) / Float(rays) * 2 * .pi
                flat.append(SIMD2(-sinf(angle), -cosf(angle)) * along * step * 1000)
            }
        }

        var errors: [Float] = []
        for r in (rows / 4)..<rows {
            for c in 0..<rays {
                let i = r * columns + c
                let a = flat[i + 1] - flat[i]
                let paper = (a * a).sum().squareRoot() / 1000
                if paper > 1e-5 { errors.append(abs((world[i + 1] - world[i]).norm / paper - 1)) }
            }
        }
        errors.sort()
        let distortion = errors.isEmpty ? 0 : errors[Int(Float(errors.count - 1) * 0.95)]

        // The canvas keeps the tapped spot in its middle.
        let half = flat.reduce(SIMD2<Float>(1, 1)) { SIMD2(max($0.x, abs($1.x)), max($0.y, abs($1.y))) }
        let points = world.map { p -> Vec3 in
            let d = p - seed.position
            return Vec3(d.dot(right), d.dot(up), d.dot(front))
        }
        let shift = points.reduce(Vec3.zero, +) / Float(points.count)
        let surface = LimbSurface(rows: rows, columns: columns, points: points.map { $0 - shift },
                                  canvas: flat.map { $0 + half }, widthMM: half.x * 2, heightMM: half.y * 2)

        func bake() -> RGBAImage {
            let size = LimbUnwrapper.skinSize(widthMM: surface.widthMM, heightMM: surface.heightMM)
            var image = RGBAImage(width: size.width, height: size.height)
            /// Where a canvas position lies on the scan.
            func onScan(_ mm: SIMD2<Float>) -> Vec3? {
                let distance = (mm * mm).sum().squareRoot() / 1000 / step
                var turn = atan2f(-mm.x, -mm.y) / (2 * .pi)
                if turn < 0 { turn += 1 }
                let column = min(turn * Float(rays), Float(rays) - 0.001)
                let c = Int(column), f = column - Float(c)
                let limit = reach[c] * (1 - f) + reach[(c + 1) % rays] * f
                guard limit > 0, distance <= limit else { return nil }
                let row = distance / limit * Float(rows - 1)
                let r = min(Int(row), rows - 2), g = row - Float(r)
                let inner = world[r * columns + c] * (1 - f) + world[r * columns + c + 1] * f
                let outer = world[(r + 1) * columns + c] * (1 - f) + world[(r + 1) * columns + c + 1] * f
                return inner * (1 - g) + outer * g
            }
            func mm(_ x: Int, _ y: Int) -> SIMD2<Float> {
                SIMD2((Float(x) + 0.5) / Float(size.width) * surface.widthMM,
                      (Float(y) + 0.5) / Float(size.height) * surface.heightMM) - half
            }
            let block = 8
            for by in stride(from: 0, to: size.height, by: block) {
                for bx in stride(from: 0, to: size.width, by: block) {
                    var spots: [(x: Int, y: Int, p: Vec3)] = []
                    for y in by..<min(by + block, size.height) {
                        for x in bx..<min(bx + block, size.width) {
                            if let p = onScan(mm(x, y)) { spots.append((x, y, p)) }
                        }
                    }
                    guard !spots.isEmpty else { continue }
                    let middle = spots[spots.count / 2].p
                    let spread = spots.reduce(Float(0)) { max($0, ($1.p - middle).norm) }
                    let near = skin.triangles(near: middle, within: spread + 0.006)
                    for s in spots {
                        let c = skin.color(at: s.p, among: near) ?? skin.tone
                        var out = SIMD4<UInt8>(c.clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255)))
                        out.w = 255
                        image[s.x, s.y] = out
                    }
                }
            }
            return image
        }
        return PatchResult(surface: surface, skin: bake(), scanPoints: world, distortion: distortion)
    }
}

/// The triangles around one spot, in a grid of small cells for quick lookups.
private struct SkinIndex {
    struct Triangle {
        var a: Vec3, b: Vec3, c: Vec3, normal: Vec3
        var part: Int, first: Int
    }
    private struct Sample { var position: Vec3; var normal: Vec3; var area: Float }

    private static let cell: Float = 0.006
    private let mesh: ScannedMesh
    private let origin: Vec3
    private let side: Int
    private var all: [Triangle] = []
    private var triangleCells: [Int: [Int32]] = [:]
    private var sampleCells: [Int: [Sample]] = [:]
    private(set) var tone = SIMD4<Float>(214, 172, 146, 255)

    init(_ mesh: ScannedMesh, center: Vec3, radius: Float) {
        self.mesh = mesh
        origin = center - Vec3(repeating: radius)
        side = Int(radius * 2 / Self.cell) + 1
        var tones = SIMD4<Float>.zero, count: Float = 0
        for (p, part) in mesh.parts.enumerated() {
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let a = part.positions[Int(part.indices[t])]
                let b = part.positions[Int(part.indices[t + 1])]
                let c = part.positions[Int(part.indices[t + 2])]
                let low = pointwiseMin(a, pointwiseMin(b, c)), high = pointwiseMax(a, pointwiseMax(b, c))
                // Also drops NaN corners.
                guard all3(high .>= origin), all3(low .<= center + Vec3(repeating: radius)) else { continue }
                let cross = (b - a).cross(c - a), area = cross.norm / 2
                guard area > 0, area.isFinite else { continue }
                let triangle = Triangle(a: a, b: b, c: c, normal: cross.unit, part: p, first: t)
                let id = Int32(all.count)
                all.append(triangle)
                if let texture = part.texture, !part.uvs.isEmpty {
                    let uv = part.uvs[Int(part.indices[t])]
                    tones += texture.sample(uv.x, uv.y)
                    count += 1
                }

                let longest = max((b - a).norm, (c - b).norm, (a - c).norm)
                let n = min(max(Int((longest / 0.003).rounded(.up)), 1), 200)
                var touched = Set<Int>()
                for i in 0..<n {
                    for j in 0..<(n - i) {
                        // Centroids of the upright and the upside-down small triangles.
                        for k in 0...1 where k == 0 || i + j < n - 1 {
                            let o: Float = k == 0 ? 1 / 3 : 2 / 3
                            let q = a + (b - a) * ((Float(i) + o) / Float(n)) + (c - a) * ((Float(j) + o) / Float(n))
                            guard let key = key(q) else { continue }
                            sampleCells[key, default: []].append(Sample(position: q, normal: triangle.normal, area: area / Float(n * n)))
                            touched.insert(key)
                        }
                    }
                }
                for key in touched { triangleCells[key, default: []].append(id) }
            }
        }
        if count > 0 { tone = tones / count }
    }

    private func coordinates(_ p: Vec3) -> SIMD3<Int32>? {
        let q = (p - origin) / Self.cell
        guard all3(q .>= 0), all3(q .< Float(side)) else { return nil }
        return SIMD3<Int32>(q, rounding: .down)
    }

    private func key(_ p: Vec3) -> Int? { coordinates(p).map { key($0) } }
    private func key(_ i: SIMD3<Int32>) -> Int { (Int(i.x) * side + Int(i.y)) * side + Int(i.z) }

    private func cells(near p: Vec3, within reach: Float, _ visit: (Int) -> Void) {
        guard let c = coordinates(p) else { return }
        let n = Int32((reach / Self.cell).rounded(.up)), last = Int32(side - 1)
        for x in max(c.x - n, 0)...min(c.x + n, last) {
            for y in max(c.y - n, 0)...min(c.y + n, last) {
                for z in max(c.z - n, 0)...min(c.z + n, last) { visit(key(SIMD3(x, y, z))) }
            }
        }
    }

    func triangles(near p: Vec3, within reach: Float) -> [Triangle] {
        var ids = Set<Int32>()
        cells(near: p, within: reach) { if let found = triangleCells[$0] { ids.formUnion(found) } }
        return ids.map { all[Int($0)] }
    }

    func nearestTriangle(to p: Vec3, within reach: Float) -> Triangle? {
        nearest(p, among: triangles(near: p, within: reach))?.triangle
    }

    private func nearest(_ p: Vec3, among list: [Triangle]) -> (triangle: Triangle, weights: Vec3)? {
        var best: (Triangle, Vec3)?, bestDistance = Float.infinity
        for t in list {
            let ab = t.b - t.a, ac = t.c - t.a, ap = p - t.a
            let n = ab.cross(ac), n2 = n.dot(n)
            var w = Vec3(0, ap.cross(ac).dot(n) / n2, ab.cross(ap).dot(n) / n2)
            w.x = 1 - w.y - w.z
            w = pointwiseMax(w, .zero)
            w /= w.sum()
            let d = p - (t.a * w.x + t.b * w.y + t.c * w.z)
            if d.dot(d) < bestDistance { bestDistance = d.dot(d); best = (t, w) }
        }
        return best.map { ($0.0, $0.1) }
    }

    func color(at p: Vec3, among list: [Triangle]) -> SIMD4<Float>? {
        guard let hit = nearest(p, among: list) else { return nil }
        let part = mesh.parts[hit.triangle.part], w = hit.weights, t = hit.triangle.first
        guard let texture = part.texture, !part.uvs.isEmpty else { return SIMD4(214, 172, 146, 255) }
        let uv = part.uvs[Int(part.indices[t])] * w.x + part.uvs[Int(part.indices[t + 1])] * w.y + part.uvs[Int(part.indices[t + 2])] * w.z
        return texture.sample(uv.x, uv.y)
    }

    /// Pulls a point onto the locally averaged skin, which evens out scanner noise. Skin facing another
    /// way, such as the body next to an arm, is ignored.
    func settle(_ start: Vec3, normal: Vec3, side flip: Float) -> (position: Vec3, normal: Vec3)? {
        var p = start, direction = normal
        for _ in 0..<2 {
            var center = Vec3.zero, facing = Vec3.zero, total: Float = 0
            cells(near: p, within: 0.009) { key in
                for s in sampleCells[key] ?? [] {
                    let n = s.normal * flip
                    let d = s.position - p, d2 = d.dot(d)
                    guard d2 < 0.009 * 0.009, n.dot(normal) > 0.2 else { continue }
                    let w = s.area * expf(-d2 / (2 * 0.004 * 0.004))
                    center += s.position * w
                    facing += n * w
                    total += w
                }
            }
            guard total > 2e-6, facing.norm > 0 else { return nil } // a few square mm at least
            direction = facing.unit
            p -= direction * (p - center / total).dot(direction)
        }
        return (p, direction)
    }
}

private func all3(_ mask: SIMDMask<SIMD3<Int32>>) -> Bool { mask[0] && mask[1] && mask[2] }

extension ScannedMesh {
    /// Only the triangles around a spot, so the rest of the room can't confuse the wrap.
    public func cropped(around center: Vec3, radius: Float) -> ScannedMesh {
        ScannedMesh(parts: parts.compactMap { part in
            var kept: [UInt32] = []
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let ids = part.indices[t..<(t + 3)]
                let middle = ids.reduce(Vec3.zero) { $0 + part.positions[Int($1)] } / 3
                if (middle - center).norm <= radius { kept += ids }
            }
            var out = part
            out.indices = kept
            return kept.isEmpty ? nil : out
        })
    }
}
