// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A host that answers every question with the one status it was given,
/// and counts how often it was asked, so a leg of a witness cannot pass
/// by never reaching the host.
actor StatusHost {
    let status: Int
    let body: Data
    private(set) var asked = 0
    init(status: Int, body: Data = Data()) {
        self.status = status
        self.body = body
    }
    func answer(_ request: URLRequest) -> (Data, HTTPURLResponse?) {
        asked += 1
        return (body, HTTPURLResponse(url: request.url!, statusCode: status,
                                      httpVersion: nil, headerFields: nil))
    }
}

/// The one rule that turns a non-2xx status into a meaning, at its edges.
/// Every caller that books or words a refusal reads this, so a wrong edge
/// here is a wrong edge everywhere; that is the point of having one.
struct StatusMeaningTests {
    @Test("401 and 403 are a sign-in, 404 and 410 an absence, 429 a pause, the rest the server")
    func theEdges() {
        #expect(StatusMeaning.from(status: 401) == .signIn)
        #expect(StatusMeaning.from(status: 403) == .signIn)
        #expect(StatusMeaning.from(status: 404) == .notFound)
        #expect(StatusMeaning.from(status: 410) == .notFound)
        #expect(StatusMeaning.from(status: 429) == .throttled)
        for other in [400, 402, 408, 418, 500, 502, 503, 504] {
            #expect(StatusMeaning.from(status: other) == .server, "\(other) is the server's problem")
        }
    }

    @Test("only an absence may be written down as a clean no")
    func onlyAbsenceIsBookable() {
        #expect(StatusMeaning.notFound.isAbsence)
        #expect(!StatusMeaning.signIn.isAbsence)
        #expect(!StatusMeaning.throttled.isAbsence)
        #expect(!StatusMeaning.server.isAbsence)
    }

    /// The feed's reading keeps its three reasons; a pause after the ladder
    /// is a server answer there, with the number beside it.
    @Test("the feed adoption reads the shared meaning, a pause as a server answer")
    func theFeedReading() {
        #expect(FeedAdoptionPending.Reason(.signIn) == .signIn)
        #expect(FeedAdoptionPending.Reason(.notFound) == .notFound)
        #expect(FeedAdoptionPending.Reason(.throttled) == .server)
        #expect(FeedAdoptionPending.Reason(.server) == .server)
        #expect(FeedAdoptionPending.Reason.from(status: 429) == .server)
        #expect(FeedAdoptionPending.Reason.from(status: 403) == .signIn)
    }

    /// The gpodder client words a refusal that survived its login retry
    /// and keeps the number for everything else.
    @Test("gpodder: a refusal has its own sentence, every other answer keeps its number")
    func theGpodderSentence() {
        // The number from the one place, behind the sentence.
        let refused = ErrorSentence.of(GPodderError.signIn(401))
        #expect(refused.hasSuffix(" (401)"))
        #expect(refused != ErrorSentence.of(GPodderError.status(401)))
        #expect(ErrorSentence.of(GPodderError.status(503)).hasSuffix(" (503)"))
    }
}

/// The feed artwork over the carrier: the whole way from the request to
/// the store, against a host that answers with one status. A clean no is
/// booked for seven days; a refusal, a pause and a server error book
/// nothing, so the next appearance asks again.
struct FeedArtworkRefusalTests {
    @Test("over the carrier: 404 and an image-less head book a no, 429 and 500 book nothing", .ownStores,
          arguments: [(200, true), (404, true), (429, false), (500, false)])
    @MainActor func aRefusalLeavesNoNegativeMemo(status: Int, booked: Bool) async throws {
        let own = try #require(OwnStores.current)
        let host = StatusHost(status: status, body: Data("<rss><channel><title>x</title></channel></rss>".utf8))
        let service = FeedArtworkService(suite: own.suite)
        let feed = "https://example.org/feed-\(status).xml"
        #expect(await service.artworkURL(feedURL: feed, fetch: { await host.answer($0) }) == nil)
        #expect(await host.asked == 1, "the service must have asked the host")
        // The store lists its entries without the namespace prefix, under
        // the key of the address.
        let entries = Artwork.Memo.entries(prefix: "feed|", defaults: own.reopened)
        #expect(entries.keys.sorted() == (booked ? [PodcastIdentity.feedKey(feed)] : []),
                booked ? "a clean no is not booked" : "a failure leaves a negative memo")
    }

    @Test("a picture not looked up while its source is off is asked nowhere", .ownStores)
    @MainActor func aSwitchedOffSourceIsNotAsked() async throws {
        let own = try #require(OwnStores.current)
        AppStorageKeys.set(false, for: ExternalSources.feedArtwork.storageKey)
        let host = StatusHost(status: 404)
        let service = FeedArtworkService(suite: own.suite)
        #expect(await service.artworkURL(feedURL: "https://example.org/feed-off.xml", fetch: { await host.answer($0) }) == nil)
        #expect(await host.asked == 0, "a source that is off was asked")
    }
}
#endif
