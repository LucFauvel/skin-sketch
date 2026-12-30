import XCTest

final class SampleFlowTests: XCTestCase {
    /// Walks the sample forearm from a new project to the export sheet, keeping a screenshot of each step.
    func testSampleForearmCanBeDesignedOnAndExported() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["New project"].firstMatch.tap()
        app.alerts.buttons["Create"].tap()
        let sample = app.buttons["Use sample forearm"], done = app.buttons["Done"]
        sample.tap()
        // A busy cloud simulator can drop a tap while the screen is still sliding in.
        if !done.waitForExistence(timeout: 20), sample.exists { sample.tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 40))
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 60)
        capture("1a wrap around")

        // Pick a spot on the 3D scan, then move the sliders as an artist would.
        app.buttons["Area"].tap()
        XCTAssertTrue(app.staticTexts["Tap the middle of the tattoo spot"].waitForExistence(timeout: 20))
        capture("1b pick a spot")
        app.descendants(matching: .any)["3D scan"].firstMatch.tap()
        func slider(_ name: String) -> XCUIElement {
            app.sliders.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        let turn = slider("Turn")
        XCTAssertTrue(turn.waitForExistence(timeout: 20))
        for position in [0.8, 0.3, 0.6] { turn.adjust(toNormalizedSliderPosition: position) }
        slider("Size").adjust(toNormalizedSliderPosition: 0.1)
        sleep(1)
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 90)
        capture("1c area")

        // Drag the area along the skin.
        let flat = app.images["Flattened skin"].firstMatch
        let before = flat.screenshot().pngRepresentation
        let scan = app.descendants(matching: .any)["3D scan"].firstMatch
        scan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: scan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        capture("1d while moving")
        sleep(1)
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 90)
        capture("1e moved")
        XCTAssertNotEqual(before, flat.screenshot().pngRepresentation, "dragging the area should show other skin")
        app.buttons["Whole scan"].tap()
        sleep(1)
        capture("1f whole scan")
        done.tap()

        let canvas = app.descendants(matching: .any)["flatCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        // Dragging draws on iPhone; on iPad PencilKit may leave fingers to scrolling.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        sleep(1)
        capture("2 flat")
        if app.buttons["On body"].exists {
            app.buttons["On body"].tap()
            sleep(2)
            capture("3 on body")
            app.buttons["Full scan"].tap()
            XCTAssertTrue(app.buttons["Whole scan"].waitForExistence(timeout: 60))
            sleep(2)
            capture("3a full scan")
            // The far side of the arm must not show the ink through it.
            let body = app.descendants(matching: .any)["3D scan"].firstMatch
            body.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: body.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
            sleep(2)
            capture("3a turned")
            app.buttons["Close-up"].tap()
        }

        // Change the area: cancelling keeps everything, a bigger size keeps the design in the middle.
        for cancels in [true, false] {
            app.buttons["Change area"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 20))
            wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 90)
            if cancels {
                app.buttons["Cancel"].tap()
                XCTAssertTrue(canvas.waitForExistence(timeout: 20))
                if app.buttons["On body"].exists { app.buttons["On body"].tap() }
            } else {
                slider("Size").adjust(toNormalizedSliderPosition: 0.25)
                sleep(1)
                wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)], timeout: 90)
                done.tap()
                XCTAssertTrue(canvas.waitForExistence(timeout: 20))
                sleep(1)
                capture("3b flat after changing the area")
            }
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
