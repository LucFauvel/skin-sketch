import LimbKit
import Observation
import PencilKit
import UIKit

enum EditorMode: String, CaseIterable, Identifiable {
    case draw = "Draw", place = "Place"
    var id: Self { self }
}

@MainActor @Observable
final class EditorModel {
    let surface: LimbSurface
    let skin: UIImage
    let canvasSize: CGSize
    private(set) var artworks: [Artwork]
    private(set) var images: [UUID: UIImage] = [:]
    private(set) var composite: UIImage
    /// The design without skin, only kept up to date while the full scan shows it.
    private(set) var ink: UIImage?
    var showsFullScan = false { didSet { refreshInk() } }
    /// A file is being read.
    private(set) var isImporting = false
    var selection: UUID?
    var mode = EditorMode.draw
    var error: String?

    @ObservationIgnored private(set) var drawing: PKDrawing
    @ObservationIgnored weak var canvas: PKCanvasView?
    @ObservationIgnored private let files: ProjectFiles
    @ObservationIgnored private let saveArtworks: ([Artwork]) throws -> Void
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(project: TattooProject, files: ProjectFiles, saveArtworks: @escaping ([Artwork]) throws -> Void) throws {
        (surface, skin) = try files.loadSurface()
        canvasSize = CGSize(width: CGFloat(surface.widthMM) * CanvasScale.pointsPerMM,
                            height: CGFloat(surface.heightMM) * CanvasScale.pointsPerMM)
        drawing = try files.loadDrawing()
        artworks = project.artworks
        composite = skin
        self.files = files
        self.saveArtworks = saveArtworks
        for art in artworks { loadImage(art) }
        refresh()
    }

    var design: Design { Design(size: canvasSize, artworks: artworks, images: images, drawing: drawing) }

    var selected: Artwork? { artworks.first { $0.id == selection } }

    func drawingChanged(_ new: PKDrawing) {
        drawing = new
        changed()
    }

    func addArtwork(_ data: Data) async {
        isImporting = true
        defer { isImporting = false }
        do { place(try await ArtworkLoader.load(data)) } catch { self.error = error.localizedDescription }
    }

    private func place(_ image: UIImage) {
        let aspect = image.size.height / image.size.width
        let width = min(Double(surface.widthMM) * 0.35, Double(surface.heightMM) * 0.6 / aspect)
        let art = Artwork(x: Double(surface.widthMM) / 2, y: Double(surface.heightMM) / 2, width: width, aspect: aspect)
        do { try files.saveArt(image, id: art.id) } catch {
            self.error = error.localizedDescription
            return
        }
        artworks.append(art)
        loadImage(art)
        selection = art.id
        mode = .place
        changed()
    }

    func update(_ id: UUID, _ change: (inout Artwork) -> Void) {
        guard let i = artworks.firstIndex(where: { $0.id == id }) else { return }
        let old = artworks[i]
        change(&artworks[i])
        artworks[i].width = min(max(artworks[i].width, 5), Double(surface.widthMM) * 2)
        artworks[i].x = min(max(artworks[i].x, 0), Double(surface.widthMM))
        artworks[i].y = min(max(artworks[i].y, 0), Double(surface.heightMM))
        if artworks[i].removesWhite != old.removesWhite { loadImage(artworks[i]) }
        if artworks[i] != old { changed() }
    }

    func remove(_ id: UUID) {
        artworks.removeAll { $0.id == id }
        images[id] = nil
        selection = nil
        changed()
        saveNow()
        files.removeArt(id)
    }

    func saveNow() {
        do {
            try files.save(drawing)
            try saveArtworks(artworks)
        } catch { self.error = "Your design could not be saved. \(error.localizedDescription)" }
    }

    private func loadImage(_ art: Artwork) {
        let original = files.loadArt(art.id)
        images[art.id] = art.removesWhite ? original?.removingWhite() ?? original : original
    }

    /// Redraws the 3D texture and saves once the pen or fingers pause.
    private func changed() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            refresh()
            saveNow()
        }
    }

    private func refresh() {
        composite = design.render(skin: skin, scale: previewScale)
        refreshInk()
    }

    private func refreshInk() { ink = showsFullScan ? design.render(skin: nil, scale: previewScale) : nil }

    private var previewScale: CGFloat { min(2, 4096 / max(canvasSize.width, canvasSize.height)) }
}
