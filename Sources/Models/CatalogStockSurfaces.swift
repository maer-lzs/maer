// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a catalogue stock run needs to know about a surface from its KEY
/// alone, so the runs can start when the app opens instead of when a page
/// appears; the indexing runs start with the app and survive an update.
/// Pure.
nonisolated enum CatalogStockSurfaces {
    /// How a surface's stock is fetched.
    enum Fetch: Equatable, Sendable {
        /// Gutenberg's catalogue dump, sliced by `Range`.
        case dump
        /// An archive.org query, scraped with a cursor.
        case archive(String)
    }

    /// The fetch of a surface, or nil for a key no page runs a stock for.
    /// The same answers the pages give (`CatalogSourcePage`,
    /// `ArchiveMusicPages`), read from the same places.
    static func fetch(for surface: String) -> Fetch? {
        if surface == CatalogSource.gutenberg.rawValue { return .dump }
        if let source = CatalogSource(rawValue: surface),
           let query = ArchiveOrgClient.archiveBaseQuery(for: source) {
            return .archive(query)
        }
        if let area = ArchiveMusicCatalog.shelf(key: surface) {
            return .archive(area.query)
        }
        return nil
    }

    /// Whether a run may reach the network for this surface: every source
    /// that serves its host must be allowed. A run at the app's start has no
    /// page that could only appear with the source on, so it asks the
    /// switch itself.
    /// The surface's own source must be allowed as well, where it is not
    /// the one of the host: the LibriVox stock comes from archive.org, and
    /// before, LibriVox off with Internet Archive on still loaded it.
    static func mayRun(surface: String, allowed: (ExternalSource) -> Bool) -> Bool {
        let host = host(forSurface: surface)
        let serving = ExternalSources.all.filter { $0.hosts.contains(host) }
        if let own = ownSource(forSurface: surface), !allowed(own) { return false }
        return !serving.isEmpty && serving.allSatisfy(allowed)
    }

    /// The source a surface belongs to when it is not the source of its
    /// host; nil for the others.
    static func ownSource(forSurface surface: String) -> ExternalSource? {
        surface == ExternalSources.librivox.key ? ExternalSources.librivox : nil
    }

    /// The host a surface's run speaks to: every archive.org collection is
    /// the one archive.org, whatever our surface calls it.
    static func host(forSurface surface: String) -> String {
        switch surface {
        case "gutenberg": return "gutendex.com"
        default: return "archive.org"
        }
    }

    /// Every surface that has a stock run: the catalogue sources with a
    /// fetch, then the music shelves, in the order the app shows them.
    static var all: [String] {
        CatalogSource.allCases.map(\.rawValue).filter { fetch(for: $0) != nil }
            + ArchiveMusicCatalog.all.map(\.key)
    }

    /// The order the runs take at the app's start: the collections this
    /// device already holds a file for first (an unfinished run continues
    /// before a new one begins), then every other one in `all`. Each
    /// surface once. Whether its source is on is asked per surface.
    static func startOrder(known: [String], all: [String] = all) -> [String] {
        var seen = Set<String>()
        return (known + all).filter { seen.insert($0).inserted }
    }

    /// The end of the name of a stock's new half (`CatalogStockStore.next(of:)`).
    static let nextSuffix = ".next"

    /// The surfaces this device holds a stock or an unfinished dump for,
    /// derived from the file names in the stock directory. The new half of a
    /// stock (`CatalogStockStore.next(of:)`) counts for its surface.
    static func known(inDirectoryNamed names: [String]) -> [String] {
        let surfaces = names.compactMap { name -> String? in
            if name.hasSuffix(".json") {
                let surface = name.dropLast(".json".count)
                return String(surface.hasSuffix(nextSuffix) ? surface.dropLast(nextSuffix.count) : surface)
            }
            if name.hasSuffix(CatalogStockFetch.partialSuffix) {
                return String(name.dropLast(CatalogStockFetch.partialSuffix.count))
            }
            return nil
        }
        return Array(Set(surfaces)).sorted()
    }
}
