import Foundation
import LimbKit

struct TattooProject: Codable, Identifiable {
    enum Stage: String, Codable {
        case new, captured, scanned, ready
    }

    var id = UUID()
    var name: String
    var createdAt = Date()
    var stage = Stage.new
    var isSample = false
    var unwrap = UnwrapOptions()
    // Optional, so projects saved by older versions still open.
    var patch: PatchOptions?
    var wraps: Bool?
    var isImported: Bool?
    var artworks: [Artwork] = []
}

/// Imported art placed on the flat canvas. All lengths are real millimetres on the skin.
struct Artwork: Codable, Identifiable, Equatable {
    var id = UUID()
    var x: Double
    var y: Double
    var width: Double
    /// Height divided by width of the source image.
    var aspect: Double
    var rotation = 0.0
    var opacity = 1.0
    var mirrored = false
    var removesWhite = true

    var height: Double { width * aspect }
}
