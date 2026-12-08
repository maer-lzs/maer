// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// `Int(x)` on a floating number stops the app when x is not finite or lies
/// beyond what an `Int` holds, and a server, a file or another device can
/// send such a number. A number from outside becomes whole only through
/// `WholeNumber.of`; every other conversion stands in the stock, with the
/// reason why its value is bounded, and the stock only falls.
///
/// The limit: the fence reads a pattern, not a type. It counts every
/// integer initialiser on a line (also of a text or of another integer,
/// which the stock names as such) and does not see a conversion over
/// several lines, `.init(` with an inferred type, or one inside a helper.
struct FloatToWholeFenceTests {
    /// The integer initialisers on the lines of a text, without the safe
    /// labels (`exactly:`, `bitPattern:`, `clamping:`, `truncatingIfNeeded:`)
    /// and without a comment line.
    nonisolated static func conversions(in text: String) -> Int {
        // NSRegularExpression, because a Swift regex has no lookbehind.
        let pattern = #"(?<![A-Za-z0-9_.])U?Int(8|16|32|64)?\((?!exactly:|bitPattern:|clamping:|truncatingIfNeeded:|")"#
        guard let call = try? NSRegularExpression(pattern: pattern) else { return -1 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { return sum }
            return sum + call.numberOfMatches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
        }
    }

    /// The app's sources and the widget's.
    static func files() -> [URL] {
        ProjectFileIntegrityTests.sourceFiles()
            + SourceTree.files(under: SourceTree.root.appendingPathComponent("LiveActivityWidget"))
                .filter { $0.pathExtension == "swift" }
    }

    nonisolated private static let clock = "the device's clock or a time measured on the device"
    nonisolated private static let geometry = "sizes and colours worked out on the device: the screen, an image, a cover"
    nonisolated private static let constant = "constants of the app or of the system"
    nonisolated private static let text = "a whole number read from a text, nil when it does not read"
    nonisolated private static let integer = "an integer to another integer, within its range"
    nonisolated private static let guarded = "the value is bounded before: a rule, a filter, or a range check"
    nonisolated private static let database = "a count or a position from the app's own database"
    nonisolated private static let choices = "a value from the fixed choices of the settings"
    nonisolated private static let skip = "the skip interval, which comes only through its door (`PlaybackSkip` choices)"
    nonisolated private static let audio = "values of the device's audio system"

    /// The files that still convert, with the count and the reason why no
    /// number from outside reaches the conversion.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "AntennaPodDatabase.swift": (1, text),
        "AudiobookPreload.swift": (1, integer),
        "BookGridComponents.swift": (2, geometry),
        "CarPlaySceneDelegate.swift": (19, constant),
        "CatalogGenreAxis.swift": (1, text),
        "CatalogMix.swift": (5, integer),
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
        "ContentToken.swift": (1, integer),
        "CoverColorLoader.swift": (3, integer),
        "CoverFitting.swift": (2, geometry),
        "CoverGlyphs.swift": (1, geometry),
        "DeadCatalogItems.swift": (1, constant),
        "DeviceLinkCode.swift": (3, constant),
        "DownloadManager.swift": (13, "\(text), \(integer), and the names, sizes and dates of the downloaded files on the device"),
        "DrawnCover.swift": (1, text),
        "DriveModeView.swift": (2, skip),
        "EpisodeDateLine.swift": (1, text),
        "FeedArtworkService.swift": (2, clock),
        "FileDownloader.swift": (1, constant),
        "FrameProbe.swift": (2, clock),
        "FreeCatalog.swift": (9, text),
        "FreeCatalogClients.swift": (4, "\(clock) and \(text)"),
        "FreeCatalogProvider.swift": (3, text),
        "GPodderClient.swift": (1, constant),
        "GridColumns.swift": (1, geometry),
        "GutenbergMusic.swift": (1, text),
        "GutenbergRoute.swift": (1, text),
        "GutenbergWork.swift": (1, text),
        "HostCourtesyRule.swift": (1, text),
        "ImageCache.swift": (15, "\(geometry); the free space of the device and \(clock)"),
        "IndexRunLine.swift": (1, clock),
        "ItemNamespace.swift": (1, text),
        "JellyfinBookFold.swift": (1, integer),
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
        "MaerSyncFrame.swift": (4, integer),
        "MaerSyncIdentity.swift": (1, integer),
        "MiniPlayerBar.swift": (5, skip),
        "MusicPageBody.swift": (1, clock),
        "MusopenCatalog.swift": (1, text),
        "MusopenCoverArt.swift": (3, integer),
        "MusopenOrder.swift": (1, text),
        "NavidromeID.swift": (10, "\(integer) and \(text)"),
        "PlaybackClaim.swift": (1, constant),
        "PlaybackMenus.swift": (1, choices),
        "PlaybackNotices.swift": (1, constant),
        "PlayedTailBookRow.swift": (2, choices),
        "PlayerGround.swift": (1, geometry),
        "PlayerView.swift": (3, "\(skip), and \(geometry) in a log line"),
        "PlayerViewModel+Sync.swift": (1, constant),
        "PlaylistArtwork.swift": (1, integer),
        "PocketCastsClient.swift": (1, clock),
        "PodcastDirectory.swift": (1, clock),
        "PodcastDuration.swift": (1, guarded),
        "PodcastGeneralSettings.swift": (6, "\(choices) and \(text)"),
        "PodcastIdentity.swift": (1, integer),
        "PodcastListenLog.swift": (1, clock),
        "PodcastNotes.swift": (2, integer),
        "PodcastRecommendationsStore.swift": (1, constant),
        "PodcastRowStore.swift": (9, "\(clock) and \(database)"),
        "PodcastSubscriptions.swift": (5, "\(clock) and \(text)"),
        "PodcastTranscript.swift": (1, text),
        "PodcastWorkOrder.swift": (2, text),
        "ProgressMark.swift": (1, guarded),
        "RadioArtwork.swift": (5, geometry),
        "RadioGenreSources.swift": (1, text),
        "RadioLogoLookup.swift": (1, text),
        "RadioModels.swift": (5, "\(integer) and \(geometry)"),
        "RadioTileGround.swift": (1, geometry),
        "RadioView.swift": (2, geometry),
        "RediscoverSections.swift": (7, "\(guarded), \(integer) and \(text)"),
        "Retry.swift": (2, constant),
        "RoutineRule.swift": (1, text),
        "SQLiteConnection.swift": (5, database),
        "SQLiteStatements.swift": (6, integer),
        "SearchScreen.swift": (1, geometry),
        "ServerHeaders.swift": (1, constant),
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
    ]

    @Test("Ratchet: an integer from a floating number only where the stock names it", .needsTheSources)
    func conversionsStayInTheStock() throws {
        var counts: [String: Int] = [:]
        for file in Self.files() {
            let found = Self.conversions(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a conversion beside the stock, or a stock above the count: \(drift)")
    }

    @Test("the fence counts a conversion, lets the safe forms and a comment pass, and reads the widget", .needsTheSources)
    func theFenceIsCalibrated() {
        #expect(Self.conversions(in: "let t = Int(seconds)") == 1)
        #expect(Self.conversions(in: "let t = Int64(max(0, seconds) * 10_000_000)") == 1)
        #expect(Self.conversions(in: "let t = Int(exactly: seconds)") == 0)
        #expect(Self.conversions(in: "let t = WholeNumber.of(seconds)") == 0)
        #expect(Self.conversions(in: "let t = Int(bitPattern: hash)") == 0)
        #expect(Self.conversions(in: "    // let t = Int(seconds)") == 0)
        #expect(Self.conversions(in: #"let t = Int("7")"#) == 0, "a literal text")
        let widget = Self.files().filter { $0.path.contains("/LiveActivityWidget/") }
        #expect(!widget.isEmpty, "the fence reads the widget's files too")
    }
}
#endif
