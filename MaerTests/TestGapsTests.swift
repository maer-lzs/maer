// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Witnesses for rules that had none: the bound of the device playlists,
/// the dashes in the docs, and the gpodder fence over every way of
/// filtering a list.
@MainActor
struct TestGapsTests {
    @Test("the device playlists stop at their bound and say so")
    func theBoundSaysSo() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("entry-limit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let full = (0..<MaerPlaylists.entryLimit).map { "jam:\($0)" }
        let list = store.create(name: "Full", itemIds: full)
        #expect(store.playlist(id: list.id)?.itemIds.count == MaerPlaylists.entryLimit)
        #expect(store.add(itemId: "jam:over", to: list.id) == .limitReached(limit: MaerPlaylists.entryLimit))
        #expect(store.playlist(id: list.id)?.itemIds.contains("jam:over") == false)
    }

    /// The lines with a dash in the docs that are not published, per file,
    /// measured 12.12.2026. A new line with a dash is refused at the commit;
    /// this stock only shrinks.
    nonisolated static let docsDashStock: [String: Int] = [
        "app-keys.md": 4, "components.md": 381, "katalog-rechtelage.md": 10, "playlist-migration.md": 5,
    ]

    @Test("the dashes in the docs only shrink", .needsTheSources)
    func theDocsDashesOnlyShrink() throws {
        let docs = SourceTree.root.appendingPathComponent("docs")
        var counts: [String: Int] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)
        where file.pathExtension == "md" {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            let dashed = lines.filter { $0.contains("\u{2013}") || $0.contains("\u{2014}") }.count
            if dashed > 0 { counts[file.lastPathComponent] = dashed }
        }
        #expect(counts["components.md", default: 0] > 0, "the reader must see the docs")
        #expect(StockDrift.findings(counts: counts, stock: Self.docsDashStock).isEmpty,
                "the dashes in the docs: \(StockDrift.findings(counts: counts, stock: Self.docsDashStock))")
        // The checker: one more dashed line is growth.
        #expect(!StockDrift.findings(counts: ["components.md": 382], stock: Self.docsDashStock).isEmpty)
    }

    @Test("the gpodder fence sees the rule behind first(where:) and contains(where:)")
    func theGPodderFenceSeesEveryFilter() {
        let first = """
            let mine = subs.shows.first(where: {
                !PodcastSubscriptions.isTokenFeedURL($0.feedURL) })
            """
        let contains = "let any = subs.shows.contains(where: { PodcastSubscriptions.isTokenFeedURL($0.feedURL) })"
        #expect(ProjectFileIntegrityTests.handRolledGPodderFilters(in: first) == [1])
        #expect(ProjectFileIntegrityTests.handRolledGPodderFilters(in: contains) == [1])
    }
}
#endif
