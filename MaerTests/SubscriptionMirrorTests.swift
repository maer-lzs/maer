// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The mirror of local subscriptions onto Audiobookshelf ran by itself at
/// every session start, created every local show there, private feeds
/// with their access included, set each to download by itself, and after
/// a refresh that missed a show created that one a second time. It now
/// runs only on the button of the source page, never with a feed that
/// stays home, never after a refresh that missed a show, and the server
/// downloads nothing by itself.
struct SubscriptionMirrorTests {
    @Test("the rule: with the switch off a feed that stays home is never created, nothing is created after a refresh that missed a show")
    func theRule() {
        #expect(PodcastSubscriptionSync.decide(reason: nil, includePrivate: false, refreshMissed: 0) == .create)
        #expect(PodcastSubscriptionSync.decide(reason: .accessInAddress, includePrivate: false, refreshMissed: 0) != .create)
        #expect(PodcastSubscriptionSync.decide(reason: nil, includePrivate: false, refreshMissed: 2) == .heldBack)
        #expect(PodcastSubscriptionSync.decide(reason: .login, includePrivate: false, refreshMissed: 1) != .create)
    }

    @Test("a feed with its access in the address stays home")
    func anAccessFeedStaysHome() {
        #expect(PodcastSubscriptions.staysHome("https://user:secret@feeds.example.org/show.xml",
                                               defaults: UserDefaults(suiteName: "mirror-\(UUID().uuidString)")!,
                                               ownHosts: [], access: { _ in .absent }))
    }

    @Test("the pass asks the rule before it creates, the server downloads nothing by itself, a held back creation says so", .needsTheSources)
    func thePassAsksTheRule() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptionSync.swift")
        #expect(sync.contains("switch decide(reason: reason(show.feedURL), includePrivate: includePrivate, refreshMissed: abs.lastRefreshMissed) {"))
        #expect(sync.contains("reason: @MainActor (String) -> PodcastSubscriptions.HomeReason? = { PodcastSubscriptions.homeReason($0) }"),
                "the pass of the app asks another rule than the app's")
        #expect(sync.contains("autoDownload: false"))
        #expect(sync.contains("SUBSYNC create held"))
        let provider = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/ABSPodcastProvider.swift"))
        #expect(provider.contains("lastRefreshMissed = fetched.failures"))
    }

    @Test("no pass runs by itself: only the button of the source page mirrors", .needsTheSources)
    func onlyTheButtonMirrors() throws {
        let sync = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/PodcastSubscriptionSync.swift"))
        #expect(!sync.contains("autoReconcileIfNeeded"))
        let tab = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/PodcastsView.swift"))
        #expect(!tab.contains("PodcastSubscriptionSync.autoReconcileIfNeeded"))
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/PodcastSourceView.swift"))
        #expect(page.contains("PodcastSubscriptionSync.reconcile(refreshExistingCovers: true)"))
    }
}
#endif
