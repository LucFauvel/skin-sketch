public enum BodyPart: String, Codable, CaseIterable, Sendable {
    case neck, shoulder, upperArm, forearm, hand, chest, stomach, back, torso, thigh, lowerLeg, foot
}

public enum BodyJoint: Hashable, Sendable {
    case nose, leftEye, rightEye, leftEar, rightEar
    case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle
}

/// The body part at the centre of a photo. Only uses distances between joints, so it doesn't matter
/// which way up the phone or the client is.
public struct BodyPartSighting: Equatable, Sendable {
    public let part: BodyPart
    /// Distance from the photo's centre, relative to the photo's longer side.
    public let distance: Float

    /// `joints` are in any square unit (y may point either way); `size` is the photo in the same unit.
    public init?(joints: [BodyJoint: SIMD2<Float>], size: SIMD2<Float>) {
        let aim = size / 2
        var best: (part: BodyPart, distance: Float)?
        func offer(_ part: BodyPart, _ distance: Float) {
            if distance < best?.distance ?? .infinity { best = (part, distance) }
        }

        let sides: [(BodyJoint, BodyJoint, BodyJoint, BodyJoint, BodyJoint, BodyJoint)] = [
            (.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle),
            (.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle),
        ]
        for (shoulder, elbow, wrist, hip, knee, ankle) in sides {
            if let a = joints[shoulder], let b = joints[elbow] {
                let (t, d) = Self.project(aim, a, b)
                offer(t < 0.3 ? .shoulder : .upperArm, d)
            }
            if let a = joints[elbow], let b = joints[wrist] {
                // The hand carries on past the wrist by about 0.6 of a forearm.
                let (t, d) = Self.project(aim, a, a + (b - a) * 1.6)
                offer(t * 1.6 > 1.05 ? .hand : .forearm, d)
            }
            if let a = joints[hip], let b = joints[knee] { offer(.thigh, Self.project(aim, a, b).distance) }
            if let a = joints[knee], let b = joints[ankle] {
                let (t, d) = Self.project(aim, a, a + (b - a) * 1.25)
                offer(t * 1.25 > 1.02 ? .foot : .lowerLeg, d)
            }
        }

        if let l = joints[.leftShoulder], let r = joints[.rightShoulder] {
            let width = Self.length(l - r)
            for s in [l, r] where Self.length(aim - s) < width * 0.25 { offer(.shoulder, Self.length(aim - s) * 0.5) }

            let top = (l + r) / 2
            if let head = joints[.nose] ?? Self.middle(joints[.leftEar], joints[.rightEar]) {
                let (t, d) = Self.project(aim, top, head)
                if t > 0.2, t < 0.9, d < width * 0.25 { offer(.neck, d) }
            }
            if let hipL = joints[.leftHip], let hipR = joints[.rightHip],
               Self.inside(aim, [l, r, hipR, hipL]) {
                let down = Self.project(aim, top, (hipL + hipR) / 2).t
                let faceSeen = joints[.nose] != nil || (joints[.leftEye] != nil && joints[.rightEye] != nil)
                let headSeen = joints[.leftEar] != nil || joints[.rightEar] != nil
                // Without a head in the photo, front and back look alike to the joint detector.
                let part: BodyPart = faceSeen ? (down < 0.5 ? .chest : .stomach) : headSeen ? .back : .torso
                offer(part, width * 0.12)
            }
        }

        let scale = max(size.x, size.y)
        guard let best, scale > 0, best.distance / scale < 0.12 else { return nil }
        part = best.part
        distance = best.distance / scale
    }

    private static func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

    private static func middle(_ a: SIMD2<Float>?, _ b: SIMD2<Float>?) -> SIMD2<Float>? {
        guard let a, let b else { return a ?? b }
        return (a + b) / 2
    }

    /// Nearest point of segment a-b: its position along the segment (0...1) and its distance.
    private static func project(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> (t: Float, distance: Float) {
        let ab = b - a, l2 = (ab * ab).sum()
        let t = l2 > 0 ? min(max(((p - a) * ab).sum() / l2, 0), 1) : 0
        return (t, length(p - a - ab * t))
    }

    private static func inside(_ p: SIMD2<Float>, _ polygon: [SIMD2<Float>]) -> Bool {
        var inside = false
        var b = polygon[polygon.count - 1]
        for a in polygon {
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            b = a
        }
        return inside
    }
}
