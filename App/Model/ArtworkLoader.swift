import LimbKit
import UIKit
import UniformTypeIdentifiers
import WebKit

/// Opens the files tattoo artists already have, as one flat picture each.
enum ArtworkLoader {
    /// Vector art has no pixels of its own; this is plenty for a back piece at 300 dpi.
    private static let vectorSide: CGFloat = 3000

    /// Some of these are only known by name when their app is installed, so ask by extension.
    static let types: [UTType] = [.image, .pdf, .svg]
        + ["procreate", "psd", "psb", "ai"].flatMap { UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil) }

    /// Goes by what is in the file, since names lie.
    static func load(_ data: Data) async throws -> UIImage {
        let start = data.prefix(1024)
        if start.starts(with: Data("PK".utf8)) { return try await background { try procreate(data) } }
        if start.range(of: Data("%PDF".utf8)) != nil { return try await background { try pdf(data) } }
        if start.starts(with: Data("%!PS".utf8)) { throw Failure.noPDFInside }
        if let image = await background({ UIImage(data: data)?.normalized() }) { return image }
        if let text = String(data: data, encoding: .utf8), text.contains("<svg") { return try await SVG.draw(text, side: vectorSide) }
        throw Failure.unknown
    }

    private static func procreate(_ data: Data) throws -> UIImage {
        do {
            let file = try ProcreateFile(data)
            let space = file.colorProfile.flatMap { CGColorSpace(iccData: $0 as CFData) }
            // Falls back to plain colours if the profile isn't one we can draw in.
            guard let image = file.image.uiImage(space) ?? file.image.uiImage() else { throw AppError.badImage }
            return image.normalized()
        } catch { throw Failure.procreate }
    }

    /// The first page. Illustrator files are PDFs too, unless saved without one.
    private static func pdf(_ data: Data) throws -> UIImage {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              document.isUnlocked, let page = document.page(at: 1) else { throw Failure.pdf }
        let box = page.getBoxRect(.cropBox), sideways = page.rotationAngle % 180 != 0
        let size = sideways ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { throw Failure.pdf }
        let k = vectorSide / max(size.width, size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: size.width * k, height: size.height * k), format: format).image { context in
            let cg = context.cgContext
            cg.translateBy(x: 0, y: size.height * k)
            cg.scaleBy(x: k, y: -k)
            cg.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            cg.drawPDFPage(page)
        }
    }

    enum Failure: LocalizedError {
        case unknown, noPDFInside, procreate, pdf, svg
        var errorDescription: String? {
            switch self {
            case .unknown: "This kind of file can't be opened. Procreate, Photoshop, Illustrator, PDF, SVG and normal pictures work. From another app, export a PNG or PSD."
            case .noPDFInside: "This Illustrator file has no PDF inside. Save it again with “Create PDF Compatible File” on, or export a PDF."
            case .procreate: "This Procreate file could not be read. In Procreate, use Actions > Share > PNG or PSD and add that instead."
            case .pdf: "This PDF could not be opened. It may be locked with a password."
            case .svg: "This SVG could not be drawn. Export a PDF or PNG instead."
            }
        }
    }
}

/// Async functions that belong to no actor leave the main thread, so big files don't freeze the screen.
private func background<T>(_ work: () throws -> T) async rethrows -> T { try work() }

/// iOS only draws SVG in web views. The file goes in as a plain picture, so scripts and links in it stay dead.
@MainActor
private enum SVG {
    static func draw(_ text: String, side: CGFloat) async throws -> UIImage {
        let web = WKWebView(frame: .zero)
        let script = """
        const root = new DOMParser().parseFromString(text, "image/svg+xml").documentElement;
        if (root.nodeName !== "svg") throw new Error("not an svg");
        const number = name => /%$/.test(root.getAttribute(name) || "%") ? 0 : parseFloat(root.getAttribute(name)) || 0;
        const box = (root.getAttribute("viewBox") || "").trim().split(/[\\s,]+/).map(Number);
        let w = number("width"), h = number("height");
        if (box.length === 4 && box[2] > 0 && box[3] > 0) { w = box[2]; h = box[3]; }
        else if (w > 0 && h > 0) root.setAttribute("viewBox", `0 0 ${w} ${h}`);
        else throw new Error("no size");
        const k = side / Math.max(w, h), canvas = document.createElement("canvas"), image = new Image();
        canvas.width = Math.max(Math.round(w * k), 1);
        canvas.height = Math.max(Math.round(h * k), 1);
        root.setAttribute("width", canvas.width);
        root.setAttribute("height", canvas.height);
        await new Promise((done, failed) => {
            image.onload = done;
            image.onerror = () => failed(new Error("can't draw"));
            image.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(new XMLSerializer().serializeToString(root));
        });
        canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
        return canvas.toDataURL("image/png").split(",")[1];
        """
        guard let result = try? await web.callAsyncJavaScript(script, arguments: ["text": text, "side": side], contentWorld: .defaultClient),
              let png = (result as? String).flatMap({ Data(base64Encoded: $0) }), let image = UIImage(data: png)
        else { throw ArtworkLoader.Failure.svg }
        return image
    }
}
