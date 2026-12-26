// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// "Don't show under Continue" on an episode: it leaves Start and the
/// podcast tab, wherever its newest stand comes from, and returns on both
/// once it was heard again.
@MainActor
struct HideEpisodeTests {
    private static let now = 1_800_000_000_000.0

    private static func stands(_ id: String, _ ms: Double?) -> [String: BookProgress] {
        ms.map { [id: BookProgress(fraction: 0.3, isFinished: false, lastUpdate: $0)] } ?? [:]
    }

    /// Where the episode stands: on Start, in the podcast tab.
    private static func shown(_ id: String, _ stands: [String: BookProgress]) -> [Bool] {
        let item = LibraryItem(id: id, media: nil, addedAt: nil)
        let markers = ContinueHiddenStore.markers()
        return [
            SharedRows.continueStreams(books: [], episodes: [item], hidden: markers, browsed: [], serverStands: stands)
                .episodesShown.map(\.id) == [id],
            SharedRows.notHidden([item], hidden: markers, serverStands: stands).map(\.id) == [id],
        ]
    }

    @Test("a hidden episode leaves both rows, whether this device, the server or neither heard it last",
          .ownStores, arguments: [(1_000.0, 2_000.0), (2_000.0, 1_000.0), (nil, 2_000.0), (2_000.0, nil), (nil, nil)] as [(Double?, Double?)])
    func aHiddenEpisodeLeaves(local: Double?, server: Double?) {
        let id = "abspod:show:\(UUID().uuidString)"
        if let local { ListeningStore.store(id, entry: [120, Self.now + local], epoch: nil) }
        let stands = Self.stands(id, server.map { Self.now + $0 })
        #expect(Self.shown(id, stands) == [true, true], "the precondition: the episode stands in both rows")
        SharedRows.hideEpisode(id, serverStands: stands)
        defer { ContinueHiddenStore.show(id: id) }
        #expect(Self.shown(id, stands) == [false, false], "Start, the podcast tab")
    }

    @Test("an episode heard again after it was hidden returns to both rows", .ownStores, arguments: [true, false])
    func aLaterListenBringsItBack(onServer: Bool) {
        let id = "abspod:show:\(UUID().uuidString)"
        ListeningStore.store(id, entry: [120, Self.now], epoch: nil)
        SharedRows.hideEpisode(id, serverStands: Self.stands(id, Self.now - 5_000))
        defer { ContinueHiddenStore.show(id: id) }
        if !onServer { ListeningStore.store(id, entry: [240, Self.now + 60_000], epoch: nil) }
        let later = Self.stands(id, onServer ? Self.now + 60_000 : Self.now - 5_000)
        #expect(Self.shown(id, later) == [true, true], "Start, the podcast tab")
    }
}
#endif
