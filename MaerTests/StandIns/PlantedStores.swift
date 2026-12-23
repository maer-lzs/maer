// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// An id of a Navidrome title before and after its server gave new ones.
nonisolated enum NavidromeIds {
    /// A song id from before 0.64 that no longer fits 128 bits, and the id
    /// Navidrome gave it (both from the shared case file).
    static let old = "7N42dgm5tFLK9N8MT7fHC8"
    static let new = "4lNKf50OxNrXbwJuGRpSfD"
}

/// Holdings on the disk as an earlier run leaves them.
@MainActor
enum PlantedStores {
    static func detail(_ id: String, songs: [String]) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Album", authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 300, chapters: nil,
                tracks: songs.enumerated().map { ABSAudioTrack(index: $0.offset, startOffset: nil, duration: 100,
                                                               contentUrl: $0.element, metadata: nil) }),
            userMediaProgress: nil)
    }

    /// Finished downloads: a folder with one file per track and the mark
    /// in the rows of the database beside it.
    static func plant(_ items: [(id: String, songs: [String])], in directory: URL) async throws {
        let downloads = directory.appendingPathComponent("Downloads", isDirectory: true)
        var marks: [String: LibraryItemDetail] = [:]
        for (id, songs) in items {
            let folder = downloads.appendingPathComponent(id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in songs.indices {
                // An MPEG frame header: the track map takes only what sniffs as audio.
                try Data([0xFF, 0xFB] + [UInt8](repeating: 0, count: 10)).write(to: folder.appendingPathComponent("\(index).mp3"))
            }
            marks[id] = Self.detail(id, songs: songs)
        }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
        _ = try await rows.replaceAll(marks)
    }

    /// A database file whose named tables carry no `key` and `payload`
    /// columns: the start read of each fails as a whole, as a read error
    /// does, and the file holds a row, so it is no fresh install.
    static func unreadableDatabase(_ tables: [String], at path: String) async throws -> MaerDatabase {
        let database = MaerDatabase(path: path)
        let connection = try database.connection()
        for table in tables { try await connection.execute("CREATE TABLE \(table) (other TEXT)") }
        try await connection.execute("INSERT INTO \(tables[0]) (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        return database
    }

    static func temporaryDirectory(_ name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
#endif
