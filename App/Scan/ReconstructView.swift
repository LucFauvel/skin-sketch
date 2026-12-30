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
                    Text("\(failure)\n\nYour photos are still saved.")
                } actions: {
                    Button("Try again") {
                        self.failure = nil
                        attempt += 1
                    }
                    .buttonStyle(.borderedProminent)
                    ShareLink("Share photos", items: store.files(project.id).photos)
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
        // Masking cuts out a separate object, and there is none when scanning part of a person.
        var first = PhotogrammetrySession.Configuration()
        first.isObjectMaskingEnabled = false
        first.checkpointDirectory = files.checkpoints
        // Second try: look harder for detail, since bare skin has little, and start clean in case the
        // saved progress is what failed.
        var second = PhotogrammetrySession.Configuration()
        second.isObjectMaskingEnabled = false
        second.featureSensitivity = .high

        var failures: [String] = []
        for configuration in [first, second] {
            var stage = "start", rejected = 0
            do {
                try await build(files, configuration, progress) { stage = $0 } reject: { rejected += 1 }
                return
            } catch {
                if case AppError.cancelled = error { throw error }
                try Task.checkCancellation()
                let e = error as NSError
                failures.append("\(stage), \(rejected) unusable, \(e.domain) \(e.code)")
            }
        }
        throw AppError.reconstruction("""
            The \(files.photos.count) photos couldn't be matched into one shape. This usually means the client moved, \
            or the photos didn't overlap enough.

            Details: \(failures.joined(separator: "; "))
            """)
    }

    private static func build(_ files: ProjectFiles, _ configuration: PhotogrammetrySession.Configuration,
                              _ progress: @escaping @MainActor (Double) -> Void,
                              stage: (String) -> Void, reject: () -> Void) async throws {
        try? FileManager.default.removeItem(at: files.scan)
        await progress(0)
        let session = try PhotogrammetrySession(input: files.images, configuration: configuration)
        try session.process(requests: [.modelFile(url: files.scan)])
        try await withTaskCancellationHandler {
            for try await output in session.outputs {
                switch output {
                case .requestProgress(_, let fraction): await progress(fraction)
                case .requestProgressInfo(_, let info):
                    if let current = info.processingStage { stage("\(current)") }
                case .invalidSample: reject()
                case .requestError(_, let error): throw error
                case .processingCancelled: throw AppError.cancelled
                case .processingComplete:
                    guard FileManager.default.fileExists(atPath: files.scan.path) else { throw AppError.noMesh }
                    return
                default: break
                }
            }
            throw AppError.noMesh
        } onCancel: {
            session.cancel()
        }
    }
    #endif
}
