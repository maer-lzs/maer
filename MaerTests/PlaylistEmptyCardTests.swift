// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// A playlist without a title offers nothing to shuffle, on its card and in
/// the card's menu, and keeps the way into its page.
struct PlaylistEmptyCardTests {
    @Test("An empty list offers no shuffle playback")
    func anEmptyListOffersNoShuffle() {
        #expect(!PlaylistPresentation.offersShuffle(trackCount: 0))
        // Even a single title can be shuffled: the result is the same
        // title, but the action acts.
        #expect(PlaylistPresentation.offersShuffle(trackCount: 1))
        #expect(PlaylistPresentation.offersShuffle(trackCount: 42))
    }

    @MainActor
    private func card(songCount: Int) throws -> ViewPicture {
        let source = PlaylistCardSource(
            id: "l-empty", title: "Test", changedAtMs: nil, songCount: songCount, durationSeconds: nil,
            detailRoute: .maerPlaylist("l-empty"), open: { _ in }, shufflePool: { .empty }, shuffleDraw: { .empty },
            mosaic: { ([], []) }, rename: nil, delete: nil)
        return try ViewPicture(PlaylistCard(source: source, playerCoordinator: CoordinatorRig.make(provider: MockProvider())))
    }

    @Test("the card of a list with a title carries the shuffle corner, that of an empty one none; the way into the list stands on both")
    @MainActor func theCardRendersTheRule() throws {
        for (count, shuffles) in [(1, true), (0, false)] {
            let picture = try card(songCount: count)
            let side = 44
            let y = picture.height - side
            #expect(picture.isDrawn(in: CGRect(x: picture.width - side - 4, y: y, width: side - 8, height: side - 12)) == shuffles,
                    "\(count) titles: the shuffle corner")
            #expect(picture.isDrawn(in: CGRect(x: 14, y: y, width: 60, height: side - 12)), "\(count) titles: the way into the list")
        }
    }
}
#endif
