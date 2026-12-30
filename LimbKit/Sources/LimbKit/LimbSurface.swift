/// Skin as a regular grid with a flat canvas attached: either wrapped around a limb's centreline, as
/// described here, or a patch, where rows are rings around a spot and columns are directions.
///
/// The flat canvas is in real millimetres. Lengths are exact along the front line (the vertical centre
/// of the canvas) and along every horizontal ring, so distortion is lowest around the front line and
/// grows towards the back. Rings narrower than the widest one don't reach the canvas edges.
public struct LimbSurface: Codable, Sendable {
    /// Grid is `rows` x `columns`, row 0 at the top, column 0 and the last column both on the back seam.
    public let rows: Int
    public let columns: Int
    /// Metres, centred. +x is right, +y is up the limb, +z points out of the front.
    public let points: [Vec3]
    /// Canvas position of each point in mm, origin top left.
    public let canvas: [SIMD2<Float>]
    public let widthMM: Float
    public let heightMM: Float

    public var normals: [Vec3] {
        var out = [Vec3](repeating: .zero, count: points.count)
        for r in 0..<rows {
            for c in 0..<columns {
                // Column 0 and the last column are the same line, so step across the seam.
                let left = c == 0 ? columns - 2 : c - 1
                let right = c == columns - 1 ? 1 : c + 1
                let across = points[r * columns + right] - points[r * columns + left]
                let upward = points[max(r - 1, 0) * columns + c] - points[min(r + 1, rows - 1) * columns + c]
                out[r * columns + c] = across.cross(upward).unit
            }
        }
        // A patch starts in a single point, which takes its normal from the ring around it.
        if rows > 1, points[0] == points[1] {
            let middle = out[columns..<(columns * 2)].reduce(Vec3.zero, +).unit
            for c in 0..<columns { out[c] = middle }
        }
        return out
    }

    /// Counter-clockwise seen from outside.
    public var triangleIndices: [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity((rows - 1) * (columns - 1) * 6)
        for r in 0..<(rows - 1) {
            for c in 0..<(columns - 1) {
                let a = UInt32(r * columns + c), b = a + UInt32(columns)
                out += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return out
    }
}
