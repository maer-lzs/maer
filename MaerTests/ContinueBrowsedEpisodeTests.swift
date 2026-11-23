// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The fourth source of Keep Listening: an episode heard of a show nobody
/// follows (browsed, or a radio play from a feed of the catalogue) stands
/// there like a server book, a local file and a catalogue work. An episode
/// of a followed show comes the way it always came (`nextUp`), so it stands
/// once, also after its show is followed later.
struct ContinueBrowsedEpisodeTests {
    private let now = 1_800_000_000_000.0

    @Test("an episode of a show nobody follows stands in the collection; one of a followed show does not")
    func browsedEpisode() {
        let browsed = "rss:feedA:ep1"
        let radioPlay = "rss:ardhoerspiel:ep7"
        let followed = "rss:feedB:ep2"
        let positions: [String: [Double]] = [
            browsed: [600, now],
            radioPlay: [900, now - 1_000],
            followed: [300, now - 2_000],
        ]
        let ids = ContinueSources.started(positions: positions, serverKnows: [],
                                          episodeIsFollowed: { $0.hasPrefix("rss:feedB:") }).map(\.id)
        #expect(ids == [browsed, radioPlay], "\(ids)")
    }

    @Test("a tap of a few seconds is no episode begun; a heard one leaves")
    func edges() {
        let positions: [String: [Double]] = ["rss:feedA:short": [10, now]]
        #expect(ContinueSources.started(positions: positions, serverKnows: [],
                                        episodeIsFollowed: { _ in false }).isEmpty)
    }

    @Test("the collection of the rows asks whether a show is followed", .needsTheSources)
    func theRowsAsk() throws {
        let model = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"), encoding: .utf8))
        #expect(model.contains("episodeIsFollowed: { Self.episodeIsFollowed($0) }"))
        let sources = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Models/ContinueSources.swift"), encoding: .utf8))
        #expect(sources.contains("Fourth instance"), "the head of the collection still counts three")
    }
}
#endif
