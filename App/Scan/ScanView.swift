import LimbKit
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
    @State private var usesBox = false
    @State private var watcher = ScanWatcher()

    /// Fewer photos than this rarely reconstruct.
    private let minimumShots = 20

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                camera(session).ignoresSafeArea()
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
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            watcher.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            watcher.stop()
        }
        .onChange(of: session?.numberOfShotsTaken ?? 0) { old, new in
            if new > old { watcher.tookPhoto(in: files.images) }
        }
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
    private func camera(_ session: ObjectCaptureSession) -> some View {
        if #available(iOS 18.0, *) {
            ObjectCaptureView(session: session).hideObjectReticle()
        } else {
            ObjectCaptureView(session: session)
        }
    }

    @ViewBuilder
    private func controls(_ session: ObjectCaptureSession) -> some View {
        VStack(spacing: 12) {
            switch session.state {
            case .ready:
                Text(hint ?? "Aim at the tattoo spot from far enough back to see the body around it. The client should stay completely still.")
                HStack {
                    // Apple's box expects a separate object on a table, and rarely fits part of a person.
                    Button("Use a box") {
                        usesBox = session.startDetecting()
                        hint = usesBox ? nil : "Couldn't place a box. Start without one."
                    }
                    .buttonStyle(.bordered)
                    Button("Start scan") { session.startCapturing() }.buttonStyle(.borderedProminent)
                }
            case .detecting:
                Text("Drag the box to fit only the skin you need.")
                HStack {
                    Button("Reset box") { _ = session.resetDetection() }.buttonStyle(.bordered)
                    Button("Start scan") { session.startCapturing() }.buttonStyle(.borderedProminent)
                }
            case .capturing:
                if let part = watcher.coach.part { Text("Looks like: \(part.name)").font(.headline) }
                Text(feedback(session) ?? advice)
                Text("\(session.numberOfShotsTaken) photos").monospacedDigit().foregroundStyle(.secondary)
                // Test readout, to see on a real scan where recognition goes wrong.
                Text("Body seen in \(watcher.recognised) of \(watcher.checked) · \(Int(watcher.coach.around))° of \(Int(watcher.coach.targetAround))° around · \(Int(watcher.coach.heights))° high to low")
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                HStack {
                    Button("Take photo", systemImage: "camera") { session.requestImageCapture() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.bordered)
                        .disabled(!session.canRequestImageCapture)
                    if usesBox, session.userCompletedScanPass {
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

    private var advice: String {
        switch watcher.coach.advice {
        case .startWide: "Keep the body around the spot in view for a few photos, then slowly move in."
        case .goFurtherAround: watcher.coach.part?.aroundAdvice ?? "Move slowly around the spot, as far as you can each way."
        case .changeHeight: "Now do the same again from higher up, then from lower down."
        case .enough: "Good coverage. Finish, or go over anything you missed."
        }
    }

    private func feedback(_ session: ObjectCaptureSession) -> String? {
        let f = session.feedback
        if f.contains(.environmentTooDark) { return "Too dark, photos are paused. Add light." }
        if f.contains(.movingTooFast) { return "Slow down." }
        if f.contains(.objectTooClose) { return "Move back a little." }
        if f.contains(.objectTooFar), watcher.coach.advice != .startWide { return "Move closer." }
        if f.contains(.outOfFieldOfView) { return "Aim at the tattoo spot." }
        // Only a quality warning: photos continue, so it must not hide the advice above.
        if f.contains(.environmentLowLight) { return "Still scanning. More light would sharpen the skin detail." }
        return nil
    }
}

#endif
