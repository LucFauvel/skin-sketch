import XCTest

final class SampleFlowTests: XCTestCase {
    /// Walks the sample forearm from a new project to the export sheet, keeping a screenshot of each step.
    func testSampleForearmCanBeDesignedOnAndExported() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["New project"].firstMatch.tap()
        app.alerts.buttons["Create"].tap()
        app.buttons["Use sample forearm"].tap()

        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 60)
        capture("1 prepare")
        done.tap()

        let canvas = app.descendants(matching: .any)["flatCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        // Dragging draws on iPhone; on iPad PencilKit may leave fingers to scrolling.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        sleep(1)
        capture("2 flat")
        if app.buttons["On limb"].exists {
            app.buttons["On limb"].tap()
            sleep(2)
            capture("3 on limb")
        }
        app.buttons["More"].tap()
        app.buttons["Export"].tap()
        XCTAssertTrue(app.buttons["Stencil PDF"].waitForExistence(timeout: 20))
        capture("4 export")
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
