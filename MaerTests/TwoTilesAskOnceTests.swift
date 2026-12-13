// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// Two tiles of one feed or one station that appear before the first
/// answer ask the network once: the second waits for the first.
@Suite(.serialized)
struct TwoTilesAskOnceTests {
    /// A host that answers slowly and counts what it was asked.
    nonisolated final class SlowHost: Sendable {
        private let count = Mutex(0)
        let status: Int
        let body: Data
        init(status: Int, body: Data = Data()) {
            self.status = status
            self.body = body
        }
        var asked: Int { count.withLock { $0 } }
        func answer(_ request: URLRequest) async -> (Data, HTTPURLResponse?) {
            count.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(200))
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil))
        }
    }

    @Test("two tiles of one feed before the first answer fetch its head once")
    func twoTilesOfOneFeedFetchOnce() async {
        let suite = "feed-once-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let host = SlowHost(status: 200, body: Data("<rss><channel><title>x</title></channel></rss>".utf8))
        let service = FeedArtworkService(suite: suite)
        let feed = "https://example.org/feed-once-\(UUID().uuidString).xml"
        async let first = service.artworkURL(feedURL: feed, fetch: { await host.answer($0) })
        async let second = service.artworkURL(feedURL: feed, fetch: { await host.answer($0) })
        _ = await (first, second)
        #expect(host.asked == 1, "two tiles fetched the same head: \(host.asked)")
    }

    @Test("two tiles of one station before the first answer run its chain once") @MainActor
    func twoTilesOfOneStationRunOnce() async {
        let key = AppStorageKeys.radioLogoChainEnabled
        let was = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer {
            if let was { UserDefaults.standard.set(was, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        // One chain alone, to know what it asks.
        let alone = SlowHost(status: 404)
        let lone = RadioLogoService(wire: { await alone.answer($0) }, suite: "radio-once-a-\(UUID().uuidString)")
        _ = await lone.logoURL(stationID: "once-alone", name: "Zzzunknownwave", homepage: nil, stream: nil)
        #expect(alone.asked > 0, "the precondition: the chain reaches the host")

        let host = SlowHost(status: 404)
        let service = RadioLogoService(wire: { await host.answer($0) }, suite: "radio-once-b-\(UUID().uuidString)")
        async let first = service.logoURL(stationID: "once-pair", name: "Zzzunknownwave", homepage: nil, stream: nil)
        async let second = service.logoURL(stationID: "once-pair", name: "Zzzunknownwave", homepage: nil, stream: nil)
        _ = await (first, second)
        #expect(host.asked == alone.asked, "two tiles ran the chain twice: \(host.asked) against \(alone.asked)")
    }
}
#endif
