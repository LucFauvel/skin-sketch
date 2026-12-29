import PencilKit
import SwiftUI

struct FlatCanvas: UIViewRepresentable {
    let model: EditorModel
    // Passed in, not read from the model, so SwiftUI calls updateUIView when they change.
    let mode: EditorMode
    let artworks: [Artwork]
    let images: [UUID: UIImage]
    let selection: UUID?
    let isActive: Bool

    func makeUIView(context: Context) -> FlatCanvasView { FlatCanvasView(model: model) }

    func updateUIView(_ view: FlatCanvasView, context: Context) {
        view.show(artworks: artworks, images: images, selection: selection)
        view.set(mode: mode, isActive: isActive)
    }
}

/// A see-through PencilKit canvas over the skin photo and placed art. They are siblings kept in step by
/// hand: anything inserted into the canvas itself ends up covering the ink.
final class FlatCanvasView: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
    private let model: EditorModel
    private let canvas = PKCanvasView()
    private let backing = UIView()
    private let toolPicker = PKToolPicker()
    private var artViews: [UUID: UIImageView] = [:]
    private var placeGestures: [UIGestureRecognizer] = []
    private var fittedSize = CGSize.zero
    private var mode = EditorMode.draw
    private var isActive = true

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        backgroundColor = .secondarySystemBackground
        clipsToBounds = true

        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawing = model.drawing
        canvas.delegate = self
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.drawingPolicy = UIDevice.current.userInterfaceIdiom == .pad ? .default : .anyInput
        canvas.tool = PKInkingTool(.pen, color: .black, width: 4)
        canvas.accessibilityIdentifier = "flatCanvas"

        backing.bounds = CGRect(origin: .zero, size: model.canvasSize)
        backing.layer.anchorPoint = .zero
        backing.layer.position = .zero
        backing.isUserInteractionEnabled = false
        backing.clipsToBounds = true
        let skin = UIImageView(image: model.skin)
        skin.frame = backing.bounds
        backing.addSubview(skin)
        addSubview(backing)
        addSubview(canvas)
        model.canvas = canvas

        toolPicker.colorUserInterfaceStyle = .light
        toolPicker.addObserver(canvas)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(rotated))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        placeGestures = [pan, pinch, rotate, tap]
        for gesture in placeGestures {
            gesture.delegate = self
            gesture.isEnabled = false
            addGestureRecognizer(gesture)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Layout and zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        guard bounds.size != fittedSize, bounds.width > 0, bounds.height > 0 else { return }
        fittedSize = bounds.size
        let size = model.canvasSize
        let fit = min(bounds.width / size.width, bounds.height / size.height) * 0.95
        canvas.minimumZoomScale = fit
        canvas.maximumZoomScale = max(fit * 12, 4)
        canvas.zoomScale = fit
        scrollViewDidZoom(canvas)
        canvas.contentOffset = CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyMode()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let zoom = scrollView.zoomScale
        let size = CGSize(width: model.canvasSize.width * zoom, height: model.canvasSize.height * zoom)
        if scrollView.contentSize != size { scrollView.contentSize = size }
        let x = max((scrollView.bounds.width - size.width) / 2, 0), y = max((scrollView.bounds.height - size.height) / 2, 0)
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        alignBacking()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { alignBacking() }

    private func alignBacking() {
        backing.transform = CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        backing.layer.position = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        model.drawingChanged(canvasView.drawing)
    }

    // MARK: - State from SwiftUI

    func set(mode: EditorMode, isActive: Bool) {
        guard mode != self.mode || isActive != self.isActive else { return }
        self.mode = mode
        self.isActive = isActive
        applyMode()
    }

    private func applyMode() {
        let drawing = mode == .draw
        canvas.drawingGestureRecognizer.isEnabled = drawing
        canvas.isScrollEnabled = drawing
        canvas.pinchGestureRecognizer?.isEnabled = drawing
        for gesture in placeGestures { gesture.isEnabled = !drawing }
        guard window != nil else { return }
        let showsTools = drawing && isActive
        toolPicker.setVisible(showsTools, forFirstResponder: canvas)
        if showsTools { canvas.becomeFirstResponder() } else { canvas.resignFirstResponder() }
    }

    func show(artworks: [Artwork], images: [UUID: UIImage], selection: UUID?) {
        let k = CanvasScale.pointsPerMM
        let live = Set(artworks.map(\.id))
        for (id, view) in artViews where !live.contains(id) {
            view.removeFromSuperview()
            artViews[id] = nil
        }
        for art in artworks {
            let view = artViews[art.id] ?? {
                let new = UIImageView()
                backing.addSubview(new)
                artViews[art.id] = new
                return new
            }()
            view.image = images[art.id]
            view.alpha = art.opacity
            view.bounds = CGRect(x: 0, y: 0, width: art.width * k, height: art.height * k)
            view.center = CGPoint(x: art.x * k, y: art.y * k)
            view.transform = CGAffineTransform(rotationAngle: art.rotation).scaledBy(x: art.mirrored ? -1 : 1, y: 1)
            view.layer.borderColor = UIColor.systemBlue.cgColor
            view.layer.borderWidth = art.id == selection ? 2 : 0
        }
    }

    // MARK: - Placing art

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
        !(a is UITapGestureRecognizer) && !(b is UITapGestureRecognizer)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let hit = model.artworks.last { art in
            guard let view = artViews[art.id] else { return false }
            return view.bounds.contains(gesture.location(in: view))
        }
        model.selection = hit?.id
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        guard let id = model.selection else { return }
        let t = gesture.translation(in: backing)
        gesture.setTranslation(.zero, in: backing)
        model.update(id) {
            $0.x += t.x / CanvasScale.pointsPerMM
            $0.y += t.y / CanvasScale.pointsPerMM
        }
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard let id = model.selection else { return }
        let factor = gesture.scale
        gesture.scale = 1
        model.update(id) { $0.width *= factor }
    }

    @objc private func rotated(_ gesture: UIRotationGestureRecognizer) {
        guard let id = model.selection else { return }
        let angle = gesture.rotation
        gesture.rotation = 0
        model.update(id) { $0.rotation += angle }
    }
}
