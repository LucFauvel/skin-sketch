/// 8-bit premultiplied RGBA, row 0 at the top.
public struct RGBAImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(width: Int, height: Int) {
        self.init(width: width, height: height, pixels: [UInt8](repeating: 0, count: width * height * 4))
    }

    public subscript(x: Int, y: Int) -> SIMD4<UInt8> {
        get {
            let i = (y * width + x) * 4
            return SIMD4(pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
        }
        set {
            let i = (y * width + x) * 4
            pixels[i] = newValue.x
            pixels[i + 1] = newValue.y
            pixels[i + 2] = newValue.z
            pixels[i + 3] = newValue.w
        }
    }

    /// Bilinear sample; `v` = 0 is the top row.
    func sample(_ u: Float, _ v: Float) -> SIMD4<Float> {
        let x = min(max(u * Float(width) - 0.5, 0), Float(width - 1))
        let y = min(max(v * Float(height) - 0.5, 0), Float(height - 1))
        let x0 = Int(x), y0 = Int(y)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        let top = SIMD4<Float>(self[x0, y0]) * (1 - fx) + SIMD4<Float>(self[x1, y0]) * fx
        let bottom = SIMD4<Float>(self[x0, y1]) * (1 - fx) + SIMD4<Float>(self[x1, y1]) * fx
        return top * (1 - fy) + bottom * fy
    }

    /// Turns white paper transparent while keeping ink, including soft grey shading.
    public func removingWhite() -> RGBAImage {
        var out = self
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let paper = 255 - Int(pixels[i + 3])
            let r = min(Int(pixels[i]) + paper, 255)
            let g = min(Int(pixels[i + 1]) + paper, 255)
            let b = min(Int(pixels[i + 2]) + paper, 255)
            let white = min(r, g, b)
            out.pixels[i] = UInt8(r - white)
            out.pixels[i + 1] = UInt8(g - white)
            out.pixels[i + 2] = UInt8(b - white)
            out.pixels[i + 3] = UInt8(255 - white)
        }
        return out
    }
}
