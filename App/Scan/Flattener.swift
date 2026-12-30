import LimbKit
import UIKit

struct FlatScan {
    let surface: LimbSurface
    let skin: UIImage
    /// The surface's points where they lie on the scan.
    let scanPoints: [SIMD3<Float>]
    /// Only when flattening an area.
    let patch: PatchResult?
}

/// Does one flattening at a time: each needs a lot of memory, and sliders ask for many.
actor Flattener {
    private let mesh: ScannedMesh
    private var wrap: (center: SIMD3<Float>?, radius: Float, unwrapper: LimbUnwrapper)?

    init(_ mesh: ScannedMesh) { self.mesh = mesh }

    func flatten(wraps: Bool, spot: PatchOptions?, unwrap: UnwrapOptions) throws -> FlatScan {
        if !wraps, let spot { return try patch(spot) }
        return try wrap(unwrap, around: spot)
    }

    private func patch(_ options: PatchOptions) throws -> FlatScan {
        try Task.checkCancellation()
        let result = try PatchFlattener.flatten(mesh, options)
        guard let image = result.skin.uiImage() else { throw AppError.badImage }
        return FlatScan(surface: result.surface, skin: image, scanPoints: result.scanPoints, patch: result)
    }

    private func wrap(_ options: UnwrapOptions, around spot: PatchOptions?) throws -> FlatScan {
        try Task.checkCancellation()
        let radius = spot?.radius ?? 0
        if wrap == nil || wrap?.center != spot?.center || wrap?.radius != radius {
            let part = spot.map { mesh.cropped(around: $0.center, radius: $0.radius) } ?? mesh
            wrap = (spot?.center, radius, try LimbUnwrapper(mesh: part))
        }
        let result = try wrap!.unwrapper.unwrap(options)
        guard let image = result.skin.uiImage() else { throw AppError.badImage }
        return FlatScan(surface: result.surface, skin: image, scanPoints: result.scanPoints, patch: nil)
    }
}
