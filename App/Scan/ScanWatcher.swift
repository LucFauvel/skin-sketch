import CoreMotion
import ImageIO
import LimbKit
import Observation
import Vision

/// Feeds the coach during a scan: which way the phone points, and what body part each new photo shows.
@MainActor @Observable
final class ScanWatcher {
    private(set) var coach = ScanCoach()
    /// Photos the pose detector has looked at, and how many of them showed a recognisable part.
    private(set) var checked = 0
    private(set) var recognised = 0

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var lookedAt: URL?
    @ObservationIgnored private var looking = false

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical)
    }

    func stop() { motion.stopDeviceMotionUpdates() }

    func tookPhoto(in folder: URL) {
        // The matrix turns room directions into phone ones, so its last row is the screen's normal in the
        // room, which points from the subject back at the artist.
        let direction = motion.deviceMotion.map { m in
            let r = m.attitude.rotationMatrix
            return Vec3(Float(r.m31), Float(r.m32), Float(r.m33))
        }
        coach.tookPhoto(from: direction)
        guard !looking else { return } // the next photo will do
        looking = true
        let previous = lookedAt
        Task {
            let seen = await Task.detached(priority: .utility) { Self.look(in: folder, after: previous) }.value
            looking = false
            guard let seen else { return }
            lookedAt = seen.photo
            checked += 1
            if let sighting = seen.sighting {
                recognised += 1
                coach.saw(sighting)
            }
        }
    }

    /// Nil when there is no new, fully written photo yet.
    private nonisolated static func look(in folder: URL, after previous: URL?) -> (photo: URL, sighting: BodyPartSighting?)? {
        let photos = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
        guard let newest = photos.max(by: { date($0) < date($1) }), newest != previous,
              let source = CGImageSourceCreateWithURL(newest as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1024,
              ] as CFDictionary)
        else { return nil }

        // A client may be lying down, and the detector expects people upright.
        for orientation in [CGImagePropertyOrientation.up, .right, .left, .down] {
            let sightings = bodies(in: image, orientation).compactMap { $0 }
            if let nearest = sightings.min(by: { $0.distance < $1.distance }) { return (newest, nearest) }
        }
        return (newest, nil)
    }

    private nonisolated static func bodies(in image: CGImage, _ orientation: CGImagePropertyOrientation) -> [BodyPartSighting?] {
        let request = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        let sideways = orientation == .left || orientation == .right
        let size = SIMD2(Float(sideways ? image.height : image.width), Float(sideways ? image.width : image.height))
        return (request.results ?? []).map { body in
            var joints: [BodyJoint: SIMD2<Float>] = [:]
            for (name, joint) in names {
                guard let p = try? body.recognizedPoint(name), p.confidence > 0.3 else { continue }
                joints[joint] = SIMD2(Float(p.location.x), Float(p.location.y)) * size
            }
            return BodyPartSighting(joints: joints, size: size)
        }
    }

    private nonisolated static let names: [(VNHumanBodyPoseObservation.JointName, BodyJoint)] = [
        (.nose, .nose), (.leftEye, .leftEye), (.rightEye, .rightEye), (.leftEar, .leftEar), (.rightEar, .rightEar),
        (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder), (.leftElbow, .leftElbow),
        (.rightElbow, .rightElbow), (.leftWrist, .leftWrist), (.rightWrist, .rightWrist), (.leftHip, .leftHip),
        (.rightHip, .rightHip), (.leftKnee, .leftKnee), (.rightKnee, .rightKnee), (.leftAnkle, .leftAnkle),
        (.rightAnkle, .rightAnkle),
    ]
}

extension BodyPart {
    var name: String {
        switch self {
        case .upperArm: "upper arm"
        case .lowerLeg: "lower leg"
        default: rawValue
        }
    }

    /// Where to walk next to see the sides of it.
    var aroundAdvice: String {
        switch self {
        case .shoulder: "Move around the client, from the chest side to the back of the shoulder."
        case .chest, .stomach: "Sweep slowly from one side of the ribs to the other."
        case .back, .torso: "Sweep slowly from one side of the body to the other."
        case .neck: "Move around the client, from one side of the neck to the other."
        case .hand, .foot: "Move around the \(name) to see both sides."
        case .upperArm, .forearm, .thigh, .lowerLeg: "Move around the \(name), as far underneath and behind as you can."
        }
    }
}
