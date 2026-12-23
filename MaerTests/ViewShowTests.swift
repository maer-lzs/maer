// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Views that show the wrong thing or hand it out. The decisions stand in
/// pure rules; that the views ask them is held by `SurfaceRuleCallersFenceTests` in
/// `tools/fences`.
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

    @Test("point 18: the bookmarks sheet is offline only without an answer, and a delete the server took ends it")
    func offlineIsNoAnswer() {
        #expect(BookmarkSheetState.offline(status: nil), "the precondition: no answer is offline")
        #expect(!BookmarkSheetState.offline(status: 500), "a server that answered counts as offline")
        #expect(!BookmarkSheetState.offlineAfterDelete(succeeded: true, wasOffline: true),
                "a delete the server took leaves the sheet offline, and the deleted row comes back")
    }

    @Test("point 19: a stored speed of 1.1 or 0.8 selects its step")
    func aStoredSpeedSelectsItsStep() {
        let steps: [Double] = [0.8, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
        #expect(RateStep.nearest(Float(1.1), in: steps) == 1.1, "1.1 as a Float selects no step")
        #expect(RateStep.nearest(Float(0.8), in: steps) == 0.8)
        #expect(RateStep.nearest(Float(1.5), in: steps) == 1.5)
    }

    @Test("point 20: the artists tile keeps the list it opened when it changes the scope")
    func theArtistsTileKeepsItsDrill() {
        #expect(!SearchDrill.clearsOnScopeChange(drillCameWithChange: true), "the artists list is wiped right after it opened")
        #expect(SearchDrill.clearsOnScopeChange(drillCameWithChange: false))
    }

    @Test("point 22: a failed list of server libraries is no empty list")
    func aFailedListIsNoEmptyList() {
        #expect(ServerLibraryAnswer.of(fetched: nil) == .failed, "a failed fetch hides the offer to the server")
        #expect(ServerLibraryAnswer.of(fetched: []) == .listed([]))
        // The importer asks through the rule of its targets, and that rule
        // reads the answer by this one.
        #expect(LibriVoxTargets.of(serverAvailable: true, fetched: nil) == nil, "a failed fetch is no empty list")
    }

    @Test("point 23: the quick action of the last title stays while the title does not resolve yet")
    func theQuickActionStays() {
        #expect(QuickActionRule.step(lastPlayedId: "book-1", resolvable: false) == .keep, "the quick action is removed")
        #expect(QuickActionRule.step(lastPlayedId: "book-1", resolvable: true) == .set)
        #expect(QuickActionRule.step(lastPlayedId: nil, resolvable: false) == .clear)
    }

    /// The run is cancelled before it begins, so both fetches end at once
    /// and nothing is asked outside. The code is no country, so the line
    /// can only be this run's.
    @Test("point 24: a cancelled national fetch is no answer and is not logged as failed")
    @MainActor
    func aCancelledFetchIsNoFailure() async throws {
        let since = Date()
        let run = Task { await RadioView.nationalPopular("QZ") }
        run.cancel()
        let answer = await run.value
        #expect(answer.failed && answer.stations.isEmpty && answer.code == nil, "a cancelled run counts as an answer")
        let said = try AppLogLines.library(since: since, prefix: "RADIO national popular FAILED for QZ")
        #expect(said.isEmpty, "a cancelled run is logged as a failure of both sources")
    }

    @Test("point 25: a kept sign-in that cannot be read yet waits for the unlock instead of asking to sign in")
    func anUnreadSignInWaits() {
        #expect(ShowAccessRemedy.waitsForUnlock(credentials: .unreadable), "an unreadable sign-in asks for a new one")
        #expect(!ShowAccessRemedy.waitsForUnlock(credentials: .absent))
        #expect(!ShowAccessRemedy.waitsForUnlock(credentials: .present))
        // The page hands the keychain's three answers to the remedy, which
        // asks `waitsForUnlock` itself.
        #expect(ShowAccessRemedy.of(tokenAddress: false, credentials: .unreadable) == .waitForUnlock)
    }

    /// That the lines of the navigation write this form is held by
    /// `SourceTargetLogFenceTests` in `tools/fences`.
    @Test("point 27: the source navigation logs the kind of its target, never a feed address")
    func theTargetLogNamesNoAddress() {
        let target = PlayerSourceTarget.podcastShow(feedURL: "https://anna:geheim@feeds.example/show?token=abc123")
        for secret in ["abc123", "geheim", "anna"] {
            #expect(!target.logged.contains(secret), "the access of a feed stands in the log: \(target.logged)")
        }
        #expect(!target.logged.isEmpty)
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

    /// The chunks of a body, counted as they are taken.
    private actor Body {
        private(set) var taken = 0
        func next(of count: Int, size: Int) -> Data? {
            guard taken < count else { return nil }
            taken += 1
            return Data(count: size)
        }
    }

    @Test("transcript: the fetch takes nothing of a body whose stated length is beyond the limit, and stops within one that never says")
    @MainActor
    func theFetchReadsInChunks() async throws {
        let half = PodcastTranscript.maxBytes / 2
        for (stated, taken) in [(PodcastTranscript.maxBytes + 1, 0), (nil, 3)] as [(Int?, Int)] {
            let url = "https://feeds.example/long-\(UUID().uuidString).vtt"
            let remote = try #require(URL(string: url))
            let body = Body()
            let service = PodcastTranscriptService()
            service.read = { _ in
                let head = HTTPURLResponse(url: remote, statusCode: 200, httpVersion: nil,
                                           headerFields: stated.map { ["Content-Length": String($0)] })
                return (head, AsyncThrowingStream(unfolding: { await body.next(of: 40, size: half) }))
            }
            #expect(await service.transcript(for: url) == nil)
            let read = await body.taken
            #expect(read == taken, "stated \(stated ?? -1): \(read) of 40 chunks were taken")
        }
    }
}
#endif
