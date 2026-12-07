// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// What a log holds while its hand-over to an account waits (`HandOverHold`),
/// on the disk: one file per family beside the rests of the shelf
/// (`<shelf>/held/<family>.json`). The held entries lived in memory only
/// and went with the process.
nonisolated struct HeldNotes<Note: Codable & Equatable> {
    /// The hold as it is kept: the account the hand-over is for, the owner
    /// before it, and what waits, in order, with the account it was made under.
    struct Snapshot: Codable, Equatable {
        struct Waiting: Codable, Equatable {
            var scope: String
            var note: Note
        }
        var target: String?
        var previous: String?
        var waiting: [Waiting] = []
    }

    let file: URL
    /// What the file holds as this instance last read or wrote it, so a
    /// hold that did not change is not written again (`keep`).
    private var onDisk = Snapshot()

    init(directory: URL, family: String) {
        file = directory.appendingPathComponent("held", isDirectory: true).appendingPathComponent("\(family).json")
    }

    /// The kept hold, for a log at its start; what it read counts as written.
    mutating func restore() -> Snapshot {
        onDisk = load()
        return onDisk
    }

    /// The hold as it stands now, on the disk, for every log that follows
    /// the account: written only when it changed; a write that fails is said
    /// with the log's `label` and leaves the hold in memory as before.
    mutating func keep(_ snapshot: Snapshot, label: String) {
        guard snapshot != onDisk else { return }
        do {
            try save(snapshot)
            onDisk = snapshot
        } catch {
            Logger.library.error("\(label, privacy: .public) hold not kept on disk: \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Where a write lies until it is whole.
    var inFlight: URL { file.appendingPathExtension("writing") }

    /// The kept hold; empty when none is kept or the file does not read
    /// (a write broken off lies at `inFlight`, never here).
    func load() -> Snapshot {
        guard let data = try? Data(contentsOf: file) else { return Snapshot() }
        do {
            return try JSONDecoder().decode(Snapshot.self, from: data)
        } catch {
            Logger.library.error("HELD \(file.lastPathComponent, privacy: .public) does not read: \(FailureReason.of(error), privacy: .public)")
            return Snapshot()
        }
    }

    /// Keeps `snapshot`, whole or not at all: the bytes go to `inFlight`
    /// first (`writing` puts them at the place it is given), then the file
    /// takes their place in one rename. An empty hold removes the file.
    func save(_ snapshot: Snapshot,
              writing: (URL, Data) throws -> Void = { url, data in try data.write(to: url) }) throws {
        let manager = FileManager.default
        if snapshot == Snapshot() {
            try? manager.removeItem(at: file)
            return
        }
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.removeItem(at: inFlight)
        try writing(inFlight, try JSONEncoder().encode(snapshot))
        if manager.fileExists(atPath: file.path) {
            _ = try manager.replaceItemAt(file, withItemAt: inFlight)
        } else {
            try manager.moveItem(at: inFlight, to: file)
        }
    }
}
