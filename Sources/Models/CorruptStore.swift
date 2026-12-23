// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The `.corrupt` pattern as ONE surface.
///
/// The danger is not the decode failure. It is what happens NEXT. `try?` turns
/// an unreadable file into an empty state, and the next save writes that empty
/// state back over the recoverable data. A reading error becomes permanent
/// loss, and nobody ever sees an error: only an empty list.
///
/// So this type answers three states instead of two, and the third one is the
/// whole point:
///
/// * `.fresh`. No file (a new install). Saving is fine.
/// * `.loaded`. Read and decoded. Saving is fine.
/// * `.corrupt`. A file was there and could NOT be read. The original is kept
///   aside as `.corrupt`, and **the caller must not overwrite with an empty
///   state**. Preserving the file only serves forensics; refusing to overwrite
///   serves the person.
nonisolated enum CorruptStore {
    enum Outcome<T> {
        case fresh
        case loaded(T)
        case corrupt

        var value: T? {
            if case .loaded(let value) = self { return value }
            return nil
        }

        /// The guard the save path asks. A store that could not be read must
        /// not be replaced by emptiness. But a real, non-empty state written
        /// afterwards is a genuine recovery and may pass.
        var blocksEmptySave: Bool {
            if case .corrupt = self { return true }
            return false
        }
    }

    /// Read a file, preserving an undecodable one under `.corrupt`. A file
    /// that is there and cannot be read at all (its protection class before
    /// the first unlock, its rights, a folder in its place) is no fresh
    /// start either: it answers `.corrupt`, so the empty save is refused,
    /// and stays where it is, untouched, because the cause may pass and the
    /// next read then finds it whole. Measured: an empty save over such a
    /// folder replaced it.
    static func load<T: Decodable>(_ type: T.Type, from url: URL,
                                   label: String,
                                   log: Logger = Logger.library,
                                   setsAside: Bool = true) -> Outcome<T> {
        guard let data = try? Data(contentsOf: url) else {
            guard FileManager.default.fileExists(atPath: url.path) else { return .fresh }
            log.error("\(label, privacy: .public) unreadable — kept in place, NOT overwritten")
            return .corrupt
        }
        if let decoded = try? JSONDecoder().decode(type, from: data) {
            return .loaded(decoded)
        }
        // A read that only reads leaves the file for its owner to set aside.
        guard setsAside else {
            log.error("\(label, privacy: .public) undecodable, left for its owner to set aside")
            return .corrupt
        }
        if preserve(url: url) {
            log.error("\(label, privacy: .public) undecodable — preserved as .corrupt, NOT overwritten")
        } else {
            log.error("\(label, privacy: .public) undecodable — could not be moved aside, kept in place, NOT overwritten")
        }
        return .corrupt
    }

    /// The same for a store that lives in `UserDefaults` (no file to move.
    /// The raw value is kept under `asideKey(key)`, so it is still
    /// recoverable). Only nothing under the key is fresh: a value that is no
    /// data at all is as unreadable as data that does not decode.
    static func load<T: Decodable>(_ type: T.Type, defaultsKey key: String,
                                   defaults: UserDefaults = AppStorageKeys.store,
                                   label: String,
                                   log: Logger = Logger.library) -> Outcome<T> {
        guard let stored = defaults.object(forKey: key) else { return .fresh }
        if let data = stored as? Data, let decoded = try? JSONDecoder().decode(type, from: data) {
            return .loaded(decoded)
        }
        defaults.set(stored, forKey: asideKey(key))
        log.error("\(label, privacy: .public) undecodable — preserved under \(asideKey(key), privacy: .public), NOT overwritten")
        return .corrupt
    }

    /// The key an unreadable value is kept under. It starts with its own
    /// prefix, so it can never begin like a family that travels between
    /// devices (`UserChoiceCatalog.travelingPrefixes` and `familyPrefixes`,
    /// matched with `hasPrefix`): as a suffix (`<key>.corrupt`) the copy of
    /// `radioFavorites`, `radioRecents`, `recentSearches` or `knownServers`
    /// stood one letter away from a family. Fence
    /// `UnreadableStoreTests.noAsideKeyTravels`.
    static func asideKey(_ key: String) -> String { "corrupt." + key }

    /// The write rule of a store that is read, changed and written back
    /// whole, called before its write: a value under `key` that does not
    /// decode as `type` (or is no data at all) is first set aside under
    /// `asideKey(key)`, the same place `load` keeps it, with its
    /// line; then the write goes on. Its reader saw nothing there, so the
    /// write would replace the unreadable value for good; set aside, it
    /// stays recoverable, and the person's new state is kept instead of
    /// refused. A later unreadable value replaces an earlier aside copy:
    /// the last failure is the interesting one, and the line says so.
    static func setAsideUnreadable<T: Decodable>(_ type: T.Type, defaultsKey key: String,
                                                 defaults: UserDefaults = AppStorageKeys.store,
                                                 label: String,
                                                 log: Logger = Logger.library) {
        guard let stored = defaults.object(forKey: key) else { return }
        if let data = stored as? Data, (try? JSONDecoder().decode(type, from: data)) != nil { return }
        let aside = asideKey(key)
        let replaces = defaults.object(forKey: aside) != nil
        defaults.set(stored, forKey: aside)
        log.error("\(label, privacy: .public) unreadable, set aside under \(aside, privacy: .public)\(replaces ? " (replaces the earlier aside copy)" : "", privacy: .public), the new state is written")
    }

    /// The same rule for a store kept as a plain list of texts
    /// (`stringArray(forKey:)`), which reads anything else as none: a value
    /// under `key` that is no such list is set aside before the write.
    static func setAsideUnlessTexts(defaultsKey key: String, defaults: UserDefaults,
                                    label: String, log: Logger = Logger.library) {
        guard let stored = defaults.object(forKey: key), !(stored is [String]) else { return }
        let aside = asideKey(key)
        let replaces = defaults.object(forKey: aside) != nil
        defaults.set(stored, forKey: aside)
        log.error("\(label, privacy: .public) unreadable, set aside under \(aside, privacy: .public)\(replaces ? " (replaces the earlier aside copy)" : "", privacy: .public), the new state is written")
    }

    /// The same rule for a store kept as a table (`dictionary(forKey:)`),
    /// whose reader takes anything that is no table of `value` as none: such
    /// a value under `key` is set aside before the write.
    static func setAsideUnlessTable<V>(of value: V.Type, defaultsKey key: String, defaults: UserDefaults,
                                       label: String, log: Logger = Logger.library) {
        guard let stored = defaults.object(forKey: key), !(stored is [String: V]) else { return }
        let aside = asideKey(key)
        let replaces = defaults.object(forKey: aside) != nil
        defaults.set(stored, forKey: aside)
        log.error("\(label, privacy: .public) unreadable, set aside under \(aside, privacy: .public)\(replaces ? " (replaces the earlier aside copy)" : "", privacy: .public), the new state is written")
    }

    /// Move the unreadable file aside, replacing an older backup: the LAST
    /// failure is the interesting one, and two backups nobody can tell apart
    /// help no one. Answers whether the file now lies aside.
    @discardableResult
    static func preserve(url: URL) -> Bool {
        let backup = url.appendingPathExtension("corrupt")
        // bearable, because a missing older backup is the usual case
        try? FileManager.default.removeItem(at: backup)
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            return true
        } catch {
            return false
        }
    }

    /// The save rule in one place: an EMPTY state must not overwrite a store
    /// that could not be read. A non-empty state may. That is the user
    /// building something new, and refusing it forever would be its own defect.
    static func maySave(isEmpty: Bool, afterCorruptRead: Bool) -> Bool {
        !(isEmpty && afterCorruptRead)
    }
}
