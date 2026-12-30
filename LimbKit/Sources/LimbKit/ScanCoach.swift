#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Works out what is being scanned and which views of it are still missing.
public struct ScanCoach: Sendable {
    public enum Advice: Equatable, Sendable {
        /// Show enough of the body to recognise the spot.
        case startWide
        case goFurtherAround
        case changeHeight
        case enough
    }

    /// Photos to wait for a recognisable body before giving general advice.
    static let wideShots = 8

    private var votes: [BodyPart: Float] = [:]
    private var views: [Vec3] = []
    private var shots = 0
    /// How far apart the two most different views are, in degrees.
    public private(set) var around: Float = 0
    /// How far the views leave a single sweep, in degrees: one circle at a constant height scores 0.
    public private(set) var heights: Float = 0

    public init() {}

    /// Recent photos count most, because the artist starts wide and moves in on the spot.
    public mutating func saw(_ sighting: BodyPartSighting) {
        for part in votes.keys { votes[part]! *= 0.85 }
        votes[sighting.part, default: 0] += 1
    }

    /// Nil until the photos agree.
    public var part: BodyPart? {
        guard let top = votes.max(by: { $0.value < $1.value }), top.value > 1.5,
              top.value > 0.6 * votes.values.reduce(0, +) else { return nil }
        return top.key
    }

    /// `direction` points from the subject to the camera, in a frame that stays fixed in the room.
    public mutating func tookPhoto(from direction: Vec3?) {
        shots += 1
        guard let view = direction?.unit, view.norm > 0.5 else { return }
        // Nearly repeated views add nothing.
        guard views.allSatisfy({ Self.degrees(between: $0, view) > 3 }) else { return }
        for other in views { around = max(around, Self.degrees(between: other, view)) }
        views.append(view)
        heights = Self.normals.reduce(Float(180)) { narrowest, normal in
            var low = Float(90), high = Float(-90)
            for v in views {
                let angle = asinf(min(max(v.dot(normal), -1), 1)) * 180 / .pi
                low = min(low, angle)
                high = max(high, angle)
            }
            return min(narrowest, high - low)
        }
    }

    public var targetAround: Float {
        switch part {
        case .chest, .stomach, .back, .torso: 80
        case .shoulder, .neck, .hand, .foot: 120
        case .upperArm, .forearm, .thigh, .lowerLeg: 150
        case nil: 100
        }
    }

    public var advice: Advice {
        if part == nil, shots < Self.wideShots { return .startWide }
        if around < targetAround { return .goFurtherAround }
        return heights < 30 ? .changeHeight : .enough
    }

    private static func degrees(between a: Vec3, _ b: Vec3) -> Float {
        acosf(min(max(a.dot(b), -1), 1)) * 180 / .pi
    }

    /// Evenly spread over a hemisphere, about 6 degrees apart.
    private static let normals: [Vec3] = (0..<600).map { i in
        let z = (Float(i) + 0.5) / 600, r = (1 - z * z).squareRoot(), a = Float(i) * 2.3999632
        return Vec3(r * cosf(a), r * sinf(a), z)
    }
}
