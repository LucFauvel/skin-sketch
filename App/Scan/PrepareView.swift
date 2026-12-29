import LimbKit
import SwiftUI

/// Trims the scan to the limb and picks which side faces the artist.
struct PrepareView: View {
    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    @State private var unwrapper: LimbUnwrapper?
    @State private var options: UnwrapOptions
    @State private var result: UnwrapResult?
    @State private var skin: UIImage?
    @State private var working = true
    @State private var failure: String?
    @State private var error: String?

    init(project: TattooProject) {
        self.project = project
        _options = State(initialValue: project.unwrap)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let result, let skin {
                    GeometryReader { space in
                        let layout = space.size.width > space.size.height
                            ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                        layout {
                            LimbPreview(surface: result.surface, texture: skin)
                            flat(skin).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                if let failure { ContentUnavailableView("Can't flatten this scan", systemImage: "cube.transparent", description: Text(failure)) }
                if working { ProgressView().controlSize(.large) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            controls
        }
        .toolbar {
            if !project.isSample {
                ShareLink("Share 3D scan", item: store.files(project.id).scan)
            }
            Button("Done") { finish() }.disabled(result == nil || working)
        }
        .task(id: options) { await update() }
        .errorAlert($error)
    }

    private func flat(_ skin: UIImage) -> some View {
        Image(uiImage: skin).resizable().scaledToFit().padding()
            .overlay { Rectangle().fill(.tint).frame(width: 1).padding(.vertical) }
            .accessibilityLabel("Flattened skin")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let result {
                let s = result.surface
                Text("\(Int(s.heightMM / 10)) cm long, \(Int(s.widthMM / 10)) cm around at the widest, \(Int(result.coverage * 100))% scanned")
                    .font(.subheadline)
            }
            Text("Put the tattoo's centre on the vertical line, where the flat view is most accurate.")
                .font(.footnote).foregroundStyle(.secondary)
            LabeledContent("Turn") { Slider(value: $options.frontAngle, in: -.pi ... .pi).accessibilityLabel("Turn") }
            LabeledContent("Trim bottom") { Slider(value: $options.cropBottom, in: 0...0.45).accessibilityLabel("Trim bottom") }
            LabeledContent("Trim top") {
                Slider(value: .init(get: { 1 - options.cropTop }, set: { options.cropTop = 1 - $0 }), in: 0...0.45)
                    .accessibilityLabel("Trim top")
            }
            HStack {
                Button("Flip upside down", systemImage: "arrow.up.arrow.down") { options.flipUp.toggle() }
                Button("Change limb direction", systemImage: "rotate.3d") { options.axisIndex = (options.axisIndex + 1) % 3 }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.bar)
    }

    private func update() async {
        working = true
        defer { if !Task.isCancelled { working = false } }
        do {
            if unwrapper == nil {
                let url = store.files(project.id).scan, sample = project.isSample
                unwrapper = try await Task.detached(priority: .userInitiated) {
                    try LimbUnwrapper(mesh: sample ? SampleLimb.forearm() : ModelLoader.load(url))
                }.value
            } else {
                try await Task.sleep(for: .milliseconds(200)) // let sliders settle
            }
            guard let unwrapper else { return }
            let current = options
            let (new, image) = try await Task.detached(priority: .userInitiated) {
                let r = try unwrapper.unwrap(current)
                return (r, r.skin.uiImage)
            }.value
            guard !Task.isCancelled else { return }
            result = new
            skin = image
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            result = nil
            failure = error is UnwrapError
                ? "Too little of the limb is visible. Try trimming less, changing the limb direction, or scanning again."
                : error.localizedDescription
        }
    }

    private func finish() {
        guard let result else { return }
        var next = project
        next.unwrap = options
        next.stage = .ready
        do {
            let files = store.files(project.id)
            try files.save(result)
            try store.update(next)
            files.removeCapture() // the model is safe now, and the photos are large
        } catch { self.error = error.localizedDescription }
    }
}
