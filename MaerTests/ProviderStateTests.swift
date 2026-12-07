// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 6, points 8 to 17: providers that write over what they do not
/// know, or into the wrong place. Where a provider has no seam for its
/// server, the witness stands at a pure rule and at the source that the
/// way asks it.
@Suite(.serialized)
struct ProviderStateTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private func lines(_ path: String) throws -> [String] {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
            .components(separatedBy: "\n")
    }

    @Test("point 8: a mark written while the flush waited stays in the queue")
    func aMarkDuringTheFlushStays() {
        let sent = ["a": true, "b": true]
        let current = ["a": true, "b": false, "c": true]
        let after = ABSPlayedWriteRetry.remaining(sent: sent, settled: ["a", "b"], current: current)
        #expect(after["c"] == true, "a mark added while the flush waited went")
        #expect(after["b"] == false, "a mark changed while the flush waited went with the sent one")
        #expect(after["a"] == nil, "the sent mark that landed stays")
    }

    @Test("point 8: the flush writes the queue by the rule", .needsTheSources)
    func theFlushAsksTheQueueRule() throws {
        #expect(try source("Sources/Providers/ABSPodcastProvider.swift").contains("ABSPlayedWriteRetry.remaining("),
                "the flush writes back what it read before it waited")
    }

    @Test("point 9: the queued played marks leave with the server", .needsTheSources)
    func theQueuedMarksLeaveWithTheServer() throws {
        let provider = try source("Sources/Providers/ABSPodcastProvider.swift")
        let start = try #require(provider.range(of: "func forgetServerSets() {"))
        #expect(provider[start.upperBound...].prefix(300).contains("pendingPlayedWrites = [:]"),
                "the played marks of the server before go to the next one")
    }

    @Test("point 10: the history push sends only over a progress read just before")
    func thePushNeedsAFreshRead() {
        #expect(ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 1, serverTs: 2, fresh: true))
        #expect(!ForeignServerProgress.mayPush(localTs: 2, serverTs: 1, fresh: false),
                "a push over a failed read writes over a newer server stand")
    }

    @Test("point 10: the push reads first and asks the rule", .needsTheSources)
    func thePushReadsFirst() throws {
        let provider = try source("Sources/Providers/ABSPodcastProvider.swift")
        let start = try #require(provider.range(of: "func pushLocalHistoryToServer() async {"))
        let body = provider[start.upperBound...].prefix(700)
        #expect(body.contains("freshEpisodeProgress()") && body.contains("ForeignServerProgress.mayPush("),
                "the push compares with the stand held from before")
    }

    @Test("point 11: a queued stand holds while the server's stand is not known")
    func aQueuedStandHoldsOverAnUnknownServer() {
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: nil, serverKnown: false) == .hold,
                "a stand is sent over a server nobody asked")
        let held = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1)
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600,
                                     server: held, serverKnown: false) == .hold,
                "a stand held from an old listing counts as the server's")
        #expect(SyncRules.queuedFate(queuedTime: 100, queuedIsFinished: false, duration: 600, server: nil) == .send,
                "the precondition: a known server without an entry takes the stand")
    }

    @Test("point 11: the queue says whether the server's stands are known", .needsTheSources)
    func theQueueSaysWhetherTheServerIsKnown() throws {
        #expect(try source("Sources/Networking/SyncQueue.swift").contains("serverKnown:"),
                "the queue sends over a server whose stands it did not read")
    }

    @Test("point 12: a catalog shorter than the server counts does not replace the held one")
    func aShortCatalogDoesNotReplace() {
        #expect(SongCatalogRule.replaces(fetched: 1000, serverCount: 1000))
        #expect(SongCatalogRule.replaces(fetched: 10, serverCount: nil))
        #expect(!SongCatalogRule.replaces(fetched: 400, serverCount: 1000), "a page that broke off short replaced the catalog")
    }

    /// Point 12, the decision on it: the hundredth stands, but not for ever.
    /// A server whose search always gives less than its count kept its old
    /// list for good; after three short whole lists in a row the new one is
    /// taken, and a full list counts again from nothing.
    @Test("point 12: three short whole lists in a row replace the held one, a full list counts from nothing")
    func threeShortListsInARowReplace() {
        let short = (fetched: 900, count: 1000)
        let first = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 0)
        #expect(first.replaces == false && first.short == 1, "the first short list: \(first)")
        let second = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 1)
        #expect(second.replaces == false && second.short == 2, "the second short list: \(second)")
        let third = SongCatalogRule.afterWhole(fetched: short.fetched, serverCount: short.count, shortBefore: 2)
        #expect(third.replaces && third.short == 0, "the third short list in a row is not taken: \(third)")
        let full = SongCatalogRule.afterWhole(fetched: 1000, serverCount: 1000, shortBefore: 2)
        #expect(full.replaces && full.short == 0, "a full list does not count from nothing: \(full)")
    }

    @Test("point 12: the catalog counts its short whole lists by the rule and keeps the count", .needsTheSources)
    func theCatalogCountsItsShortLists() throws {
        let subsonic = try source("Sources/Providers/SubsonicProvider.swift")
        #expect(subsonic.contains("SongCatalogRule.afterWhole(") && subsonic.contains("shortWholes"),
                "the catalog keeps a short list's refusal without counting it")
    }

    @Test("point 13: a catalog lands only under the server it was fetched for")
    func aCatalogLandsUnderItsServer() {
        #expect(SongCatalogRule.lands(fetchedFor: "a", current: "a"))
        #expect(!SongCatalogRule.lands(fetchedFor: "a", current: "b"), "the old server's catalog landed under the new name")
    }

    @Test("points 12 and 13: the catalog asks both rules and shares a running fetch", .needsTheSources)
    func theCatalogAsksItsRules() throws {
        let subsonic = try source("Sources/Providers/SubsonicProvider.swift")
        #expect(subsonic.contains("SongCatalogRule.replaces(") && subsonic.contains("SongCatalogRule.lands("),
                "the catalog replaces and lands without the rules")
        #expect(subsonic.contains("songCatalogRunning"), "two calls fetch the catalog side by side")
    }

    @Test("point 14: the books library is written only for the client that asked", .needsTheSources)
    func theBooksLibraryIsTheClientsOwn() throws {
        let jellyfin = try source("Sources/Providers/JellyfinProvider.swift")
        let start = try #require(jellyfin.range(of: "func refreshKnownLibraries() async {"))
        let body = jellyfin[start.upperBound...].prefix(900)
        #expect(body.contains("self.client === client") || body.contains("client === self.client"),
                "the old client's answer is written after the client changed")
    }

    @Test("point 15: two free episodes with one enclosure match no premium episode")
    func aDoubleFreeEnclosureMatchesNothing() {
        func episode(_ guid: String, _ audio: String, _ title: String) -> PodcastEpisode {
            PodcastEpisode(guid: guid, title: title, audioURL: audio, pubDate: 1000, duration: 600)
        }
        let free = [episode("free-1", "https://media.example/same.mp3", "One"),
                    episode("free-2", "https://media.example/same.mp3", "Two")]
        let premium = [episode("premium-1", "https://media.example/same.mp3", "One")]
        let matches = PodcastPremiumMatch.episodeMatches(free: free, premium: premium)
        #expect(matches["free-1"] == nil && matches["free-2"] == nil,
                "two free episodes point to one premium episode: \(matches)")
    }

    @Test("point 16: an import's end clears only its own handle", .needsTheSources)
    func anImportClearsOnlyItsOwnHandle() throws {
        let clearing = try lines("Sources/Providers/LibriVoxImporter.swift")
            .filter { $0.contains("self?.task = nil") || $0.contains("self.task = nil") }
        #expect(!clearing.isEmpty, "the importer no longer clears its handle, the witness measures nothing")
        let blind = clearing.filter { !$0.contains("if ") && !$0.contains("==") }
        #expect(blind.isEmpty, "an import's end clears the handle of a newer one: \(blind.count) places")
    }

    @Test("point 17: the import folder stays below its place, whatever the book's id")
    func theImportFolderStaysBelow() {
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        for id in ["../../etc", "../../../etc", "a/b"] {
            let folder = LibriVoxImporter.importFolder(bookId: id, in: base)
            #expect(folder.standardized.deletingLastPathComponent().path == base.standardized.path,
                    "the folder of \(id.debugDescription) is not one name in its place: \(folder.standardized.path)")
        }
        #expect(LibriVoxImporter.importFolder(bookId: "12345", in: base).lastPathComponent == "librivox-import-12345")
    }

    /// Package 6, point 17, the sibling measured with it: a section's file
    /// name was the address's last component, which decodes `%2F` into a
    /// separator (measured: `a%2F..%2F..%2Fevil.mp3` gives `a/../../evil.mp3`);
    /// the import removes a file of that name before it moves the download.
    @Test("point 17: a section's file name stays one name in the import folder, whatever its address")
    func theSectionFileStaysInTheFolder() throws {
        let hostile = try #require(URL(string: "https://archive.example/a%2F..%2F..%2Fevil.mp3"))
        let name = LibriVoxImporter.sectionFileName(index: 0, remote: hostile)
        #expect(!name.contains("/") && name != "." && name != ".." && !name.isEmpty,
                "a section's file name leaves the import folder: \(name)")
        let plain = try #require(URL(string: "https://archive.example/files/chapter_01.mp3"))
        #expect(LibriVoxImporter.sectionFileName(index: 0, remote: plain) == "001-chapter_01.mp3")
    }

    @Test("the one rule of a path component: one name, never a separator, a dot name, nothing or a control character")
    func aPathComponentIsOneName() {
        #expect(PathComponent.safe("chapter_01.mp3") == "chapter_01.mp3")
        #expect(PathComponent.safe("librivox-import-12345") == "librivox-import-12345")
        for bad in ["", ".", "..", "a/b", "../x", "a\u{0}b", "a\nb", "a\u{7F}b", "/"] {
            #expect(PathComponent.safe(bad) == nil, "\(bad.debugDescription) passes as one name")
        }
        let base = URL(fileURLWithPath: "/tmp/imports", isDirectory: true)
        #expect(PathComponent.isInside(base.appendingPathComponent("a", isDirectory: true), base))
        #expect(!PathComponent.isInside(base.appendingPathComponent("../b", isDirectory: true), base))
        #expect(!PathComponent.isInside(base, base), "the folder itself is not below itself")
    }

    @Test("point 17: the import takes its folder by the rule and says a section without an address", .needsTheSources)
    func theImportSaysWhatItSkips() throws {
        let importer = try source("Sources/Providers/LibriVoxImporter.swift")
        #expect(importer.contains("Self.importFolder(bookId:"), "the import builds its folder from the id as it is")
        #expect(!importer.contains(#"section.listen_url ?? "") else { continue }"#),
                "a section without an address leaves the import in silence")
    }
}
#endif
