// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import XCTest

/// Journeys that run only when asked (`MAER_JOURNEY_ON_REQUEST=1` in
/// `scripts/journeys.sh`), each on the freshly erased template: the small
/// suite holds at most ten ways. The fence over the same entrance,
/// `PodcastPlacesFenceTests` in `tools/fences`, runs always.
nonisolated final class OnRequestJourneys: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The element reached within a few swipes, tappable where asked.
    private func reach(_ app: XCUIApplication, _ element: XCUIElement, swipes: Int = 8) -> Bool {
        if element.waitForExistence(timeout: 15), element.isHittable { return true }
        for _ in 0..<swipes {
            app.swipeUp()
            if element.waitForExistence(timeout: 2), element.isHittable { return true }
        }
        return false
    }

    /// A tap on a new episode's message at a cold start: the request is
    /// there before the library listens for it, and the show's page opens
    /// all the same.
    func testNewEpisodeTapAtColdStartOpensTheShow() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-harness", "-uitest", "-uitest-new-episode-tap"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app did not come up")
        let cover = app.descendants(matching: .any)["show-cover"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 30), "the tap before the library listened opened nothing")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "new-episode-tap-cold-start"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The foreign import through the steps of Next Steps, the entrance a
    /// device found failing: the preview opens over the guide page with
    /// Apply, and Apply writes as through the podcast settings. It wrote
    /// its seeded state before the journey of the podcast settings when both
    /// ran on one clone, so it runs on a template of its own.
    func testForeignImportFromTheNextSteps() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-harness", "-uitest", "-uitest-foreign-import"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "the app did not come up")
        let settings = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "seeded start page did not come up")
        settings.tap()
        let steps = app.buttons["settings-next-steps"].firstMatch
        XCTAssertTrue(reach(app, steps)); steps.tap()
        let guide = app.buttons["import-guide-applePodcasts"].firstMatch
        XCTAssertTrue(reach(app, guide)); guide.tap()
        let apply = app.buttons["foreign-import-apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 15), "the preview must open over the guide page")
        apply.tap()
        let applied = app.descendants(matching: .any)["foreign-import-applied"].firstMatch
        XCTAssertTrue(applied.waitForExistence(timeout: 15), "after Apply the sheet shows the result")
        XCTAssertEqual(applied.value as? String, "1", "the seeded episode's state must land")
        app.terminate()
    }
}
