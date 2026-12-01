// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// A link a feed names opens only as http or https with a host and without
/// user or password; any other is no button at all.
struct OpenableLinkTests {
    @Test("a link with a user or a password is no button")
    func credentialsAreRefused() {
        for text in ["https://user:pass@host.example/x", "https://user@host.example/", "https://:pass@host.example/"] {
            #expect(OpenableLink.url(text) == nil, "\(text) would open")
        }
    }

    @Test("a scheme other than http and https, or a link without a host, is no button")
    func otherSchemesAndNoHostAreRefused() {
        for text in ["javascript:alert(1)", "tel:+491234", "file:///etc/hosts", "maer://resume", "https:///path", "https://"] {
            #expect(OpenableLink.url(text) == nil, "\(text) would open")
        }
    }

    @Test("a feed with credentials in all four links gives no button for any of them")
    @MainActor
    func theFeedsFourLinksAreRefused() throws {
        let feed = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
        <channel>
        <title>Show</title>
        <link>https://user:pass@show.example/</link>
        <podcast:funding url="https://user:pass@fund.example/">Support</podcast:funding>
        <item>
        <title>One</title>
        <guid>one</guid>
        <link>https://user:pass@episode.example/page</link>
        <podcast:transcript url="https://user:pass@episode.example/t.vtt" type="text/vtt"/>
        <enclosure url="https://cdn.example/a.mp3" type="audio/mpeg" length="1"/>
        </item>
        </channel>
        </rss>
        """
        let show = try #require(RSSFeedParser(feedURL: "https://show.example/feed.xml").parse(Data(feed.utf8)))
        let episode = try #require(show.episodes.first)
        let values = [episode.link, episode.transcriptURL, show.link, show.funding?.first?.url]
        #expect(values.allSatisfy { $0 != nil }, "the precondition: the feed names all four")
        for value in values.compactMap({ $0 }) {
            #expect(OpenableLink.url(value) == nil, "\(value) would open")
        }
    }

    @Test("Fence: the pages of a show and an episode open no link past the rule", .needsTheSources)
    func noLinkOpensPastTheRule() throws {
        for file in ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift", "Sources/Views/Podcasts/PodcastShowView.swift"] {
            let lines = try SourceTree.text(SourceTree.root.appendingPathComponent(file)).components(separatedBy: "\n")
            var links = 0
            for (index, line) in lines.enumerated() where line.contains("Link(destination:") {
                links += 1
                #expect(index > 0 && lines[index - 1].contains("OpenableLink.url("),
                        "\(file):\(index + 1) opens a link the rule did not let through")
            }
            #expect(links == 2, "\(file): the precondition: two links")
            #expect(!lines.contains { $0.contains("openURL") }, "\(file) opens through openURL past the rule")
        }
    }

    // MARK: - What must keep working

    @Test("an ordinary https link stays character for character")
    func anOrdinaryLinkStays() {
        let text = "https://show.example/page/one?x=1&y=two#t=30"
        #expect(OpenableLink.url(text)?.absoluteString == text)
    }

    @Test("http without credentials stays")
    func plainHTTPStays() {
        #expect(OpenableLink.url("http://show.example/")?.absoluteString == "http://show.example/")
    }

    @Test("an @ in the query or encoded in the path is no user")
    func anAtElsewhereStays() {
        for text in ["https://show.example/?mail=a@b.example", "https://show.example/a%40b"] {
            #expect(OpenableLink.url(text)?.absoluteString == text, "\(text) was refused")
        }
    }

    @Test("a port stays")
    func aPortStays() {
        #expect(OpenableLink.url("https://show.example:8443/x")?.absoluteString == "https://show.example:8443/x")
    }
}

/// Every address from remote data that a button opens or a share hands on
/// goes through `OpenableLink`; an address the app builds for the system
/// goes through `LocalAddress`. Each place asks exactly one of the two.
@MainActor
struct RemoteLinkTests {
    private func provider() -> FreeCatalogProvider {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("remote-link-\(UUID().uuidString)")
        return FreeCatalogProvider(ablage: Ablage(directory: directory))
    }

    private func jamendo(_ id: String, share: String) -> JamendoTrack {
        JamendoTrack(id: id, name: "T", artist_name: "A", image: nil, audio: "https://example.org/a.mp3",
                     shareurl: share, duration: 60)
    }

    private func librivox(_ id: String, page: String) -> LibriVoxBook {
        LibriVoxBook(id: id, title: "T", language: nil, totaltimesecs: nil, url_iarchive: nil,
                     url_librivox: page, url_rss: nil, authors: nil, sections: [], genres: nil)
    }

    private func musopen(_ pageId: Int, page: String) -> MusopenCatalog.Recording {
        MusopenCatalog.Recording(pageId: pageId, title: "File:Nocturne.ogg", artistHTML: nil, duration: nil,
                                 licence: .publicDomain, audioURL: URL(string: "https://upload.example/a.ogg")!,
                                 pageURL: URL(string: page))
    }

    private func station(homepage: String) -> RadioStation {
        RadioStation(id: "radio:manual:\(UUID().uuidString)", name: "S", streamURL: "https://stream.example/a",
                     homepage: homepage)
    }

    @Test("the homepage of a station with a user or a password is no button")
    func aStationHomepageWithCredentialsIsRefused() {
        #expect(station(homepage: "https://user:pw@radio.example/").homepageLink == nil)
        #expect(station(homepage: "javascript:alert(1)").homepageLink == nil)
    }

    @Test("the source of a Jamendo track with a user or a password is no button")
    func aJamendoSourceWithCredentialsIsRefused() {
        let provider = provider()
        _ = provider.remember(track: jamendo("j-cred", share: "https://u:p@jamendo.example/t/1"))
        #expect(provider.sourceURL(forItemId: FreeCatalog.jamendoPrefix + "j-cred") == nil)
    }

    @Test("the source of a LibriVox book or a Musopen recording past the rule is no button")
    func aLibriVoxOrMusopenSourcePastTheRuleIsRefused() {
        let provider = provider()
        _ = provider.remember(book: librivox("lv-ftp", page: "ftp://librivox.example/x"))
        #expect(provider.sourceURL(forItemId: FreeCatalog.librivoxPrefix + "lv-ftp") == nil, "LibriVox")
        _ = provider.remember(recording: musopen(9_101, page: "https://u:p@commons.example/wiki/File:Nocturne.ogg"))
        #expect(provider.sourceURL(forItemId: MusopenCatalog.prefix + "9101") == nil, "Musopen")
    }

    /// The places that hand an address to the system: a link, an open, and
    /// every share but one of text, which the item names (`…Text(`, `text`).
    /// Read by name; a share whose item is no text by name counts, so a new
    /// share is counted unless it says it is text.
    nonisolated static func handsOnAnAddress(_ line: String) -> Bool {
        if line.contains("Link(destination:") && !line.contains("ShareLink(") { return true }
        if line.contains("openURL(") || line.contains("UIApplication.shared.open(") { return true }
        if let share = line.range(of: "ShareLink(item:") {
            let item = line[share.upperBound...].prefix { $0 != "," && $0 != ")" }
            return !item.lowercased().contains("text")
        }
        return false
    }

    @Test("Fence: every place that hands an address to the system asks exactly one of the two rules", .needsTheSources)
    func everyAddressAsksOneRule() throws {
        var places = 0
        var past: [String] = []
        for (name, text) in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) {
            let lines = SyncContractFenceTests.stripped(text).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where Self.handsOnAnAddress(line) {
                places += 1
                let here = line + (index > 0 ? lines[index - 1] : "")
                let remote = here.contains("OpenableLink.url(")
                let local = here.contains("LocalAddress.")
                // The stripped text has fewer lines than the file: the place is named by its line.
                if remote == local { past.append("\(name): \(line.trimmingCharacters(in: .whitespaces).prefix(60))") }
            }
        }
        #expect(places >= 13, "the precondition: the places were read (\(places))")
        #expect(past.isEmpty, "places that hand an address on past the rules: \(past.sorted())")
        #expect(Self.handsOnAnAddress("ShareLink(item: offer.url, subject: s)"))
        #expect(Self.handsOnAnAddress("ShareLink(item: file) {"))
        #expect(!Self.handsOnAnAddress("ShareLink(item: MetricRecord.shareText(records))"))
        #expect(!Self.handsOnAnAddress("@Environment(\\.openURL) private var openURL"))
    }

    // MARK: - What must keep working

    @Test("an ordinary https source of Jamendo, LibriVox and Musopen stays, and so does a station's homepage")
    func ordinarySourcesStay() {
        let provider = provider()
        _ = provider.remember(track: jamendo("j-ok", share: "https://www.jamendo.com/track/1"))
        _ = provider.remember(book: librivox("lv-ok", page: "https://librivox.org/a-book/"))
        _ = provider.remember(recording: musopen(9_102, page: "https://commons.wikimedia.org/wiki/File:Nocturne.ogg"))
        #expect(provider.sourceURL(forItemId: FreeCatalog.jamendoPrefix + "j-ok")?.absoluteString == "https://www.jamendo.com/track/1")
        #expect(provider.sourceURL(forItemId: FreeCatalog.librivoxPrefix + "lv-ok")?.absoluteString == "https://librivox.org/a-book/")
        #expect(provider.sourceURL(forItemId: MusopenCatalog.prefix + "9102")?.absoluteString
                == "https://commons.wikimedia.org/wiki/File:Nocturne.ogg")
        #expect(station(homepage: "https://radio.example/").homepageLink?.absoluteString == "https://radio.example/")
    }

    @Test("the addresses the app builds for archive.org and Gutenberg stay")
    func builtSourcesStay() {
        let provider = provider()
        #expect(provider.sourceURL(forItemId: FreeCatalog.archivePrefix + "some-item")?.absoluteString
                == "https://archive.org/details/some-item")
        #expect(provider.sourceURL(forItemId: FreeCatalog.gutenbergPrefix + "84")?.absoluteString
                == "https://www.gutenberg.org/ebooks/84")
    }
}

/// The addresses the app builds for the system: its page in Settings and a
/// file it exported to share, only from its own folder of exports.
struct LocalAddressTests {
    @Test("a file outside the folder of exports, or no file at all, is not shared")
    func aFileOutsideTheFolderIsRefused() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        #expect(LocalAddress.exportedFile(URL(fileURLWithPath: "/etc/passwd"), folder: folder) == nil)
        #expect(LocalAddress.exportedFile(folder.appendingPathComponent("../elsewhere.opml"), folder: folder) == nil)
        #expect(LocalAddress.exportedFile(URL(string: "https://example.org/a.opml")!, folder: folder) == nil)
    }

    // MARK: - What must keep working

    @Test("a file in the folder of exports is shared as it is")
    func aFileInTheFolderStays() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        let file = folder.appendingPathComponent("maer-subscriptions.opml")
        #expect(LocalAddress.exportedFile(file, folder: folder) == file)
    }

    @Test("the page in Settings is the system's address")
    @MainActor
    func theSettingsPageStays() {
        #expect(LocalAddress.settings?.absoluteString == UIApplication.openSettingsURLString)
    }

    // MARK: - An export does not stay

    private func exportIn(_ folder: URL, named name: String = "maer-subscriptions.opml") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data("<opml/>".utf8).write(to: file)
        return file
    }

    @Test("a shared export goes once its share closes")
    func aSharedExportGoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try exportIn(folder)
        LocalAddress.discardExport(file, folder: folder)
        #expect(!FileManager.default.fileExists(atPath: file.path), "the shared export stayed in the folder")
    }

    @Test("the exports left from an earlier run go at the start")
    func leftExportsGoAtTheStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try exportIn(folder)
        let second = try exportIn(folder, named: "older.opml")
        LocalAddress.clearExports(folder: folder)
        #expect(!FileManager.default.fileExists(atPath: first.path) && !FileManager.default.fileExists(atPath: second.path),
                "an export of an earlier run stayed")
    }

    @Test("the export of a build before the folder of exports goes at the start too; nothing else beside it")
    func theOldExportGoesAtTheStart() throws {
        let above = FileManager.default.temporaryDirectory.appendingPathComponent("above-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: above) }
        let folder = above.appendingPathComponent("exports", isDirectory: true)
        _ = try exportIn(folder)
        // The earlier build wrote its export straight into the folder above.
        let old = try exportIn(above)
        let other = try exportIn(above, named: "other.opml")
        LocalAddress.clearExports(folder: folder)
        #expect(!FileManager.default.fileExists(atPath: old.path), "the export of the earlier build stayed")
        #expect(FileManager.default.fileExists(atPath: other.path), "a file beside it that is no export went")
    }

    @Test("Fence: the share of the OPML discards its file when it closes, and the start clears the folder", .needsTheSources)
    func theShareAndTheStartDiscard() throws {
        let view = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        let sheet = view.components(separatedBy: ".sheet(isPresented: Binding(get: { opmlShareURL != nil }").dropFirst().first ?? ""
        #expect(!sheet.isEmpty, "the precondition: the share of the OPML reads")
        #expect(sheet.prefix(400).contains("LocalAddress.discardExport("), "the share of the OPML keeps its file after it closes")
        let housekeeping = try FetchAnswerTests.squeezedSource("Sources/ViewModels/AppHousekeeping.swift")
        let maintenance = housekeeping.components(separatedBy: "static func maintenance() {").dropFirst().first ?? ""
        // Reading and deleting files stays off the main thread: the start
        // awaits the clearing that leaves the main actor (`@concurrent`).
        #expect(maintenance.prefix(600).contains("Task { await LocalAddress.clearExportsAtStart() }"),
                "the start leaves the exports of an earlier run, or clears them on the main thread")
        let address = try FetchAnswerTests.squeezedSource("Sources/Views/LocalAddress.swift")
        #expect(address.contains("@concurrent nonisolated static func clearExportsAtStart() async { clearExports() }"),
                "the clearing at the start does not leave the main actor")
        #expect(address.contains("nonisolated static func clearExports("), "clearing the exports is tied to the main actor")
    }

    // MARK: - What must keep working

    @Test("discarding touches nothing outside the folder of exports")
    func discardingStaysInTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        let outside = try exportIn(elsewhere)
        LocalAddress.discardExport(outside, folder: folder)
        #expect(FileManager.default.fileExists(atPath: outside.path), "a file outside the folder of exports was removed")
    }
}
#endif
