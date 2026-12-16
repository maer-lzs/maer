// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import XCTest

/// The Subsonic page shows one secret field at a time, under a choice of
/// password or API key. With two secret fields below a user name, iOS laid
/// its strong password panel over the first instead of the keyboard; with
/// one, each field opens the keyboard and keeps its value when the choice
/// switches away and back.
///
/// A screenshot of a test run blanks a secret field and shows no keyboard,
/// so the journey reads the keyboard count and the field's value instead.
nonisolated final class SubsonicChoiceJourney: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testOneSecretFieldWithoutThePanel() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-harness", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "launch")
        // The map through the settings, where it stands whatever Start
        // holds: the seeded journeys before this one leave their content.
        let gear = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 30), "settings gear")
        gear.tap()
        let area = app.buttons["source-map-music"].firstMatch
        XCTAssertTrue(area.waitForExistence(timeout: 30), "map")
        area.tap()
        let row = app.buttons["settings-music-source"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "music row")
        row.tap()
        XCTAssertTrue(app.textFields["subsonic-url"].waitForExistence(timeout: 10), "page")

        let choice = app.segmentedControls["subsonic-signin-choice"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "no choice of password or key on the page")

        choice.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(typed(app, into: "subsonic-password"), 9, "the password took no keyboard input")
        choice.buttons.element(boundBy: 1).tap()
        XCTAssertEqual(typed(app, into: "subsonic-api-key"), 9, "the key took no keyboard input")
        choice.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(dots(app.secureTextFields["subsonic-password"].firstMatch), 9, "the password was lost on the switch")
        XCTAssertEqual(app.secureTextFields.count, 1, "more than one secret field on the page")
        app.terminate()
    }

    /// Taps the field, asks for the keyboard, types nine characters and
    /// answers how many the field holds.
    private func typed(_ app: XCUIApplication, into id: String) -> Int {
        let field = app.secureTextFields[id].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no secret field \(id)")
        for _ in 0..<4 where !field.isHittable { app.swipeUp() }
        field.tap()
        // The keyboard is waited for, not a time; with the panel instead,
        // no keyboard comes and the count below is red.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        XCTAssertEqual(app.keyboards.count, 1, "\(id): the panel came instead of the keyboard")
        field.typeText("geheim123")
        // The field shows the nine characters, waited for; a field that took
        // nothing leaves the caller's count red.
        let filled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", String(repeating: "•", count: 9)),
                                               object: field)
        _ = XCTWaiter.wait(for: [filled], timeout: 5)
        return dots(field)
    }

    private func dots(_ field: XCUIElement) -> Int {
        ((field.value as? String) ?? "").filter { $0 == "•" }.count
    }
}
