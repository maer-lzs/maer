// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// The medium widget Up Next shows its cover for each entry. The widget
/// loads nothing from the network, so the app puts a small image for the first entries
/// into the shared storage; the name depends only on the id,
/// and what the preview no longer names goes.
struct UpNextWidgetCoverTests {
    private let store = WidgetCoverStore.upNext

    @Test("the name of a cover depends only on the id, different ids different names")
    func theNameFollowsTheId() {
        let name = store.name(for: "rss:feed:ep-1")
        #expect(name == store.name(for: "rss:feed:ep-1"))
        #expect(name.hasPrefix("upnext-cover-") && name.hasSuffix(".png"), "the files of the queue keep their names")
        #expect(name != store.name(for: "rss:feed:ep-2"))
        #expect(!name.contains(":") && !name.contains("/"), "a file name, not a path")
    }

    @Test("only covers of the preview that the snapshot no longer names go away")
    func onlyStaleCoversGo() {
        let kept = store.name(for: "a"), gone = store.name(for: "b")
        let present = [kept, gone, "widget-cover.png", "podcast-queue-snapshot.json"]
        #expect(store.stale(in: present, keeping: [kept]) == [gone])
        #expect(store.stale(in: present, keeping: [kept, gone]).isEmpty)
    }

    @Test("the storage is shared: each widget clears only its own covers, the same title has one file per widget")
    func eachWidgetCleansItsOwnCovers() {
        let other = WidgetCoverStore(prefix: "other-cover-", pixel: 120)
        let queueCover = store.name(for: "a"), otherCover = other.name(for: "a")
        #expect(queueCover != otherCover)
        let present = [queueCover, otherCover, "widget-cover.png"]
        #expect(store.stale(in: present, keeping: []) == [queueCover])
        #expect(other.stale(in: present, keeping: []) == [otherCover])
    }

    @Test("a snapshot without covers and placeholders still reads")
    func anOlderSnapshotStillReads() throws {
        let old = Data(#"{"items":[{"title":"Folge","show":"Sendung"}]}"#.utf8)
        let snapshot = try JSONDecoder().decode(PodcastQueueSnapshot.self, from: old)
        #expect(snapshot.items.first?.title == "Folge")
        #expect(snapshot.items.first?.cover == nil && snapshot.items.first?.placeholder == nil)
    }

    /// The files the widgets share lie in a folder of the case.
    @Test("while the snapshot does not read every thumbnail stays; one that reads takes the others away", .ownWidgetFiles)
    func anUnreadSnapshotKeepsTheThumbnails() async throws {
        let store = WidgetCoverStore.upNext
        let kept = store.name(for: "rss:show:kept"), old = store.name(for: "rss:show:old")
        for name in [kept, old] { try #require(store.write(Data("png".utf8), named: name)) }
        let stands = { (name: String) in store.url(named: name).map { FileManager.default.fileExists(atPath: $0.path) } == true }
        _ = await WidgetCoverWriter.write([], into: store) { nil }
        #expect(stands(kept) && stands(old), "an unread snapshot counted as one that names no cover")
        _ = await WidgetCoverWriter.write([], into: store) { [kept] }
        #expect(stands(kept) && !stands(old))
    }

    @Test("a thumbnail that cannot be written leaves a line", .ownWidgetFiles)
    func aFailedThumbnailIsSaid() throws {
        let since = Date()
        #expect(!WidgetCoverStore.upNext.write(Data("png".utf8), named: "no-folder/cover.png"))
        let log = try OSLogStore(scope: .currentProcessIdentifier)
        let lines = try log.getEntries(at: log.position(date: since), matching: NSPredicate(format: "category == %@", "widget"))
            .compactMap { $0 as? OSLogEntryLog }.map(\.composedMessage)
        #expect(lines.contains { $0.hasPrefix("WIDGET cover not saved: ") }, "the widget stays without its cover and no line says why")
    }
}
#endif
