// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A log line describes an error only through a form that carries no
/// address: `FailureReason.of` (domain and number), `FreeCatalog.logReason`
/// or `ErrorSentence`. The free description of a `URLError` names the
/// address that failed, query and all, and a media address of Jellyfin,
/// Subsonic or Audiobookshelf carries its access there. Counted are
/// `String(describing: error)`, `\(error)` and `error.localizedDescription`
/// in a log line; the stock names each file with its reason and only falls.
///
/// The limit: the fence reads a log call on one line and an error by the
/// name `error`. An error named otherwise, or described on a line before,
/// passes it.
struct ErrorLogFenceTests {
    /// The free descriptions of an error in the log lines of a text.
    nonisolated static func freeDescriptions(in text: String) -> Int {
        // The app's loggers, and the widget's own handle (`WidgetLog.logger`).
        let call = #/(Logger\.[A-Za-z]+|WidgetLog\.logger)\.[a-z]+\(/#
        let free = #/\\\((String\(describing: *error\)|error\.localizedDescription|error)(, *privacy: *\.public)?\)/#
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), trimmed.contains(call) else { return sum }
            return sum + trimmed.matches(of: free).count
        }
    }

    nonisolated private static let device = "an error of the device (a file, the database), no address"
    nonisolated private static let cloud = "a CloudKit error, no address"
    nonisolated private static let catalogue = "a public catalogue; its addresses carry no access of the person"
    nonisolated private static let header = "a request whose access rides in the header, not in the address"

    /// The files that still describe an error freely, with the count and
    /// the reason why no address with access can be in it.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "Ablage.swift": (5, device),
        "AppShortcuts.swift": (2, device),
        "ArchiveMusicLoader.swift": (2, catalogue),
        "ArchiveMusicPages.swift": (1, catalogue),
        "ArtistPortraitService.swift": (1, catalogue),
        "CatalogIndexShelf.swift": (3, "the catalogue index of the service as read from the device"),
        "CatalogSourcePage.swift": (1, catalogue),
        "CatalogStockService.swift": (1, catalogue),
        "CatalogStockStore.swift": (2, device),
        "CloudKitChoiceCarrier.swift": (2, cloud),
        "CloudKitPlaylistCarrier.swift": (2, cloud),
        "CloudKitStandCarrier.swift": (2, cloud),
        "CloudKitStatsCarrier.swift": (2, cloud),
        "DownloadManager.swift": (2, "the folder of the downloads on the device"),
        "FeedAuthSync.swift": (1, device),
        "FreeCatalogLoader.swift": (5, "a public catalogue; the Jamendo address carries the app's public client id, no access of the person"),
        "GPodderSync.swift": (4, "the holder on the device, and the gpodder push whose password rides in the header"),
        "JamendoLoader.swift": (2, "Jamendo; its address carries the app's public client id, no access of the person"),
        "JellyfinProvider.swift": (1, header),
        "LibraryViewModel.swift": (1, device),
        "LibriVoxImporter.swift": (1, "the upload to Audiobookshelf; " + header),
        "ListeningStats.swift": (8, device),
        "MaerDatabase.swift": (1, device),
        "MaerSyncCarriers.swift": (1, device),
        "MetricReceiver.swift": (1, device),
        "MusopenLoader.swift": (1, catalogue),
        "PlaybackNotices.swift": (1, device),
        "PodcastImport.swift": (1, "a file the person picked"),
        "PodcastRowStore.swift": (1, device),
        "PodcastServerSave.swift": (1, "the Audiobookshelf progress push; " + header),
        "PodcastSourceView.swift": (1, "the OPML file on the device"),
        "PodcastSubscriptions.swift": (3, device),
        "RadioView.swift": (1, catalogue),
        "RowChain.swift": (2, device),
        "RowKeeper.swift": (2, device),
        "ShelfFollower.swift": (2, device),
        "ShellacSection.swift": (1, catalogue),
        "StandMirror.swift": (3, device),
    ]

    @Test("Ratchet: a log line describes an error freely only where the stock names it", .needsTheSources)
    func freeDescriptionsStayInTheStock() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let found = Self.freeDescriptions(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a free error description beside the stock, or a stock above the count: \(drift)")
    }

    @Test("the fence counts a free description and lets the safe forms and a comment pass")
    func theFenceIsCalibrated() {
        #expect(Self.freeDescriptions(in: #"Logger.music.error("x failed: \(String(describing: error), privacy: .public)")"#) == 1)
        #expect(Self.freeDescriptions(in: #"Logger.music.error("x failed: \(error)")"#) == 1)
        #expect(Self.freeDescriptions(in: #"Logger.music.error("x failed: \(error.localizedDescription, privacy: .public)")"#) == 1)
        #expect(Self.freeDescriptions(in: #"Logger.music.error("x failed: \(FailureReason.of(error), privacy: .public)")"#) == 0)
        #expect(Self.freeDescriptions(in: #"    // Logger.music.error("x failed: \(error)")"#) == 0)
        #expect(Self.freeDescriptions(in: #"let text = "\(error)""#) == 0, "not a log line")
    }

    /// Why the fence exists, measured: the free description of a failed
    /// request names its address with the access in the query.
    @Test("a URLError's free description carries the address and its key; the reason of the fence does not")
    func aURLErrorNamesItsAddress() throws {
        let address = try #require(URL(string: "https://jellyfin.example.test/Audio/a/universal?ApiKey=key-in-query-7"))
        let error = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: address,
                                                   NSURLErrorFailingURLStringErrorKey: address.absoluteString])
        #expect(String(describing: error).contains("key-in-query-7"))
        #expect(!FailureReason.of(error).contains("key-in-query-7"))
    }
}
#endif
