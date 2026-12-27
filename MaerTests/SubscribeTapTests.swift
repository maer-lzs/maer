// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A subscribe tap that subscribed nothing forgets nothing (`SubscribeTap`).
/// Before, the badge discarded the failure of both branches and then always
/// forgot the remembered episodes of the feed: a tap without a network left
/// the positions of episodes heard without a subscription without names.
@MainActor
struct SubscribeTapTests {
    private func show(feedURL: String) -> PodcastShow {
        PodcastShow(id: "tap-\(UUID().uuidString)", title: "Heard Show", author: "Host",
                    artworkURL: nil, description: nil, feedURL: feedURL,
                    episodes: [PodcastEpisode(guid: "rss:tap:\(UUID().uuidString)", title: "Ep",
                                              audioURL: "https://x.example/ep.mp3", pubDate: 1_700_000_000_000,
                                              duration: 1800, description: nil, imageURL: nil, chaptersURL: nil)])
    }

    /// A subscription stands and takes the show over; a tap that was set out
    /// or failed subscribed nothing.
    private func standing(_ tap: SubscribeTap) -> Bool { tap == .subscribed || tap == .heldOnServer }

    @Test("every answer of the two branches: only a standing subscription takes over the show")
    func onlyAStandingSubscriptionTakesTheShowOver() {
        #expect(SubscribeTap.local(.subscribed) == .subscribed)
        #expect(SubscribeTap.local(.subscribedUnchecked) == .subscribed)
        #expect(SubscribeTap.local(.onServer(title: "T")) == .heldOnServer)
        #expect(SubscribeTap.local(.setOut) == .setOut)
        #expect(!standing(SubscribeTap.local(.notSubscribed)), "a failed local subscribe takes the show over")
        #expect(SubscribeTap.server(failure: nil) == .subscribed)
        #expect(SubscribeTap.server(failure: "Feed: timeout") == .failed(sentence: "Feed: timeout"))
    }

    nonisolated enum Ending: CaseIterable, Sendable {
        case refused, handshake, certificate, offline, noHost, timedOut, cut, notFound, signIn

        var code: URLError.Code? {
            switch self {
            case .refused: .cannotConnectToHost
            case .handshake: .secureConnectionFailed
            case .certificate: .serverCertificateUntrusted
            case .offline: .notConnectedToInternet
            case .noHost: .cannotFindHost
            case .timedOut: .timedOut
            case .cut: .networkConnectionLost
            case .notFound, .signIn: nil
            }
        }
    }

    /// The whole way of an address someone typed: the request's own error,
    /// the door of the local subscriptions, the answer of the tap.
    @Test("an address typed with http whose server has no https says so, a wrong certificate is named, everything else keeps its sentence",
          .ownStores, arguments: Ending.allCases, ["http://", "https://", ""])
    func theReasonOfAFeedThatDidNotLoad(_ ending: Ending, typed: String) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: AppStorageKeys.store, isTheApp: false)
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        await subs.ensureLoaded()
        subs._testFeedFetcher = { url in
            await PodcastSubscriptions.fetchOutcome(feedURL: url) { _, _, _, _ in
                if let code = ending.code { throw URLError(code) }
                return (Data(), HTTPURLResponse(url: url, statusCode: ending == .signIn ? 401 : 404, httpVersion: nil, headerFields: nil))
            }
        }
        let tap = await SubscribeTap.subscribe(typed + "feeds.example.org/show.xml", read: {}, goesToServer: { _ in false },
                                               here: { await subs.subscribeUnlessOnServer(urlString: $0) }).tap
        let noHTTPS = String(localized: "This feed cannot be reached over an encrypted connection (no https), so Mär does not load it.")
        let certificate = String(localized: "Secure connection failed (certificate problem). Is HTTPS set up correctly on the server?")
        let expected = switch ending {
        case .refused, .handshake, .certificate: typed == "http://" ? noHTTPS : ending == .certificate ? certificate : ""
        default: ""
        }
        let said = String(describing: tap)
        #expect(!standing(tap))
        #expect(said.contains(noHTTPS) == (expected == noHTTPS) && said.contains(certificate) == (expected == certificate), "\(said)")
        if expected.isEmpty { #expect(tap == .failed(sentence: String(localized: "This podcast could not be loaded. Try again later."))) }
    }

    /// One of the person's own servers is asked over http as typed: its
    /// refusal says nothing of https.
    @Test("a refusal of an address asked over http does not blame https", .ownStores)
    func aRefusalOverHTTPIsNoReason() async throws {
        let feed = try #require(URL(string: "http://127.0.0.1/feed.xml"))
        let outcome = await PodcastSubscriptions.fetchOutcome(feedURL: feed) { _, _, _, _ in throw URLError(.cannotConnectToHost) }
        guard case .failed(.unreachable) = outcome else { Issue.record("\(outcome)"); return }
    }

    /// The tap's end on the remembered episodes, per answer: the browsed
    /// half and the kept rows stay unless a subscription stands, and a
    /// failure is said.
    @Test("a failed or set-out tap keeps the remembered episodes and says so, a subscription clears them", .ownStores,
          arguments: [SubscribeTap.failed(sentence: "This podcast could not be loaded. Try again later."), .alreadyHeld(sentence: "Held."),
                      .setOut, .subscribed, .heldOnServer])
    func aFailedTapKeepsTheHeardEpisodes(_ tap: SubscribeTap) async throws {
        let defaults = AppStorageKeys.store
        try await OwnPodcastStore.run { subs in
            let store = BrowsedEpisodes()
            let heard = show(feedURL: "https://x.example/feed")
            let guid = heard.episodes[0].guid
            store.remember(show: heard)
            store.keepListened(guid: guid, defaults: defaults)
            #expect(store.listened(guid: guid, defaults: defaults) != nil, "the precondition: heard and kept")

            PodcastSubscribeBadge.settle(tap, feedURL: heard.feedURL, browsed: store, defaults: defaults)

            let kept = store.listened(guid: guid, defaults: defaults) != nil
            let browsed = store.episode(guid: guid) != nil
            if standing(tap) {
                #expect(!kept && !browsed, "a standing subscription leaves the browsed halves: \(tap)")
            } else {
                #expect(kept, "a tap that subscribed nothing forgot the kept row: \(tap)")
                #expect(browsed, "a tap that subscribed nothing forgot the browsed episode: \(tap)")
            }
            switch tap {
            case .failed(let sentence), .notReached(let sentence):
                #expect(subs.tapFailureNotice == sentence && !subs.tapFailureAlreadyHeld, "the failure is not said")
            case .alreadyHeld(let sentence):
                #expect(subs.tapFailureNotice == sentence && subs.tapFailureAlreadyHeld,
                        "a followed show is not said under its own headline")
            case .setOut: #expect(subs.serverUnreadNotice, "the set-out tap is not said")
            case .subscribed, .heldOnServer:
                #expect(subs.tapFailureNotice == nil && !subs.serverUnreadNotice, "a subscription says a failure")
            }
        }
    }
}
#endif
