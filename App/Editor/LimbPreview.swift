import LimbKit
import SceneKit
import SwiftUI

/// Orbitable 3D limb wearing a flat canvas image.
struct LimbPreview: UIViewRepresentable {
    let surface: LimbSurface
    let texture: UIImage

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = SCNScene()
        view.allowsCameraControl = true
        view.backgroundColor = .secondarySystemBackground
        view.antialiasingMode = .multisampling4X
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D limb"

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.05
        camera.position = SCNVector3(0, 0, 3.2)
        // Lit from the camera, so the side being looked at is never in shadow.
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 600
        camera.addChildNode(key)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 500
        view.scene?.rootNode.addChildNode(camera)
        view.scene?.rootNode.addChildNode(ambient)
        view.pointOfView = camera
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let key = [surface.points.first, surface.points.last, surface.points[surface.points.count / 2]]
        if context.coordinator.key != key {
            context.coordinator.key = key
            context.coordinator.node.removeFromParentNode()
            context.coordinator.node = makeNode()
            view.scene?.rootNode.addChildNode(context.coordinator.node)
        }
        context.coordinator.node.geometry?.firstMaterial?.diffuse.contents = texture
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var node = SCNNode()
        var key: [SIMD3<Float>?] = []
    }

    private func makeNode() -> SCNNode {
        let geometry = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: surface.points.map { SCNVector3($0.x, $0.y, $0.z) }),
                SCNGeometrySource(normals: surface.normals.map { SCNVector3($0.x, $0.y, $0.z) }),
                SCNGeometrySource(textureCoordinates: surface.canvas.map {
                    CGPoint(x: CGFloat($0.x / surface.widthMM), y: CGFloat($0.y / surface.heightMM))
                }),
            ],
            elements: [SCNGeometryElement(indices: surface.triangleIndices, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.isDoubleSided = true // the ends are open
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 8
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        let extent = surface.points.reduce(Float(0.01)) { max($0, abs($1.x), abs($1.y), abs($1.z)) }
        node.scale = SCNVector3(1 / extent, 1 / extent, 1 / extent)
        return node
    }
}
