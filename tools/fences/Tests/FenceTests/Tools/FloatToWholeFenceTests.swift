// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// `Int(x)` on a floating number stops the app when x is not finite or lies
    /// beyond what an `Int` holds, and a server, a file or another device can
    /// send such a number. A number from outside becomes whole only through
    /// `WholeNumber.of`; every other conversion stands in the stock, with the
    /// reason why its value is bounded.
    ///
    /// The limit: the fence reads a pattern, not a type. It counts every integer
    /// initialiser (also of a text or of another integer, which the stock names
    /// as such) and does not see `.init(` with an inferred type or a conversion
    /// inside a helper.
    @Suite struct FloatToWholeFenceTests {
        private static let call = Pattern(
            #"(?<![A-Za-z0-9_.])U?Int(8|16|32|64)?\((?!exactly:|bitPattern:|clamping:|truncatingIfNeeded:|")"#)

        private static let clock = "the device's clock or a time measured on the device"
        private static let geometry = "sizes and colours worked out on the device: the screen, an image, a cover"
        private static let constant = "constants of the app or of the system"
        private static let text = "a whole number read from a text, nil when it does not read"
        private static let integer = "an integer to another integer, within its range"
        private static let guarded = "the value is bounded before: a rule, a filter, or a range check"
        private static let database = "a count or a position from the app's own database"
        private static let choices = "a value from the fixed choices of the settings"
        private static let skip = "the skip interval, which comes only through its door (`PlaybackSkip` choices)"
        private static let audio = "values of the device's audio system"

        /// The files that still convert, with the count and the reason why no
        /// number from outside reaches the conversion.
        static let stock: [String: (count: Int, reason: String)] = [
            "AntennaPodDatabase.swift": (1, text),
            "AudiobookPreload.swift": (1, integer),
            "BookGridComponents.swift": (1, geometry),
            "CarPlaySceneDelegate.swift": (8, constant),
            "CatalogGenreAxis.swift": (1, text),
            "CatalogMix.swift": (1, integer),
            "StandPerson.swift": (1, integer),
            "StableHash.swift": (3, integer),
            "CatalogRotation.swift": (2, clock),
            "CatalogRowStore.swift": (3, database),
            "CatalogSongID.swift": (1, text),
            "CatalogStockFetch.swift": (3, "\(text) and \(constant)"),
            "CatalogStockService.swift": (2, guarded),
            "CleartextAddress.swift": (1, text),
            "CloudKitChoiceCarrier.swift": (2, clock),
            "CloudKitPlaylistCarrier.swift": (2, clock),
            "CloudKitStandCarrier.swift": (2, clock),
            "CloudKitStatsCarrier.swift": (1, clock),
            "CoListenedShows.swift": (1, clock),
            "CoverColorLoader.swift": (3, integer),
            "CoverFitting.swift": (2, geometry),
            "CoverGlyphs.swift": (1, geometry),
            "DeadCatalogItems.swift": (1, constant),
            "DeviceLinkCode.swift": (1, constant),
            "DownloadManager.swift": (12, "\(text), \(integer), and the names, sizes and dates of the downloaded files on the device"),
            "DrawnCover.swift": (1, text),
            "DriveModeView.swift": (2, skip),
            "EpisodeDateLine.swift": (1, text),
            "FeedArtworkService.swift": (2, clock),
            "FileDownloader.swift": (2, "\(constant) and \(text)"),
            "FrameProbe.swift": (2, clock),
            "FreeCatalog.swift": (9, text),
            "FreeCatalogClients.swift": (4, "\(clock) and \(text)"),
            "FreeCatalogProvider.swift": (3, text),
            "GPodderClient.swift": (5, constant),
            "GridColumns.swift": (1, geometry),
            "GutenbergMusic.swift": (1, text),
            "GutenbergRoute.swift": (1, text),
            "GutenbergWork.swift": (1, text),
            "HostCourtesyRule.swift": (1, text),
            "ImageCache.swift": (15, "\(geometry); the free space of the device and \(clock)"),
            "IndexRunLine.swift": (1, clock),
            "ItemNamespace.swift": (1, text),
            "JellyfinProvider.swift": (1, text),
            "KeyedRowStore.swift": (1, database),
            "LibraryRowStore.swift": (3, database),
            "LibraryView.swift": (1, constant),
            "LibraryViewModel.swift": (2, clock),
            "LibriVoxImporter.swift": (1, integer),
            "ListenHistory.swift": (2, clock),
            "ListeningStats.swift": (1, clock),
            "LocalNetworkAccess.swift": (1, text),
            "MaerDatabase.swift": (3, "\(clock) and \(database)"),
            "MaerSyncCarriers.swift": (1, guarded),
            "MaerSyncClient.swift": (4, text),
            "MaerSyncDocumentRule.swift": (2, text),
            "MaerSyncFrame.swift": (4, integer),
            "MiniPlayerBar.swift": (5, skip),
            "MusicPageBody.swift": (1, clock),
            "MusopenCatalog.swift": (1, text),
            "MusopenCoverArt.swift": (3, integer),
            "MusopenOrder.swift": (1, text),
            "NavidromeID.swift": (10, "\(integer) and \(text)"),
            "PerfSignpost.swift": (1, clock),
            "PlaybackClaim.swift": (1, constant),
            "PlaybackMenus.swift": (1, choices),
            "PlaybackNotices.swift": (1, constant),
            "PlayedTailBookRow.swift": (2, choices),
            "PlayerGround.swift": (1, geometry),
            "PlayerView.swift": (3, "\(skip), and \(geometry) in a log line"),
            "PlayerViewModel+Sync.swift": (1, constant),
            "PocketCastsClient.swift": (1, clock),
            "PodcastDirectory.swift": (1, clock),
            "PodcastDuration.swift": (1, guarded),
            "PodcastGeneralSettings.swift": (6, "\(choices) and \(text)"),
            "PodcastHelpers.swift": (3, "\(text) and \(integer)"),
            "PodcastListenLog.swift": (1, clock),
            "PodcastNotes.swift": (1, integer),
            "PodcastRecommendationsStore.swift": (1, constant),
            "PodcastRowStore.swift": (9, "\(clock) and \(database)"),
            "PodcastSubscriptions.swift": (5, "\(clock) and \(text)"),
            "PodcastTranscript.swift": (1, text),
            "PodcastWorkOrder.swift": (2, text),
            "ProgressMark.swift": (1, guarded),
            "RadioArtwork.swift": (4, geometry),
            "RadioGenreSources.swift": (1, text),
            "RadioLogoLookup.swift": (1, text),
            "RadioModels.swift": (4, "\(integer) and \(geometry)"),
            "RadioTileGround.swift": (1, geometry),
            "RadioView.swift": (2, geometry),
            "RediscoverSections.swift": (7, "\(guarded), \(integer) and \(text)"),
            "Retry.swift": (1, constant),
            "RoutineRule.swift": (1, text),
            "SQLiteConnection.swift": (5, database),
            "SQLiteStatements.swift": (6, integer),
            "ServerAddressSwitch.swift": (2, constant),
            "ServerHeaders.swift": (1, constant),
            "ServerRelease.swift": (1, text),
            "ServiceKeyFingerprint.swift": (1, integer),
            "SettingsView.swift": (2, choices),
            "SignInDerivation.swift": (2, integer),
            "SilentAudio.swift": (3, constant),
            "SoundSurface.swift": (1, guarded),
            "SoundTap.swift": (2, audio),
            "SourceBudget.swift": (1, constant),
            "StandCarrier.swift": (1, constant),
            "StandMirror.swift": (2, clock),
            "StandStore.swift": (1, database),
            "SubsonicClient.swift": (1, constant),
            "TrackFileSize.swift": (1, text),
            "UserChoiceCloudSync.swift": (2, clock),
            "WidgetShared.swift": (1, integer),
            "XMLCharacters.swift": (2, text),
        ]

        @Test("an integer from a floating number only where the stock names it")
        func conversionsStayInTheStock() throws {
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty })
            try Fence.stock(Tree.shared.files(in: ["Sources", "LiveActivityWidget"]), Self.stock.mapValues(\.count), offenders: [
                .planted("let t = Int(seconds)"), .planted("let t = Int64(max(0, seconds) * 10_000_000)"),
                .planted("let t = Int(seconds)", at: "LiveActivityWidget/Planted.swift"),
            ]) { Self.call.count(in: $0.code) }
        }

        @Test("the safe forms, a literal text and a comment are no conversion")
        func whatIsNoConversion() {
            for text in ["let t = Int(exactly: seconds)", "let t = WholeNumber.of(seconds)", "let t = Int(bitPattern: hash)",
                         "    // let t = Int(seconds)", "let t = Int(\"7\")"] {
                #expect(Self.call.count(in: TreeFile.planted(text).code) == 0, "\(text)")
            }
        }
    }
}
