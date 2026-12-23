// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A followed show goes into a folder from its context menu as from its
/// page: one rule says which show may, one sheet files it.
struct ShowFolderMenuTests {
    static func show(_ id: String) -> PodcastShow {
        PodcastShow(id: id, title: "Show", author: nil, artworkURL: nil,
                    description: nil, feedURL: "https://example.org/feed.xml", episodes: [])
    }

    static func source(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    static let page = "Sources/Views/Podcasts/PodcastShowView.swift"
    static let menu = "Sources/Views/Podcasts/PodcastHelpers.swift"

    @Test("a stored show from a feed may go into a folder, a show of the server and a show not stored may not")
    func aFollowedFeedCanGoIntoAFolder() {
        let feed = Self.show("feed:example.org/feed.xml")
        #expect(PodcastFolder.fileable(feed) == feed)
        #expect(PodcastFolder.fileable(Self.show("abspod:server-1")) == nil)
        #expect(PodcastFolder.fileable(nil) == nil)
    }

}
#endif
