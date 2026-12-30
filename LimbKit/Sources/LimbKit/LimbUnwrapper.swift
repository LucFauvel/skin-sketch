#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct UnwrapOptions: Equatable, Codable, Sendable {
    /// Which principal direction runs along the limb: 0 is the longest one.
    public var axisIndex = 0
    public var flipUp = false
    /// Kept part of the scan, as fractions of its length from the bottom.
    public var cropBottom: Float = 0
    public var cropTop: Float = 1
    /// Rotates the canvas centre around the limb, in radians.
    public var frontAngle: Float = 0
    public init() {}
}

public struct UnwrapResult: Sendable {
    public let surface: LimbSurface
    /// Flattened photo of the skin, transparent where the canvas is wider than the limb.
    public let skin: RGBAImage
    /// The surface's points where they lie on the scan.
    public let scanPoints: [Vec3]
    /// Share of the limb the scan actually saw, 0...1. The rest is interpolated.
    public let coverage: Float
}

public enum UnwrapError: Error { case emptyMesh, tooLittleSurface }

public struct LimbUnwrapper: Sendable {
    public static let skinPixelsPerMM: Float = 4

    /// Large areas get fewer pixels per mm; unbounded, a room-sized scan needs gigabytes.
    static func skinSize(widthMM: Float, heightMM: Float) -> (width: Int, height: Int) {
        let scale = min(skinPixelsPerMM, 4096 / max(widthMM, heightMM), (6_000_000 / max(widthMM * heightMM, 1)).squareRoot())
        return (max(Int((widthMM * scale).rounded()), 1), max(Int((heightMM * scale).rounded()), 1))
    }

    private struct Sample { var position: Vec3; var area: Float }

    private let mesh: ScannedMesh
    private let samples: [Sample]
    private let axes: [Vec3]
    private let mean: Vec3

    public init(mesh: ScannedMesh) throws {
        var samples: [Sample] = []
        for part in mesh.parts {
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let a = part.positions[Int(part.indices[t])]
                let b = part.positions[Int(part.indices[t + 1])]
                let c = part.positions[Int(part.indices[t + 2])]
                let area = (b - a).cross(c - a).norm / 2
                if area > 0, area.isFinite { samples.append(Sample(position: (a + b + c) / 3, area: area)) }
            }
        }
        let total = samples.reduce(Float(0)) { $0 + $1.area }
        guard total > 0 else { throw UnwrapError.emptyMesh }
        let mean = samples.reduce(Vec3.zero) { $0 + $1.position * $1.area } / total
        self.mesh = mesh
        self.samples = samples
        self.mean = mean
        self.axes = Self.principalAxes(samples, mean: mean)
    }

    public func unwrap(_ options: UnwrapOptions = UnwrapOptions()) throws -> UnwrapResult {
        // Frame: `right` = up x front keeps the canvas un-mirrored when seen from outside the limb.
        var up = axes[min(max(options.axisIndex, 0), 2)]
        if (abs(up.y) > 0.3 ? up.y : up.x + up.z) < 0 { up = -up }
        if options.flipUp { up = -up }
        let helper = abs(up.z) < 0.8 ? Vec3(0, 0, 1) : Vec3(0, 1, 0)
        let front0 = (helper - up * helper.dot(up)).unit
        let right0 = up.cross(front0)
        let front = front0 * cosf(options.frontAngle) + right0 * sinf(options.frontAngle)
        let right = up.cross(front)

        var low = Float.infinity, high = -Float.infinity
        for part in mesh.parts {
            for i in part.indices {
                let z = (part.positions[Int(i)] - mean).dot(up)
                low = min(low, z)
                high = max(high, z)
            }
        }
        let bottom = low + (high - low) * min(options.cropBottom, options.cropTop)
        let top = low + (high - low) * max(options.cropBottom, options.cropTop)
        let length = top - bottom
        guard length > 0.005 else { throw UnwrapError.tooLittleSurface }

        /// Position as (right, up, front) coordinates around `mean`.
        func local(_ p: Vec3) -> Vec3 {
            let d = p - mean
            return Vec3(d.dot(right), d.dot(up), d.dot(front))
        }

        let centers = centerline(bottom: bottom, top: top, local: local)
        func center(_ y: Float) -> SIMD2<Float> {
            let f = min(max((y - bottom) / length * Float(centers.count) - 0.5, 0), Float(centers.count - 1))
            let i = min(Int(f), centers.count - 2)
            return centers[i] + (centers[i + 1] - centers[i]) * (f - Float(i))
        }

        // Rasterise the scan into (angle, height) cells.
        let mapW = 1024
        let mapH = min(max(Int(length * 4000), 64), 4096)
        var radius = [Float](repeating: .infinity, count: mapW * mapH)
        var color = [SIMD4<Float>](repeating: .zero, count: mapW * mapH)

        func outwardness(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> Float {
            let n = (b - a).cross(c - a)
            let m = (a + b + c) / 3
            let axis = center(m.y)
            let out = Vec3(m.x - axis.x, 0, m.z - axis.y)
            let scale = n.norm * out.norm
            return scale > 0 ? n.dot(out) / scale : 0
        }

        let localParts = mesh.parts.map { $0.positions.map(local) }
        // Scans may be wound either way round; the majority of the area faces outwards.
        var facing: Float = 0
        for (part, p) in zip(mesh.parts, localParts) {
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let a = p[Int(part.indices[t])], b = p[Int(part.indices[t + 1])], c = p[Int(part.indices[t + 2])]
                let y = (a.y + b.y + c.y) / 3
                if y > bottom, y < top { facing += outwardness(a, b, c) * (b - a).cross(c - a).norm }
            }
        }
        let winding: Float = facing < 0 ? -1 : 1

        for (part, p) in zip(mesh.parts, localParts) {
            for t in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let ids = (Int(part.indices[t]), Int(part.indices[t + 1]), Int(part.indices[t + 2]))
                let a = p[ids.0], b = p[ids.1], c = p[ids.2]
                if max(a.y, b.y, c.y) < bottom || min(a.y, b.y, c.y) > top { continue }
                // Drops end caps and any table or cushion, whose top faces towards the limb.
                if outwardness(a, b, c) * winding < 0.1 { continue }

                func cell(_ q: Vec3) -> Vec3 { // (column, row, radius)
                    let axis = center(q.y)
                    let dx = q.x - axis.x, dz = q.z - axis.y
                    return Vec3((atan2f(dx, dz) / (2 * .pi) + 0.5) * Float(mapW) - 0.5,
                                (top - q.y) / length * Float(mapH) - 0.5,
                                (dx * dx + dz * dz).squareRoot())
                }
                let ca = cell(a)
                var cb = cell(b), cc = cell(c)
                let w = Float(mapW)
                cb.x -= ((cb.x - ca.x) / w).rounded() * w
                cc.x -= ((cc.x - ca.x) / w).rounded() * w
                if abs(cb.x - cc.x) > w / 2 { continue } // wraps right around the axis

                let det = (cb.x - ca.x) * (cc.y - ca.y) - (cc.x - ca.x) * (cb.y - ca.y)
                if abs(det) < 1e-9 { continue }
                let x0 = Int(min(ca.x, cb.x, cc.x).rounded(.up)), x1 = Int(max(ca.x, cb.x, cc.x).rounded(.down))
                let y0 = max(Int(min(ca.y, cb.y, cc.y).rounded(.up)), 0)
                let y1 = min(Int(max(ca.y, cb.y, cc.y).rounded(.down)), mapH - 1)
                if x0 > x1 || y0 > y1 { continue }
                for y in y0...y1 {
                    for x in x0...x1 {
                        let px = Float(x) - ca.x, py = Float(y) - ca.y
                        let wb = (px * (cc.y - ca.y) - (cc.x - ca.x) * py) / det
                        let wc = ((cb.x - ca.x) * py - px * (cb.y - ca.y)) / det
                        let wa = 1 - wb - wc
                        if wa < -1e-4 || wb < -1e-4 || wc < -1e-4 { continue }
                        let r = ca.z * wa + cb.z * wb + cc.z * wc
                        let i = y * mapW + ((x % mapW) + mapW) % mapW
                        if r >= radius[i] { continue }
                        radius[i] = r
                        if let texture = part.texture, !part.uvs.isEmpty {
                            let uv = part.uvs[ids.0] * wa + part.uvs[ids.1] * wb + part.uvs[ids.2] * wc
                            color[i] = texture.sample(uv.x, uv.y)
                        } else {
                            color[i] = SIMD4(214, 172, 146, 255)
                        }
                    }
                }
            }
        }

        var seen = 0
        var tone = SIMD4<Double>.zero
        for i in radius.indices where radius[i].isFinite {
            seen += 1
            tone += SIMD4<Double>(color[i])
        }
        let coverage = Float(seen) / Float(radius.count)
        guard coverage > 0.15 else { throw UnwrapError.tooLittleSurface }
        let averageTone = SIMD4<Float>(tone / Double(seen))
        for i in radius.indices where !radius[i].isFinite { color[i] = averageTone }

        let rings = 129 // odd, so that one column sits exactly on the front line
        let rows = min(max(Int(length / 0.0025), 8), 400) + 1
        let grid = radiusGrid(radius, mapW: mapW, mapH: mapH, rows: rows, columns: rings - 1)

        var points: [Vec3] = []
        points.reserveCapacity(rows * rings)
        for r in 0..<rows {
            let y = top - length * Float(r) / Float(rows - 1)
            let axis = center(y)
            for c in 0..<rings {
                let angle = (Float(c) / Float(rings - 1) - 0.5) * 2 * .pi
                let d = grid[r * (rings - 1) + c % (rings - 1)]
                points.append(Vec3(axis.x + d * sinf(angle), y, axis.y + d * cosf(angle)))
            }
        }

        // Lay every ring flat by arc length, outwards from the front line.
        let mid = (rings - 1) / 2
        var flat = [SIMD2<Float>](repeating: .zero, count: points.count)
        var down: Float = 0
        var half: Float = 0
        for r in 0..<rows {
            let row = r * rings
            if r > 0 { down += (points[row + mid] - points[row - rings + mid]).norm * 1000 }
            flat[row + mid].y = down
            for c in (mid + 1)..<rings {
                flat[row + c] = SIMD2(flat[row + c - 1].x + (points[row + c] - points[row + c - 1]).norm * 1000, down)
            }
            for c in stride(from: mid - 1, through: 0, by: -1) {
                flat[row + c] = SIMD2(flat[row + c + 1].x - (points[row + c] - points[row + c + 1]).norm * 1000, down)
            }
            half = max(half, flat[row + rings - 1].x, -flat[row].x)
        }
        for i in flat.indices { flat[i].x += half }

        let shift = points.reduce(Vec3.zero, +) / Float(points.count)
        let surface = LimbSurface(rows: rows, columns: rings, points: points.map { $0 - shift },
                                  canvas: flat, widthMM: half * 2, heightMM: down)
        return UnwrapResult(surface: surface, skin: bakeSkin(surface, color: color, mapW: mapW, mapH: mapH),
                            scanPoints: points.map { mean + right * $0.x + up * $0.y + front * $0.z }, coverage: coverage)
    }

    // MARK: - Steps

    /// Circle fit per slab, so a scan that missed the underside still gets a centred axis.
    private func centerline(bottom: Float, top: Float, local: (Vec3) -> Vec3) -> [SIMD2<Float>] {
        let length = top - bottom
        let count = min(max(Int(length / 0.015), 4), 40)
        var slabs = [[SIMD3<Double>]](repeating: [], count: count) // x, z, area
        for s in samples {
            let p = local(s.position)
            guard p.y >= bottom, p.y < top else { continue }
            slabs[min(Int((p.y - bottom) / length * Float(count)), count - 1)]
                .append(SIMD3(Double(p.x), Double(p.z), Double(s.area)))
        }
        var fitted = slabs.map(Self.circleCenter)
        guard let firstKnown = fitted.compactMap({ $0 }).first else {
            return [SIMD2<Float>](repeating: .zero, count: count)
        }
        var last = firstKnown
        for i in fitted.indices { last = fitted[i] ?? last; fitted[i] = last }
        var out = fitted.map { SIMD2<Float>($0!) }
        for _ in 0..<2 {
            let old = out
            for i in 1..<(count - 1) { out[i] = (old[i - 1] + old[i] * 2 + old[i + 1]) / 4 }
        }
        return out
    }

    private static func circleCenter(_ points: [SIMD3<Double>]) -> SIMD2<Double>? {
        let total = points.reduce(0) { $0 + $1.z }
        guard points.count >= 6, total > 0 else { return nil }
        let mx = points.reduce(0) { $0 + $1.x * $1.z } / total
        let my = points.reduce(0) { $0 + $1.y * $1.z } / total
        // Kasa least squares about the mean.
        var xx = 0.0, yy = 0.0, xy = 0.0, xq = 0.0, yq = 0.0
        for p in points {
            let x = p.x - mx, y = p.y - my, w = p.z / total, q = x * x + y * y
            xx += w * x * x; yy += w * y * y; xy += w * x * y; xq += w * x * q; yq += w * y * q
        }
        let det = xx * yy - xy * xy
        let spread = (xx + yy).squareRoot()
        guard det > 1e-4 * spread * spread * spread * spread else { return SIMD2(mx, my) }
        let cx = (xq * yy - yq * xy) / (2 * det), cy = (yq * xx - xq * xy) / (2 * det)
        // A nearly flat patch can put the centre absurdly far away.
        guard (cx * cx + cy * cy).squareRoot() < spread * 1.5 else { return SIMD2(mx, my) }
        return SIMD2(mx + cx, my + cy)
    }

    /// Averages the fine map down to the output grid, fills gaps and smooths scanner noise, which would
    /// otherwise inflate every measured length.
    private func radiusGrid(_ map: [Float], mapW: Int, mapH: Int, rows: Int, columns: Int) -> [Float] {
        var grid = [Float](repeating: .nan, count: rows * columns)
        let stepX = Float(mapW) / Float(columns), stepY = Float(mapH) / Float(rows - 1)
        for r in 0..<rows {
            let y0 = max(Int((Float(r) - 0.5) * stepY), 0), y1 = min(max(Int((Float(r) + 0.5) * stepY), y0 + 1), mapH)
            for c in 0..<columns {
                let x0 = Int(((Float(c) - 0.5) * stepX).rounded()), x1 = Int(((Float(c) + 0.5) * stepX).rounded())
                var sum: Float = 0, n: Float = 0
                for y in min(y0, mapH - 1)..<y1 {
                    for x in x0..<x1 {
                        let v = map[y * mapW + (x + mapW) % mapW]
                        if v.isFinite { sum += v; n += 1 }
                    }
                }
                if n > 0 { grid[r * columns + c] = sum / n }
            }
        }

        // Around each ring first, then copy whole missing rings from their neighbours.
        var emptyRows: [Int] = []
        for r in 0..<rows {
            let row = r * columns
            let known = (0..<columns).filter { !grid[row + $0].isNaN }
            if known.isEmpty { emptyRows.append(r); continue }
            for (k, start) in known.enumerated() {
                let end = k + 1 < known.count ? known[k + 1] : known[0] + columns
                for c in (start + 1)..<max(end, start + 1) {
                    let f = Float(c - start) / Float(end - start)
                    grid[row + c % columns] = grid[row + start] * (1 - f) + grid[row + end % columns] * f
                }
            }
        }
        let missing = Set(emptyRows)
        let full = (0..<rows).filter { !missing.contains($0) }
        for r in emptyRows {
            let above = full.last { $0 < r }, below = full.first { $0 > r }
            guard let a = above ?? below, let b = below ?? above else { continue }
            let f = a == b ? 0 : Float(r - a) / Float(b - a)
            for c in 0..<columns { grid[r * columns + c] = grid[a * columns + c] * (1 - f) + grid[b * columns + c] * f }
        }

        for _ in 0..<2 {
            var old = grid
            for r in 0..<rows {
                for c in 0..<columns {
                    let row = r * columns
                    grid[row + c] = (old[row + (c + columns - 1) % columns] + old[row + c] * 2 + old[row + (c + 1) % columns]) / 4
                }
            }
            old = grid
            for r in 1..<(rows - 1) {
                for c in 0..<columns {
                    let i = r * columns + c
                    grid[i] = (old[i - columns] + old[i] * 2 + old[i + columns]) / 4
                }
            }
        }
        return grid
    }

    private func bakeSkin(_ s: LimbSurface, color: [SIMD4<Float>], mapW: Int, mapH: Int) -> RGBAImage {
        let (width, height) = Self.skinSize(widthMM: s.widthMM, heightMM: s.heightMM)
        var image = RGBAImage(width: width, height: height)
        var r = 0
        for y in 0..<height {
            let mmY = (Float(y) + 0.5) / Float(height) * s.heightMM
            while r < s.rows - 2, s.canvas[(r + 1) * s.columns].y < mmY { r += 1 }
            let y0 = s.canvas[r * s.columns].y, y1 = s.canvas[(r + 1) * s.columns].y
            let fy = min(max((mmY - y0) / max(y1 - y0, 1e-6), 0), 1)
            func edge(_ c: Int) -> Float {
                s.canvas[r * s.columns + c].x * (1 - fy) + s.canvas[(r + 1) * s.columns + c].x * fy
            }
            let mapY = min(max((Float(r) + fy) / Float(s.rows - 1) * Float(mapH) - 0.5, 0), Float(mapH - 1))
            let my0 = Int(mapY), my1 = min(my0 + 1, mapH - 1), my = mapY - Float(my0)
            var c = 0
            let left = edge(0), rightEdge = edge(s.columns - 1)
            for x in 0..<width {
                let mmX = (Float(x) + 0.5) / Float(width) * s.widthMM
                if mmX < left || mmX > rightEdge { continue }
                while c < s.columns - 2, edge(c + 1) < mmX { c += 1 }
                let x0 = edge(c), x1 = edge(c + 1)
                let u = (Float(c) + (mmX - x0) / max(x1 - x0, 1e-6)) / Float(s.columns - 1)
                let mapX = u * Float(mapW) - 0.5
                let fl = mapX.rounded(.down), mx = mapX - fl
                let mx0 = (Int(fl) + mapW) % mapW, mx1 = (mx0 + 1) % mapW
                let upper = color[my0 * mapW + mx0] * (1 - mx) + color[my0 * mapW + mx1] * mx
                let lower = color[my1 * mapW + mx0] * (1 - mx) + color[my1 * mapW + mx1] * mx
                var out = SIMD4<UInt8>((upper * (1 - my) + lower * my).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255)))
                out.w = 255
                image[x, y] = out
            }
        }
        return image
    }

    /// Eigenvectors of the area-weighted covariance (Jacobi), longest direction first.
    private static func principalAxes(_ samples: [Sample], mean: Vec3) -> [Vec3] {
        var m = [[Double]](repeating: [0, 0, 0], count: 3)
        for s in samples {
            let d = SIMD3<Double>(s.position - mean)
            for i in 0..<3 { for j in 0..<3 { m[i][j] += d[i] * d[j] * Double(s.area) } }
        }
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<24 {
            for (p, q) in [(0, 1), (0, 2), (1, 2)] where m[p][q] != 0 {
                let theta = (m[q][q] - m[p][p]) / (2 * m[p][q])
                let t = (theta >= 0 ? 1.0 : -1.0) / (Swift.abs(theta) + (theta * theta + 1).squareRoot())
                let c = 1 / (t * t + 1).squareRoot(), s = t * c
                for k in 0..<3 {
                    let a = m[k][p], b = m[k][q]
                    m[k][p] = c * a - s * b; m[k][q] = s * a + c * b
                }
                for k in 0..<3 {
                    let a = m[p][k], b = m[q][k]
                    m[p][k] = c * a - s * b; m[q][k] = s * a + c * b
                }
                for k in 0..<3 {
                    let a = v[k][p], b = v[k][q]
                    v[k][p] = c * a - s * b; v[k][q] = s * a + c * b
                }
            }
        }
        return [0, 1, 2].sorted { m[$0][$0] > m[$1][$1] }
            .map { Vec3(Float(v[0][$0]), Float(v[1][$0]), Float(v[2][$0])).unit }
    }
}
