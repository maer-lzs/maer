// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The surfaces that answer the form questions read their one rule.
struct FormAnswersFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    /// The text of `name` in `path`, from its declaration to the next one.
    private static func type(_ name: String, in path: String, until next: String) throws -> String {
        let text = try code(path)
        let start = try #require(text.range(of: name))
        let end = text.range(of: next, range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        return String(text[start.lowerBound..<end])
    }

    @Test("a new bookmark is named by the rule of the player's chapter", .needsTheSources)
    func bookmarkTitleByTheRule() throws {
        #expect(try Self.code("Sources/Views/BookmarksSheet.swift").contains("BookmarkTitle.suggested(at:"))
    }

    @Test("drive mode names its buttons for VoiceOver, as the player does", .needsTheSources)
    func driveModeIsLabelled() throws {
        let drive = try Self.code("Sources/Views/DriveModeView.swift")
        #expect(drive.contains(#".accessibilityLabel(vm.isPlaying ? Text("Pause") : Text("Play"))"#), "play and pause")
        #expect(drive.contains(#"Text("Skip forward \("#) && drive.contains(#"Text("Skip back \("#), "the skips")
        #expect(drive.contains(#".accessibilityLabel(Text("Close"))"#), "the close button")
    }

    @Test("the shuffle button as an icon names itself", .needsTheSources)
    func shuffleIconIsLabelled() throws {
        let shuffle = try Self.code("Sources/Views/Music/ShufflePlayButton.swift")
        let icon = try #require(shuffle.range(of: "case .icon:"))
        let menu = try #require(shuffle.range(of: "case .menuItem:"))
        #expect(shuffle[icon.upperBound..<menu.lowerBound].contains(#".accessibilityLabel(Text("Shuffle"))"#))
    }

    @Test("a lyrics round keeps its result in memory only by the rule", .needsTheSources)
    func lyricsMemoryByTheRule() throws {
        let lyrics = try Self.code("Sources/Views/Music/Lyrics.swift")
        #expect(lyrics.contains("if LyricsCaching.keeps(hasLyrics: result != nil, outcomes: outcomes) { memory[songId] = result }"))
    }

    @Test("the play button of a station card is its own element beside the navigation", .needsTheSources)
    func stationCardPlayIsASibling() throws {
        let card = try Self.type("struct RadioStationCard", in: "Sources/Views/Radio/RadioComponents.swift",
                                 until: "struct RadioDetailsButton")
        #expect(!card.contains(".overlay(alignment: .bottomTrailing)"), "play inside the navigation button's label")
        #expect(card.contains("\"radio-tile-play\""), "play without its own handle")
    }

    @Test("a pass of the progress queue stands under its source", .needsTheSources)
    func progressPassNamesItsSource() throws {
        #expect(try Self.code("Sources/Networking/SyncQueue.swift").contains("SyncHistory.progressSourceName(key:"))
        #expect(try Self.code("Sources/Views/SyncHistoryView.swift").contains("entry.source ??"))
    }

    @Test("pulling to refresh renews the covers of Recently Played too", .needsTheSources)
    func refreshRenewsRecentCovers() throws {
        #expect(try Self.code("Sources/Views/Music/MusicView.swift").contains("vm.albums + vm.newest + vm.frequent + vm.recent"))
    }

    @Test("the Playlists page shows the server's lists and the Mär lists, with the capsule", .needsTheSources)
    func playlistsPageIsMixed() throws {
        // The page is the last type of its file.
        let page = try Self.type("struct MusicPlaylistsView", in: "Sources/Views/Music/MusicBrowseViews.swift",
                                 until: "struct ")
        #expect(page.contains("SharedRows.musicPlaylists(server:"), "the page lists the server's lists alone")
        #expect(page.contains("placeCapsule"), "a Mär list without its capsule")
    }

    @Test("a failed OPML export says so", .needsTheSources)
    func exportSaysItFailed() throws {
        #expect(try Self.code("Sources/Views/PodcastSourceView.swift").contains("ErrorSentence.exportFailed(error)"))
    }

    @Test("the premium feed's sheet stays open with the sentence when the sign-in did not land", .needsTheSources)
    func premiumSheetSaysNotStored() throws {
        let page = try Self.code("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("\"premium-feed-save-error\""))
    }

    @Test("the playlist sheet says every outcome as it is", .needsTheSources)
    func sheetSaysEveryOutcome() throws {
        #expect(!(try Self.code("Sources/Views/Music/AddToPlaylistSheet.swift")).contains("sheetOutcome"))
    }

    @Test("each source form counts a new password as a draft", .needsTheSources)
    func formsCountThePassword() throws {
        for file in ["SubsonicSourceView", "JellyfinSourceView", "GPodderSettingsView"] {
            let page = try Self.code("Sources/Views/\(file).swift")
            #expect(page.contains("passwordField: password"), "\(file)")
        }
    }

    @Test("the new sentences are in the catalog in every language", .needsTheSources)
    func sentencesInTheCatalog() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any]
        for key in ["Export failed.", "“%@” no longer exists."] {
            let entry = strings?[key] as? [String: Any]
            let languages = Set(((entry?["localizations"] as? [String: Any]) ?? [:]).keys)
            #expect(languages == ["de", "es", "fr", "it"], "\(key): \(languages)")
        }
    }
}
#endif
