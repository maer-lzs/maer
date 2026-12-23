// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
import Synchronization
@testable import Maer

/// Only a tile that stays asks the network: the time counts from
/// the appearance, a tile that disappears before asks nothing, and
/// memory and disk answer without a delay.
struct TileDwellTests {
    /// A clock that stands until the case moves it, and says which moments
    /// were waited for.
    nonisolated final class HandPace: Sendable {
        private struct State {
            var waits: [ContinuousClock.Instant] = []
            var now: ContinuousClock.Instant
            var waiting: [AsyncStream<Void>.Continuation] = []
        }
        let start = ContinuousClock.now
        private let state: Mutex<State>
        init() { state = Mutex(State(now: start)) }

        /// How long after the appearance each stay ends, in the order asked.
        var waits: [Duration] { state.withLock { $0.waits.map { start.duration(to: $0) } } }

        func advance(to moment: Duration) {
            let waiting = state.withLock { state in
                state.now = start + moment
                return state.waiting
            }
            for one in waiting { one.yield() }
        }

        var pace: TileDwell.Pace {
            TileDwell.Pace(now: { self.state.withLock { $0.now } }, wait: { until in
                let moved = AsyncStream.makeStream(of: Void.self)
                self.state.withLock { $0.waits.append(until); $0.waiting.append(moved.continuation) }
                if self.state.withLock({ $0.now >= until }) { return }
                for await _ in moved.stream where self.state.withLock({ $0.now >= until }) { return }
                throw CancellationError()
            })
        }
    }

    /// Asks as a tile that leaves in the middle of its stay, then as one
    /// that stays, and holds that the network is asked once, after `stay`.
    private func hold(_ stay: Duration, asks: Count, _ question: @escaping @Sendable (String) async -> Void) async {
        let pace = HandPace()
        let leaving = Task { await TileDwell.standing(pace: pace.pace) { await question("gone") } }
        await eventually("the leaving tile stands") { pace.waits.count == 1 }
        leaving.cancel()
        await leaving.value
        #expect(asks.count == 0, "a tile that left asked the network")

        let staying = Task { await TileDwell.standing(pace: pace.pace) { await question("stays") } }
        await eventually("the staying tile stands") { pace.waits.count == 2 }
        #expect(pace.waits == [stay, stay], "the tile stands another time than its question has")
        #expect(asks.count == 0, "the tile asked before its stay")
        pace.advance(to: stay)
        await staying.value
        #expect(asks.count == 1)
    }

    @Test("Rule: 0.4 s for a cover from the network, 0.8 s for duration, metadata, image and logo; outside a tile nothing waits")
    func outsideAStayNothingWaits() async {
        #expect(TileDwell.cover == .milliseconds(400) && TileDwell.lookup == .milliseconds(800))
        // A wait in a cancelled task ends at once and says so: only a
        // question that does not wait at all is answered with yes here.
        func answer(asATile: Bool) async -> Bool {
            await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return asATile ? await TileDwell.standing { await TileDwell.stood(TileDwell.lookup) } : await TileDwell.stood(TileDwell.lookup)
            }.value
        }
        #expect(await answer(asATile: false), "a question outside a tile waited")
        #expect(await !answer(asATile: true), "the precondition: a wait shows")
    }

    /// The one case on the real clock: every other moves its own. Only a
    /// lower bound, so a loaded machine cannot turn it red.
    @Test("a tile of the app really waits its stay")
    func aTileWaitsOnTheRealClock() async {
        let began = ContinuousClock.now
        let stood = await TileDwell.standing { await TileDwell.stood(.milliseconds(50)) }
        #expect(stood)
        #expect(ContinuousClock.now - began >= .milliseconds(50), "a tile that flies past asks at once")
    }

    @Test("Tile: the time counts from the appearance, a second question of the same tile waits only the rest, a third nothing")
    func theStayCountsFromAppearance() async {
        let pace = HandPace()
        let tile = Task {
            await TileDwell.standing(pace: pace.pace) {
                let cover = await TileDwell.stood(TileDwell.cover)
                let lookup = await TileDwell.stood(TileDwell.lookup)
                let again = await TileDwell.stood(TileDwell.cover)
                return [cover, lookup, again]
            }
        }
        await eventually("the first question stands") { pace.waits.count == 1 }
        #expect(pace.waits == [.milliseconds(400)])
        pace.advance(to: .milliseconds(500))
        await eventually("the second question stands") { pace.waits.count == 2 }
        #expect(pace.waits.last == .milliseconds(800), "the second question starts its stay anew")
        pace.advance(to: .milliseconds(800))
        #expect(await tile.value == [true, true, true])
        #expect(pace.waits.count == 2, "a stay already stood waited again")
    }

    @Test("Tile: a duration tile that disappears before the time asks nothing; one that stays asks once after 0.8 s")
    func aRuntimeTileThatLeavesAsksNothing() async {
        let suite = "TileDwellTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let asks = Count()
        let service = ArchiveRuntimeService(
            wire: .init(files: { _ in asks.add(); return [(format: "VBR MP3", length: "300")] }), suiteName: suite)
        await Reachability.$assumed.withValue(true) {
            await hold(.milliseconds(800), asks: asks) { _ = await service.runtimeSeconds(identifier: $0) }
        }
        #expect(await service.runtimeSeconds(identifier: "stays") == 300)
        #expect(asks.count == 1, "the answer of the tile was not kept")
    }

    @Test("Tile: a feed image is not fetched for a tile that disappears; for one that stays, once")
    func aFeedImageTileThatLeavesAsksNothing() async {
        let suite = "TileDwellTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let asks = Count()
        let service = FeedArtworkService(suite: suite)
        await Reachability.$assumed.withValue(true) {
            await hold(.milliseconds(800), asks: asks) { name in
                _ = await service.artworkURL(feedURL: "https://feeds.example/\(name).xml", fetch: { _ in
                    asks.add()
                    throw URLError(.timedOut)
                })
            }
        }
    }

    @Test("Tile: a cover from the network is not fetched for a tile that disappears; for one that stays, after 0.4 s", .ownStores)
    func aCoverTileThatLeavesAsksNothing() async throws {
        // A 404 is absent for the cover door and asked once. A 503 would run
        // the door's retry ladder after the stay.
        let asks = Count()
        let server = try await LoopbackServer.start { _ in asks.add(); return .answer(.status(404)) }
        defer { server.stop(); AbsentCovers.dropSessionCopy() }
        AbsentCovers.dropSessionCopy()
        let run = UUID().uuidString
        await hold(.milliseconds(400), asks: asks) { name in
            _ = await Artwork.image(for: server.url("/\(name)-\(run).png"), thumbnail: 100)
        }
    }

    @Test("Flight: an answer held for the session comes without a stay from both metadata doors; one not held stays first and flies only after it")
    func aKeptAnswerWaitsNothing() async throws {
        let id = "tile-dwell-\(UUID().uuidString)", unknown = "tile-dwell-\(UUID().uuidString)"
        let answer = try JSONDecoder().decode(ArchiveOrgClient.MetadataResponse.self,
                                              from: Data(#"{"files":[],"metadata":{"title":"Kept"}}"#.utf8))
        _ = try await ArchiveOrgClient.metadataFlights.value(for: id) { (answer, 1) }
        _ = try await ArchiveOrgClient.metadataOnlyFlights.value(for: id) { (answer.metadata, 1) }

        let pace = HandPace()
        let full = try await TileDwell.standing(pace: pace.pace) { try await ArchiveOrgClient.metadata(identifier: id) }
        let head = try await TileDwell.standing(pace: pace.pace) { try await ArchiveOrgClient.metadataOnly(identifier: id) }
        #expect(full.metadata?.title?.joined == "Kept" && head?.title?.joined == "Kept")
        #expect(pace.waits.isEmpty, "a kept answer waited")
        await ArchiveOrgClient.forgetMetadata(identifier: id)

        let doors: [@Sendable () async throws -> Void] = [
            { _ = try await ArchiveOrgClient.metadata(identifier: unknown) },
            { _ = try await ArchiveOrgClient.metadataOnly(identifier: unknown) },
        ]
        for (index, door) in doors.enumerated() {
            let tile = Task { try await TileDwell.standing(pace: pace.pace) { try await door() } }
            await eventually("door \(index) stands") { pace.waits.count == index + 1 }
            #expect(pace.waits.last == .milliseconds(800))
            #expect(await !ArchiveOrgClient.metadataFlights.isFlying(unknown), "metadata flies before the stay")
            #expect(await !ArchiveOrgClient.metadataOnlyFlights.isFlying(unknown), "metadataOnly flies before the stay")
            tile.cancel()
            await #expect(throws: CancellationError.self) { try await tile.value }
        }
    }

    /// The places where a tile's question reaches the network: each stays
    /// first. Every site counts exactly; one fewer is a network site
    /// without a stay, and that must tear.
    nonisolated static let networkSites: [String: (count: Int, reason: String)] = [
        "Artwork.swift": (1, "the cover door, before the first network fetch"),
        "ImageCache.swift": (1, "the loaded picture of the radio tiles, before the fetch"),
        "ArchiveRuntimeService.swift": (1, "the runtime, before its flight"),
        "FreeCatalogClients.swift": (2, "metadata and metadataOnly, before their flights"),
        "FeedArtworkService.swift": (1, "the feed image, after the caches"),
        "ArtistPortraitService.swift": (1, "the portrait chain, after the caches"),
        "RadioLogoService.swift": (1, "the logo chain, after the caches"),
    ]

    /// The tiles that mark their questions. A tile that does not is a tile
    /// that asks while it flies past.
    nonisolated static let tileSites: [String: (count: Int, reason: String)] = [
        "CachedAsyncImage.swift": (1, "every thumbnail cell, the rows and tiles"),
        "FeedArtwork.swift": (2, "the feed image and the catalog runtime"),
        "BrowseRow.swift": (1, "the source tile of the Browse page, the feed images of its mosaic"),
        "MusicBrowseViews.swift": (1, "the artist portrait"),
        "RadioArtwork.swift": (1, "the station tile, not the hero"),
        "CatalogTrackCell.swift": (1, "the track row's metadata"),
        "PlayQueueView.swift": (1, "the queue row's metadata"),
    ]

    @Test("Fence: every network site of a tile question stays first, every tile marks its questions, both stocks only fall", .needsTheSources)
    func everyTileQuestionStandsFirst() throws {
        let network = StockDrift.findings(counts: try Self.sites(of: "TileDwell.stood("), stock: Self.networkSites.mapValues(\.count))
        #expect(network.isEmpty, "TileDwell.stood(: \(network)")
        let tiles = StockDrift.findings(counts: try Self.sites(of: "TileDwell.standing"), stock: Self.tileSites.mapValues(\.count))
        #expect(tiles.isEmpty, "TileDwell.standing: \(tiles)")
    }

    /// The sites of `token` per file, outside the type itself.
    private static func sites(of token: String) throws -> [String: Int] {
        var seen: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() where file.lastPathComponent != "TileDwell.swift" {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let sites = text.components(separatedBy: token).count - 1
            if sites > 0 { seen[file.lastPathComponent, default: 0] += sites }
        }
        return seen
    }

    nonisolated final class Count: Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }
}
