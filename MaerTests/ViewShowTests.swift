// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 8b: views that show the wrong thing or hand it out. The
/// decisions stand in pure rules; the source witnesses say the views ask them.
struct ViewShowTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    @Test("point 17: only the newest pass of the start page lands, and the widget is written from a loaded library")
    func onlyTheNewestPassLands() {
        #expect(!HomePass.mayApply(pass: 3, latest: 4), "an overtaken pass of the start page lands")
        #expect(HomePass.mayApply(pass: 4, latest: 4))
        #expect(!HomePass.mayWriteWidget(libraryLoaded: false), "the widget rows are written from a library not loaded yet")
        #expect(HomePass.mayWriteWidget(libraryLoaded: true))
    }

    @Test("point 17: the start page asks the rule of its passes", .needsTheSources)
    func theStartPageAsksItsRule() throws {
        let home = try source("Sources/Views/HomeView.swift")
        #expect(home.contains("HomePass.mayApply("), "an overtaken pass of the start page lands")
        #expect(home.contains("HomePass.mayWriteWidget("), "the widget is written from what resolves now")
    }

    @Test("point 18: the bookmarks sheet is offline only without an answer, and a delete the server took ends it")
    func offlineIsNoAnswer() {
        #expect(BookmarkSheetState.offline(status: nil), "the precondition: no answer is offline")
        #expect(!BookmarkSheetState.offline(status: 500), "a server that answered counts as offline")
        #expect(!BookmarkSheetState.offlineAfterDelete(succeeded: true, wasOffline: true),
                "a delete the server took leaves the sheet offline, and the deleted row comes back")
    }

    @Test("point 18: the sheet asks the rule", .needsTheSources)
    func theSheetAsksTheOfflineRule() throws {
        let sheet = try source("Sources/Views/BookmarksSheet.swift")
        #expect(sheet.contains("BookmarkSheetState.offline("), "every error counts as offline")
        #expect(sheet.contains("BookmarkSheetState.offlineAfterDelete("), "the offline state sticks after a delete")
    }

    @Test("point 19: a stored speed of 1.1 or 0.8 selects its step", .needsTheSources)
    func aStoredSpeedSelectsItsStep() throws {
        let steps: [Double] = [0.8, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
        #expect(RateStep.nearest(Float(1.1), in: steps) == 1.1, "1.1 as a Float selects no step")
        #expect(RateStep.nearest(Float(0.8), in: steps) == 0.8)
        #expect(RateStep.nearest(Float(1.5), in: steps) == 1.5)
        #expect(try source("Sources/Views/SettingsView.swift").contains("RateStep.nearest("))
    }

    @Test("point 20: the artists tile keeps the list it opened when it changes the scope", .needsTheSources)
    func theArtistsTileKeepsItsDrill() throws {
        #expect(!SearchDrill.clearsOnScopeChange(drillCameWithChange: true), "the artists list is wiped right after it opened")
        #expect(SearchDrill.clearsOnScopeChange(drillCameWithChange: false))
        #expect(try source("Sources/Views/SearchScreen.swift").contains("SearchDrill.clearsOnScopeChange("))
    }

    @Test("point 21: a late genre page lands only in the scope that asked for it", .needsTheSources)
    func aLateGenrePageKeepsItsScope() throws {
        let search = try source("Sources/Views/SearchScreen.swift")
        let start = try #require(search.range(of: "SearchDoor.topShows("), "the genre load is gone")
        #expect(search[start.upperBound...].prefix(900).contains("AskedStill.current("),
                "a genre page lands in the drill of the scope chosen meanwhile")
    }

    @Test("point 22: a failed list of server libraries is no empty list", .needsTheSources)
    func aFailedListIsNoEmptyList() throws {
        #expect(ServerLibraryAnswer.of(fetched: nil) == .failed, "a failed fetch hides the offer to the server")
        #expect(ServerLibraryAnswer.of(fetched: []) == .listed([]))
        // The importer asks through the rule of its targets, and that rule
        // reads the answer by this one.
        #expect(try source("Sources/Providers/LibriVoxImporter.swift").contains("LibriVoxTargets.of("))
        #expect(LibriVoxTargets.of(serverAvailable: true, fetched: nil) == nil, "a failed fetch is no empty list")
    }

    @Test("point 23: the quick action of the last title stays while the title does not resolve yet", .needsTheSources)
    func theQuickActionStays() throws {
        #expect(QuickActionRule.step(lastPlayedId: "book-1", resolvable: false) == .keep, "the quick action is removed")
        #expect(QuickActionRule.step(lastPlayedId: "book-1", resolvable: true) == .set)
        #expect(QuickActionRule.step(lastPlayedId: nil, resolvable: false) == .clear)
        #expect(try source("Sources/Views/LibraryView.swift").contains("QuickActionRule.step("))
    }

    @Test("point 24: a cancelled national fetch is not logged as failed", .needsTheSources)
    func aCancelledFetchIsNoFailure() throws {
        let radio = try source("Sources/Views/Radio/RadioView.swift")
        let failed = try #require(radio.range(of: "RADIO national popular FAILED"), "the line is gone")
        #expect(radio[..<failed.lowerBound].suffix(300).contains("Task.isCancelled"),
                "a cancelled run is logged as a failure of both sources")
    }

    @Test("point 25: a kept sign-in that cannot be read yet waits for the unlock instead of asking to sign in", .needsTheSources)
    func anUnreadSignInWaits() throws {
        #expect(ShowAccessRemedy.waitsForUnlock(credentials: .unreadable), "an unreadable sign-in asks for a new one")
        #expect(!ShowAccessRemedy.waitsForUnlock(credentials: .absent))
        #expect(!ShowAccessRemedy.waitsForUnlock(credentials: .present))
        // The page hands the keychain's three answers to the remedy, which
        // asks `waitsForUnlock` itself.
        #expect(try source("Sources/Views/Podcasts/PodcastShowView.swift").contains("credentials: .of(PodcastFeedAuth.access("),
                "the show page reads the sign-in as present or absent only")
        #expect(ShowAccessRemedy.of(tokenAddress: false, credentials: .unreadable) == .waitForUnlock)
    }

    @Test("point 26: the Audiobookshelf page does not show the placeholder address as signed in", .needsTheSources)
    func theServerPageKnowsTheUnknown() throws {
        #expect(try source("Sources/Views/ABSSourceView.swift").contains("accessUnknown"),
                "the page shows example.invalid as the signed-in address")
    }

    @Test("point 27: the source navigation logs the kind of its target, never a feed address", .needsTheSources)
    func theTargetLogNamesNoAddress() throws {
        let target = PlayerSourceTarget.podcastShow(feedURL: "https://feeds.example/show?token=abc123")
        #expect(!target.logged.contains("abc123"), "the access of a feed stands in the log: \(target.logged)")
        for path in ["Sources/Views/PlayerSourceNavigation.swift", "Sources/Views/PlayerView.swift"] {
            #expect(try !source(path).contains("String(describing: target), privacy: .public"), "\(path) logs the whole target")
        }
    }

    @Test("point 28: an address is shown in one way: the component that leaves out the access", .needsTheSources)
    func oneWayToShowAnAddress() throws {
        #expect(try source("Sources/Views/RadioSourceView.swift").contains("ShownAddressText("),
                "the radio source page shows the raw stream address")
        for file in ProjectFileIntegrityTests.sourceFiles() where file.path.contains("/Sources/Views/") {
            let text = try SourceTree.text(file)
            #expect(!text.contains("Text(PodcastIdentity.shownFeedAddress("),
                    "\(file.lastPathComponent) shortens an address by itself instead of through the component")
        }
    }

    @Test("transcript: a stated length beyond the limit is refused before the body is read")
    func aLongTranscriptIsRefusedBefore() {
        #expect(PodcastTranscript.refusesBefore(contentLength: Int64(PodcastTranscript.maxBytes) + 1),
                "a transcript beyond the limit is downloaded whole before it is refused")
        #expect(!PodcastTranscript.refusesBefore(contentLength: 300_000))
        #expect(!PodcastTranscript.refusesBefore(contentLength: nil), "no stated length: the reading decides")
    }

    @Test("transcript: the reading stops at the limit, also without a stated length")
    func theReadingStopsAtTheLimit() {
        #expect(PodcastTranscript.stopsReading(received: PodcastTranscript.maxBytes + 1),
                "a body beyond the limit is read to its end")
        #expect(!PodcastTranscript.stopsReading(received: PodcastTranscript.maxBytes))
    }

    @Test("transcript: the fetch reads in chunks and asks both rules; the comment says what happens", .needsTheSources)
    func theFetchReadsInChunks() throws {
        let transcript = try source("Sources/Providers/PodcastTranscript.swift")
        #expect(transcript.contains("PodcastTranscript.refusesBefore(contentLength:"), "the stated length is not asked")
        #expect(transcript.contains("PodcastTranscript.stopsReading(received:"), "the reading is not stopped")
        #expect(!transcript.contains("A transcript beyond the limit is not read whole"),
                "the comment says the body is not read whole, but it is downloaded whole")
    }
}
#endif
