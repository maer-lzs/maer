// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 5, point 7: a row whose payload is no blob counted as skipped at
/// the load, but the read of the undecoded rows left it out in silence, so
/// a hand-over wrote over the table without it.
@Suite(.serialized)
struct UncarriedRowsTests {
    private func database() throws -> (MaerDatabase, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("uncarried-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path), directory)
    }

    @Test("a keyed row whose payload is text is counted at the load and read among the undecoded rows")
    func aTextPayloadIsCarried() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await KeyedRowStore<Int>(connection: try database.connection(), table: .statsDay)
        try await database.connection().run("INSERT INTO stats_day (key, payload) VALUES (?, ?)",
                                            [.text("k"), .text("not a blob")])
        let reader = try #require(try database.readerNow())
        #expect(try KeyedRowStore<Int>.loadNow(table: .statsDay, reader: reader).skipped == 1, "the precondition: counted at the load")
        let undecoded = try KeyedRowStore<Int>.undecodedNow(table: .statsDay, reader: reader)
        #expect(undecoded["k"] == Data("not a blob".utf8), "the row is left out of the undecoded rows: \(undecoded.keys.sorted())")
    }

    @Test("a podcast show whose payload is text is read among the undecoded rows")
    func aTextShowIsCarried() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await PodcastRowStore(connection: try database.connection())
        try await database.connection().run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                            [.text("rss:text"), .integer(0), .text("not a blob")])
        let raw = try PodcastRowStore.undecodedNow(reader: try #require(try database.readerNow()))
        #expect(raw.shows.map(\.id) == ["rss:text"], "the show is left out of the undecoded rows")
    }
}
#endif
