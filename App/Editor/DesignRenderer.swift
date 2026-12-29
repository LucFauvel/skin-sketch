import ImageIO
import LimbKit
import PencilKit
import UIKit
import UniformTypeIdentifiers

/// Flat canvas units: points, a fixed number per millimetre of skin.
enum CanvasScale {
    static let pointsPerMM = CGFloat(LimbUnwrapper.skinPixelsPerMM)
}

struct Design {
    var size: CGSize
    var artworks: [Artwork]
    var images: [UUID: UIImage]
    var drawing: PKDrawing

    /// Tight box around everything drawn or placed, in canvas points; nil when there is nothing.
    var bounds: CGRect? {
        var box = drawing.strokes.isEmpty ? CGRect.null : drawing.bounds
        for art in artworks where images[art.id] != nil {
            let k = CanvasScale.pointsPerMM
            let size = CGSize(width: art.width * k, height: art.height * k)
            box = box.union(CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
                .applying(CGAffineTransform(rotationAngle: art.rotation))
                .offsetBy(dx: art.x * k, dy: art.y * k))
        }
        box = box.intersection(CGRect(origin: .zero, size: size))
        return box.isNull || box.isEmpty ? nil : box
    }

    @MainActor
    func render(skin: UIImage?, region: CGRect? = nil, scale: CGFloat) -> UIImage {
        let rect = region ?? CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        var ink: UIImage?
        // PencilKit swaps black and white ink in dark mode; a tattoo must not.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            if !drawing.strokes.isEmpty { ink = drawing.image(from: rect, scale: scale) }
        }
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            let cg = context.cgContext
            cg.translateBy(x: -rect.minX, y: -rect.minY)
            skin?.draw(in: CGRect(origin: .zero, size: size))
            for art in artworks {
                guard let image = images[art.id] else { continue }
                let k = CanvasScale.pointsPerMM
                cg.saveGState()
                cg.translateBy(x: art.x * k, y: art.y * k)
                cg.rotate(by: art.rotation)
                cg.scaleBy(x: art.mirrored ? -1 : 1, y: 1)
                image.draw(in: CGRect(x: -art.width * k / 2, y: -art.height * k / 2, width: art.width * k, height: art.height * k),
                           blendMode: .normal, alpha: art.opacity)
                cg.restoreGState()
            }
            ink?.draw(in: rect)
        }
    }
}

@MainActor
enum Exporter {
    private static let printDPI: CGFloat = 300

    /// Transparent PNG whose size metadata makes it open at real size.
    static func png(_ design: Design, name: String) throws -> URL {
        guard let box = design.bounds else { throw ExportError.empty }
        let image = design.render(skin: nil, region: box, scale: printDPI / 25.4 / CanvasScale.pointsPerMM)
        let url = file(name, "png")
        guard let cg = image.cgImage,
              let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw AppError.badImage }
        CGImageDestinationAddImage(out, cg, [kCGImagePropertyDPIWidth: printDPI, kCGImagePropertyDPIHeight: printDPI] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw AppError.badImage }
        return url
    }

    /// Real-size stencil page with a 50 mm line for checking that the printer didn't rescale it.
    static func pdf(_ design: Design, name: String, mirrored: Bool) throws -> URL {
        guard let box = design.bounds else { throw ExportError.empty }
        let image = design.render(skin: nil, region: box, scale: printDPI / 25.4 / CanvasScale.pointsPerMM)
        let mm: CGFloat = 72 / 25.4, margin = 10 * mm, footer = 12 * mm
        let art = CGSize(width: box.width / CanvasScale.pointsPerMM * mm, height: box.height / CanvasScale.pointsPerMM * mm)
        let page = CGRect(x: 0, y: 0, width: max(art.width, 60 * mm) + margin * 2, height: art.height + margin * 2 + footer)
        let url = file(mirrored ? "\(name) mirrored" : name, "pdf")
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in
            context.beginPage()
            let cg = context.cgContext
            cg.saveGState()
            if mirrored {
                cg.translateBy(x: margin * 2 + art.width, y: 0)
                cg.scaleBy(x: -1, y: 1)
            }
            image.draw(in: CGRect(origin: CGPoint(x: margin, y: margin), size: art))
            cg.restoreGState()
            let y = page.height - margin
            cg.setLineWidth(0.7)
            cg.move(to: CGPoint(x: margin, y: y))
            cg.addLine(to: CGPoint(x: margin + 50 * mm, y: y))
            for x in [margin, margin + 50 * mm] {
                cg.move(to: CGPoint(x: x, y: y - 2 * mm))
                cg.addLine(to: CGPoint(x: x, y: y + 2 * mm))
            }
            cg.strokePath()
            ("50 mm. Print at 100%." as NSString).draw(at: CGPoint(x: margin, y: y - 6 * mm),
                                                      withAttributes: [.font: UIFont.systemFont(ofSize: 8)])
        }
        return url
    }

    private static func file(_ name: String, _ type: String) -> URL {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
        return URL.temporaryDirectory.appending(path: "\(safe).\(type)")
    }

    enum ExportError: LocalizedError {
        case empty
        var errorDescription: String? { "There is nothing on the canvas to export yet." }
    }
}
