import LimbKit
import UIKit

struct FlatScan {
    let surface: LimbSurface
    let skin: UIImage
    /// Only when flattening an area.
    let patch: PatchResult?
}

/// Does one flattening at a time: each needs a lot of memory, and sliders ask for many.
actor Flattener {
    private let mesh: ScannedMesh
    private var wrap: (center: SIMD3<Float>?, radius: Float, unwrapper: LimbUnwrapper)?

    init(_ mesh: ScannedMesh) { self.mesh = mesh }

    func patch(_ options: PatchOptions) throws -> FlatScan {
        try Task.checkCancellation()
        let result = try PatchFlattener.flatten(mesh, options)
        guard let image = result.skin.uiImage else { throw AppError.badImage }
        return FlatScan(surface: result.surface, skin: image, patch: result)
    }

    func wrap(_ options: UnwrapOptions, around spot: PatchOptions?) throws -> FlatScan {
        try Task.checkCancellation()
        let radius = spot?.radius ?? 0
        if wrap == nil || wrap?.center != spot?.center || wrap?.radius != radius {
            let part = spot.map { mesh.cropped(around: $0.center, radius: $0.radius) } ?? mesh
            wrap = (spot?.center, radius, try LimbUnwrapper(mesh: part))
        }
        let result = try wrap!.unwrapper.unwrap(options)
        guard let image = result.skin.uiImage else { throw AppError.badImage }
        return FlatScan(surface: result.surface, skin: image, patch: nil)
    }
}
