import LimbKit
import UIKit

extension RGBAImage {
    /// Shrinks anything larger than `maxSide`; an 8K texture alone would take 256 MB.
    init?(_ image: CGImage, maxSide: Int = 4096) {
        let factor = min(1, Double(maxSide) / Double(max(image.width, image.height, 1)))
        let width = max(Int(Double(image.width) * factor), 1), height = max(Int(Double(image.height) * factor), 1)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = Self.context(bytes.baseAddress, width, height) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        self.init(width: width, height: height, pixels: buffer)
    }

    func uiImage(_ space: CGColorSpace? = nil) -> UIImage? {
        var copy = pixels
        return copy.withUnsafeMutableBytes { bytes in
            Self.context(bytes.baseAddress, width, height, space)?.makeImage().map { UIImage(cgImage: $0) }
        }
    }

    private static func context(_ data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int, _ space: CGColorSpace? = nil) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

extension UIImage {
    /// Upright, one pixel per point, and small enough to handle comfortably.
    func normalized(maxSide: CGFloat = 4096) -> UIImage {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let factor = min(1, maxSide / max(pixels.width, pixels.height, 1))
        let target = CGSize(width: max((pixels.width * factor).rounded(), 1), height: max((pixels.height * factor).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }

    func removingWhite() -> UIImage? {
        cgImage.flatMap { RGBAImage($0) }?.removingWhite().uiImage()
    }
}
