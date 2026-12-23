// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The measuring points stand where the plan put them, go through the one
/// file, and carry no identifier: a site calls a named function whose
/// parameters are enums, numbers and flags, and nothing else touches a
/// signposter.
struct PerfSignpostFenceTests {
    /// File name to the calls it must carry.
    static let sites: [String: [String]] = [
        "PlayerViewModel.swift": ["PerfSignpost.tick(playing:"],
        "PlayerViewModel+NowPlaying.swift": ["PerfSignpost.nowPlaying(newArtwork:"],
        "ListeningStats.swift": ["PerfSignpost.statsMerge()"],
        "PlayerViewModel+Sync.swift": ["PerfSignpost.syncLoop(playing:", "PerfSignpost.syncRound(.serverProgress, .server)"],
        "PlaybackClaimSync.swift": ["PerfSignpost.syncRound(.claim, signpostCarrier)",
                                    "PerfSignpost.syncRound(.claimPoll, signpostCarrier)"],
        "StandCarrier.swift": ["PerfSignpost.syncRound(.stand, .keyValue)"],
        "CloudKitStandCarrier.swift": ["PerfSignpost.syncRound(.stand, .cloudKit)"],
        "MaerSyncCarriers.swift": ["PerfSignpost.syncRound(.service, .maerSync)", "PerfSignpost.syncRound(.stand, .maerSync)",
                                   "PerfSignpost.syncRound(.stats, .maerSync)", "PerfSignpost.syncRound(.playlists, .maerSync)"],
        "StatsCarrier.swift": ["PerfSignpost.syncRound(.stats, .keyValue)"],
        "CloudKitStatsCarrier.swift": ["PerfSignpost.syncRound(.stats, .cloudKit)"],
        "PlaylistCarrier.swift": ["PerfSignpost.syncRound(.playlists, .keyValue)"],
        "CloudKitPlaylistCarrier.swift": ["PerfSignpost.syncRound(.playlists, .cloudKit)"],
        "CloudKitChoiceCarrier.swift": ["PerfSignpost.syncRound(.choices, .cloudKit)"],
        "UserChoiceCloudSync.swift": ["PerfSignpost.syncRound(.userChoices, .local)", "PerfSignpost.walkRetiredChoices()",
                                      "PerfSignpost.walkChoices()"],
        "StandMirror.swift": ["PerfSignpost.walkPositions()"],
        "FeedAuthSync.swift": ["PerfSignpost.syncRound(.feedAuth, .maerSync)"],
        "GPodderSync.swift": ["PerfSignpost.syncRound(.gpodder, .server)"],
        "PodcastCloudSync.swift": ["PerfSignpost.standMerge(entries: local.count)"],
        "PodcastSubscriptions.swift": ["PerfSignpost.feedParse()"],
        "ImageCache.swift": ["PerfSignpost.thumbnailHit()", "PerfSignpost.coverDecode()", "PerfSignpost.coverOriginalCached("],
        "LibraryViewModel.swift": ["PerfSignpost.downloadedRecompute()"],
        "MaerSyncStandingReader.swift": ["PerfSignpost.standingRead()"],
        "MaerSyncClient.swift": ["PerfSignpost.accessRead()"],
        "BottomBarState.swift": ["PerfSignpost.barCollapsedFlip("],
        "LibraryView.swift": ["PerfSignpost.tabSwitch()"],
        "CatalogStockStore.swift": ["PerfSignpost.startStep(.catalogStockLoad)"],
        "FreeCatalogProvider.swift": ["PerfSignpost.startStep(.settleBars)", "PerfSignpost.startStep(.freeCatalogOpen)"],
        "Artwork.swift": ["PerfSignpost.startStep(.artworkSweep)"],
    ]

    /// Code lines only: a comment about a signpost is no signpost.
    static func code(_ text: String) -> [String] {
        text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    }

    /// The fences of the measuring instrument read the source tree; where
    /// it does not lie beside the run, each one is skipped, never passed.
    @Test("every fence of the measuring instrument that reads the source tree is under needsTheSources", .needsTheTests)
    func everyMeasuringFenceNeedsTheSources() throws {
        var unmarked: [String] = []
        for name in ["PerfSignpostFenceTests.swift", "MetricGateTests.swift"] {
            let text = try String(contentsOf: SourceTree.root.appendingPathComponent("MaerTests/" + name), encoding: .utf8)
            let cases = text.components(separatedBy: "\n    @Test(").dropFirst()
            try #require(!cases.isEmpty, "no case read in \(name)")
            for item in cases where item.contains("sourceFiles()") || item.contains("SourceTree.root") {
                let head = item.components(separatedBy: "func ").first ?? ""
                if !head.contains(".needsTheSources") && !head.contains(".needsTheTests") {
                    unmarked.append("\(name): " + (head.components(separatedBy: "\"").dropFirst().first ?? head))
                }
            }
        }
        #expect(unmarked.isEmpty, "\(unmarked)")
    }
}
#endif
