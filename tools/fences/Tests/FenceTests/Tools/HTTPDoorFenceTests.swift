// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// `URLSession` lives behind the HTTP door, and a swallowed error (`try?`) on
    /// the ways to a source and in what shows them carries its reason
    /// ("bearable, because …", or the older German form "tragbar, weil …") or
    /// stands in the stock.
    @Suite struct HTTPDoorFenceTests {
        /// The homes of the session, each with its reason.
        static let homes: [String: String] = [
            "HTTP.swift": "the door itself",
            "URLSession+Maer.swift": "the sessions the door holds",
            "Retry.swift": "the ladder of repeats, which asks a request again",
            "FileDownloader.swift": "loads into a file and needs a session with a delegate of its own",
            "MaerApp.swift": "the hook of the app delegate for the background session",
        ]

        private static let session = Pattern(#"URLSession\b"#)

        @Test("URLSession is named only behind the HTTP door")
        func onlyTheDoorNamesTheSession() throws {
            let files = try Tree.shared.sources()
            #expect(Self.homes.keys.allSatisfy { home in files.contains { $0.name == home } }, "a home of the door is gone")
            Fence.eachFile(files.filter { Self.homes[$0.name] == nil },
                           offenders: [.planted("let (d, r) = try await URLSession.shared.data(for: request)")]) { file in
                let sites = Self.session.count(in: file.code)
                return sites > 0 ? ["\(sites) sites"] : []
            }
            // A task type handed across is no session.
            #expect(!Self.session.isFound(in: "var currentTask: URLSessionDownloadTask?"))
        }

        /// Wordings, not words: any comment beside a `try?` would excuse every
        /// `try?`, and "uebertragbar" says nothing about a swallowed error.
        static let reasons = ["tragbar, weil", "bearable, because"]

        /// The keyword, not the tail of a name: `Entry? ` holds "try? " too.
        private static let swallow = Pattern(#"(?<![A-Za-z0-9_])try\? "#)

        /// The lines that swallow an error without a reason on them or above.
        static func unreasoned(in file: TreeFile) -> Int {
            guard swallow.isFound(in: file.text) else { return 0 }
            let lines = file.lines
            return lines.indices.filter { index in
                swallow.isFound(in: lines[index])
                    && !lines[max(0, index - 1)...index].contains { line in reasons.contains { line.contains($0) } }
            }.count
        }

        struct Layer: Sendable, CustomTestStringConvertible {
            let folders: [String]
            let stock: [String: Int]
            var testDescription: String { folders.joined(separator: ", ") }
        }

        // STOCK WITHOUT SINGLE REASONS: a pure inventory, equal to the count. Why a single
        // `try?` is bearable belongs at the line itself.
        static let layers: [Layer] = [
            Layer(folders: ["Sources/Networking", "Sources/Providers"], stock: ["DownloadManager.swift": 15, "SubsonicProvider.swift": 12, "ImageCache.swift": 16, "JellyfinProvider.swift": 11, "LocalLibrary.swift": 13, "LibriVoxImporter.swift": 7, "JellyfinClient.swift": 5, "MaerPlaylists.swift": 6, "PodcastRecommendationsStore.swift": 2, "GPodderClient.swift": 3, "UserChoiceCloudSync.swift": 1,"CatalogStockStore.swift": 3, "PodcastSubscriptions.swift": 3, "ResolutionCacheStore.swift": 2, "APIClient.swift": 1, "ArtistPortraitService.swift": 2, "FreeCatalogClients.swift": 2, "SubsonicClient.swift": 2, "DeadCatalogItems.swift": 1, "PinchflatClient.swift": 1,"PodcastServerSave.swift": 1, "PodcastTranscript.swift": 1, "Retry.swift": 1, "SourceBudget.swift": 1]),
            Layer(folders: ["Sources/Views"], stock: ["Lyrics.swift": 4, "MusicViewModel.swift": 1, "AddToPlaylistSheet.swift": 4, "BookmarkMeasure.swift": 3, "BottomBarState.swift": 3, "LibraryView.swift": 1, "PodcastsView.swift": 2, "DriveMode.swift": 1, "MusicBrowseViews.swift": 1, "MusicView.swift": 1, "NavigationBarNudge.swift": 1, "PodcastShowView.swift": 1, "PodcastSourceView.swift": 1]),
            Layer(folders: ["Sources/ViewModels", "Sources/CarPlay"], stock: [
                "AuthViewModel.swift": 1, "GlobalSearchModel.swift": 1, "LibraryViewModel.swift": 1,
                "PlayerCoordinator.swift": 1, "PlayerViewModel.swift": 3, "PlayerViewModel+SleepTimer.swift": 1,
                "PlayerViewModel+Sync.swift": 5,
            ]),
        ]

        @Test("a swallowed error carries its reason or stands in the stock", arguments: layers)
        func tryCarriesAReason(layer: Layer) throws {
            try Fence.stock(Tree.shared.files(in: layer.folders), layer.stock, offenders: [
                .planted("let x = try? await fetch()"), .planted("// uebertragbar, sagt aber nichts\nlet x = try? f()"),
            ], sites: Self.unreasoned)
        }

        @Test("a reason on the line or above it excuses, and the tail of a name is no keyword")
        func whatIsNoSwallowedError() {
            for text in ["// tragbar, weil ein Cover ohne Bild kein Fehler ist\nlet x = try? await fetch()",
                         "let x = try? await fetch()   // bearable, because nothing is lost",
                         "static func decode(_ d: Data) -> Foo.Entry? {"] {
                #expect(Self.unreasoned(in: .planted(text)) == 0, "\(text)")
            }
        }
    }
}
