// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
@testable import Maer

/// The rating prompt: a book or an episode heard to its end marks it due,
/// it is shown at most once in 365 days, only after 7 of the last 30 days in
/// use, only in production, only on Start or in the library in the
/// foreground, and from one place in the sources.
@MainActor
struct ReviewPromptTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static func daysAgo(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: now)!
    }

    /// Every condition met; each table below breaks exactly one.
    private static func shows(due: Bool = true, lastShown: Date? = nil, daysInUse: Int = 7,
                              environment: MetricGate.Environment = .production,
                              place: ReviewPromptRules.Place = .start, foreground: Bool = true) -> Bool {
        ReviewPromptRules.mayShow(due: due, lastShown: lastShown, now: now, daysInUse: daysInUse,
                                  environment: environment, place: place, foreground: foreground)
    }

    // MARK: 1, 2, 3: what marks it due

    @Test("a book and a podcast episode heard to their end mark it due, nothing else does",
          arguments: [
            (MediaFamily.book, false, true),
            (.podcast, false, true),
            (.book, true, false),
            (.podcast, true, false),
            (.music, false, false),
            (.radio, false, false),
            (.catalog, false, false),
            (.unknown, false, false),
          ])
    func theTrigger(family: MediaFamily, endedAsEntry: Bool, marks: Bool) {
        #expect(ReviewPromptRules.marksDue(family: family, endedAsEntry: endedAsEntry) == marks,
                "\(family) as entry \(endedAsEntry)")
    }

    @Test("the natural end of a book and of an episode sets the mark in the store")
    func theNaturalEndSetsTheMark() {
        Self.withCleanKeys {
            ReviewPromptBook.noteNaturalEnd(itemId: "li_book_1", endedAsEntry: false)
            #expect(ReviewPromptBook.isDue, "the end of a book set no mark")
            UserDefaults.standard.removeObject(forKey: AppStorageKeys.reviewPromptDue)
            ReviewPromptBook.noteNaturalEnd(itemId: "rss:show#episode", endedAsEntry: false)
            #expect(ReviewPromptBook.isDue, "the end of an episode set no mark")
            UserDefaults.standard.removeObject(forKey: AppStorageKeys.reviewPromptDue)
            ReviewPromptBook.noteNaturalEnd(itemId: "radio:station", endedAsEntry: false)
            #expect(!ReviewPromptBook.isDue, "the end of a radio item set the mark")
        }
    }

    /// Only the natural end reaches the mark: it is noted in `finishBook`,
    /// which the end of the last track runs, and nowhere else. „Mark as
    /// finished" by hand and a skip take other paths.
    @Test("the mark is noted only in the natural end of an item", .needsTheSources)
    func onlyTheNaturalEndNotesIt() throws {
        let player = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel.swift")
        let finish = try #require(player.range(of: "func finishBook() async {"))
        let note = try #require(player.range(of: "ReviewPromptBook.noteNaturalEnd("),
                                "finishBook does not note the end")
        #expect(note.lowerBound > finish.lowerBound)
        let sources = try Self.swiftSources()
        let noting = sources.filter { $0.text.contains("ReviewPromptBook.noteNaturalEnd(") }.map(\.path)
        #expect(noting == ["Sources/ViewModels/PlayerViewModel.swift"], "noted at \(noting)")
        #expect(player.components(separatedBy: "ReviewPromptBook.noteNaturalEnd(").count == 2,
                "the end is noted more than once")
    }

    // MARK: 4, 5: once in 365 days

    @Test("a second showing within 365 days is refused, even with the mark set again",
          arguments: [1, 364])
    func notWithinAYear(days: Int) {
        #expect(!Self.shows(lastShown: Self.daysAgo(days)), "\(days) days after the last showing")
    }

    @Test("from 365 days after the last showing it is allowed again", arguments: [365, 400])
    func againAfterAYear(days: Int) {
        #expect(Self.shows(lastShown: Self.daysAgo(days)), "\(days) days after the last showing")
    }

    @Test("never shown is allowed, and without the mark nothing is shown")
    func neverShownAndTheMark() {
        #expect(Self.shows(lastShown: nil))
        #expect(!Self.shows(due: false))
    }

    // MARK: 6: in use

    @Test("under 7 days with listening in the last 30 nothing is shown, from 7 on it is",
          arguments: [(0, false), (6, false), (7, true), (30, true)])
    func daysInUse(days: Int, shown: Bool) {
        #expect(Self.shows(daysInUse: days) == shown, "\(days) days in use")
    }

    @Test("the days in use are the days with listening")
    func countingTheDays() {
        #expect(ReviewPromptRules.daysInUse([0, 0, 0]) == 0)
        #expect(ReviewPromptRules.daysInUse([0, 12, 0, 3600, 1]) == 3)
        #expect(ReviewPromptRules.daysInUse(Array(repeating: 60, count: 30)) == 30)
    }

    // MARK: 7: environment

    @Test("never in Xcode, the sandbox or an unread environment",
          arguments: [(MetricGate.Environment.production, true), (.xcode, false), (.sandbox, false), (.unknown, false)])
    func theEnvironment(environment: MetricGate.Environment, shown: Bool) {
        #expect(Self.shows(environment: environment) == shown, "\(environment)")
    }

    // MARK: 8: place

    @Test("only Start and the library in the foreground")
    func thePlace() {
        #expect(Self.shows(place: .start))
        #expect(Self.shows(place: .library))
        #expect(!Self.shows(place: .elsewhere))
        #expect(!Self.shows(foreground: false), "shown in the background")
    }

    @Test("Start and the audiobooks tab are the places; the full player and drive mode are not",
          arguments: [
            (MediaType.home, false, false, ReviewPromptRules.Place.start),
            (.audiobooks, false, false, .library),
            (.podcasts, false, false, .elsewhere),
            (.music, false, false, .elsewhere),
            (.radio, false, false, .elsewhere),
            (.home, true, false, .elsewhere),
            (.audiobooks, true, false, .elsewhere),
            (.home, false, true, .elsewhere),
          ])
    func placeOfTheTab(tab: MediaType, fullPlayer: Bool, driveMode: Bool, place: ReviewPromptRules.Place) {
        #expect(ReviewPromptRules.place(tab: tab, fullPlayerShown: fullPlayer, driveModeActive: driveMode) == place,
                "\(tab) player \(fullPlayer) drive \(driveMode)")
    }

    // MARK: 9: a showing books

    @Test("a showing writes its date and clears the mark")
    func aShowingBooks() {
        Self.withCleanKeys {
            UserDefaults.standard.set(true, forKey: AppStorageKeys.reviewPromptDue)
            ReviewPromptBook.book(now: Self.now)
            #expect(!ReviewPromptBook.isDue, "the mark stayed after the showing")
            #expect(ReviewPromptBook.lastShown == Self.now, "the date of the showing was not written")
        }
    }

    // MARK: 10: one place in the sources

    @Test("the system sheet is asked at exactly one place, which asks the rule, and never in CarPlay",
          .needsTheSources)
    func onePlace() throws {
        let sources = try Self.swiftSources()
        let asking = sources.filter { $0.text.contains("requestReview") }.map(\.path)
        #expect(asking == ["Sources/Views/ReviewPromptMoment.swift"], "asked at \(asking)")
        let moment = try #require(sources.first { $0.path == "Sources/Views/ReviewPromptMoment.swift" })
        #expect(moment.text.contains("ReviewPromptBook.asksNow("), "the place does not ask the rule")
        let carPlay = sources.filter { $0.path.hasPrefix("Sources/CarPlay/") }
        #expect(!carPlay.isEmpty, "no CarPlay sources were read")
        #expect(carPlay.allSatisfy { !$0.text.contains("requestReview") && !$0.text.contains("reviewPromptMoment") })
        // The library view places the moment, with the place of its tab.
        let library = try FetchAnswerTests.squeezedSource("Sources/Views/LibraryView.swift")
        #expect(library.contains(".reviewPromptMoment(place: ReviewPromptRules.place(tab: selectedMediaType, fullPlayerShown: isShowingFullPlayer, driveModeActive: driveMode.isActive))"),
                "the library view does not place the moment")
    }

    // MARK: 11: the keys stay on the device

    @Test("both keys stand in the catalog with the class device")
    func theKeysStayOnTheDevice() {
        #expect(UserChoiceCatalog.statics[AppStorageKeys.reviewPromptDue] == .device)
        #expect(UserChoiceCatalog.statics[AppStorageKeys.reviewPromptLastShown] == .device)
    }

    // MARK: helpers

    private static func withCleanKeys(_ body: () -> Void) {
        let keys = [AppStorageKeys.reviewPromptDue, AppStorageKeys.reviewPromptLastShown]
        let before = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        body()
    }

    private static func swiftSources() throws -> [(path: String, text: String)] {
        let root = SourceTree.root
        let base = root.appendingPathComponent("Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil))
        var found: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let relative = "Sources/" + url.path.dropFirst(base.path.count + 1)
            found.append((relative, try String(contentsOf: url, encoding: .utf8)))
        }
        return found.sorted { $0.0 < $1.0 }
    }
}
