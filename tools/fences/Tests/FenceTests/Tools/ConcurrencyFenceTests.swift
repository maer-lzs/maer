// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every way out of structured concurrency is a counted site with its reason
    /// on the line itself or in the four lines above it. The waits
    /// (`Task.sleep`) are an inventory of the ticks, waits and polls without a
    /// marker. Comment lines are no site.
    @Suite struct ConcurrencyFenceTests {
        struct Escape: Sendable, CustomTestStringConvertible {
            let form: String
            /// The words the reason stands behind; nil for the inventory.
            let marker: String?
            let stock: [String: Int]
            var testDescription: String { form }
        }

        /// The token in two parts: this file lies below `tools`, which is read.
        static let unchecked = "@unchecked " + "Sendable"

        // STOCK WITHOUT SINGLE REASONS: the reason stands AT THE SITE behind its marker and is
        // enforced by the case below; a copy here would be a second place to drift. The waits
        // have no marker: one sentence per wait would be as many places to drift.
        static let escapes: [Escape] = [
            Escape(form: unchecked, marker: "unchecked because", stock: ["PlayerViewModel.swift": 1]),
            Escape(form: "DispatchQueue", marker: "queue because", stock: ["PlayerViewModel.swift": 1, "PlayerViewModel+NowPlaying.swift": 1, "NetworkStatus.swift": 1, "NetworkMonitor.swift": 1]),
            Escape(form: "Task.detached", marker: "detached because", stock: ["AppShortcuts.swift": 2, "ImageCache.swift": 5, "LibraryViewModel.swift": 2, "DownloadManager.swift": 1, "PodcastImport.swift": 2, "Lyrics.swift": 2, "GPodderSync.swift": 2, "SubsonicClient.swift": 1, "SearchDoor.swift": 1, "RadioDiagnostics.swift": 1, "ProviderSearch.swift": 1, "PodcastSections.swift": 1, "LocalProvider.swift": 1, "ListeningStats.swift": 1, "LibriVoxImporter.swift": 1, "JellyfinClient.swift": 1, "APIClient.swift": 1, "ListenHistory.swift": 2]),
            Escape(form: "nonisolated(unsafe)", marker: "unsafe because", stock: ["PlayerViewModel.swift": 5, "ListeningStore.swift": 2, "FileDownloader.swift": 4, "ForeignMarks.swift": 1, "PodcastRefreshService.swift": 1, "SQLiteConnection.swift": 1, "LocalProvider.swift": 1]),
            Escape(form: "Task.sleep", marker: nil, stock: ["PlayerViewModel.swift": 2, "Retry.swift": 1, "HostCourtesy.swift": 1, "LibraryView.swift": 2, "BottomBarState.swift": 3, "UITestSeed.swift": 2, "PodcastsView.swift": 2, "PlayerViewModel+Sync.swift": 3, "WaitWindow.swift": 1, "PlaybackNotices.swift": 1, "SubsonicClient.swift": 1, "SourceBudget.swift": 1, "SearchModels.swift": 1, "TileDwell.swift": 1, "PodcastSubscriptions.swift": 1, "PodcastSourceView.swift": 1, "PodcastShowView.swift": 1, "PodcastServerSave.swift": 1, "StandCarrier.swift": 1, "PlayerViewModel+SleepTimer.swift": 1, "PlayerCoordinator.swift": 1, "NavigationBarNudge.swift": 1, "MusicViewModel.swift": 1, "MusicView.swift": 1, "GPodderClient.swift": 1, "GlobalSearchModel.swift": 1, "DriveMode.swift": 1, "Artwork.swift": 1, "AuthViewModel.swift": 1, "JamendoLoader.swift": 1, "CatalogLaterAsk.swift": 1, "FileDownloader.swift": 1, "JellyfinQuickConnect.swift": 2, "CatalogStockFetch.swift": 1]),
        ]

        /// The lines with the token whose marker is neither on the line nor in
        /// the four above it. `lowered` reads both without case: in the tests
        /// the sentence may start a comment.
        static func unreasoned(_ token: String, _ marker: String, in file: TreeFile, lowered: Bool = false) -> [String] {
            guard file.text.contains(token) else { return [] }
            let lines = lowered ? file.lines.map { $0.lowercased() } : file.lines
            let token = lowered ? token.lowercased() : token
            return lines.indices.filter { index in
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                return !line.hasPrefix("//") && line.contains(token)
                    && !lines[max(0, index - 4)...index].contains { $0.contains(marker) }
            }.map { "line \($0 + 1): \(token) without \"\(marker)\"" }
        }

        @Test("an escape from structured concurrency stands only in its stock", arguments: escapes)
        func everyEscapeIsCounted(escape: Escape) throws {
            try Fence.stock(Tree.shared.sources(), escape.stock,
                            offenders: [.planted("x = \(escape.form)")]) {
                $0.lineCount(ofAny: [escape.form])
            }
        }

        @Test("an escape from structured concurrency carries its reason", arguments: escapes.filter { $0.marker != nil })
        func everyEscapeIsReasoned(escape: Escape) throws {
            let marker = try #require(escape.marker)
            let far = "/// \(marker) far above\n///\n///\n///\n///\nx = \(escape.form)"
            try Fence.eachFile(Tree.shared.sources(), offenders: [.planted("x = \(escape.form)"), .planted(far)]) {
                Self.unreasoned(escape.form, marker, in: $0)
            }
            #expect(Self.unreasoned(escape.form, marker, in: .planted("/// \(marker) one lock guards it\n///\n///\n///\nx = \(escape.form)")).isEmpty)
            #expect(Self.unreasoned(escape.form, marker, in: .planted("// not \(escape.form)")).isEmpty)
        }

        /// The tests keep stand-ins of their own (counters, clocks, wires), so
        /// there is no stock there; each one still says why it is unchecked.
        @Test("an unchecked type in the tests and in the tools says why")
        func theUncheckedOfTestsAndToolsIsReasoned() throws {
            // This file spells the form out.
            let files = try Tree.shared.files(in: ["MaerTests", "tools"]).filter { $0.name != "ConcurrencyFenceTests.swift" }
            Fence.eachFile(files,
                               offenders: [.planted("final class A: \(Self.unchecked) {}", at: "MaerTests/Planted.swift")]) {
                Self.unreasoned(Self.unchecked, "unchecked because", in: $0, lowered: true)
            }
        }

        // STOCK WITHOUT SINGLE REASONS: the reason stands AT THE SITE, as for the app.
        static let toolsStock: [String: Int] = ["Probes.swift": 1]

        @Test("an unchecked type in the tools stands only in its stock")
        func theUncheckedOfTheToolsIsCounted() throws {
            try Fence.stock(Tree.shared.files(in: ["tools"]), Self.toolsStock,
                            offenders: [.planted("final class A: \(Self.unchecked) {}", at: "tools/Planted.swift")]) {
                $0.lineCount(ofAny: [Self.unchecked])
            }
        }

        private static let setter = Pattern("([A-Za-z_][A-Za-z0-9_]*) = true")
        private static let condition = Pattern(#"guard ([^{}]*?) else \{"#)

        /// Guards that check a flag the file sets to `true` and wait in the same
        /// condition: between the check and the setting a second caller finds
        /// the flag still down. Not read is a check with an `await` of its own
        /// behind it: that form also fits a flag that says a run ended.
        static func flagsAcrossAwait(in file: TreeFile) -> [String] {
            let code = file.squeezed
            let guards = condition.matches(in: code).map { $0[1] }.filter { $0.contains("await ") }
            guard !guards.isEmpty else { return [] }
            let flags = Set(setter.matches(in: code).map { $0[1] })
            return guards.flatMap { guarded in
                flags.sorted().filter { Pattern("!(self\\.)?\($0)(?![A-Za-z0-9_])").isFound(in: guarded) }
            }
        }

        @Test("no flag is checked while the same condition waits")
        func noFlagIsCheckedAcrossAnAwait() throws {
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                .planted("guard !loaded, !loading, await Reachability.isConnected() else { return }\nloading = true"),
                .planted("guard\n  !self.isLoading,\n  await ready()\nelse { return }\nself.isLoading = true"),
            ], rule: Self.flagsAcrossAwait)
            // The guard that waits by itself, and a flag the file never sets.
            #expect(Self.flagsAcrossAwait(in: .planted("guard !loading else { return }\nloading = true\nguard await ready() else { return }")).isEmpty)
            #expect(Self.flagsAcrossAwait(in: .planted("guard !done, await ready() else { return }")).isEmpty)
        }
    }
}
