// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// One entry of a kept catalogue stock. Deliberately narrow: what a tile
/// shows and what the shelf assignment asks, nothing else.
///
/// Measured before it was cut this way: the fields cost 259-322 B per entry
/// across the five collections, and the subjects are 13 % of that. Dropping
/// them would have saved almost nothing and destroyed the shelf assignment,
/// so they stay.
nonisolated struct CatalogStockEntry: Codable, Sendable, Equatable {
    var id: String
    var title: String
    var creator: String?
    var subjects: [String]
    /// The popularity the source stated when the stock was taken. It ages,
    /// which is why the ordering of a row is not taken from here alone.
    var downloads: Int?
    /// The stated licence. Absent means absent: the capsule says "rights
    /// not stated" and the download path stays closed. Never guessed.
    var licenseurl: String?
    var year: String?
    /// Gutenberg only: the work is music (`GutenbergMusic`). nil in a stock
    /// taken before the class was read; optional, so such a stock decodes.
    var music: Bool?
}

/// A whole collection, as kept. The stock is DERIVED data: it can be thrown
/// away at any time and the app still works through the day store and the
/// placeholder, which stay the fallback rather than becoming dead code.
nonisolated struct CatalogStock: Codable, Sendable {
    /// Which collection this is (`librivoxaudio`, `georgeblood`, …). The
    /// same surface key the day store files its answers under.
    var surface: String
    /// When the stock was last brought up to date, seconds since epoch. The
    /// refresh rule reads it; the whole fetch goes by `wholeAt`.
    var takenAt: Double
    /// When the collection was last fetched whole, seconds since epoch; nil
    /// in a stock written before it was kept apart from `takenAt`.
    var wholeAt: Double?
    /// The newest source marker seen, so the next fetch asks for what came
    /// after it instead of pulling everything again.
    var watermark: String?
    var entries: [CatalogStockEntry]

    /// Popularity that the stock's own source does not state, gathered
    /// separately. The Gutenberg dump carries no download counts, so the
    /// order of a shelf would have to be invented without this.
    ///
    /// OPTIONAL, and that is not decoration: a non-optional field added
    /// later makes the synthesised decoder THROW on every stock already on
    /// a device, and the read site would quietly see "no stock at all".
    var popularity: [String: Int]?
    /// How far the enumeration got. It runs page by page and may be
    /// interrupted at any time; the next run continues here instead of
    /// starting over.
    var popularityPage: Int?
    /// Where the FIRST fetch stood when it was interrupted. The scrape
    /// cursor is a resumable position, so an app switch costs the last
    /// slice and never the run.
    var fetchCursor: String?
    /// When an unfinished fetch asked its first slice, seconds since epoch;
    /// nil in a whole stock. Optional, so an older stock decodes.
    var begunAt: Double?
    /// Whether the enumeration reached the end. Until then a shelf keeps
    /// asking the service, because a PARTIAL ranking would silently order a
    /// shelf by "what we happened to have fetched".
    var popularityComplete: Bool?
    /// The whole ranking belongs to an earlier dump and is being gathered
    /// anew from its first page. The old counts order the shelves until the
    /// new ones are whole. Optional, so an older stock decodes.
    var popularityRenewing: Bool?

    /// The popularity of an entry, whoever knows it. The stock's own field
    /// first, because a source that states it is the better witness.
    func downloads(of entry: CatalogStockEntry) -> Int? {
        entry.downloads ?? popularity?[entry.id]
    }
}

/// The rules over a stock. Pure, so they are testable without a network and
/// without a disk.
nonisolated enum CatalogStockRules {
    /// When a kept stock was last updated, for the quiet line under it: only
    /// for a ready stock whose run was already due a day ago, on the same
    /// day clock (a daily catalog after more than one day change, a dump
    /// after more than its `fullRefetchDays`). Only the age counts: a
    /// Gutenberg stock waiting for its class (`needsClass`) is not old.
    /// A stock never taken (`takenAt` 0) says nothing.
    static func lastUpdatedLine(_ stock: CatalogStock?, isDump: Bool, isReady: Bool, now: Date) -> Date? {
        guard isReady, let stock, stock.takenAt > 0 else { return nil }
        let dayAgo = now.addingTimeInterval(-86_400)
        let dueADayAgo = isDump ? needsFullRefetch(stock, now: dayAgo) : needsRefresh(stock, now: dayAgo)
        return dueADayAgo ? Date(timeIntervalSince1970: stock.takenAt) : nil
    }

    /// The gate of the browse-everything shelf for the archive
    /// audiobooks: only entries with a DECLARED licence enter. The
    /// popularity order amplified pirate uploads to the top of the
    /// unfiltered stock; a declared licence
    /// is a positive inclusion heuristic, not a guarantee, and the tiles'
    /// as-stated capsules keep saying exactly that. ONE place on
    /// purpose: if the review finds the heuristic insufficient, the next
    /// stage (a curated subset) is a change HERE and nowhere else. Other
    /// sources pass unfiltered; their browse shelves have a different
    /// stock nature.
    static func browseEligible(_ entry: CatalogStockEntry,
                               source: CatalogSource) -> Bool {
        // Gutenberg's music stands in the classical area (`GutenbergMusic`).
        if source == .gutenberg { return entry.music != true }
        guard source == .archiveBooks else { return true }
        return FreeCatalog.mayDownload(licenceURL: entry.licenseurl)
    }

    /// Does this entry belong on that shelf? EXACTLY, never as a substring.
    ///
    /// The substring form is what once put a didactic drama into the crime
    /// shelf, and moving the assignment from the server into the app is
    /// exactly the moment that class could come back. It does not: the
    /// comparison is over whole terms, case-folded.
    static func belongs(_ entry: CatalogStockEntry, toShelfTerms terms: [String]) -> Bool {
        guard !terms.isEmpty else { return false }
        let wanted = Set(terms.map { $0.lowercased() })
        for subject in entry.subjects {
            // The ONE shared normalisation (";", ",", " -- "), each part
            // compared whole.
            for part in CatalogGenreAxis.normalizedParts(subject) {
                if wanted.contains(part) { return true }
            }
            if wanted.contains(subject.lowercased()) { return true }
        }
        return false
    }

    /// Every id once, the last of its entries winning (a later fetch is
    /// the fresher word), in the order the ids first came. A stock a full
    /// refetch appended to the old one is healed by it at its next read.
    static func deduplicated(_ entries: [CatalogStockEntry]) -> [CatalogStockEntry] {
        var last: [String: CatalogStockEntry] = [:]
        var order: [String] = []
        for entry in entries {
            if last[entry.id] == nil { order.append(entry.id) }
            last[entry.id] = entry
        }
        return order.compactMap { last[$0] }
    }

    /// Merge a freshly fetched slice into the kept stock.
    ///
    /// **A failed fetch never reaches this**, and an EMPTY one may not empty
    /// the stock: that is the class where a generator exited cleanly and
    /// left a dead data file behind. An empty slice therefore keeps
    /// everything and only moves the timestamp.
    static func merged(_ kept: [CatalogStockEntry],
                       with fresh: [CatalogStockEntry]) -> [CatalogStockEntry] {
        guard !fresh.isEmpty else { return kept }
        var byId = Dictionary(kept.map { ($0.id, $0) }) { first, _ in first }
        for entry in fresh { byId[entry.id] = entry }
        return Array(byId.values).sorted { $0.id < $1.id }
    }

    /// One page of gathered popularity applied to the CURRENT stock: only
    /// the popularity fields move, entries, stamp and cursor stay whatever
    /// the file holds now. The gatherer reloads before every page, so a
    /// fetch that finished in between is never written over.
    /// Once a ranking was whole it stays in use while it is renewed.
    static func withPopularity(_ current: CatalogStock, counts: [String: Int],
                               nextPage: Int, complete: Bool) -> CatalogStock {
        var stock = current
        stock.popularity = counts
        stock.popularityPage = nextPage
        stock.popularityComplete = complete || current.popularityComplete == true
        if complete { stock.popularityRenewing = nil }
        return stock
    }

    /// The stock after a new dump: its ranking is gathered from the first
    /// page again, and the counts it has stay until then.
    static func renewingPopularity(_ current: CatalogStock) -> CatalogStock {
        var stock = current
        stock.popularityPage = 1
        stock.popularityRenewing = current.popularityComplete == true ? true : nil
        return stock
    }

    /// Whether the gathering of the popularity has nothing left to do.
    static func popularityIsWhole(_ stock: CatalogStock) -> Bool {
        stock.popularityComplete == true && stock.popularityRenewing != true
    }

    /// An unfinished stock: it carries the cursor and therefore says of
    /// itself that it is not whole. The stamp stays at zero until the run
    /// is whole, so a partial stock never looks like today's answer to
    /// the refresh rule; a cursor beside a valid stamp cannot exist.
    static func partial(_ current: CatalogStock?, surface: String,
                        entries: [CatalogStockEntry], cursor: String?, begunAt: Double? = nil) -> CatalogStock {
        var stock = current ?? CatalogStock(surface: surface, takenAt: 0, watermark: nil, entries: [])
        stock.entries = entries
        stock.fetchCursor = cursor
        stock.begunAt = begunAt
        stock.takenAt = 0
        return stock
    }

    /// What `ensure` is about to do with what the file held, as one word
    /// for the log: `ready` (nothing to fetch now), `delta` (a day has
    /// passed, one request per collection), `resume` (a partial run with
    /// its cursor), `full` (nothing usable, or the monthly whole fetch).
    /// A partial run keeps `takenAt` at zero, so without this word every
    /// start after an interrupted run read as "indexing from scratch".
    /// `isDump` is the Gutenberg dump, which has no daily delta.
    static func loadVerdict(_ stock: CatalogStock?, isDump: Bool, now: Date = Date()) -> String {
        guard let stock else { return "full" }
        if stock.fetchCursor != nil { return "resume" }
        if stock.takenAt <= 0 { return "full" }
        if needsFullRefetch(stock, now: now) { return "full" }
        if needsRun(stock, isDump: isDump, now: now) { return "delta" }
        return "ready"
    }

    /// Whether a kept, whole stock asks the network at all. An archive
    /// collection asks for what is new once a day, and for the whole every
    /// `fullRefetchDays`, also when the day's news are in already. The Gutenberg dump has
    /// no such question: it can only be fetched whole, 21 MB in six
    /// slices, so it runs on the first start and then only every
    /// `fullRefetchDays`, and between two full runs it asks nothing, not
    /// even for the file's size.
    static func needsRun(_ stock: CatalogStock, isDump: Bool, now: Date = Date()) -> Bool {
        // A Gutenberg stock taken before the class was read fetches again
        // once instead of waiting up to 30 days.
        isDump ? needsFullRefetch(stock, now: now) || GutenbergMusic.needsClass(stock)
            : needsRefresh(stock, now: now) || needsFullRefetch(stock, now: now)
    }

    /// Has a day changed since the stock was taken? Bound to the same day
    /// change as the rotation and the day store, so there is one clock and
    /// not three.
    static func needsRefresh(_ stock: CatalogStock, now: Date = Date()) -> Bool {
        CatalogRotation.dayIndex(on: Date(timeIntervalSince1970: stock.takenAt))
            < CatalogRotation.dayIndex(on: now)
    }

    /// How many days a stock may live before it is fetched WHOLE again.
    /// The download counts drift slowly, and the daily run only adds what is
    /// new, so nothing would ever correct them.
    static let fullRefetchDays = 30

    /// Whether an unfinished half is still worth going on with: one begun
    /// longer ago than a stock may live is no part of today's collection.
    static func goesOn(_ half: CatalogStock, now: Date = Date()) -> Bool {
        guard half.fetchCursor != nil else { return false }
        guard let begun = half.begunAt else { return true }
        return CatalogRotation.dayIndex(on: now) - CatalogRotation.dayIndex(on: Date(timeIntervalSince1970: begun)) < fullRefetchDays
    }

    /// Time for a full re-fetch? Same clock as everything else, counted in
    /// day changes rather than in a rolling span.
    static func needsFullRefetch(_ stock: CatalogStock, now: Date = Date()) -> Bool {
        let taken = CatalogRotation.dayIndex(on: Date(timeIntervalSince1970: stock.wholeAt ?? stock.takenAt))
        return CatalogRotation.dayIndex(on: now) - taken >= fullRefetchDays
    }
}
