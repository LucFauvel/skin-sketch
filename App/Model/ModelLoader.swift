import Foundation
import LimbKit
import ModelIO
import simd

enum ModelLoader {
    /// Reads a USDZ (or anything Model I/O understands) into plain arrays, in metres.
    static func load(_ url: URL, guessesUnit: Bool) throws -> ScannedMesh {
        let asset = MDLAsset(url: url)
        asset.loadTextures()
        var parts: [ScannedMesh.Part] = []
        for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self) {
            guard let position = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
            let transform = MDLTransform.globalTransform(with: mesh, atTime: 0)
            let positions = (0..<mesh.vertexCount).map { i -> SIMD3<Float> in
                let p = position.dataStart.advanced(by: i * position.stride).assumingMemoryBound(to: Float.self)
                let q = transform * SIMD4<Float>(p[0], p[1], p[2], 1)
                return SIMD3(q.x, q.y, q.z)
            }
            var uvs: [SIMD2<Float>] = []
            if let uv = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate, as: .float2) {
                uvs = (0..<mesh.vertexCount).map { i in
                    let p = uv.dataStart.advanced(by: i * uv.stride).assumingMemoryBound(to: Float.self)
                    return SIMD2(p[0], p[1])
                }
            }
            for case let original as MDLSubmesh in mesh.submeshes ?? [] {
                guard let submesh = MDLSubmesh(mdlSubmesh: original, indexType: .uInt32, geometryType: .triangles) else { continue }
                let map = submesh.indexBuffer.map()
                let raw = UnsafeRawPointer(map.bytes).assumingMemoryBound(to: UInt32.self)
                let indices = Array(UnsafeBufferPointer(start: raw, count: submesh.indexCount))
                guard indices.allSatisfy({ Int($0) < positions.count }) else { continue }
                let image = original.material?.property(with: .baseColor)?.textureSamplerValue?.texture?
                    .imageFromTexture()?.takeUnretainedValue()
                parts.append(ScannedMesh.Part(positions: positions, uvs: uvs, indices: indices,
                                              texture: image.flatMap { RGBAImage($0) })
                    .normalizingTextureOrientation())
            }
        }
        guard !parts.isEmpty else { throw AppError.noMesh }

        // Model I/O drops the file's unit. Scans made here are in metres, however large the room; imports
        // are often in cm or mm.
        guard guessesUnit else { return ScannedMesh(parts: parts) }
        let all = parts.lazy.flatMap(\.positions)
        let low = all.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
        let high = all.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        let size = simd_reduce_max(high - low)
        let unit: Float = size > 150 ? 0.001 : size > 3 ? 0.01 : 1
        if unit != 1 { for i in parts.indices { parts[i].positions = parts[i].positions.map { $0 * unit } } }
        return ScannedMesh(parts: parts)
    }
}
