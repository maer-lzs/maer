// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A title change keeps the mini player in place, and a title that does
/// not start ends no shuffle. Measured in the simulator: the bar left for
/// 0.3 to 1.2 s at every change, and one dead title ended a shuffle with
/// seven titles left and the bar with it.
@MainActor
struct TitleChangeHoldTests {

    private func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil),
                    addedAt: nil)
    }

    /// Runs the walk over a list where `dead` do not start.
    private func walk(_ ids: [String], dead: Set<String>, limit: Int = PlayerCoordinator.unstartedSkipLimit)
        async -> (opened: [String], left: [String], unstarted: [String]) {
        var opened: [String] = []
        var left: [String] = []
        let unstarted = await PlayerCoordinator.advance(
            from: item(ids[0]), limit: limit,
            open: { opened.append($0.id); return !dead.contains($0.id) },
            leave: { left.append($0) },
            after: { id in
                guard let i = ids.firstIndex(of: id), i + 1 < ids.count else { return nil }
                return self.item(ids[i + 1])
            })
        return (opened, left, unstarted)
    }

    @Test("a title that does not start is skipped, the next one starts")
    func aDeadTitleIsSkipped() async {
        let run = await walk(["B", "C", "D"], dead: ["B"])
        #expect(run.opened == ["B", "C"], "the walk opened \(run.opened)")
        #expect(run.left == ["B"] && run.unstarted == ["B"], "the dead title stays in the lists: \(run.left)")
    }

    @Test("at most three in a row, then the sequence ends")
    func threeInARowEnd() async {
        let run = await walk(["B", "C", "D", "E", "F"], dead: ["B", "C", "D", "E", "F"])
        #expect(run.opened == ["B", "C", "D"], "the walk opened \(run.opened)")
        #expect(run.unstarted.count == PlayerCoordinator.unstartedSkipLimit)
    }

    @Test("if nothing follows, the sequence ends after the one")
    func nothingFollows() async {
        let run = await walk(["B"], dead: ["B"])
        #expect(run.opened == ["B"] && run.unstarted == ["B"])
        let started = await walk(["B", "C"], dead: [])
        #expect(started.opened == ["B"] && started.left.isEmpty, "a title that starts leaves nothing")
    }

    @Test("Sound without a bar: a model plays and is not the session, or the session has no title")
    func soundWithoutBar() {
        #expect(!SoundWithoutBar.strays(isPlaying: true, isSession: true, hasTitle: true))
        #expect(SoundWithoutBar.strays(isPlaying: true, isSession: false, hasTitle: true))
        #expect(SoundWithoutBar.strays(isPlaying: true, isSession: true, hasTitle: false))
        #expect(!SoundWithoutBar.strays(isPlaying: false, isSession: false, hasTitle: false))
    }

    @Test("across the sequence every view keeps its session, also between two skipped titles")
    func theHoldSpansTheAdvance() {
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: true, loadError: "gone", holdsShown: true) == .held,
                "a skipped title's sentence drops the held session between two opens")
        #expect(PlayerScreenContent.of(hasSession: false, isLoading: false, loadError: nil, holdsShown: true) == .nothing)
    }

    /// The mini player and the big one read this one answer; that each of
    /// them asks it is held by `PlayerViewWiresFenceTests`.
    @Test("a title that ends hands over past one that does not start, and the player views hold across both", .ownStores)
    @MainActor
    func theMiniHoldsByTheSameRule() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let ended = "ended-\(UUID().uuidString)", dead = "dead-\(UUID().uuidString)", alive = "alive-\(UUID().uuidString)"
        defer { for id in [ended, dead, alive] { ListeningStore.clearBackup(id) } }
        host.refuses = [dead]
        host.holds = [alive]
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(ended), autoplay: false)
            coordinator.orders.playLast(dead)
            coordinator.orders.playLast(alive)
            coordinator.viewModel?.onBookFinished?(ended)
            await eventually("the title after the dead one is asked for") { host.asked.contains(alive) }
            #expect(host.asked.contains(dead), "the precondition: the walk met the dead title first")
            #expect(coordinator.screenContent(holdsShown: true) == .held, "a player view drops its session while the walk goes on")
            host.release(alive)
            await eventually("the walk ends at the living title") { coordinator.activeItem?.id == alive && coordinator.viewModel != nil }
            #expect(coordinator.screenContent(holdsShown: true) == .player)
        }
    }
}
#endif
