// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What is downloaded is complete offline on its page, a failure speaks a
/// sentence and never a type name, and the playlist card says what is on
/// the device like every tile.
struct OfflineDetailTests {
    /// Comments out, whitespace runs squeezed to one space: the fences look
    /// for CALLS, and a formatter's line break must not tear them.
    private static func source(_ relative: String) throws -> String {
        try FetchAnswerTests.squeezedSource(relative)
    }

    // MARK: - The detail page

    @Test("detail page: what is downloaded shows at once, offline without a question to the network, without downloads offline a sentence of its own")
    func theStoreComesFirst() {
        #expect(DetailLoadPlan.decide(hasStored: true, isConnected: false) == .stored(refresh: false),
                "the downloaded playlist offline: its tracks, no request")
        #expect(DetailLoadPlan.decide(hasStored: true, isConnected: true) == .stored(refresh: true))
        #expect(DetailLoadPlan.decide(hasStored: false, isConnected: true) == .network)
        #expect(DetailLoadPlan.decide(hasStored: false, isConnected: false) == .offlineMissing,
                "flight mode is not a broken connection")
    }

    /// That the page asks the plan is held by the fence `everyDecisionIsAsked`.
    @Test("detail page: a failed refresh takes nothing away from what is stored, without a store it is the page's failure")
    func aFailedRefreshTakesNothingAway() {
        #expect(DetailLoadPlan.network.failureIsThePages)
        #expect(!DetailLoadPlan.stored(refresh: true).failureIsThePages, "a failed refresh replaces the stored tracks")
        #expect(!DetailLoadPlan.stored(refresh: false).failureIsThePages)
    }

    // MARK: - The sentence

    @Test("sentence: a server error names itself with its sentence, a type name never reaches a page")
    func noTypeNameInASentence() {
        struct OddFailure: Error {}
        let server = FreeCatalog.failureReason(SubsonicClient.SubsonicError.network, online: true)
        #expect(server == SubsonicClient.SubsonicError.network.errorDescription,
                "was \"SubsonicError\" in GT-8")
        #expect(server?.contains("SubsonicError") == false)
        let odd = FreeCatalog.failureReason(OddFailure(), online: true)
        #expect(odd != nil, "a real failure stays named")
        #expect(odd?.contains("OddFailure") == false)
        // A measured reason reaches the page as a sentence, its code the log.
        #expect(FreeCatalog.failureReason(APIError.http(503, "down"), online: true) == String(localized: "The source did not answer.") + " (503)")
        #expect(FreeCatalog.failureReason(CancellationError(), online: true) == nil)
    }

    // MARK: - The playlist card

    @Test("playlist card: playable offline as soon as something of it is here; downloaded only when everything is here")
    func theCardSaysWhatIsHere() {
        #expect(PlaylistPresentation.downloadState(downloaded: [true])
                == .init(anyHere: true, allHere: true), "the downloaded server list \"Fragile\"")
        #expect(PlaylistPresentation.downloadState(downloaded: [false])
                == .init(anyHere: false, allHere: false), "\"Bach\", not downloaded")
        #expect(PlaylistPresentation.downloadState(downloaded: [true, false])
                == .init(anyHere: true, allHere: false), "a Mär list with some entries here")
        #expect(PlaylistPresentation.downloadState(downloaded: [])
                == .init(anyHere: false, allHere: false), "an empty list plays nothing and is not downloaded")
    }

    /// That the card asks the scope of every tile, and holds no grip on the
    /// downloader itself, is held by the fences of the music area.
    @Test("playlist card: a server list must be here as one download, a Mär list by its entries")
    @MainActor func theCardNamesWhatMustBeHere() throws {
        let server = MusicPlaylist(id: "7", itemId: "sub:playlist:7", name: "Mix", songCount: 2, duration: nil, changedAt: nil)
        #expect(PlaylistCardSource.server(server, sourceLabel: nil).downloadIds == ["sub:playlist:7"])
        #expect(PlaylistCardSource.server(server, sourceLabel: "Navidrome").placeCapsule == "Navidrome", "the card does not say whose list it is")
        let store = MaerPlaylists(database: OwnDatabase.make())
        let list = store.create(name: "Unterwegs")
        _ = store.add(itemId: "sub:song:1", to: list.id)
        _ = store.add(itemId: "jam:1", to: list.id)
        let filled = try #require(store.playlist(id: list.id))
        #expect(PlaylistCardSource.device(filled).downloadIds == ["sub:song:1", "jam:1"])
    }

    // MARK: - A refresh takes nothing away

    @Test("sync: an empty answer replaces no stored detail with titles")
    func anEmptyRefreshKeepsTheStore() {
        #expect(!DetailLoadPlan.adopts(fetchedTrackCount: 0, storedTrackCount: 12),
                "the downloaded playlist whose server answers empty for a moment")
        #expect(DetailLoadPlan.adopts(fetchedTrackCount: 11, storedTrackCount: 12), "a real change is taken")
        #expect(DetailLoadPlan.adopts(fetchedTrackCount: 0, storedTrackCount: nil), "nothing stored: empty is the truth")
        #expect(DetailLoadPlan.adopts(fetchedTrackCount: 0, storedTrackCount: 0))
        #expect(DetailLoadPlan.adopts(fetchedTrackCount: 0, storedTrackCount: 1, emptiedHere: true),
                "the last title removed here comes back from the download")
        #expect(!DetailLoadPlan.adopts(fetchedTrackCount: 0, storedTrackCount: 12, emptiedHere: false))
    }

    @Test("a server names a playlist as empty only with a count of zero and nothing in the list")
    func onlyACountOfZeroNamesAnEmptyList() {
        #expect(DetailLoadPlan.namesNoTitles(count: 0, listed: 0, dropped: 0))
        #expect(!DetailLoadPlan.namesNoTitles(count: nil, listed: 0, dropped: 0), "a list without a count says nothing")
        #expect(!DetailLoadPlan.namesNoTitles(count: 12, listed: 0, dropped: 0), "a list that lost its titles counts as empty")
        #expect(!DetailLoadPlan.namesNoTitles(count: 0, listed: 0, dropped: 1), "titles without an id count as none")
        #expect(!DetailLoadPlan.namesNoTitles(count: 0, listed: 3, dropped: 0))
    }

    // MARK: - The log keeps its reason

    @Test("log: the reason in the log is the kind of error, never a translated sentence")
    func theLogKeepsTheKindOfFailure() {
        struct OddFailure: Error {}
        let server = SubsonicClient.SubsonicError.network
        #expect(FreeCatalog.logReason(server) == FailureReason.of(server))
        #expect(FreeCatalog.logReason(server) != server.errorDescription, "a translated sentence tells nothing in a log")
        #expect(FreeCatalog.failureReason(server, online: true) == server.errorDescription, "the page keeps its sentence")
        #expect(FreeCatalog.logReason(OddFailure()) == FailureReason.of(OddFailure()))
        // The measured forms stay in the log, and nothing failed stays nil.
        #expect(FreeCatalog.logReason(APIError.http(429, "slow down")) == "HTTP 429")
        #expect(FreeCatalog.logReason(URLError(.timedOut)) == "URLError \(URLError.Code.timedOut.rawValue)")
        #expect(FreeCatalog.logReason(CancellationError()) == nil)
        #expect(FreeCatalog.logReason(FetchHeldBack()) == nil)
    }

    @Test("log: a failed catalogue fetch hands back the log reason, never the page's sentence")
    func theOutcomeCarriesTheLogReason() {
        let server = SubsonicClient.SubsonicError.network
        #expect(CatalogLoadOutcome.reason(server) == FailureReason.of(server))
        #expect(CatalogLoadOutcome.reason(URLError(.timedOut)) == "URLError \(URLError.Code.timedOut.rawValue)")
        // The log reason names no cancellation; the outcome still says what it was.
        #expect(CatalogLoadOutcome.reason(CancellationError()) == FailureReason.of(CancellationError()))
    }
}
#endif
