import LimbKit
import SwiftUI

/// The artist taps the tattoo spot on the scan, and the skin around it becomes the canvas.
struct PrepareView: View {
    private struct Settings: Equatable {
        var wraps: Bool
        var spot: PatchOptions?
        var unwrap: UnwrapOptions
    }

    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    @State private var model: ScanModel?
    @State private var flattener: Flattener?
    @State private var settings: Settings
    @State private var result: FlatScan?
    @State private var working = true
    @State private var failure: String?
    @State private var error: String?
    @State private var overviews = 0

    init(project: TattooProject) {
        self.project = project
        // The sample is a clean tube, so it needs no spot.
        _settings = State(initialValue: Settings(wraps: project.wraps ?? project.isSample, spot: project.patch, unwrap: project.unwrap))
    }

    private var needsSpot: Bool { settings.spot == nil && !(settings.wraps && project.isSample) }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                let layout = space.size.width > space.size.height
                    ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    if let model {
                        ScanPicker(model: model, spot: settings.spot, patch: settings.wraps || working ? nil : result?.patch,
                                   overviews: overviews, onPick: pick)
                            .overlay(alignment: .topTrailing) {
                                if settings.spot != nil {
                                    Button("Whole scan", systemImage: "arrow.up.left.and.arrow.down.right") { overviews += 1 }
                                        .buttonStyle(.bordered).background(.bar, in: .capsule).buttonBorderShape(.capsule)
                                        .padding(8)
                                }
                            }
                    }
                    if !needsSpot {
                        flat.frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay { if working, model != nil { ProgressView().controlSize(.large) } }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay { if working, model == nil { ProgressView().controlSize(.large) } }
            controls
        }
        .toolbar {
            if store.files(project.id).hasSurface {
                Button("Cancel") { cancel() }
            }
            if !project.isSample {
                ShareLink("Share 3D scan", item: store.files(project.id).scan)
            }
            Button("Done") { finish() }.disabled(result == nil || working || needsSpot)
        }
        .task(id: settings) { await update() }
        .errorAlert($error)
    }

    @ViewBuilder
    private var flat: some View {
        if let failure {
            ContentUnavailableView("Can't flatten this spot", systemImage: "cube.transparent", description: Text(failure))
        } else if let result {
            Image(uiImage: result.skin).resizable().scaledToFit().padding()
                .overlay { if settings.wraps { Rectangle().fill(.tint).frame(width: 1).padding(.vertical) } }
                .accessibilityLabel("Flattened skin")
        }
    }

    @ViewBuilder
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model == nil, let failure {
                Text(failure)
            } else if needsSpot {
                Text("Tap the middle of the tattoo spot").font(.headline)
                Text("Drag to turn the scan and pinch to zoom. The rest of the room is ignored.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Picker("Shape", selection: $settings.wraps) {
                    Text("Area").tag(false)
                    Text("Wrap around").tag(true)
                }
                .pickerStyle(.segmented)
                if let result { Text(summary(result)).font(.subheadline) }
                if settings.spot != nil {
                    LabeledContent("Size") {
                        Slider(value: .init(get: { settings.spot?.radius ?? 0.08 }, set: { settings.spot?.radius = $0 }), in: 0.03...0.3)
                    }
                }
                if settings.wraps { wrapControls } else {
                    LabeledContent("Turn") {
                        Slider(value: .init(get: { settings.spot?.turn ?? 0 }, set: { settings.spot?.turn = $0 }), in: -.pi ... .pi)
                    }
                    if settings.spot != nil {
                        Text("Drag the blue area to move it, or tap another spot. Drag anywhere else to turn the scan.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private var wrapControls: some View {
        LabeledContent("Turn") { Slider(value: $settings.unwrap.frontAngle, in: -.pi ... .pi) }
        LabeledContent("Trim bottom") { Slider(value: $settings.unwrap.cropBottom, in: 0...0.45) }
        LabeledContent("Trim top") {
            Slider(value: .init(get: { 1 - settings.unwrap.cropTop }, set: { settings.unwrap.cropTop = 1 - $0 }), in: 0...0.45)
        }
        HStack {
            Button("Flip upside down", systemImage: "arrow.up.arrow.down") { settings.unwrap.flipUp.toggle() }
            Button("Change direction", systemImage: "rotate.3d") { settings.unwrap.axisIndex = (settings.unwrap.axisIndex + 1) % 3 }
        }
        .buttonStyle(.bordered)
    }

    private func summary(_ result: FlatScan) -> String {
        let s = result.surface
        if let patch = result.patch {
            let size = "\(Int((s.widthMM / 10).rounded())) × \(Int((s.heightMM / 10).rounded())) cm of skin"
            let off = Int((patch.distortion * 100).rounded())
            return off < 5 ? "\(size), true to size" : "\(size), up to \(off)% off near the edge"
        }
        return "\(Int(s.heightMM / 10)) cm long, \(Int(s.widthMM / 10)) cm around at the widest"
    }

    private func pick(_ point: SIMD3<Float>, _ outward: SIMD3<Float>) {
        settings.spot = PatchOptions(center: point, outward: outward,
                                     radius: settings.spot?.radius ?? 0.08, turn: settings.spot?.turn ?? 0)
    }

    private func update() async {
        working = true
        defer { if !Task.isCancelled { working = false } }
        do {
            if flattener == nil {
                let url = store.files(project.id).scan, sample = project.isSample, imported = project.isImported ?? false
                let loaded = try await Task.detached(priority: .userInitiated) {
                    ScanModel(sample ? SampleLimb.forearm() : try ModelLoader.load(url, guessesUnit: imported))
                }.value
                guard flattener == nil else { return }
                model = loaded
                flattener = Flattener(loaded.mesh)
            } else {
                try await Task.sleep(for: .milliseconds(200)) // let sliders settle
            }
            guard let flattener, !needsSpot else { return }
            let current = settings
            let new: FlatScan
            if !current.wraps, let spot = current.spot {
                new = try await flattener.patch(spot)
            } else {
                new = try await flattener.wrap(current.unwrap, around: current.spot)
            }
            guard !Task.isCancelled else { return }
            result = new
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            result = nil
            failure = error is UnwrapError
                ? "Too little skin was found here. Tap another spot, change the size, or scan again."
                : error.localizedDescription
        }
    }

    /// Back to the design as it was.
    private func cancel() {
        var next = project
        next.stage = .ready
        do { try store.update(next) } catch { self.error = error.localizedDescription }
    }

    private func finish() {
        guard let result else { return }
        var next = project
        next.unwrap = settings.unwrap
        next.patch = settings.spot
        next.wraps = settings.wraps
        next.stage = .ready
        do {
            let files = store.files(project.id)
            if files.hasSurface { next.artworks = try files.recenterDesign(next.artworks, on: result.surface) }
            try files.save(result)
            try store.update(next)
            files.removeCapture() // the model is safe now, and the photos are large
        } catch { self.error = error.localizedDescription }
    }
}
