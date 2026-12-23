// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Loaded means every track of the title lies here as a file; a download
/// that lacks one fails and is not marked, and a title a build before
/// marked without one is found at the start by the same count.
struct DownloadWholeTests {
    @Test("loaded means: every track lies here")
    func loadedMeansEveryTrack() {
        #expect(DownloadManager.isComplete(trackCount: 3, present: [0, 1, 2]))
        #expect(DownloadManager.isComplete(trackCount: 2, present: [0, 1, 7]), "a leftover file is no gap")
        #expect(!DownloadManager.isComplete(trackCount: 3, present: [0, 2]), "a missing track counted as loaded")
        #expect(!DownloadManager.isComplete(trackCount: 0, present: []))
    }

    @Test("at start: a marked title with a missing track does not count as loaded and can be loaded again", .needsAudio)
    @MainActor
    func aMarkedTitleWithAGapIsFoundAtStart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("whole-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Real sound: the count takes only files that read as audio.
        let tone = try TickWorkTests().tone(seconds: 1)
        defer { try? FileManager.default.removeItem(at: tone) }
        let ext = tone.pathExtension
        for (item, indices) in [("li_whole", [0, 1, 2]), ("li_gap", [0, 2])] {
            let dir = root.appendingPathComponent(item, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for index in indices { try FileManager.default.copyItem(at: tone, to: dir.appendingPathComponent("\(index).\(ext)")) }
        }
        let scan = DownloadManager.scanDownloads(downloadsDir: root, marked: ["li_whole", "li_gap"],
                                                 expected: ["li_whole": 3, "li_gap": 3])
        #expect(scan.ids == ["li_whole"], "a title with a gap counted as loaded: \(scan.ids)")
        #expect(scan.remnants["li_gap"] != nil, "the files of the title with a gap are not kept for the next attempt")
        // Without a count the mark stands as before.
        #expect(DownloadManager.scanDownloads(downloadsDir: root, marked: ["li_gap"]).ids == ["li_gap"])
    }

    /// The source names no address, so nothing goes out and the download
    /// counts only what lies in the folder.
    @Test("a download that lacks a track fails and is not marked; with every track it is marked", .ownStores)
    @MainActor
    func aDownloadWithAGapIsNotMarked() async throws {
        let home = try DownloadNotifyCountTests.home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        await home.manager.ensureScanned()
        let source = DownloadResumeSourceTests.NotingSource()
        let book = try DownloadNotifyCountTests.plant("li_gap", tracks: 3, in: home)
        let middle = home.directory.appendingPathComponent("Downloads/li_gap/1.mp3")
        let bytes = try Data(contentsOf: middle)
        try FileManager.default.removeItem(at: middle)
        // As many files as tracks, one of them of no track: the count of the
        // files says whole, the count by track does not.
        try bytes.write(to: home.directory.appendingPathComponent("Downloads/li_gap/7.mp3"))

        await home.manager.download(item: book, provider: source, kind: .audiobooks)
        guard case .failed = home.manager.phase["li_gap"] else {
            Issue.record("a download with a gap did not fail: \(String(describing: home.manager.phase["li_gap"]))"); return
        }
        #expect(!home.manager.isDownloaded(itemId: "li_gap"))
        #expect(home.manager.loadCachedDetail(forItemId: "li_gap") == nil, "a title with a gap is marked for offline")

        try bytes.write(to: middle)
        await home.manager.download(item: book, provider: source, kind: .audiobooks)
        #expect(home.manager.phase["li_gap"] == nil)
        #expect(home.manager.isDownloaded(itemId: "li_gap"))
        #expect(home.manager.loadCachedDetail(forItemId: "li_gap") != nil, "the counterpart: a whole title is marked")

        // The same count answers whether a marked title is loaded already.
        #expect(await home.manager.download(item: book, provider: source, kind: .audiobooks) == false, "a whole title is loaded again")
        try FileManager.default.removeItem(at: middle)
        #expect(await home.manager.download(item: book, provider: source, kind: .audiobooks), "a marked title that lost a track is not loaded again")
    }

    /// A question of cost no answer shows: the folder is walked for every
    /// download at every start.
    @Test("the start scan lists a marked folder once, for the count of its tracks and its bytes", .needsTheSources)
    func theStartScanListsAFolderOnce() throws {
        let manager = try FetchAnswerTests.squeezedSource("Sources/Networking/DownloadManager.swift")
        let start = try #require(manager.range(of: "static func scanDownloads("))
        let end = try #require(manager.range(of: "static func folderName(of", range: start.upperBound..<manager.endIndex))
        let scan = String(manager[start.upperBound..<end.lowerBound])
        #expect(scan.components(separatedBy: "folderFiles(dir)").count - 1 == 1, "the start scan does not list a folder once")
        #expect(!scan.contains("presentIndices(in:") && !scan.contains("folderContents("),
                "the start scan reads a folder more than once")
    }
}
#endif
