import LimbKit
import SceneKit
import SwiftUI

/// A scan ready to show, with textures already converted.
struct ScanModel {
    let mesh: ScannedMesh
    let textures: [UIImage?]

    init(_ mesh: ScannedMesh) {
        self.mesh = mesh
        textures = mesh.parts.map { $0.texture?.uiImage() }
    }

    static func load(_ project: TattooProject, _ files: ProjectFiles) async throws -> ScanModel {
        let url = files.scan, sample = project.isSample, imported = project.isImported ?? false
        return try await Task.detached(priority: .userInitiated) {
            ScanModel(sample ? SampleLimb.forearm() : try ModelLoader.load(url, guessesUnit: imported))
        }.value
    }
}

/// A design lying on the skin of the scan.
struct ScanInk {
    let flat: FlatScan
    let image: UIImage
}

/// The 3D scan with a button that backs out to all of it.
struct ScanPicker: View {
    let model: ScanModel
    let spot: PatchOptions?
    var patch: PatchResult?
    var ink: ScanInk?
    var onPick: ((SIMD3<Float>, SIMD3<Float>) -> Void)?
    @State private var overviews = 0

    var body: some View {
        ScanScene(model: model, spot: spot, patch: patch, ink: ink, overviews: overviews, onPick: onPick)
            .overlay(alignment: .topTrailing) {
                if spot != nil {
                    Button("Whole scan", systemImage: "arrow.up.left.and.arrow.down.right") { overviews += 1 }
                        .buttonStyle(.bordered).background(.bar, in: .capsule).buttonBorderShape(.capsule)
                        .padding(8)
                }
            }
    }
}

/// The whole scan as it came out, to orbit around, tap the tattoo spot on and drag the area over.
private struct ScanScene: UIViewRepresentable {
    let model: ScanModel
    let spot: PatchOptions?
    /// The flattened area, shown as a tint over the skin. Without it the tint is a quick estimate.
    let patch: PatchResult?
    /// Shown instead of any tint.
    let ink: ScanInk?
    /// Backs the camera out to the whole scan each time this goes up.
    let overviews: Int
    /// The tapped point, and the direction out of the skin. Without it the scan is only for looking.
    let onPick: ((SIMD3<Float>, SIMD3<Float>) -> Void)?

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        view.scene = scene
        view.allowsCameraControl = true
        view.backgroundColor = .secondarySystemBackground
        view.antialiasingMode = .multisampling2X
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D scan"

        let body = context.coordinator.body
        for (part, texture) in zip(model.mesh.parts, model.textures) {
            var sources = [SCNGeometrySource(vertices: part.positions.map { SCNVector3($0.x, $0.y, $0.z) })]
            if !part.uvs.isEmpty {
                sources.append(SCNGeometrySource(textureCoordinates: part.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }))
            }
            let geometry = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: part.indices, primitiveType: .triangles)])
            let material = Self.material(texture ?? UIColor.systemBrown)
            material.shaderModifiers = [.fragment: Self.areaTint]
            geometry.materials = [material]
            body.addChildNode(SCNNode(geometry: geometry))
        }
        scene.rootNode.addChildNode(body)
        scene.rootNode.addChildNode(context.coordinator.overlay)

        let (low, high) = body.boundingBox
        let middle = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        let size = max(high.x - low.x, high.y - low.y, high.z - low.z, 0.05)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = 100
        camera.position = SCNVector3(middle.x, middle.y, high.z + size)
        camera.look(at: middle)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.defaultCameraController.target = middle

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        let move = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.moved))
        move.maximumNumberOfTouches = 1
        move.delegate = context.coordinator
        view.addGestureRecognizer(move)
        context.coordinator.move = move
        context.coordinator.overviews = overviews
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onPick = onPick
        let points = ink?.flat.scanPoints ?? patch?.scanPoints
        if c.shown != points {
            c.shown = points
            c.overlay.geometry = ink.map { Self.paper($0.flat) } ?? patch.map(Self.tint)
        }
        if let ink { c.overlay.geometry?.firstMaterial?.diffuse.contents = ink.image }
        let estimate = patch == nil && ink == nil ? spot : nil
        for material in body(c) {
            let center = estimate?.center ?? .zero
            material.setValue(NSValue(scnVector3: SCNVector3(center.x, center.y, center.z)), forKey: "areaCenter")
            material.setValue(NSNumber(value: estimate?.radius ?? 0), forKey: "areaReach")
        }
        let isNew = c.spot?.center != spot?.center
        c.spot = spot
        if let spot, isNew, !c.isMoving {
            c.aim(view, at: spot.center, from: spot.outward, distance: ink == nil ? max(spot.radius * 4, 0.25) : max(spot.radius * 7, 0.5))
        }
        if c.overviews != overviews {
            c.overviews = overviews
            c.showAll(view)
        }
    }

    private func body(_ c: Coordinator) -> [SCNMaterial] { c.body.childNodes.compactMap { $0.geometry?.firstMaterial } }

    func makeCoordinator() -> Coordinator { Coordinator(model.mesh) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let mesh: ScannedMesh
        let body = SCNNode()
        let overlay = SCNNode()
        var shown: [SIMD3<Float>]?
        var spot: PatchOptions?
        var overviews = 0
        var move: UIPanGestureRecognizer?
        private(set) var isMoving = false
        /// From the finger to the middle of the area, so the area doesn't jump under the finger.
        private var grip = CGPoint.zero
        var onPick: ((SIMD3<Float>, SIMD3<Float>) -> Void)?

        init(_ mesh: ScannedMesh) { self.mesh = mesh }

        @MainActor @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            if let hit = hit(gesture.location(in: view), in: view) { onPick?(hit.point, hit.normal) }
        }

        @MainActor @objc func moved(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view as? SCNView, let spot else { return }
            switch gesture.state {
            case .began:
                isMoving = true
                let middle = view.projectPoint(SCNVector3(spot.center.x, spot.center.y, spot.center.z))
                let start = Self.start(of: gesture, in: view)
                grip = CGPoint(x: CGFloat(middle.x) - start.x, y: CGFloat(middle.y) - start.y)
            case .changed:
                let finger = gesture.location(in: view)
                // Off the edge of the body the finger points at whatever is behind it; stay on the skin.
                guard let hit = hit(CGPoint(x: finger.x + grip.x, y: finger.y + grip.y), in: view),
                      Self.length(hit.point - spot.center) < max(spot.radius, 0.05) else { return }
                self.spot?.center = hit.point
                self.spot?.outward = hit.normal
                onPick?(hit.point, hit.normal)
            default:
                isMoving = false
                // Come round to face the new spot, so the next drag can carry on around the body.
                guard let camera = view.pointOfView else { return }
                aim(view, at: spot.center, from: spot.outward, distance: Self.length(camera.simdWorldPosition - spot.center))
            }
        }

        @MainActor private func hit(_ at: CGPoint, in view: SCNView) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
            func inScene(_ depth: Float) -> SIMD3<Float> {
                let p = view.unprojectPoint(SCNVector3(Float(at.x), Float(at.y), depth))
                return SIMD3(p.x, p.y, p.z)
            }
            return mesh.hit(from: inScene(0), towards: inScene(1))
        }

        private static func start(of gesture: UIPanGestureRecognizer, in view: UIView) -> CGPoint {
            let at = gesture.location(in: view), by = gesture.translation(in: view)
            return CGPoint(x: at.x - by.x, y: at.y - by.y)
        }

        private static func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }

        /// A drag that starts on the area moves it; anywhere else it turns the scan.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard gesture === move, let move else { return true }
            guard onPick != nil, let spot, let view = move.view as? SCNView,
                  let hit = hit(Self.start(of: move, in: view), in: view) else { return false }
            return Self.length(hit.point - spot.center) <= spot.radius
        }

        /// SceneKit's own drag and zoom gestures would otherwise swallow the tap.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            gesture !== move
        }

        /// SceneKit waits to see whether the drag moves the area before it turns the scan.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture === move && !(other is UITapGestureRecognizer)
        }

        /// Moves the camera to face a point from the given direction.
        @MainActor func aim(_ view: SCNView, at point: SIMD3<Float>, from direction: SIMD3<Float>, distance: Float) {
            let length = Self.length(direction)
            guard let camera = view.pointOfView, length > 0 else { return }
            let eye = point + direction / length * distance
            let target = SCNVector3(point.x, point.y, point.z)
            let steep = abs(direction.y / length) > 0.95
            view.defaultCameraController.stopInertia()
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.4
            camera.position = SCNVector3(eye.x, eye.y, eye.z)
            camera.look(at: target, up: steep ? SCNVector3(0, 0, -1) : SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
            SCNTransaction.commit()
            view.defaultCameraController.target = target
        }

        /// Backs out from the current side until everything is in view.
        @MainActor func showAll(_ view: SCNView) {
            guard let camera = view.pointOfView else { return }
            let (low, high) = body.boundingBox
            let middle = SIMD3(low.x + high.x, low.y + high.y, low.z + high.z) / 2
            let size = SIMD3(high.x - low.x, high.y - low.y, high.z - low.z)
            aim(view, at: middle, from: -camera.simdWorldFront, distance: max(size.max() * 1.5, 0.1))
        }
    }

    /// Tints the skin around the spot while the area is moving, before it has been flattened.
    private static let areaTint = """
    #pragma arguments
    float3 areaCenter;
    float areaReach;
    #pragma body
    float3 onScan = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    if (distance(onScan, areaCenter) < areaReach) {
        _output.color.rgb = mix(_output.color.rgb, float3(0.0, 0.2, 1.0), 0.35);
    }
    """

    private static func material(_ contents: Any) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant // the photos already carry the room's light
        material.isDoubleSided = true
        material.diffuse.contents = contents
        return material
    }

    /// The flattened area as a see-through sheet for the design.
    private static func paper(_ flat: FlatScan) -> SCNGeometry {
        let s = flat.surface
        let geometry = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: flat.scanPoints.map { SCNVector3($0.x, $0.y, $0.z) }),
                SCNGeometrySource(textureCoordinates: s.canvas.map {
                    CGPoint(x: CGFloat($0.x / s.widthMM), y: CGFloat($0.y / s.heightMM))
                }),
            ],
            elements: [SCNGeometryElement(indices: s.triangleIndices, primitiveType: .triangles)])
        let material = material(UIColor.clear)
        material.isDoubleSided = false // ink on the far side of an arm stays hidden
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 8
        material.writesToDepthBuffer = false
        // The sheet is smoother than the scan, so bumps would poke through. Moving it straight towards
        // the camera changes what it covers, but not where it appears.
        material.shaderModifiers = [.geometry: """
        #pragma body
        float3 eye = scn_frame.inverseViewTransform[3].xyz;
        _geometry.position.xyz += normalize(eye - _geometry.position.xyz) * 0.008;
        """]
        geometry.materials = [material]
        return geometry
    }

    private static func tint(_ patch: PatchResult) -> SCNGeometry {
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: patch.scanPoints.map { SCNVector3($0.x, $0.y, $0.z) })],
            elements: [SCNGeometryElement(indices: patch.surface.triangleIndices, primitiveType: .triangles)])
        let material = material(UIColor.systemBlue)
        material.transparency = 0.35
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        geometry.materials = [material]
        return geometry
    }
}
