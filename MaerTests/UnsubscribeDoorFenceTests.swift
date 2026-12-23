// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Unsubscribing is ONE action: `podcastUnsubscribe(_:)`. It removes all
/// RSS copies of the same normalized address, ARCHIVES the ABS copies and
/// kicks off the gpodder reconcile.
///
/// Three user surfaces called `subs.unsubscribe(id:)` alone instead, which
/// knows only the RSS half. Whoever unsubscribed that way afterwards had a show
/// that stood in the tab WEITERSTAND (now as a server copy) and was gone
/// in the settings. That is the opposite direction of a reported show and the same
/// mechanism: two paths for one action, one of them incomplete.
///
/// The stock names its reason per caller. The two that may remain
/// are NOT user actions.
struct UnsubscribeDoorFenceTests {
    private func codeOf(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// The half on this device, asked with another spelling of the address,
    /// as a server's copy of the show brings it. The server's half and the
    /// word to gpodder are held by the fences over the sources.
    @Test("The one action takes the show followed here, whatever spelling it is asked with, and notes it for gpodder", .ownStores)
    @MainActor
    func theOneActionClearsBothSides() async throws {
        try await OwnPodcastStore.run { subs in
            let feed = "https://leave.example/feed.xml"
            let other = "https://stays.example/feed.xml"
            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            for url in [feed, other] {
                let subscribed = await subs.subscribe(urlString: url, notesCloud: false)
                try #require(subscribed)
            }
            podcastUnsubscribe(OwnPodcastStore.show("http://LEAVE.example/feed.xml/"))
            #expect(subs.shows.map(\.feedURL) == [other])
            #expect(PodcastSubscriptions.userRemovedFeeds() == [PodcastIdentity.normalizeFeedURL(feed)])
        }
    }
}
#endif
