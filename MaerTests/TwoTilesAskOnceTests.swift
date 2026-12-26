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
    /// A host that counts what it was asked and answers once it is opened.
    nonisolated final class HeldHost: Sendable {
        private let count = Mutex(0)
        private let gate = AsyncStream.makeStream(of: Void.self)
        let status: Int
        let body: Data
        init(status: Int, body: Data = Data()) {
            self.status = status
            self.body = body
        }
        var asked: Int { count.withLock { $0 } }
        func open() { gate.continuation.finish() }
        func answer(_ request: URLRequest) async -> (Data, HTTPURLResponse?) {
            count.withLock { $0 += 1 }
            for await _ in gate.stream { break }
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil))
        }
    }

    /// Two tiles ask the same question; the host answers only once the first
    /// question stands at it and the second had its turns. A second question
    /// that came later still finds the kept answer: slow machines cannot
    /// turn this red.
    private func ask(twice question: @escaping @Sendable () async -> Void, at host: HeldHost) async {
        let first = Task { await question() }
        await eventually("the first tile stands at the host") { host.asked == 1 }
        let begun = TileDwellTests.Count()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { begun.add(); await question() }
            await eventually("the second tile asks") { begun.count == 1 }
            for _ in 0..<100 { await Task.yield() }
            host.open()
        }
        await first.value
    }

    @Test("two tiles of one feed before the first answer fetch its head once", .ownStores)
    func twoTilesOfOneFeedFetchOnce() async {
        let suite = "feed-once-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let host = HeldHost(status: 200, body: Data("<rss><channel><title>x</title></channel></rss>".utf8))
        let service = FeedArtworkService(suite: suite)
        let feed = "https://example.org/feed-once-\(UUID().uuidString).xml"
        await Reachability.$assumed.withValue(true) {
            await ask(twice: { _ = await service.artworkURL(feedURL: feed, fetch: { await host.answer($0) }) }, at: host)
        }
        #expect(host.asked == 1, "two tiles fetched the same head: \(host.asked)")
    }

    @Test("the head of a feed ends the reading, also where the server sends the whole feed", .ownStores, .timeLimit(.minutes(1)))
    func aWholeFeedIsNotRead() async throws {
        let feed = Data(repeating: 0x20, count: 2_000_000)
        let server = try await LoopbackServer.start { _ in .answer(.init(body: feed)) }
        defer { server.stop() }
        let (data, response) = try await FeedArtworkService.head(URLRequest(url: server.url("/feed.xml")))
        #expect(response?.statusCode == 200)
        #expect(data.count >= FeedArtworkLookup.headByteCount && data.count < feed.count, "read \(data.count) bytes")
    }

    @Test("two tiles of one station before the first answer run its chain once", .ownStores)
    func twoTilesOfOneStationRunOnce() async {
        let suites = ["radio-once-a-\(UUID().uuidString)", "radio-once-b-\(UUID().uuidString)"]
        defer { for suite in suites { UserDefaults().removePersistentDomain(forName: suite) } }
        await Reachability.$assumed.withValue(true) {
            // One chain alone, to know what it asks.
            let alone = HeldHost(status: 404)
            alone.open()
            let lone = RadioLogoService(wire: { await alone.answer($0) }, suite: suites[0])
            _ = await lone.logoURL(stationID: "once-alone", name: "Zzzunknownwave", homepage: nil, stream: nil)
            #expect(alone.asked > 0, "the precondition: the chain reaches the host")

            let host = HeldHost(status: 404)
            let service = RadioLogoService(wire: { await host.answer($0) }, suite: suites[1])
            await ask(twice: { _ = await service.logoURL(stationID: "once-pair", name: "Zzzunknownwave", homepage: nil, stream: nil) }, at: host)
            #expect(host.asked == alone.asked, "two tiles ran the chain twice: \(host.asked) against \(alone.asked)")
        }
    }
}
#endif
