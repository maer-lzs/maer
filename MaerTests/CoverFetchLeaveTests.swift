// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The network path of every tile goes through one shared fetch per
/// address. A tile that left the screen leaves that fetch; the fetch is
/// cancelled only when no tile waits any more, so a visible tile never
/// gets the answer of one that left.
@MainActor
struct CoverFetchLeaveTests {
    private func url() -> URL { URL(string: "https://covers.example.invalid/leave-\(UUID().uuidString).jpg")! }

    /// A fetch that answers `absent` after `wait`, or `unanswered` when it
    /// is cancelled before.
    private func slow(_ wait: Duration) -> () async -> Artwork.Fetched {
        {
            do {
                try await Task.sleep(for: wait)
                return .absent
            } catch {
                return .unanswered
            }
        }
    }

    private func name(_ fetched: Artwork.Fetched) -> String {
        switch fetched {
        case .picture: return "picture"
        case .absent: return "absent"
        case .unanswered: return "unanswered"
        }
    }

    @Test("a tile that waits alone and leaves cancels the fetch", .timeLimit(.minutes(1)))
    func theOnlyTileThatLeavesCancelsTheFetch() async throws {
        let address = url()
        // Without a cancellation this fetch outlasts the limit of the case.
        let tile = Task { @MainActor in await CoverFetchCoalescer.fetch(address, work: slow(.seconds(3_600))) }
        // The tile has entered its flight, then it leaves.
        while CoverFetchCoalescer.waiting(for: address) < 1 { await Task.yield() }
        tile.cancel()
        let answer = await tile.value
        #expect(name(answer) == "unanswered", "the fetch ran on for a tile that left: \(name(answer))")
    }

    @Test("two tiles share the fetch, one leaves: the other gets the answer", .timeLimit(.minutes(1)))
    func aSharedFetchGoesOnWhileATileWaits() async throws {
        let address = url()
        // The fetch ends when the case says so, and says whether it was cancelled until then.
        let server = CoalescedFlightsTests.Stand()
        let work: @MainActor () async -> Artwork.Fetched = {
            await server.work()
            return Task.isCancelled ? .unanswered : .absent
        }
        let left = Task { @MainActor in await CoverFetchCoalescer.fetch(address, work: work) }
        // The first tile's flight stands, so the second joins it; then both wait on it.
        while CoverFetchCoalescer.waiting(for: address) < 1 { await Task.yield() }
        let visible = Task { @MainActor in await CoverFetchCoalescer.fetch(address, work: work) }
        while CoverFetchCoalescer.waiting(for: address) < 2 { await Task.yield() }
        left.cancel()
        while CoverFetchCoalescer.waiting(for: address) == 2 { await Task.yield() }
        await server.open()
        #expect(name(await visible.value) == "absent", "the visible tile got the answer of the one that left")
        _ = await left.value
    }
}
#endif
