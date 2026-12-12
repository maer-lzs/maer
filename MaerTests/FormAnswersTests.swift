// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The music bar ends where the song ends, also when its chapter says more.
struct ScrubberEndsAtTheSongTests {
    @Test("a song whose chapter runs past the stated duration ends at the duration")
    func endsAtTheDuration() {
        #expect(ScrubberSpan.of(isMusic: true, chapterStart: 200, chapterEnd: 700, duration: 600)
                == .span(start: 200, end: 600))
    }

    @Test("without a duration the song keeps its own end")
    func noDurationKeepsTheEnd() {
        #expect(ScrubberSpan.of(isMusic: true, chapterStart: 200, chapterEnd: 400, duration: 0)
                == .span(start: 200, end: 400))
    }
}

/// A new bookmark is named after the chapter the player names at that
/// time, and after the time where the player names none.
struct BookmarkTitleTests {
    let chapters = [ABSChapter(id: 0, start: 0, end: 100, title: "Eins"),
                    ABSChapter(id: 1, start: 200, end: 300, title: "Zwei"),
                    ABSChapter(id: 2, start: 300, end: 360, title: "")]

    @Test("inside a chapter: its name")
    func insideAChapter() {
        #expect(BookmarkTitle.suggested(at: 50, chapters: chapters) == "Eins")
    }

    @Test("in a gap between two chapters: the time")
    func inAGap() {
        #expect(BookmarkTitle.suggested(at: 150, chapters: chapters) == ClockText.position(150))
    }

    @Test("past the last chapter's end: the time")
    func pastTheEnd() {
        // The last chapter has a name here: past its end the time stands,
        // not the name.
        let named = Array(chapters.prefix(2))
        #expect(BookmarkTitle.suggested(at: 400, chapters: named) == ClockText.position(400))
    }

    @Test("a chapter without a name: the time")
    func aNamelessChapter() {
        #expect(BookmarkTitle.suggested(at: 320, chapters: chapters) == ClockText.position(320))
    }
}

/// A lyrics round that could not ask is no answer: nothing is kept, the
/// next question asks again.
struct LyricsKeptTests {
    @Test("offline without lyrics: not kept")
    func offlineIsNotKept() {
        #expect(!LyricsCaching.keeps(hasLyrics: false, outcomes: [.answered, .failed]))
    }

    @Test("a refusal without lyrics: not kept")
    func aRefusalIsNotKept() {
        #expect(!LyricsCaching.keeps(hasLyrics: false, outcomes: [.failed]))
    }

    @Test("a source said there are none: kept")
    func aNoIsKept() {
        #expect(LyricsCaching.keeps(hasLyrics: false, outcomes: [.answered, .answered]))
    }

    @Test("lyrics found: kept")
    func lyricsAreKept() {
        #expect(LyricsCaching.keeps(hasLyrics: true, outcomes: [.answered, .notAsked]))
    }
}

/// The history names the source a pass of the progress queue reached.
struct SyncHistorySourceTests {
    @Test("Audiobookshelf for its books and its podcasts")
    func audiobookshelf() {
        #expect(SyncHistory.progressSourceName(key: "abs", musicName: nil) == "Audiobookshelf")
        #expect(SyncHistory.progressSourceName(key: "abspod", musicName: nil) == "Audiobookshelf")
    }

    @Test("Jellyfin by its name")
    func jellyfin() {
        #expect(SyncHistory.progressSourceName(key: "jf", musicName: "Jellyfin") == "Jellyfin")
    }

    @Test("a Subsonic server by the name it reported")
    func subsonic() {
        #expect(SyncHistory.progressSourceName(key: "sub", musicName: "Navidrome") == "Navidrome")
    }

    @Test("titles of this device and of feeds reach no server: no name, no line")
    func noServer() {
        #expect(SyncHistory.progressSourceName(key: "local", musicName: nil) == nil)
        #expect(SyncHistory.progressSourceName(key: "rss", musicName: nil) == nil)
    }

    @Test("an entry keeps its source through the store; an old one reads none")
    func theSourceIsStored() throws {
        var entry = SyncHistory.entry(service: .absProgress, direction: .up, counters: [], duration: 1, deviceId: "d")
        entry.source = "Jellyfin"
        let read = try JSONDecoder().decode(SyncHistoryEntry.self, from: JSONEncoder().encode(entry))
        #expect(read.source == "Jellyfin")
        let old = SyncHistory.entry(service: .absProgress, direction: .up, counters: [], duration: 1, deviceId: "d")
        #expect(try JSONDecoder().decode(SyncHistoryEntry.self, from: JSONEncoder().encode(old)).source == nil)
    }
}

/// An export whose file could not be written says so, with its code.
struct ExportFailedTests {
    @Test("the sentence carries the system's code")
    func withCode() {
        let error = CocoaError(.fileWriteOutOfSpace)
        #expect(ErrorSentence.exportFailed(error) == "\(String(localized: "Export failed.")) (640)")
    }
}

/// A premium feed's sign-in the keychain did not take is said: the write
/// answers whether it landed.
struct FeedSignInLandedTests {
    @Test("a refused write answers false, a landed one true")
    func theWriteAnswers() throws {
        let suite = "feed-landed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = "feed-\(UUID().uuidString)"
        #expect(!PodcastFeedAuth.set(feedKey: feed, user: "u", password: "p", defaults: defaults,
                                     writing: { _, _, _ in false }))
        #expect(PodcastFeedAuth.set(feedKey: feed, user: "u", password: "p", defaults: defaults,
                                    writing: { _, _, _ in true }))
    }
}

/// A list another device deleted is named in the sentence.
struct PlaylistGoneSentenceTests {
    @Test("a gone list: its name and that it no longer exists")
    func aGoneListIsNamed() {
        #expect(PlaylistPresenter.text(for: .listGone, listName: "Lieblingslieder")
                == String(localized: "“\("Lieblingslieder")” no longer exists."))
        #expect(PlaylistPresenter.text(for: .listGone, listName: "L")
                != PlaylistPresenter.text(for: .notQueueable, listName: "L"))
    }
}

/// A new password is a draft like a new address: leaving stores none of
/// it, and the button signs in with what the form holds.
struct PasswordDraftTests {
    private func leaves(_ password: String) -> Bool {
        SourcePageWrite.savesOnLeaving(addressField: "https://music.example.org", userField: "hoerer",
                                       passwordField: password,
                                       storedAddress: "https://music.example.org", storedUser: "hoerer",
                                       storedPassword: "alt")
    }

    @Test("a new password: a draft, leaving stores nothing")
    func aNewPasswordIsADraft() {
        #expect(!leaves("neu"))
    }

    @Test("the stored password or an empty field: no draft")
    func theStoredPasswordIsNone() {
        #expect(leaves("alt"))
        #expect(leaves(""))
    }
}
#endif
