import RealityKit
import SwiftUI

struct ReconstructView: View {
    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    @State private var progress = 0.0
    @State private var attempt = 0
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 16) {
            if let failure {
                ContentUnavailableView {
                    Label("Model not built", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(failure)\nYour photos are still saved.")
                } actions: {
                    Button("Try again") {
                        self.failure = nil
                        attempt += 1
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Discard photos and rescan", role: .destructive) { rescan() }
                }
            } else {
                ProgressView("Building the 3D model", value: progress).frame(maxWidth: 320)
                Text("This takes a few minutes. The client can move now, but keep the app open.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding()
        .task(id: attempt) { await build() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func build() async {
        progress = 0
        do {
            try await Reconstructor.run(files: store.files(project.id)) { progress = $0 }
            var next = project
            next.stage = .scanned
            try store.update(next)
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func rescan() {
        var next = project
        next.stage = .new
        do {
            try store.update(next)
            store.files(project.id).removeCapture()
        } catch { failure = error.localizedDescription }
    }
}

enum Reconstructor {
    #if targetEnvironment(simulator)
    static func run(files: ProjectFiles, progress: @escaping @MainActor (Double) -> Void) async throws {
        throw AppError.reconstruction("This needs a real device.")
    }
    #else
    static func run(files: ProjectFiles, progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: files.scan)
        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = files.checkpoints
        let session = try PhotogrammetrySession(input: files.images, configuration: configuration)
        try session.process(requests: [.modelFile(url: files.scan)])
        try await withTaskCancellationHandler {
            for try await output in session.outputs {
                switch output {
                case .requestProgress(_, let fraction): await progress(fraction)
                case .requestError(_, let error): throw AppError.reconstruction(error.localizedDescription)
                case .processingCancelled: throw AppError.cancelled
                case .processingComplete:
                    guard FileManager.default.fileExists(atPath: files.scan.path) else {
                        throw AppError.reconstruction("No model was produced.")
                    }
                    return
                default: break
                }
            }
            throw AppError.reconstruction("Processing ended early.")
        } onCancel: {
            session.cancel()
        }
    }
    #endif
}
