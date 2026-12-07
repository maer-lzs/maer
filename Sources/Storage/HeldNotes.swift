// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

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

    init(directory: URL, family: String) {
        file = directory.appendingPathComponent("held", isDirectory: true).appendingPathComponent("\(family).json")
    }

    /// Where a write lies until it is whole.
    var inFlight: URL { file.appendingPathExtension("writing") }

    /// The kept hold; empty when none is kept.
    func load() -> Snapshot {
        Snapshot()
    }

    /// Keeps `snapshot`; `writing` puts the bytes at the place it is given.
    func save(_ snapshot: Snapshot,
              writing: (URL, Data) throws -> Void = { url, data in try data.write(to: url) }) throws {
    }
}
