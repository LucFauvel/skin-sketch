import LimbKit
import simd
import SwiftUI

/// The design on the whole scan, to judge how it sits on the body.
struct FullScanView: View {
    @Environment(ProjectStore.self) private var store
    let project: TattooProject
    /// The design alone, without the skin under it.
    let ink: UIImage
    @State private var scan: (model: ScanModel, flat: FlatScan, spot: PatchOptions)?
    @State private var failure: String?

    var body: some View {
        Group {
            if let scan {
                ScanPicker(model: scan.model, spot: scan.spot, ink: ScanInk(flat: scan.flat, image: ink))
            } else if let failure {
                ContentUnavailableView("Can't show the full scan", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView("Loading the full scan")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.secondarySystemBackground))
        .task {
            guard scan == nil else { return }
            do {
                let model = try await ScanModel.load(project, store.files(project.id))
                // Worked out again rather than saved, so older projects have it too.
                let flat = try await Flattener(model.mesh).flatten(
                    wraps: project.wraps ?? (project.patch == nil), spot: project.patch, unwrap: project.unwrap)
                scan = (model, flat, Self.front(of: flat))
            } catch is CancellationError {
            } catch { failure = error is UnwrapError ? "The area could not be found on the scan." : error.localizedDescription }
        }
    }

    /// Where to look first: the middle of the canvas.
    private static func front(of flat: FlatScan) -> PatchOptions {
        let s = flat.surface, p = flat.scanPoints
        let isPatch = flat.patch != nil
        // Rings around a spot start in the middle; around a limb the front line is the middle column.
        let row = isPatch ? 1 : s.rows / 2, column = isPatch ? 0 : s.columns / 2
        let normal = isPatch ? patchNormal(p, columns: s.columns) : {
            let i = row * s.columns + column
            return simd_cross(p[i + 1] - p[i - 1], p[i - s.columns] - p[i + s.columns])
        }()
        return PatchOptions(center: isPatch ? p[0] : p[row * s.columns + column], outward: normal,
                            radius: max(s.widthMM, s.heightMM) / 2000)
    }

    private static func patchNormal(_ p: [SIMD3<Float>], columns: Int) -> SIMD3<Float> {
        // Column 0 points up the canvas, and the columns run anticlockwise.
        let ring = columns * 4, quarter = (columns - 1) / 4
        return simd_cross(p[ring] - p[0], p[ring + quarter] - p[0])
    }
}
