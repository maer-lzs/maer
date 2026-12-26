// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// No public log line prints a value whole (`String(describing:)`,
    /// `String(reflecting:)`): its cases may carry an address without the
    /// value being named after one. An error has a fence of its own.
    @Suite struct LogValueFenceTests {
        private static let described = Pattern(#"String\((?:describing|reflecting): ([^()]*(?:\([^()]*\))?[^()]*)\)"#)

        /// The values a file's log lines print whole and unredacted, errors
        /// aside.
        static func hits(in file: TreeFile) -> [String] {
            LogSecretFenceTests.values(in: file.code).map(LogSecretFenceTests.split)
                .filter { !$0.privacy.hasPrefix(".private") && !$0.privacy.hasPrefix(".sensitive") }
                .flatMap { described.matches(in: $0.expression).map { $0[1] } }
                .filter { $0 != "error" }
        }

        /// The values printed whole whose cases carry no address, each with what
        /// they carry.
        static let stock: [String: (count: Int, reason: String)] = [
            "AccessFollowers.swift: change": (1, "whose stock it is, the accounts as hashes"),
            "AuthViewModel.swift: failure": (1, "the step of a sign-in that failed"),
            "BackupExclusion.swift: label": (1, "a static text"),
            "FeedArtworkService.swift: meaning": (1, "the meaning of a status"),
            "FeedAuthSync.swift: step": (1, "the step of a hand-over, a word"),
            "FreeCatalogRows.swift: target": (1, "a page of the app; only catalogue ids reach the line"),
            "HomeView.swift: label": (1, "a static text"),
            "JellyfinClient.swift: T.self": (1, "the name of a type"),
            "KeychainStore.swift: caller": (1, "a static text"),
            "KeychainStore.swift: file": (1, "a static text"),
            "LibraryViewModel.swift: base.plan": (1, "the plan of a save, a word"),
            "ListenHistoryOpen.swift: reason": (1, "why a line does not open, a word"),
            "ListeningStats.swift: base.plan": (3, "the plan of a save, a word"),
            "ListeningStats.swift: self.rowBase.plan": (2, "the plan of a save, a word"),
            "MaerPlaylists.swift: refusal": (1, "why nothing was added, a word"),
            "MaerSyncCarriers.swift: failure": (1, "one of two refusals of the service"),
            "MaerSyncCatalog.swift: outcome": (1, "a version, a wait or the reason of a failure"),
            "PlayerCoordinator.swift: library": (1, "one of two libraries"),
            "PlayerCoordinator.swift: origin": (1, "who opened, a word"),
            "PlayerViewModel+Sync.swift: start": (1, "whose stand a start takes, a word"),
            "PodcastSubscriptions.swift: base.plan": (2, "the plan of a save, a word"),
            "PodcastSubscriptions.swift: local": (1, "a stand, numbers"),
            "PodcastSubscriptions.swift: match.state.stampedAt": (1, "a moment"),
            "PodcastSubscriptions.swift: stock": (1, "whether the list was read whole, a word"),
            "PodcastSubscriptions.swift: verdict": (1, "how two feeds compare, a word"),
            "PodcastServerSave.swift: now": (1, "whether it is another account or an unknown one, a word"),
            "RadioBrowserClient.swift: meaning": (1, "the meaning of a status"),
            "RowKeeper.swift: base.plan": (2, "the plan of a save, a word"),
            "SharedLinkOpener.swift: gap": (1, "one of two gaps"),
            "SourceBudget.swift: label": (1, "a static text"),
            "SubsonicModels.swift: Element.self": (1, "the name of a type"),
            "SubsonicProvider.swift: step": (2, "the step of a load, a moment at most"),
            "UserChoiceCloudSync.swift: line": (1, "a static text"),
            "UserChoiceCloudSync.swift: step": (1, "the step of a hand-over, a word"),
        ]

        @Test("no public log line prints a value whole; the rest is the stock, each with its reason")
        func everySourceIsRead() throws {
            try Fence.stock(Tree.shared.sources(), keyed: Self.stock.mapValues(\.count), offenders: [
                .planted("Logger.rss.notice(\"target=\\(String(describing: message.target), privacy: .public)\")"),
                .planted("Logger.rss.notice(\"\\(String(reflecting: verdict))\")"),
            ]) { file in
                Dictionary(Self.hits(in: file).map { ("\(file.name): \($0)", 1) }, uniquingKeysWith: +)
            }
        }

        @Test("a value printed whole is a hit, whatever its name; an error, a word of the value and a redacted value are none")
        func aDescribedValueIsAHit() {
            let line = "Logger.rss.notice(\"one message per run, target=\\(String(describing: message.target), privacy: .public)\")"
            #expect(Self.hits(in: .planted(line)) == ["message.target"])
            #expect(Self.hits(in: .planted("Logger.rss.notice(\"\\(String(describing: a ?? b(c)))\")")) == ["a ?? b(c)"])
            for quiet in ["String(describing: error), privacy: .public", "message.target.logged, privacy: .public",
                          "String(describing: x), privacy: .private(mask: .hash)"] {
                #expect(Self.hits(in: .planted("Logger.rss.notice(\"\\(\(quiet))\")")).isEmpty, "\(quiet)")
            }
        }
    }
}
