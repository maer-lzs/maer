// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CryptoKit
import Foundation

/// The outward name of a feed's episode in the documents that travel.
///
/// An episode without a GUID is named by its audio address on the device
/// (`rss:<feedKey>:<address>`), and the address of a private feed carries
/// access. Its outward name is `rss:<feedKey>:s:<32 hex digits>`, the start
/// of SHA-256 over the UTF-8 bytes of everything after the feed key, exactly
/// as they stand. The id on the device never changes.
///
/// This build READS outward names and writes the ids as before, with one
/// exception: a name that already stands in a document is written on
/// (`EpisodeNames.written`). `of(_:held:)` is what a later build writes.
nonisolated enum OutwardEpisodeName {
    static let mark = "s:"
    static let digits = 32

    /// The show's part (`rss:<feedKey>:`) and the episode's own part, split
    /// by bytes: a mark that joins the colon to the next sign would hide it
    /// from a search by characters.
    private static func parts(_ id: String) -> (show: Substring, own: Substring)? {
        guard ItemNamespace.isRSS(id), let space = ItemNamespace.of(id) else { return nil }
        let bytes = id.utf8
        let key = bytes.index(bytes.startIndex, offsetBy: space.utf8.count)
        guard let colon = bytes[key...].firstIndex(of: 0x3A) else { return nil } // the colon
        let own = bytes.index(after: colon)
        return (id[..<own], id[own...])
    }

    /// The show's part of an episode's id, nil for every other id.
    static func show(of id: String) -> String? { parts(id).map { String($0.show) } }

    /// Whether the id has the form of an outward name.
    static func isName(_ id: String) -> Bool {
        guard let own = parts(id)?.own.utf8, own.count == mark.utf8.count + digits, own.starts(with: mark.utf8) else { return false }
        return own.dropFirst(mark.utf8.count).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// The outward name of an id; nil for an id that is no feed's episode
    /// and for one that is a name already.
    static func of(_ id: String) -> String? {
        guard !isName(id), let parts = parts(id) else { return nil }
        let digest = SHA256.hash(data: Data(parts.own.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(parts.show)\(mark)\(digest.prefix(digits))"
    }

    /// What a build that writes outward names calls the episode: the name
    /// when the document holds it already or the id carries an address with
    /// access, else the id.
    static func of(_ id: String, held: Set<String>) -> String {
        guard let name = of(id), let own = parts(id)?.own else { return id }
        return held.contains(name) || PodcastFeedAddress.isAddressWithAccess(String(own)) ? name : id
    }
}

/// The names of one document, against the episodes this device knows.
nonisolated struct EpisodeNames: Sendable {
    /// Outward name to the id on this device.
    private let ownIds: [String: String]
    /// The outward names the document holds.
    let named: Set<String>

    /// `document` and `device` are the ids as they stand there; a name can
    /// lie on the device too, taken in by an earlier build. What the device
    /// holds under its own ids counts as known. `known` is asked only when a
    /// name stands on either side, and only the shows of those names are
    /// hashed.
    init(document: some Sequence<String>, device: [String] = [], known: () -> [String]) {
        named = Set(document.filter(OutwardEpisodeName.isName))
        var names = named
        var own: [String] = []
        for id in device {
            if OutwardEpisodeName.isName(id) { names.insert(id) } else { own.append(id) }
        }
        guard !names.isEmpty else {
            ownIds = [:]
            return
        }
        let shows = Set(names.compactMap(OutwardEpisodeName.show(of:)))
        var ids: [String: String] = [:]
        for id in known() + own {
            guard let show = OutwardEpisodeName.show(of: id), shows.contains(show) else { continue }
            // A GUID can have the form of a name; then it is the episode itself.
            if OutwardEpisodeName.isName(id) { ids[id] = id } else if let name = OutwardEpisodeName.of(id), ids[name] == nil { ids[name] = id }
        }
        ownIds = ids.filter { names.contains($0.key) }
    }

    /// Whether any name found its episode.
    var knowsAny: Bool { !ownIds.isEmpty }

    /// The id on this device; an unknown name and every other id unchanged.
    func own(_ id: String) -> String { ownIds[id] ?? id }

    /// An outward name whose episode this device does not know. It stays in
    /// the document and never comes into the stock: there it would later lay
    /// its old stand over a newer one.
    func isUnknown(_ id: String) -> Bool { OutwardEpisodeName.isName(id) && ownIds[id] == nil }

    /// Whether the id stands in the document as the name of another id.
    func isOutward(_ id: String) -> Bool { OutwardEpisodeName.isName(id) && ownIds[id] != id }

    /// The name to write the episode under: its outward name when the
    /// document holds it, else the id. Without this a build that reads
    /// would lay open again what a later one replaced.
    func written(_ id: String) -> String {
        guard !named.isEmpty, let name = OutwardEpisodeName.of(id), named.contains(name) else { return id }
        return name
    }
}
