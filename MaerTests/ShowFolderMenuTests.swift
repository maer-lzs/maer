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

    @Test("the page and the menu ask the one rule, and the menu opens the one sheet", .needsTheSources)
    func thePageAndTheMenuAskTheOneRule() throws {
        let page = try Self.source(Self.page)
        let menu = try Self.source(Self.menu)
        #expect(page.contains("PodcastFolder.fileable(storedShow)"))
        #expect(!page.contains("isServerShow ? nil : storedShow"))
        #expect(menu.contains("PodcastFolder.fileable(show)"))
        #expect(menu.components(separatedBy: "AddShowToFolderSheet(show:").count - 1 == 1)
        #expect(!menu.contains("AddShowToFolderSheet(show: nil"))
    }

    @Test("the menu entry reads as on the page: words, symbol and identifier", .needsTheSources)
    func theMenuEntryReadsAsOnThePage() throws {
        for path in [Self.page, Self.menu] {
            let text = try Self.source(path)
            #expect(text.contains("Label(\"Add to Folder\", systemImage: \"folder.badge.plus\")"), "\(path)")
            #expect(text.contains(".accessibilityIdentifier(\"add-to-folder\")"), "\(path)")
        }
    }

    @Test("the inventory row of the folders names the context menu as the third way in", .needsTheSources)
    func theInventoryNamesTheMenu() throws {
        let rows = try Self.source("docs/components.md").split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.hasPrefix("| **Ordner fuer Podcast-Abos**") })
        #expect(row.contains("`PodcastFolder.fileable`"))
        #expect(row.contains("Kontextmenue eines Abos (`podcastShowMenu`"))
    }
}
#endif
