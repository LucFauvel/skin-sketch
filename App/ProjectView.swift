import SwiftUI
import UniformTypeIdentifiers

/// Shows whichever step the project has reached.
struct ProjectView: View {
    @Environment(ProjectStore.self) private var store
    let id: UUID

    var body: some View {
        if let project = store.project(id) {
            Group {
                switch project.stage {
                case .new: SourceView(project: project)
                case .captured: ReconstructView(project: project)
                case .scanned: PrepareView(project: project)
                case .ready: EditorView(project: project, files: store.files(id))
                }
            }
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct SourceView: View {
    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    @State private var scanning = false
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button("Scan", systemImage: "camera.viewfinder") { startScan() }
                    .disabled(!ScanSupport.isSupported)
            } footer: {
                Text(ScanSupport.isSupported
                     ? "Settle the client so the spot stays completely still, use even light, and follow the prompts for about a minute. Movement blurs the model."
                     : "Scanning needs an iPhone Pro or iPad Pro with LiDAR.")
            }
            Section {
                Button("Import 3D scan (USDZ)", systemImage: "square.and.arrow.down") { importing = true }
                Button("Use sample forearm", systemImage: "hand.wave") {
                    var next = project
                    next.isSample = true
                    next.stage = .scanned
                    save(next)
                }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            ScanView(files: store.files(project.id)) { completed in
                scanning = false
                guard completed else { return }
                var next = project
                next.stage = .captured
                save(next)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.usdz]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try Data(contentsOf: url).writeProtected(to: store.files(project.id).scan)
                var next = project
                next.isImported = true
                next.stage = .scanned
                try store.update(next)
            } catch { self.error = error.localizedDescription }
        }
        .errorAlert($error)
    }

    private func startScan() {
        do {
            try store.files(project.id).resetCapture()
            scanning = true
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ next: TattooProject) {
        do { try store.update(next) } catch { self.error = error.localizedDescription }
    }
}
