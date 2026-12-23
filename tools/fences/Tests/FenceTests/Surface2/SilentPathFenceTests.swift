// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// No error disappears without a trace: a `catch` names it, throws on,
    /// or carries its reason.
    @Suite struct SilentCatchFenceTests {
        private static let traces = ["Logger", "throw", "FailureReason", "tragbar, weil", "bearable, because"]

        /// The `catch` blocks of a file that hold none of the traces and do
        /// not name the error either.
        static func silentCatches(in text: String) throws -> Int {
            let opening = try NSRegularExpression(pattern: #"\bcatch\b[^{\n]*\{"#)
            var count = 0
            for match in opening.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                var depth = 1
                var end = range.upperBound
                while end < text.endIndex, depth > 0 {
                    if text[end] == "{" { depth += 1 }
                    if text[end] == "}" { depth -= 1 }
                    end = text.index(after: end)
                }
                let body = text[range.upperBound..<end]
                if traces.contains(where: body.contains) { continue }
                if body.range(of: #"\berror\b"#, options: .regularExpression) != nil { continue }
                count += 1
            }
            return count
        }

        /// STOCK WITHOUT SINGLE REASONS: most hand a named failure to their
        /// caller, who says it; the count only falls.
        static let stock: [String: Int] = [
            "Sources/Models/CorruptStore.swift": 1,
            "Sources/Models/ImportFolder.swift": 1,
            "Sources/Models/ListeningStore.swift": 1,
            "Sources/Models/MusicMerge.swift": 1,
            "Sources/Models/WidgetShared.swift": 1,
            "Sources/Networking/APIClient.swift": 1,
            "Sources/Networking/Artwork.swift": 1,
            "Sources/Networking/CatalogStockStore.swift": 1,
            "Sources/Networking/DownloadManager.swift": 3,
            "Sources/Networking/GutenbergMirror.swift": 2,
            "Sources/Networking/ImageCache.swift": 5,
            "Sources/Networking/JellyfinQuickConnect.swift": 1,
            "Sources/Networking/MaerSyncCarriers.swift": 2,
            "Sources/Networking/MaerSyncClient.swift": 3,
            "Sources/Networking/MaerSyncSignIn.swift": 2,
            "Sources/Networking/PocketCastsClient.swift": 1,
            "Sources/Networking/RadioLogoService.swift": 1,
            "Sources/Networking/ServerHeaders.swift": 1,
            "Sources/Networking/TokenRenewal.swift": 1,
            "Sources/Providers/FreeCatalogProvider.swift": 1,
            "Sources/Providers/PodcastSubscriptions.swift": 3,
            "Sources/Storage/StandMirror.swift": 1,
            "Sources/ViewModels/AuthViewModel.swift": 1,
            "Sources/ViewModels/PlaybackNotices.swift": 1,
            "Sources/Views/JellyfinSourceView.swift": 1,
            "Sources/Views/LibraryView.swift": 1,
            "Sources/Views/LocalAddress.swift": 3,
            "Sources/Views/Music/MusicViewModel.swift": 2,
            "Sources/Views/PodcastSourceView.swift": 1,
        ]

        @Test("a catch says what failed, hands it on, or carries its reason; the silent ones only get fewer")
        func everyCatchSpeaks() throws {
            try Fence.wholeSet(try Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/Models/X.swift", text: "do { try f() } catch { return nil }"),
                TreeFile(path: "Sources/Models/X.swift", text: "do { try f() } catch let failure as URLError {\n    rows = []\n}"),
            ]) { files in
                var counts: [String: Int] = [:]
                for file in files { counts[file.path] = try Self.silentCatches(in: file.text) }
                return StockDrift.findings(counts: counts, stock: Self.stock)
            }
        }

        @Test("a line, a throw, the error itself or a reason is a trace")
        func theTraces() throws {
            for body in ["Logger.library.error(\"x\")", "throw Refused()", "message = say(error)", "// bearable, because nothing is lost"] {
                #expect(try Self.silentCatches(in: "do { try f() } catch {\n    \(body)\n}") == 0, "\(body)")
            }
        }
    }

    /// The `try?` of the files the reviews named, each with a reason or
    /// counted.
    @Suite struct NamedTryFenceTests {
        /// STOCK WITHOUT SINGLE REASONS: the count each file keeps; the
        /// reason of a single `try?` belongs at the spot, and the count only
        /// falls.
        static let stock: [String: Int] = [
            "Sources/Models/WidgetShared.swift": 5, "Sources/Models/SubsonicModels.swift": 4,
            "Sources/Networking/DownloadManager.swift": 15, "Sources/Networking/JellyfinClient.swift": 5,
            "Sources/Networking/UserChoiceCloudSync.swift": 1, "Sources/Networking/ResolutionCacheStore.swift": 2,
            "Sources/Providers/PodcastRecommendationsStore.swift": 2, "Sources/Views/Music/Lyrics.swift": 4,
            "Sources/Providers/LibriVoxImporter.swift": 7,
        ]
        /// The files that keep none.
        static let clean = [
            "LiveActivityWidget/ContinueListeningWidget.swift", "Sources/Models/PocketCastsAPI.swift",
            "Sources/Networking/GPodderSync.swift", "Sources/Networking/PodcastRefreshService.swift",
            "Sources/Networking/RadioArtworkService.swift", "Sources/Providers/CatalogShuffle.swift",
            "Sources/Storage/SQLiteConnection.swift", "Sources/ViewModels/SearchDoor.swift", "Sources/Views/PlayQueueView.swift",
            "Sources/Views/Radio/RadioStationDetailView.swift", "Sources/Views/Radio/RadioComponents.swift",
            "Sources/Providers/RSSProvider.swift",
        ]

        /// `try?` lines without a reason on the same or the previous line; a
        /// type's name that ends in `try?` is none.
        static func unreasoned(in file: TreeFile) -> Int {
            func reasoned(_ line: String) -> Bool { line.contains("tragbar, weil") || line.contains("bearable, because") }
            var count = 0
            var previous = ""
            for line in file.lines {
                if line.contains("try? "), line.range(of: #"(?<![A-Za-z0-9_])try\? "#, options: .regularExpression) != nil,
                   !reasoned(line), !reasoned(previous) { count += 1 }
                previous = line
            }
            return count
        }

        @Test("each named try? says what failed or carries its reason")
        func theNamedTriesSpeak() throws {
            let files = try Tree.shared.files(Self.stock.keys.sorted() + Self.clean)
            let door = try files.at("Sources/ViewModels/SearchDoor.swift")
            Fence.wholeSet(files, offenders: [door.appending("\nlet x = try? f()\n")]) { files in
                StockDrift.findings(counts: Dictionary(uniqueKeysWithValues: files.map { ($0.path, Self.unreasoned(in: $0)) }), stock: Self.stock)
            }
            #expect(Self.unreasoned(in: door.appending("\n// bearable, because nothing is lost\nlet x = try? f()\nfunc g() -> Entry? { nil }\n")) == 0)
        }
    }
}
