import LimbKit
import SceneKit
import SwiftUI

/// A scan ready to show, with textures already converted.
struct ScanModel {
    let mesh: ScannedMesh
    let textures: [UIImage?]

    init(_ mesh: ScannedMesh) {
        self.mesh = mesh
        textures = mesh.parts.map { $0.texture?.uiImage }
    }
}

/// The whole scan as it came out, to orbit around and tap the tattoo spot on.
struct ScanPicker: UIViewRepresentable {
    let model: ScanModel
    let spot: PatchOptions?
    /// The flattened area, shown as a tint over the skin.
    let patch: PatchResult?
    /// The tapped point, and the direction out of the skin.
    let onPick: (SIMD3<Float>, SIMD3<Float>) -> Void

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
            geometry.materials = [Self.material(texture ?? UIColor.systemBrown)]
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
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onPick = onPick
        if c.shown != patch?.scanPoints {
            c.shown = patch?.scanPoints
            c.overlay.geometry = patch.map(Self.tint)
        }
        if let spot, c.center != spot.center {
            c.center = spot.center
            focus(view, on: spot)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject {
        let body = SCNNode()
        let overlay = SCNNode()
        var shown: [SIMD3<Float>]?
        var center: SIMD3<Float>?
        var onPick: (SIMD3<Float>, SIMD3<Float>) -> Void = { _, _ in }

        @MainActor @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? SCNView, let camera = view.pointOfView,
                  let hit = view.hitTest(gesture.location(in: view), options: [
                      .rootNode: body, .searchMode: SCNHitTestSearchMode.closest.rawValue, .backFaceCulling: false,
                  ]).first
            else { return }
            let p = hit.worldCoordinates, n = hit.worldNormal, eye = camera.presentation.worldPosition
            let point = SIMD3(p.x, p.y, p.z)
            var normal = SIMD3(n.x, n.y, n.z)
            // The artist can only tap the outside of the skin.
            let view3 = SIMD3(eye.x, eye.y, eye.z) - point
            if (normal * normal).sum() < 0.5 { normal = view3 }
            if (normal * view3).sum() < 0 { normal = -normal }
            onPick(point, normal)
        }
    }

    /// Moves in on the spot, facing it.
    private func focus(_ view: SCNView, on spot: PatchOptions) {
        guard let camera = view.pointOfView else { return }
        let length = (spot.outward * spot.outward).sum().squareRoot()
        guard length > 0 else { return }
        let eye = spot.center + spot.outward / length * max(spot.radius * 4, 0.25)
        let target = SCNVector3(spot.center.x, spot.center.y, spot.center.z)
        let steep = abs(spot.outward.y / length) > 0.95
        view.defaultCameraController.stopInertia()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.4
        camera.position = SCNVector3(eye.x, eye.y, eye.z)
        camera.look(at: target, up: steep ? SCNVector3(0, 0, -1) : SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        SCNTransaction.commit()
        view.defaultCameraController.target = target
    }

    private static func material(_ contents: Any) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant // the photos already carry the room's light
        material.isDoubleSided = true
        material.diffuse.contents = contents
        return material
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
