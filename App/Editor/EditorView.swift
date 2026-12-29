import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Loads the saved limb, then hands over to the workspace.
struct EditorView: View {
    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    let files: ProjectFiles
    @State private var model: EditorModel?
    @State private var failure: String?

    var body: some View {
        Group {
            if let model {
                Workspace(model: model, project: project)
            } else if let failure {
                ContentUnavailableView("Can't open this limb", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .task {
            guard model == nil else { return }
            do {
                let id = project.id, store = store
                model = try EditorModel(project: project, files: files) { artworks in
                    guard var latest = store.project(id) else { return }
                    latest.artworks = artworks
                    try store.update(latest)
                }
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct Workspace: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case flat = "Flat", limb = "On limb"
        var id: Self { self }
    }

    @Environment(ProjectStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: EditorModel
    let project: TattooProject
    @State private var pane = Pane.flat
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false
    @State private var pickingFile = false
    @State private var exporting = false
    @State private var confirmingAdjust = false

    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if !isWide {
                    Picker("View", selection: $pane) { ForEach(Pane.allCases) { Text($0.rawValue).tag($0) } }
                }
                if isWide || pane == .flat {
                    Picker("Tool", selection: $model.mode) { ForEach(EditorMode.allCases) { Text($0.rawValue).tag($0) } }
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            .padding(8)

            if isWide {
                HStack(spacing: 1) { flat; limb }
            } else {
                // Both stay alive so switching keeps the zoom and the view angle.
                ZStack {
                    flat.opacity(pane == .flat ? 1 : 0)
                    limb.opacity(pane == .limb ? 1 : 0)
                }
            }
            if model.mode == .place, isWide || pane == .flat { inspector }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Undo stroke", systemImage: "arrow.uturn.backward") { model.canvas?.undoManager?.undo() }
                Menu("Add artwork", systemImage: "photo.badge.plus") {
                    Button("Photos", systemImage: "photo") { pickingPhoto = true }
                    Button("Files", systemImage: "folder") { pickingFile = true }
                }
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Redo stroke", systemImage: "arrow.uturn.forward") { model.canvas?.undoManager?.redo() }
                    Button("Export", systemImage: "square.and.arrow.up") { exporting = true }
                    Button("Adjust scan", systemImage: "crop") { confirmingAdjust = true }
                }
            }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw AppError.badImage }
                    model.addArtwork(data)
                } catch { model.error = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                model.addArtwork(try Data(contentsOf: url))
            } catch { model.error = error.localizedDescription }
        }
        .sheet(isPresented: $exporting) { ExportView(design: model.design, name: project.name) }
        .confirmationDialog("Adjust the scan?", isPresented: $confirmingAdjust, titleVisibility: .visible) {
            Button("Adjust scan") { adjust() }
        } message: {
            Text("Trimming or turning the limb moves the canvas under your design, so you may need to reposition it.")
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.saveNow() } }
        .onDisappear { model.saveNow() }
        .errorAlert($model.error)
    }

    private var flat: some View {
        FlatCanvas(model: model, mode: model.mode, artworks: model.artworks, images: model.images,
                   selection: model.selection, isActive: (isWide || pane == .flat) && !exporting)
    }

    private var limb: some View { LimbPreview(surface: model.surface, texture: model.composite) }

    @ViewBuilder
    private var inspector: some View {
        VStack {
            if let art = model.selected {
                HStack {
                    Text("\(Int(art.width)) × \(Int(art.height)) mm").monospacedDigit()
                    Slider(value: .init(get: { art.opacity }, set: { new in model.update(art.id) { $0.opacity = new } }), in: 0.1...1)
                        .accessibilityLabel("Opacity")
                    Button("Mirror", systemImage: "arrow.left.and.right") { model.update(art.id) { $0.mirrored.toggle() } }
                    Button("Delete artwork", systemImage: "trash", role: .destructive) { model.remove(art.id) }
                }
                .labelStyle(.iconOnly)
                Toggle("Remove white background", isOn: .init(get: { art.removesWhite }, set: { new in model.update(art.id) { $0.removesWhite = new } }))
            } else {
                Text(model.artworks.isEmpty ? "Add artwork to place it on the skin." : "Tap artwork to select it, then drag, pinch or twist.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.bar)
    }

    private func adjust() {
        model.saveNow()
        guard var next = store.project(project.id) else { return }
        next.stage = .scanned
        do { try store.update(next) } catch { model.error = error.localizedDescription }
    }
}

private struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    let design: Design
    let name: String
    @State private var files: [(label: String, icon: String, url: URL)] = []
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if let failure {
                    Text(failure)
                } else if files.isEmpty {
                    ProgressView()
                } else {
                    Section {
                        ForEach(files, id: \.url) { file in
                            ShareLink(item: file.url) { Label(file.label, systemImage: file.icon) }
                        }
                    } footer: {
                        Text("Everything is at real size on the skin. Print the PDF at 100% and check the 50 mm line with a ruler.")
                    }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task {
            do {
                files = [
                    ("Stencil PDF", "printer", try Exporter.pdf(design, name: name, mirrored: false)),
                    ("Mirrored stencil PDF", "arrow.left.and.right", try Exporter.pdf(design, name: name, mirrored: true)),
                    ("Transparent PNG", "photo", try Exporter.png(design, name: name)),
                ]
            } catch { failure = error.localizedDescription }
        }
    }
}
