// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import MediaPlayer
import Testing
@testable import Maer

/// Repeat, music only: off, the list, one song. A tap goes round; the state
/// stays until someone changes it and belongs to this device. At a song's
/// natural end one song plays it again; with the list, what was started
/// begins again once nothing else follows. The orders of Up Next play
/// before the list starts again, a skip goes on to the next song.
@MainActor
@Suite(.serialized)
struct RepeatModeTests {
    @Test("a tap goes off, list, song, off; an unknown stored value is off")
    func cycle() {
        #expect(RepeatMode.off.next == .all)
        #expect(RepeatMode.all.next == .one)
        #expect(RepeatMode.one.next == .off)
        #expect(RepeatMode.stored(nil) == .off)
        #expect(RepeatMode.stored("one") == .one)
        #expect(RepeatMode.stored("sometimes") == .off)
    }

    @Test("the step at a title's end: the same song, the list again, or the usual way on")
    func steps() {
        func step(_ mode: RepeatMode, music: Bool = true, natural: Bool = true, found: Bool = false, whole: Int = 3) -> RepeatRule.Step {
            RepeatRule.step(mode: mode, isMusic: music, natural: natural, cascadeFound: found, wholeCount: whole)
        }
        #expect(step(.one) == .same)
        #expect(step(.one, found: true) == .same, "one song plays again before the orders")
        #expect(step(.one, natural: false) == .cascade, "a skip goes on")
        #expect(step(.one, music: false) == .cascade, "an audiobook never repeats")
        #expect(step(.all) == .restart, "nothing follows: the list again")
        #expect(step(.all, found: true) == .cascade, "orders and the rest play first")
        #expect(step(.all, whole: 0) == .cascade, "nothing was started as a list")
        #expect(step(.all, music: false) == .cascade)
        #expect(step(.off) == .cascade)
    }

    @Test("the context keeps the whole list a start handed over, beside its rest; a single start forgets it")
    func contextKeepsTheWholeList() {
        let context = PlaybackContext()
        context.replace(ids: ["sub:song:2", "sub:song:3"], source: "Album", whole: ["sub:song:1", "sub:song:2", "sub:song:3"])
        #expect(context.whole == ["sub:song:1", "sub:song:2", "sub:song:3"])
        #expect(context.ids == ["sub:song:2", "sub:song:3"])
        context.clear()
        #expect(context.whole.isEmpty)
    }

    @Test("a stored context of a build without the whole list still reads")
    func oldStoredContextReads() throws {
        let old = Data(#"{"version":1,"sourceTitle":"Album","ids":["sub:song:2"]}"#.utf8)
        let stored = try JSONDecoder().decode(PlaybackContext.Stored.self, from: old)
        #expect(stored.ids == ["sub:song:2"])
        #expect(stored.whole == nil)
    }

    private static func song(_ id: String) -> Maer.LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 200, chapters: nil, tracks: nil), addedAt: nil)
    }

    @Test("the coordinator names and plays what repeat says: the same song, then the list from its start", .ownStores)
    func coordinatorFollowsRepeat() {
        let coordinator = CoordinatorRig.make(provider: RSSProvider.shared)
        let context = coordinator.context
        coordinator.known = { Self.song($0) }
        let run = "repeat-\(UUID().uuidString.prefix(6))"
        let first = "sub:song:\(run)-1", second = "sub:song:\(run)-2"
        context.replace(ids: [], source: "Album", whole: [first, second])

        AppStorageKeys.musicRepeatModeValue = .one
        #expect(coordinator.resolveAdvance(after: second)?.id == second, "one song: the same again")
        #expect(coordinator.resolveAdvance(after: second, natural: false)?.id != second, "a skip goes on")
        AppStorageKeys.musicRepeatModeValue = .all
        #expect(coordinator.resolveAdvance(after: second)?.id == first, "the list from its start")
        AppStorageKeys.musicRepeatModeValue = .off
        #expect(coordinator.resolveAdvance(after: second) == nil, "off: the end")
    }

    @Test("a live stream has no end: the player names no title after it, whatever waits", .ownStores, arguments: [true, false])
    func aStreamHasNoNext(live: Bool) {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator.known = { Self.song($0) }
        coordinator.isOnline = { true }
        let id = live ? "radio:rb:\(UUID().uuidString)" : "rss:feed:\(UUID().uuidString)"
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        defer { coordinator.viewModel?.stop() }
        coordinator.orders.playLast("rss:feed:waiting")
        #expect((coordinator.upNextPreview() == nil) == live, "after \(id): \(coordinator.upNextPreview()?.id ?? "nothing")")
    }

    @Test("the repeat holds over Up Next an earlier run left in the app's store", .ownStores)
    func repeatOverALeftoverQueue() async {
        await Leftover.queue { coordinatorFollowsRepeat() }
    }

    /// The system's repeat button, the car's too, keeps no state of its own:
    /// it reads the command's.
    @Test("a chosen repeat reaches the system's command, whose state the car's button shows", .ownStores)
    func theSystemHearsTheRepeat() {
        let command = MPRemoteCommandCenter.shared().changeRepeatModeCommand
        let before = command.currentRepeatType
        defer { command.currentRepeatType = before }
        for mode in [RepeatMode.one, .all, .off] {
            PlayerViewModel.setRepeat(mode)
            #expect(command.currentRepeatType == PlayerViewModel.repeatType(mode), "the system shows another repeat than \(mode)")
            #expect(AppStorageKeys.musicRepeatModeValue == mode, "the choice is not kept")
        }
        #expect(Set([RepeatMode.one, .all, .off].map { PlayerViewModel.repeatType($0).rawValue }).count == 3, "two choices share one state")
    }
}
#endif
