import LimbKit
import UIKit

extension RGBAImage {
    init?(_ image: CGImage) {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ok = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = Self.context(bytes.baseAddress, image.width, image.height) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard ok else { return nil }
        self.init(width: image.width, height: image.height, pixels: buffer)
    }

    var uiImage: UIImage? {
        var copy = pixels
        return copy.withUnsafeMutableBytes { bytes in
            Self.context(bytes.baseAddress, width, height)?.makeImage().map { UIImage(cgImage: $0) }
        }
    }

    private static func context(_ data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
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
        cgImage.flatMap { RGBAImage($0) }?.removingWhite().uiImage
    }
}
