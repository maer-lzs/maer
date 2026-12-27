// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing) && DEBUG
import Foundation
import Testing
@testable import Maer

/// All episodes of a show marked as played while one of them is in the
/// player: what follows it is none of those the same act marks. One of them
/// would open, begin again and take its mark back.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct MarkAllPlayedTests {
    @Test("a whole show marked as played opens none of its episodes, wherever the one in the player stands in the list", arguments: [0, 1])
    func theRunningEpisodeOpensNoneOfTheMarked(place: Int) {
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        // The app's own player is the one the marks ask. Nothing waits in
        // this case, so no other one sees what it holds meanwhile.
        let player = AppSession.shared.playerCoordinator
        let (known, isOnline) = (player.known, player.isOnline)
        let context = (ids: player.context.ids, source: player.context.sourceTitle, whole: player.context.whole)
        let run = UUID().uuidString
        let items = (0..<2).map { TitleHost.item("rss:mark-all-\(run):\($0)") }
        let running = items[place], other = items[1 - place]
        player.known = { id in items.first { $0.id == id } ?? known(id) }
        player.isOnline = { true }
        player.context.replace(ids: [], source: nil, whole: [])
        player.orders.playLast(other.id)
        player._seedActivePlayerForUITest(item: running, detail: LibraryItemDetail(id: running.id, media: LibraryItemMedia(
            metadata: nil, duration: 60, chapters: nil, tracks: nil), userMediaProgress: nil),
            chapters: [], currentChapterIndex: 0, isFallback: false)
        defer {
            player.orders.remove(other.id)
            player.markPlayedAndAdvance(itemId: running.id)
            player.context.replace(ids: context.ids, source: context.source, whole: context.whole)
            (player.known, player.isOnline) = (known, isOnline)
        }
        // An open that follows after all is refused: the case has no network.
        Reachability.$assumed.withValue(false) { podcastSetAllPlayed(items, true) }
        #expect(player.activeItem == nil, "an episode marked in the same act follows")
        #expect(items.allSatisfy { podcastPlayState(for: $0) == .played }, "an episode is not marked")
    }
}
#endif
