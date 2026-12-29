import RealityKit
import SwiftUI

// Object Capture does not exist in the simulator SDK.
#if targetEnvironment(simulator)

enum ScanSupport { static let isSupported = false }

struct ScanView: View {
    let files: ProjectFiles
    let onFinish: (Bool) -> Void
    var body: some View { Button("Scanning is unavailable in the simulator") { onFinish(false) } }
}

#else

@MainActor
enum ScanSupport {
    static var isSupported: Bool { ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported }
}

struct ScanView: View {
    let files: ProjectFiles
    let onFinish: (Bool) -> Void

    @State private var session: ObjectCaptureSession?
    @State private var problem: String?
    @State private var hint: String?

    /// Fewer photos than this rarely reconstruct.
    private let minimumShots = 20

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                ObjectCaptureView(session: session).ignoresSafeArea()
                VStack {
                    HStack {
                        Button("Cancel") {
                            session.cancel()
                            onFinish(false)
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                    }
                    Spacer()
                    controls(session)
                }
                .padding()
            }
        }
        .environment(\.colorScheme, .dark)
        .task { await run() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert("Scan stopped", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { onFinish(false) }
        } message: {
            Text(problem ?? "")
        }
    }

    private func run() async {
        let new = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = files.checkpoints
        new.start(imagesDirectory: files.images, configuration: configuration)
        session = new
        for await state in new.stateUpdates {
            if case .completed = state {
                // Reconstruction can't start until the capture session has been released.
                session = nil
                onFinish(true)
                return
            }
            if case .failed(let error) = state {
                problem = error.localizedDescription
                return
            }
        }
    }

    @ViewBuilder
    private func controls(_ session: ObjectCaptureSession) -> some View {
        VStack(spacing: 12) {
            switch session.state {
            case .ready:
                Text(hint ?? "Point the dot at the middle of the area to tattoo.")
                Button("Continue") {
                    hint = session.startDetecting() ? nil : "Couldn't find the limb. Move closer and aim at its middle."
                }
                .buttonStyle(.borderedProminent)
            case .detecting:
                Text("Drag the box to fit only the part of the limb you need.")
                HStack {
                    Button("Reset box") { _ = session.resetDetection() }.buttonStyle(.bordered)
                    Button("Start scan") { session.startCapturing() }.buttonStyle(.borderedProminent)
                }
            case .capturing:
                Text(feedback(session) ?? (session.userCompletedScanPass
                    ? "Full circle done. Finish, or do another pass from a different height."
                    : "Move slowly around the limb. Keep it still."))
                Text("\(session.numberOfShotsTaken) photos").monospacedDigit().foregroundStyle(.secondary)
                HStack {
                    if session.userCompletedScanPass {
                        Button("Another pass") { session.beginNewScanPass() }.buttonStyle(.bordered)
                    }
                    Button("Finish") { session.finish() }
                        .buttonStyle(.borderedProminent)
                        .disabled(session.numberOfShotsTaken < minimumShots)
                }
            case .finishing:
                ProgressView("Saving photos")
            default:
                ProgressView()
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }

    private func feedback(_ session: ObjectCaptureSession) -> String? {
        let f = session.feedback
        if f.contains(.environmentTooDark) || f.contains(.environmentLowLight) { return "Too dark. Add light." }
        if f.contains(.movingTooFast) { return "Slow down." }
        if f.contains(.objectTooClose) { return "Move back a little." }
        if f.contains(.objectTooFar) { return "Move closer." }
        if f.contains(.outOfFieldOfView) { return "Aim at the limb." }
        return nil
    }
}

#endif
