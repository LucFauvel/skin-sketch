import Foundation
import LimbKit
import Observation
import PencilKit
import UIKit

/// Keeps every project in its own folder on the device. Scans show a client's body, so files are
/// encrypted while the device is locked and nothing is uploaded.
@MainActor @Observable
final class ProjectStore {
    private(set) var projects: [TattooProject] = []

    @ObservationIgnored private let root = URL.documentsDirectory.appending(path: "Projects")

    init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        projects = folders
            .compactMap { try? JSONDecoder().decode(TattooProject.self, from: Data(contentsOf: $0.appending(path: "project.json"))) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func project(_ id: UUID) -> TattooProject? { projects.first { $0.id == id } }

    func files(_ id: UUID) -> ProjectFiles { ProjectFiles(folder: root.appending(path: id.uuidString)) }

    func create(name: String) throws -> TattooProject {
        let project = TattooProject(name: name)
        try FileManager.default.createDirectory(at: files(project.id).folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        try write(project)
        projects.insert(project, at: 0)
        return project
    }

    func update(_ project: TattooProject) throws {
        guard let i = projects.firstIndex(where: { $0.id == project.id }) else { return }
        try write(project)
        projects[i] = project
    }

    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: files(id).folder)
        projects.removeAll { $0.id == id }
    }

    private func write(_ project: TattooProject) throws {
        try JSONEncoder().encode(project).writeProtected(to: files(project.id).folder.appending(path: "project.json"))
    }
}

struct ProjectFiles: Sendable {
    let folder: URL

    var images: URL { folder.appending(path: "Images", directoryHint: .isDirectory) }
    var checkpoints: URL { folder.appending(path: "Checkpoints", directoryHint: .isDirectory) }
    var scan: URL { folder.appending(path: "scan.usdz") }
    var photos: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: images, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "heic" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private var surface: URL { folder.appending(path: "surface.plist") }
    private var skin: URL { folder.appending(path: "skin.png") }
    private var drawing: URL { folder.appending(path: "drawing.data") }
    private func art(_ id: UUID) -> URL { folder.appending(path: "art-\(id.uuidString).png") }

    /// Empty folders for a fresh capture; Object Capture refuses to write into used ones.
    func resetCapture() throws {
        removeCapture()
        for url in [images, checkpoints] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func removeCapture() {
        for url in [images, checkpoints] { try? FileManager.default.removeItem(at: url) }
    }

    func save(_ result: FlatScan) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let png = result.skin.pngData() else { throw AppError.badImage }
        try encoder.encode(result.surface).writeProtected(to: surface)
        try png.writeProtected(to: skin)
    }

    /// Whether an area was already prepared, so there may be a design on it.
    var hasSurface: Bool { FileManager.default.fileExists(atPath: surface.path) }

    /// Keeps the design in the middle when the canvas is about to change size. Returns the moved artwork.
    func recenterDesign(_ artworks: [Artwork], on new: LimbSurface) throws -> [Artwork] {
        let (old, _) = try loadSurface()
        let x = Double(new.widthMM - old.widthMM) / 2, y = Double(new.heightMM - old.heightMM) / 2
        let k = CanvasScale.pointsPerMM
        try save(loadDrawing().transformed(using: CGAffineTransform(translationX: x * k, y: y * k)))
        return artworks.map { art in
            var art = art
            // Stay on the canvas, where it can still be reached.
            art.x = min(max(art.x + x, 0), Double(new.widthMM))
            art.y = min(max(art.y + y, 0), Double(new.heightMM))
            return art
        }
    }

    func loadSurface() throws -> (LimbSurface, UIImage) {
        let decoded = try PropertyListDecoder().decode(LimbSurface.self, from: Data(contentsOf: surface))
        guard let image = UIImage(data: try Data(contentsOf: skin)) else { throw AppError.badImage }
        return (decoded, image)
    }

    func loadDrawing() throws -> PKDrawing {
        guard FileManager.default.fileExists(atPath: drawing.path) else { return PKDrawing() }
        return try PKDrawing(data: Data(contentsOf: drawing))
    }

    func save(_ value: PKDrawing) throws { try value.dataRepresentation().writeProtected(to: drawing) }

    func saveArt(_ image: UIImage, id: UUID) throws {
        guard let png = image.pngData() else { throw AppError.badImage }
        try png.writeProtected(to: art(id))
    }

    func loadArt(_ id: UUID) -> UIImage? {
        (try? Data(contentsOf: art(id))).flatMap(UIImage.init(data:))
    }

    func removeArt(_ id: UUID) { try? FileManager.default.removeItem(at: art(id)) }
}

enum AppError: LocalizedError {
    case badImage, noMesh, reconstruction(String), cancelled

    var errorDescription: String? {
        switch self {
        case .badImage: "That image could not be read."
        case .noMesh: "No 3D surface was found in that model."
        case .reconstruction(let detail): "The 3D model could not be built. \(detail)"
        case .cancelled: "Cancelled."
        }
    }
}

extension Data {
    func writeProtected(to url: URL) throws { try write(to: url, options: [.atomic, .completeFileProtection]) }
}
