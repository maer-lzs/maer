// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Testing
import Foundation
@testable import Maer

/// "Back" puts the song it leaves in front of Up Next, so "next" plays it
/// again. That song is still one of the album, the list or the mix it came
/// from: the hop to it keeps the rest. A song a person put into Up Next is
/// none of it, and the hop to that one ends the rest.
@MainActor
struct MixAfterBackTests {
    /// How a collection starts: in its order, or mixed.
    enum Start: String, CaseIterable, CustomTestStringConvertible {
        case inOrder, mixed
        var testDescription: String { rawValue }
    }

    @MainActor
    private struct Walk {
        let coordinator: PlayerCoordinator
        /// The songs in the order this start plays them.
        let songs: [String]

        func press(forward: Bool, opens id: String) async throws {
            try #require(coordinator.viewModel?.handleTitleButton(forward: forward) == true, "the press says it did nothing")
            await eventually("\(forward ? "next" : "back") opens song \(songs.firstIndex(of: id).map { $0 + 1 } ?? 0)") {
                coordinator.viewModel != nil && !coordinator.isLoading && coordinator.activeItem?.id == id
            }
            // An order leaves Up Next at its first progress; the next press
            // comes after that.
            if forward { await eventually("the song that plays left Up Next") { !coordinator.orders.contains(id) } }
        }

        /// The song played to its end by itself.
        func ends(_ id: String, opens next: String) async throws {
            let ended = try #require(coordinator.viewModel?.onBookFinished)
            ended(id)
            await eventually("song \(songs.firstIndex(of: next).map { $0 + 1 } ?? 0) follows by itself") {
                coordinator.viewModel != nil && !coordinator.isLoading && coordinator.activeItem?.id == next
            }
            await eventually("the song that plays left Up Next") { !coordinator.orders.contains(next) }
        }

        func rest() -> [Int] { coordinator.context.ids.map { (songs.firstIndex(of: $0) ?? -1) + 1 } }
    }

    private func with(_ start: Start, _ body: (Walk) async throws -> Void) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let run = UUID().uuidString.prefix(8)
        let items = (1...4).map { TitleHost.item("sub:song:\(run)-\($0)") }
        let coordinator = host.coordinator()
        defer { coordinator.viewModel?.stop() }
        try await Reachability.$assumed.withValue(true) {
            switch start {
            case .inOrder: await coordinator.playInOrder(items: items, contextSource: "Album")
            case .mixed: await coordinator.shufflePlay(items: items, contextSource: "Album")
            }
            let songs = coordinator.context.whole
            try #require(Set(songs) == Set(items.map(\.id)) && coordinator.activeItem?.id == songs[0], "the precondition: the first of four plays")
            try await body(Walk(coordinator: coordinator, songs: songs))
        }
    }

    @Test("four songs, twice next, twice back, then next to the end: each comes once more in its order",
          .needsAudio, .ownStores, arguments: Start.allCases)
    func byHand(start: Start) async throws {
        try await with(start) { walk in
            let songs = walk.songs
            try await walk.press(forward: true, opens: songs[1])
            try await walk.press(forward: true, opens: songs[2])
            try await walk.press(forward: false, opens: songs[1])
            await eventually("the left song waits") { walk.coordinator.orders.ids == [songs[2]] }
            try await walk.press(forward: false, opens: songs[0])
            await eventually("both left songs wait") { walk.coordinator.orders.ids == [songs[1], songs[2]] }
            #expect(walk.rest() == [4])
            try await walk.press(forward: true, opens: songs[1])
            #expect(walk.rest() == [4], "the hop to the song left by back dropped the rest")
            try await walk.press(forward: true, opens: songs[2])
            #expect(walk.rest() == [4] && walk.coordinator.context.sourceTitle == "Album")
            #expect(walk.coordinator.context.whole == songs, "repeat no longer knows the list")
            try await walk.press(forward: true, opens: songs[3])
            #expect(walk.rest().isEmpty && walk.coordinator.orders.isEmpty)
        }
    }

    /// When the second press on back comes.
    enum Second: String, CaseIterable, CustomTestStringConvertible {
        /// Before the first one took the running song down.
        case atOnce
        /// While the song before starts.
        case whileItStarts
        var testDescription: String { rawValue }
    }

    @Test("back pressed twice quickly goes two songs back, and next plays both again in their order",
          .needsAudio, .ownStores, arguments: Second.allCases)
    func twiceQuickly(second: Second) async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs, coordinator = walk.coordinator
            try await walk.press(forward: true, opens: songs[1])
            try await walk.press(forward: true, opens: songs[2])
            // The first step waits before it takes the running song down.
            var (waits, goesOn) = (second == .atOnce, false)
            coordinator._testAfterNetworkQuestion = {
                if waits {
                    waits = false
                    await eventually("the second step is through") { goesOn }
                }
            }
            var pressed = false
            let hearing = coordinator.$viewModel.compactMap { $0 }.dropFirst().sink { model in
                if second == .whileItStarts, !pressed {
                    pressed = true
                    // In line behind the start that hands the player over.
                    Task { _ = model.handleTitleButton(forward: false) }
                }
            }
            defer { hearing.cancel() }
            #expect(coordinator.viewModel?.handleTitleButton(forward: false) == true)
            if second == .atOnce { #expect(coordinator.viewModel?.handleTitleButton(forward: false) == true) }
            await eventually("the first song plays") { coordinator.viewModel?.isPlaying == true && coordinator.activeItem?.id == songs[0] }
            goesOn = true
            await eventually("both songs passed wait") { coordinator.orders.ids == [songs[1], songs[2]] }
            #expect(coordinator.songsBefore.isEmpty, "back knows \(coordinator.songsBefore.map(\.id)) before the first song")
            #expect(walk.rest() == [4])
            for index in 1...3 {
                try await walk.press(forward: true, opens: songs[index])
                #expect(walk.rest() == (index < 3 ? [4] : []), "next to song \(index + 1) dropped the rest")
            }
        }
    }

    /// The title a person opens meanwhile is not on the way back.
    @Test("another title opened while the way back loads: back from it goes to the song left, and the list before it is whole",
          .needsAudio, .ownStores)
    func anotherTitleMeanwhile() async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs, coordinator = walk.coordinator
            try await walk.press(forward: true, opens: songs[1])
            let other = "sub:song:other-\(UUID().uuidString.prefix(8))"
            var (waits, goesOn) = (true, false)
            coordinator._testAfterNetworkQuestion = {
                if waits {
                    waits = false
                    await eventually("the other title is open") { goesOn }
                }
            }
            #expect(coordinator.viewModel?.handleTitleButton(forward: false) == true)
            await eventually("the way back is under way") { !waits }
            await coordinator.open(item: TitleHost.item(other))
            goesOn = true
            for _ in 0..<1_000 { await Task.yield() }
            #expect(coordinator.activeItem?.id == other)
            #expect(coordinator.songsBefore.map(\.id) == [songs[0], songs[1]], "back knows \(coordinator.songsBefore.map { songs.firstIndex(of: $0.id).map { $0 + 1 } ?? 0 })")
        }
    }

    @Test("next pressed while the way back still opens: it goes past that song, and back knows both songs before in their order",
          .needsAudio, .ownStores)
    func nextWhileTheWayBackOpens() async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs, coordinator = walk.coordinator
            try await walk.press(forward: true, opens: songs[1])
            var (waits, goesOn) = (true, false)
            coordinator._testAfterNetworkQuestion = {
                if waits {
                    waits = false
                    await eventually("the next song is open") { goesOn }
                }
            }
            #expect(coordinator.viewModel?.handleTitleButton(forward: false) == true)
            await eventually("the way back is under way") { !waits }
            try await walk.press(forward: true, opens: songs[2])
            goesOn = true
            for _ in 0..<1_000 { await Task.yield() }
            #expect(coordinator.activeItem?.id == songs[2], "the way back took the next song away")
            #expect(walk.rest() == [4] && coordinator.orders.isEmpty, "waiting: \(walk.rest()), \(coordinator.orders.ids)")
            #expect(coordinator.songsBefore.map(\.id) == [songs[0], songs[1]], "back knows \(coordinator.songsBefore.map { songs.firstIndex(of: $0.id).map { $0 + 1 } ?? 0 })")
        }
    }

    @Test("the same when the songs end by themselves", .needsAudio, .ownStores, arguments: Start.allCases)
    func byTheirEnd(start: Start) async throws {
        try await with(start) { walk in
            let songs = walk.songs
            try await walk.press(forward: true, opens: songs[1])
            try await walk.press(forward: true, opens: songs[2])
            try await walk.press(forward: false, opens: songs[1])
            await eventually("the left song waits") { walk.coordinator.orders.ids == [songs[2]] }
            try await walk.press(forward: false, opens: songs[0])
            await eventually("both left songs wait") { walk.coordinator.orders.ids == [songs[1], songs[2]] }
            try await walk.ends(songs[0], opens: songs[1])
            try await walk.ends(songs[1], opens: songs[2])
            #expect(walk.rest() == [4])
            try await walk.ends(songs[2], opens: songs[3])
        }
    }

    @Test("back from the last song: its hop back keeps the list for repeat", .needsAudio, .ownStores)
    func backFromTheLast() async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs
            for song in songs.dropFirst() { try await walk.press(forward: true, opens: song) }
            #expect(walk.rest().isEmpty, "the precondition: the rest has run out")
            try await walk.press(forward: false, opens: songs[2])
            await eventually("the left song waits") { walk.coordinator.orders.ids == [songs[3]] }
            try await walk.press(forward: true, opens: songs[3])
            #expect(walk.coordinator.context.whole == songs, "repeat no longer knows the list")
        }
    }

    @Test("a song the person put into Up Next ends the rest, also after back came to it again", .needsAudio, .ownStores)
    func anOrderEndsIt() async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs, order = "sub:song:order-\(UUID().uuidString.prefix(8))"
            walk.coordinator.orders.playLast(order)
            // Its own turn, by the end of the song before: the rest stays.
            try await walk.ends(songs[0], opens: order)
            #expect(walk.rest() == [2, 3, 4], "the precondition: an order that follows by itself keeps the rest")
            try await walk.press(forward: false, opens: songs[0])
            await eventually("the order waits again") { walk.coordinator.orders.ids == [order] }
            try await walk.press(forward: true, opens: order)
            #expect(walk.rest().isEmpty, "a song that is none of the list keeps its rest")
        }
    }

    @Test("a song of the list is one also when its album was drawn as one entry, or its id moved; another song is none")
    func whichSongsAreItsOwn() {
        let context = PlaybackContext()
        context.replace(ids: ["sub:album:x", "sub:song:d"], source: "Mix", whole: ["sub:song:a", "sub:album:x", "sub:song:d"])
        context.expand("sub:album:x", into: ["sub:song:b", "sub:song:c"])
        context.remove("sub:song:b")
        for id in ["sub:song:a", "sub:song:b", "sub:song:order"] { context.noteLeftByBack(id) }
        #expect(context.leftByBack == ["sub:song:a", "sub:song:b"])
        context.rekey { $0 == "sub:song:b" ? "sub:song:moved" : $0 }
        #expect(context.leftByBack == ["sub:song:a", "sub:song:moved"], "the move to the new ids lost a song")
        context.clear()
        #expect(context.leftByBack.isEmpty)
    }

    @Test("a song left by back is none of a collection started after it", .needsAudio, .ownStores)
    func anotherStartForgetsIt() async throws {
        try await with(.inOrder) { walk in
            let songs = walk.songs
            try await walk.press(forward: true, opens: songs[1])
            try await walk.press(forward: false, opens: songs[0])
            await eventually("the left song waits") { walk.coordinator.orders.ids == [songs[1]] }
            let others = (1...3).map { TitleHost.item("sub:song:other-\(UUID().uuidString.prefix(8))-\($0)") }
            await walk.coordinator.playInOrder(items: others, contextSource: "Other")
            #expect(walk.coordinator.context.ids == others.dropFirst().map(\.id), "the precondition: the other rest stands")
            try await walk.press(forward: true, opens: songs[1])
            #expect(walk.coordinator.context.isEmpty, "a song of another list keeps the rest of this one")
        }
    }
}
#endif
