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

        enum CodingKeys: String, CodingKey { case target, previous, waiting }
    }

    let file: URL
    /// What the file holds as this instance last read or wrote it, so a
    /// hold that did not change is not written again (`keep`).
    private var onDisk = Snapshot()
    /// Whether the file holds more than `restore` could read: the next
    /// write sets it aside instead of replacing it.
    private var holdsUnread = false

    init(directory: URL, family: String) {
        file = directory.appendingPathComponent("held", isDirectory: true).appendingPathComponent("\(family).json")
    }

    /// The kept hold, for a log at its start; what it read counts as written.
    mutating func restore() -> Snapshot {
        (onDisk, holdsUnread) = read()
        return onDisk
    }

    /// The hold as it stands now, on the disk, for every log that follows
    /// the account: written only when it changed; a write that fails is said
    /// with the log's `label` and leaves the hold in memory as before.
    mutating func keep(_ snapshot: Snapshot, label: String) {
        guard snapshot != onDisk else { return }
        if holdsUnread {
            guard CorruptStore.preserve(url: file) else {
                Logger.library.error("\(label, privacy: .public) hold not kept on disk: the unread file could not be set aside")
                return
            }
            holdsUnread = false
            Logger.library.error("\(label, privacy: .public) hold on disk was not read whole, set aside before the new one")
        }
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
    func load() -> Snapshot { read().snapshot }

    /// What the file gives, and whether it holds more than that: it is
    /// there and does not read, or waiting entries of another form were
    /// left out.
    private func read() -> (snapshot: Snapshot, holdsUnread: Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (Snapshot(), false) }
        do {
            let data = try Data(contentsOf: file)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            let written = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["waiting"] as? [Any]
            return (snapshot, snapshot.waiting.count < (written?.count ?? 0))
        } catch {
            Logger.library.error("HELD \(file.lastPathComponent, privacy: .public) does not read: \(FailureReason.of(error), privacy: .public)")
            return (Snapshot(), true)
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

/// The kept hold read by hand, in an extension so the memberwise init stays:
/// a key that is missing reads as none, and a waiting entry of another form
/// (a later build's note) is left out while the others stay. The decoder
/// Swift writes failed the whole file for one of them, and the hold read as
/// empty.
nonisolated extension HeldNotes.Snapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // bearable, because a target of another form is no target
        let target = (try? c.decodeIfPresent(String.self, forKey: .target)) ?? nil
        // bearable, because a previous owner of another form is none
        let previous = (try? c.decodeIfPresent(String.self, forKey: .previous)) ?? nil
        // bearable, because a list of another form holds nothing that reads
        let entries = (try? c.decodeIfPresent([KeptWaiting].self, forKey: .waiting)) ?? nil
        self.init(target: target, previous: previous, waiting: (entries ?? []).compactMap(\.value))
    }

    /// One waiting entry, or none when it is of another form.
    private struct KeptWaiting: Decodable {
        let value: Waiting?
        init(from decoder: Decoder) throws {
            // bearable, because an entry of another form is left out, the others stay
            value = try? Waiting(from: decoder)
        }
    }
}
