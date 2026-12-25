// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// "Next" pressed twice in a row: an entry of Up Next stays in its list until
/// it sounds, and the second press goes past it, not to it again.
@MainActor
@Suite(.ownStores)
struct QuickNextTests {
    /// Where the song waits that the second press goes past.
    nonisolated enum List: CaseIterable, Sendable { case upNext, album }

    private func with(_ list: List, _ waiting: Int, _ body: (PlayerCoordinator, [String]) async throws -> Void) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let run = UUID().uuidString.prefix(8)
        let songs = (0...waiting).map { "sub:song:\(run)-\($0)" }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        try await Reachability.$assumed.withValue(true) {
            switch list {
            case .upNext:
                await coordinator.open(item: TitleHost.item(songs[0]))
                for song in songs.dropFirst() { coordinator.orders.playLast(song) }
            case .album:
                await coordinator.playInOrder(items: songs.map { TitleHost.item($0) }, contextSource: "Album")
            }
            try #require(coordinator.activeItem?.id == songs[0], "the precondition: the first song plays")
            try await body(coordinator, songs)
        }
    }

    private func stands(_ coordinator: PlayerCoordinator, at id: String) async {
        await eventually("the song asked for stands") {
            coordinator.viewModel != nil && !coordinator.isLoading && coordinator.activeItem?.id == id
        }
    }

    @Test("two presses at once go to the second song that waits, and the one passed does not come after it",
          .needsAudio, arguments: List.allCases)
    func twoPressesAtOnce(list: List) async throws {
        try await with(list, 3) { coordinator, songs in
            let playing = try #require(coordinator.viewModel)
            #expect(playing.handleTitleButton(forward: true) && playing.handleTitleButton(forward: true))
            await stands(coordinator, at: songs[2])
            await eventually("the song that plays left its list") { !coordinator.orders.contains(songs[2]) }
            #expect(coordinator.orders.ids + coordinator.context.ids == [songs[3]])
        }
    }

    @Test("a press before the opened entry sounds goes past it", .needsAudio)
    func beforeItSounds() async throws {
        try await with(.upNext, 3) { coordinator, songs in
            await coordinator.open(item: TitleHost.item(songs[1]))
            // Nothing ran since the open, so the entry has not sounded yet.
            try #require(coordinator.orders.contains(songs[1]), "the precondition: the entry still waits for its first sound")
            #expect(coordinator.viewModel?.handleTitleButton(forward: true) == true)
            await stands(coordinator, at: songs[2])
            #expect(!coordinator.orders.contains(songs[1]), "the entry passed comes again")
        }
    }

    @Test("an entry left for another title before it sounded is the next one, not passed", .needsAudio)
    func leftForAnother() async throws {
        try await with(.upNext, 2) { coordinator, songs in
            await coordinator.open(item: TitleHost.item(songs[1]))
            try #require(coordinator.orders.contains(songs[1]), "the precondition: the entry still waits for its first sound")
            await coordinator.open(item: TitleHost.item(songs[0]))
            #expect(coordinator.viewModel?.handleTitleButton(forward: true) == true)
            await stands(coordinator, at: songs[1])
            await eventually("the song that plays left its list") { coordinator.orders.ids == [songs[2]] }
        }
    }

    @Test("an entry that opens stays in Up Next when nothing follows it", .needsAudio)
    func nothingFollows() async throws {
        try await with(.upNext, 1) { coordinator, songs in
            await coordinator.open(item: TitleHost.item(songs[1]))
            try #require(coordinator.orders.contains(songs[1]), "the precondition: the entry still waits for its first sound")
            _ = coordinator.viewModel?.handleTitleButton(forward: true)
            #expect(coordinator.orders.contains(songs[1]), "an entry that did not sound yet left its list")
            #expect(coordinator.activeItem?.id == songs[1])
        }
    }
}
#endif
