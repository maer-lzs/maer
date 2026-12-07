// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The app's side of the rows of the large and medium "Continue": which
/// source a title belongs to, and the rows of one pass of the home page.
/// Pure; which rows a new title replaces and what the widget shows of them
/// is `WidgetRows`, shared with the widget.
nonisolated enum ContinueBySource {
    /// Whether a pass writes the rows: never one older than the rows
    /// written. A pass computed before a server left can land after its
    /// rows went (`ContinueRowsWriter.forgetServer`, at that moment) and
    /// would write its titles back. A pass that keeps the stored moment
    /// (`keepingStanding`) writes.
    static func takesPass(passAtMs: Double, storedPassAtMs: Double?) -> Bool {
        passAtMs >= (storedPassAtMs ?? -.infinity)
    }

    /// The source of a title is its tab, by the app's one assignment
    /// (`MediaFamily.kind(for:markedForm:)`): a catalogue album is music, a
    /// reading an audiobook. Nil for an id no family knows.
    static func source(for id: String, markedForm: ProgressMark.StartedForm? = nil) -> WidgetSource? {
        MediaFamily.kind(for: id, markedForm: markedForm).flatMap { WidgetSource(rawValue: $0.rawValue) }
    }

    /// The rows after a change of sources, without waiting for a home pass
    /// that may not come: the rows that still stand on the home page stay
    /// (`standsAfterSwitch`), the others go. The moment of the pass stays
    /// too, so a title heard after it still joins; only when the snapshot's
    /// own title no longer stands does the moment become `nowMs`, so it
    /// stays out as well.
    static func keepingStanding(_ stored: ContinueRows?, snapshotItemId: String?, nowMs: Double,
                                sourceRead: (String) -> Bool) -> (rows: [WidgetSourceRow], passAtMs: Double) {
        let rows = (stored?.rows ?? []).filter { standsAfterSwitch($0.itemId, sourceRead: sourceRead) }
        let snapshotGone = snapshotItemId.map { !standsAfterSwitch($0, sourceRead: sourceRead) } ?? false
        return (rows, snapshotGone ? nowMs : (stored?.passAtMs ?? nowMs))
    }

    /// Whether a title stands on the home page with the sources as they are
    /// now. A station heard, an RSS episode and a catalogue track stand
    /// from what this device holds: a switch stops their traffic, never the
    /// view of what was heard, so they stand with their source off. Any
    /// other title stands while the home page reads its source
    /// (`sourceRead`, the session's `isAvailable`).
    static func standsAfterSwitch(_ id: String, sourceRead: (String) -> Bool) -> Bool {
        ItemNamespace.isRadio(id) || ItemNamespace.isRSS(id) || ItemNamespace.isCatalog(id) || sourceRead(id)
    }

    /// Whether a title's source still counts as read after a switch: an
    /// available source does, and so does one whose stored access could not
    /// be read yet, which is not signed out. Pure.
    static func sourceStands(available: Bool, accessUnknown: Bool) -> Bool {
        available || accessUnknown
    }

    /// What the home page knows of one title of its rows.
    struct Card: Equatable {
        var title: String
        var subtitle: String?
        var kindSymbol: String
        var markedForm: ProgressMark.StartedForm?
        var isLive: Bool
        /// The progress on this device and the one the server reports.
        var local: BookProgress?
        var server: BookProgress?
        var duration: Double?
    }

    /// The newer of the device's and the server's progress, nil when
    /// neither is known.
    static func progress(of card: Card) -> BookProgress? {
        [card.local, card.server].compactMap { $0 }.max { $0.lastUpdate < $1.lastUpdate }
    }

    /// The rows of one pass of the home page: every title its "Continue"
    /// and "Listen Again" show, with its moment in milliseconds, a row each,
    /// of which `WidgetRows.merged` keeps what a widget can show. The home
    /// page has already left out what it does not show (finished, hidden);
    /// nothing of an earlier pass stays, so a title the home page no longer
    /// shows (its server removed, another account) leaves the rows.
    static func rows(of moments: [(id: String, ms: Double)], card: (String) -> Card?) -> [WidgetSourceRow] {
        var rows: [WidgetSourceRow] = []
        for moment in moments {
            guard let card = card(moment.id),
                  let source = source(for: moment.id, markedForm: card.markedForm) else { continue }
            let progress = card.isLive ? nil : progress(of: card)
            let length = card.duration ?? 0
            let left = progress.flatMap { done -> Double? in
                guard length > 0 else { return nil }
                return max(length - (done.currentTime ?? done.fraction * length), 0)
            }
            let row = WidgetSourceRow(source: source, itemId: moment.id, title: card.title, subtitle: card.subtitle,
                                      fraction: progress?.fraction, remainingText: left.map(DurationText.remaining(seconds:)),
                                      isLive: card.isLive, kindSymbol: card.kindSymbol,
                                      cover: WidgetCoverStore.continueRows.name(for: moment.id), playedAt: moment.ms)
            rows = WidgetRows.merged(row, into: rows)
        }
        return rows
    }
}
