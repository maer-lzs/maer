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

    /// A book, a podcast episode and an audiobook of a free catalog heard to
    /// their end mark it due; a catalog item is an audiobook by the one rule
    /// of the books tab (`MediaFamily.booksTabMember`) with its started form.
    @Test("a book, an episode and a catalog audiobook heard to their end mark it due, music and radio do not",
          arguments: [
            ("li_book_1", nil, false, true),
            ("rss:show#episode", nil, false, true),
            ("li_book_1", nil, true, false),
            ("rss:show#episode", nil, true, false),
            ("sub:album:1", nil, false, false),
            ("radio:station", nil, false, false),
            ("unknownprefix:1", nil, false, false),
            ("lv:123", nil, false, true),
            ("lv:123", nil, true, false),
            ("gut:77", nil, false, true),
            ("gut:77", .work, false, true),
            ("gut:77", .album, false, false),
            ("lva:reading", nil, false, true),
            ("lva:reading", .album, false, false),
            ("lva:record#2", nil, false, false),
            ("jam:9", nil, false, false),
            ("mso:5", nil, false, false),
          ] as [(String, ProgressMark.StartedForm?, Bool, Bool)])
    func theTrigger(itemId: String, form: ProgressMark.StartedForm?, endedAsEntry: Bool, marks: Bool) {
        #expect(ReviewPromptRules.marksDue(itemId: itemId, markedForm: form, endedAsEntry: endedAsEntry) == marks,
                "\(itemId) form \(String(describing: form)) as entry \(endedAsEntry)")
    }

    @Test("the natural end of a book, an episode and a catalog audiobook sets the mark in the store, of catalog music not", .ownStores,
          arguments: [
            ("li_book_1", nil, true),
            ("rss:show#episode", nil, true),
            ("radio:station", nil, false),
            ("lv:123", nil, true),
            ("gut:77", .work, true),
            ("gut:77", .album, false),
            ("jam:9", nil, false),
          ] as [(String, ProgressMark.StartedForm?, Bool)])
    func theNaturalEndSetsTheMark(itemId: String, form: ProgressMark.StartedForm?, marks: Bool) {
        #expect(!ReviewPromptBook.isDue, "the precondition: nothing is due")
        ReviewPromptBook.noteNaturalEnd(itemId: itemId, markedForm: form, endedAsEntry: false)
        #expect(ReviewPromptBook.isDue == marks)
    }

    /// The player at the end of a Gutenberg work: started as an album it is
    /// music, started as a work it is an audiobook. A stop is no end.
    @Test("the player's natural end hands the form the item was started in to the mark, a stop marks nothing", .ownStores,
          arguments: [(ProgressMark.StartedForm.work, true), (.album, false)])
    func thePlayerHandsTheForm(form: ProgressMark.StartedForm, marks: Bool) async {
        let id = "gut:77"
        ListeningStore.noteStartedForm(id, form: form, atMs: Date().timeIntervalSince1970 * 1000)
        let detail = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Work", authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 120, chapters: nil, tracks: nil),
            userMediaProgress: nil)
        func player() -> PlayerViewModel {
            let player = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            player.item = detail
            return player
        }
        player().stop()
        #expect(!ReviewPromptBook.isDue, "a stop marked the prompt as due")
        // A player of its own: a stopped one knows no natural end any more.
        await player().finishBook()
        #expect(ReviewPromptBook.isDue == marks)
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

    @Test("a showing writes its date and clears the mark", .ownStores)
    func aShowingBooks() {
        AppStorageKeys.reviewPromptIsDue = true
        ReviewPromptBook.book(now: Self.now)
        #expect(!ReviewPromptBook.isDue, "the mark stayed after the showing")
        #expect(ReviewPromptBook.lastShown == Self.now, "the date of the showing was not written")
    }

    // MARK: 10: one place in the sources

    // MARK: 11: the keys stay on the device

    @Test("both keys stand in the catalog with the class device")
    func theKeysStayOnTheDevice() {
        #expect(UserChoiceCatalog.statics[AppStorageKeys.reviewPromptDue] == .device)
        #expect(UserChoiceCatalog.statics[AppStorageKeys.reviewPromptLastShown] == .device)
    }

    // MARK: helpers
}
