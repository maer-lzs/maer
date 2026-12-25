// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Network
import Synchronization
import XCTest

/// A tab answers after rows arose above its visible part.
///
/// The page is scrolled, a book is opened from it, saved and heard for the
/// first time, and the rows Keep Listening and Downloads arise while the
/// book's page covers the tab. The Browse row at the end of the tab is filled;
/// without the saved book or without that row nothing hung.
/// On iOS 18 a lazy root never finished placing its rows on the way back: the
/// main thread stayed busy and the app took no touch until it was ended.
/// Whether it happens depends on how far the page is scrolled, so the way is
/// gone several times, each time from another place.
///
/// A journey on request: it needs a simulator on which nothing was heard, and
/// only iOS 18 can fail it. Once before a large build:
/// `MAER_JOURNEY_ON_REQUEST=1 MAER_JOURNEY_TARGET=18.0` with the runtime of
/// iOS 18 in `MAER_JOURNEY_RUNTIME`.
extension OnRequestJourneys {
    /// How far each return is scrolled, in parts of the window's height. The
    /// lazy root hung at these four, in four of six returns, and not at 0.45,
    /// 0.50 and 0.65.
    private static let distances = [0.35, 0.55, 0.40, 0.60, 0.35, 0.55]

    func testAudiobooksAnswerAfterTheFirstSavedBook() throws {
        let host = try SilentBookHost()
        defer { host.stop() }
        for (round, distance) in Self.distances.enumerated() {
            let app = XCUIApplication()
            app.launchArguments += ["-uitest", "-uitest-nothing-heard", "-uitest-book-audio", host.address,
                                    "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            let tab = app.buttons["tab-audiobooks"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 30), "the seeded app did not come up")
            tab.tap()
            XCTAssertTrue(app.staticTexts["Recently Added"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Keep Listening"].firstMatch.exists, "nothing was heard yet, so nothing continues")
            drag(app, from: 0.75, to: 0.75 - distance)
            try XCTUnwrap(book(app), "no book to open on the scrolled page").tap()
            let save = app.buttons["book-download-start"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 10), "the page must offer to save the book")
            save.tap()
            XCTAssertTrue(app.descendants(matching: .any)["book-download-done"].firstMatch.waitForExistence(timeout: 60),
                          "the book must be saved on the device")
            let play = app.buttons["book-play"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 10), "the page must offer to play")
            play.tap()
            let toggle = app.buttons["book-play-toggle"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 15), "the book must play")
            // A start counts after a few seconds, and no element says them.
            Thread.sleep(forTimeInterval: 6)
            toggle.tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'book-play-toggle' AND NOT label CONTAINS 'Pause'"))
                .firstMatch.waitForExistence(timeout: 10), "the book must pause")
            tab.tap()
            XCTAssertTrue(app.staticTexts["All Books"].firstMatch.waitForExistence(timeout: 20),
                          "round \(round + 1), scrolled by \(distance): the tab must answer after the return")
            tab.tap()
            XCTAssertTrue(app.staticTexts["Keep Listening"].firstMatch.waitForExistence(timeout: 10),
                          "the first listen must stand in Continue")
            app.terminate()
        }
    }

    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
    }

    /// A book on the visible part of the page, clear of the bars.
    private func book(_ app: XCUIApplication) -> XCUIElement? {
        let named = NSPredicate(format: "label CONTAINS 'Author' OR label CONTAINS 'Hanna Berg' OR label CONTAINS 'Jonas Lind' OR label CONTAINS 'Mira Holm' OR label CONTAINS 'Paul Sander'")
        let bars = ["mini-player", "mini-player-idle", "tab-audiobooks"].map { app.buttons[$0].firstMatch }
        let floor = bars.filter { $0.exists }.map { $0.frame.minY }.min() ?? app.frame.maxY
        return app.buttons.matching(named).allElementsBoundByIndex.first { tile in
            tile.exists && !tile.identifier.hasPrefix("mini-player") && tile.frame.minY > 120 && tile.frame.midY < floor - 40 && tile.frame.maxX < app.frame.maxX && tile.isHittable
        }
    }
}

/// One silent book over HTTP on this machine, for the download of the app
/// under test. It answers every request with the whole file, and its end is
/// the end of every connection it took.
nonisolated private final class SilentBookHost: Sendable {
    let address: String
    private let listener: NWListener
    private let open = HeldConnections()

    init() throws {
        let local = NWParameters.tcp
        local.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: local)
        let queue = DispatchQueue(label: "silent-book-host")
        let answer = Self.answer()
        listener.newConnectionHandler = { [open] connection in
            open.hold(connection)
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: answer, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
            }
        }
        let ready = XCTestExpectation(description: "the host listens")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: queue)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, "the host of the silent book did not start")
        address = "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/book.wav"
        self.listener = listener
    }

    func stop() {
        listener.cancel()
        open.end()
    }

    /// An hour of silence, 16 bit mono at 2 kHz, behind its HTTP head.
    private static func answer() -> Data {
        let samples = Data(count: 3600 * 2000 * 2)
        var wav = Data()
        func text(_ part: String) { wav.append(Data(part.utf8)) }
        func number(_ value: Int, bytes: Int) { for shift in 0..<bytes { wav.append(UInt8((value >> (8 * shift)) & 0xFF)) } }
        text("RIFF"); number(36 + samples.count, bytes: 4); text("WAVEfmt ")
        number(16, bytes: 4); number(1, bytes: 2); number(1, bytes: 2)
        number(2000, bytes: 4); number(4000, bytes: 4); number(2, bytes: 2); number(16, bytes: 2)
        text("data"); number(samples.count, bytes: 4)
        wav.append(samples)
        return Data("HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nContent-Length: \(wav.count)\r\nConnection: close\r\n\r\n".utf8) + wav
    }
}

/// The connections of the host; after the end a late one is ended at once.
nonisolated private final class HeldConnections: Sendable {
    private let held = Mutex<[NWConnection]?>([])

    func hold(_ connection: NWConnection) {
        let isLate = held.withLock { held in
            held?.append(connection)
            return held == nil
        }
        if isLate { connection.cancel() }
    }

    func end() {
        let taken = held.withLock { held in
            defer { held = nil }
            return held ?? []
        }
        taken.forEach { $0.cancel() }
    }
}
