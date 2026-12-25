// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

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
        nil
    }

    /// The show's part of an episode's id, nil for every other id.
    static func show(of id: String) -> String? { parts(id).map { String($0.show) } }

    /// Whether the id has the form of an outward name.
    static func isName(_ id: String) -> Bool {
        false
    }

    /// The outward name of an id; nil for an id that is no feed's episode
    /// and for one that is a name already.
    static func of(_ id: String) -> String? {
        nil
    }

    /// What a build that writes outward names calls the episode: the name
    /// when the document holds it already or the id carries an address with
    /// access, else the id.
    static func of(_ id: String, held: Set<String>) -> String {
        id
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
        named = []
        ownIds = [:]
    }

    /// Whether any name found its episode.
    var knowsAny: Bool { !ownIds.isEmpty }

    /// The id on this device; an unknown name and every other id unchanged.
    func own(_ id: String) -> String { id }

    /// An outward name whose episode this device does not know. It stays in
    /// the document and never comes into the stock: there it would later lay
    /// its old stand over a newer one.
    func isUnknown(_ id: String) -> Bool { false }

    /// Whether the id stands in the document as the name of another id.
    func isOutward(_ id: String) -> Bool { false }

    /// The name to write the episode under: its outward name when the
    /// document holds it, else the id. Without this a build that reads
    /// would lay open again what a later one replaced.
    func written(_ id: String) -> String {
        id
    }
}
