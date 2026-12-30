import Foundation
import XCTest
@testable import LimbKit

final class ScanCoachTests: XCTestCase {
    /// A standing person, facing the camera, in a frame about 200 units tall.
    private let person: [BodyJoint: SIMD2<Float>] = [
        .nose: [0, 170], .leftEye: [3, 173], .rightEye: [-3, 173], .leftEar: [7, 171], .rightEar: [-7, 171],
        .leftShoulder: [20, 145], .rightShoulder: [-20, 145],
        .leftElbow: [35, 118], .rightElbow: [-35, 118], .leftWrist: [45, 92], .rightWrist: [-45, 92],
        .leftHip: [12, 95], .rightHip: [-12, 95], .leftKnee: [13, 52], .rightKnee: [-13, 52],
        .leftAnkle: [14, 10], .rightAnkle: [-14, 10],
    ]

    /// What a photo aimed at `spot` shows; joints outside the frame are lost.
    private func look(at spot: SIMD2<Float>, width: Float = 150, turn: Float = 0,
                      hiding hidden: Set<BodyJoint> = []) -> BodyPart? {
        let size = SIMD2<Float>(width, width * 4 / 3)
        var seen: [BodyJoint: SIMD2<Float>] = [:]
        for (joint, p) in person where !hidden.contains(joint) {
            let d = p - spot
            let q = SIMD2(d.x * cos(turn) - d.y * sin(turn), d.x * sin(turn) + d.y * cos(turn)) + size / 2
            if q.x >= 0, q.y >= 0, q.x <= size.x, q.y <= size.y { seen[joint] = q }
        }
        return BodyPartSighting(joints: seen, size: size)?.part
    }

    func testRecognisesTheAimedPartAnyWayUp() {
        let spots: [(SIMD2<Float>, BodyPart)] = [
            ([20, 144], .shoulder), ([-22, 142], .shoulder), ([31, 126], .upperArm), ([40, 105], .forearm),
            ([48, 83], .hand), ([0, 130], .chest), ([6, 108], .stomach), ([0, 156], .neck),
            ([12, 72], .thigh), ([-14, 30], .lowerLeg), ([14, 3], .foot),
        ]
        for turn in [Float(0), .pi / 2, .pi, 0.6] {
            for (spot, part) in spots { XCTAssertEqual(look(at: spot, turn: turn), part, "\(spot) turned \(turn)") }
        }
    }

    func testFrontAndBack() {
        XCTAssertEqual(look(at: [0, 125], hiding: [.nose, .leftEye, .rightEye]), .back)
        XCTAssertEqual(look(at: [0, 125], hiding: [.nose, .leftEye, .rightEye, .leftEar, .rightEar]), .torso)
    }

    func testUnknownWhenNothingIsNearTheCentre() {
        XCTAssertNil(look(at: [110, 150], width: 250))
        XCTAssertNil(BodyPartSighting(joints: [:], size: [100, 100]))
    }

    func testLaterCloserPhotosWin() {
        var coach = ScanCoach()
        for _ in 0..<4 { coach.saw(BodyPartSighting(joints: person, size: [0.01, 260])!) } // aimed at the chest
        let first = coach.part
        XCTAssertNotNil(first)
        let shoulder = person.mapValues { $0 - SIMD2(20, 144) + SIMD2(75, 100) }
        for _ in 0..<8 { coach.saw(BodyPartSighting(joints: shoulder, size: [150, 200])!) }
        XCTAssertEqual(coach.part, .shoulder)
        XCTAssertNotEqual(first, .shoulder)
    }

    private func view(_ azimuth: Float, _ elevation: Float) -> Vec3 {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        return Vec3(cos(e) * cos(a), cos(e) * sin(a), sin(e))
    }

    func testGuidesThroughAScan() {
        var coach = ScanCoach()
        XCTAssertEqual(coach.advice, .startWide)
        for _ in 0..<8 { coach.tookPhoto(from: view(0, 20)) }
        XCTAssertEqual(coach.advice, .goFurtherAround)
        for a in stride(from: Float(0), through: 180, by: 10) { coach.tookPhoto(from: view(a, 20)) }
        XCTAssertLessThan(coach.heights, 12, "one sweep at one height")
        XCTAssertEqual(coach.advice, .changeHeight)
        for a in stride(from: Float(0), through: 180, by: 10) { coach.tookPhoto(from: view(a, 65)) }
        XCTAssertEqual(coach.advice, .enough)
    }

    /// A client lying down is scanned over the top rather than around.
    func testSweepsOverTheTopCountToo() {
        var coach = ScanCoach()
        for tilt in [Float(-20), 20] {
            for a in stride(from: Float(20), through: 160, by: 10) {
                let v = view(0, a)
                let t = tilt * .pi / 180
                coach.tookPhoto(from: Vec3(v.x * cos(t), sin(t), v.z * cos(t)))
            }
        }
        XCTAssertGreaterThan(coach.around, 110)
        XCTAssertGreaterThan(coach.heights, 30)
    }

    func testMissingMotionStillGivesAdvice() {
        var coach = ScanCoach()
        for _ in 0..<30 { coach.tookPhoto(from: nil) }
        XCTAssertEqual(coach.advice, .goFurtherAround)
    }
}
