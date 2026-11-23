// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The ONE collection of what may appear in "Keep
/// listening". Server library, LOCAL files and CATALOG works.
///
/// Third instance of "the row only knows the source it was born from": the
/// row read the server library's `continueListening`, so a locally sideloaded
/// book that is actively playing and a started LibriVox
/// work were structurally invisible. For a serverless user the row was empty
/// while he was in the middle of a book.
///
/// Both extra classes keep their position in the SAME place: the
/// `localPosition` second-backup. So this is one collection, not two add-on
/// points. The next class plugs in here instead of being forgotten again.
///
/// Fourth instance: an episode heard of a show nobody follows (browsed, or
/// a radio play from a feed of the catalogue) was in none of the sources:
/// episodes came only from the followed shows' `nextUp`. It keeps its
/// position in the same place, so its rule lives here (`startedEpisodes`);
/// an episode of a followed show stays out, so it stands once.
nonisolated enum ContinueSources {
    /// A started title outside the server library.
    struct Extra: Equatable {
        let id: String
        let position: Double
        let updatedAtMs: Double
        let duration: Double
    }

    /// Which id namespaces carry their progress locally.
    static func isLocallyTracked(_ id: String) -> Bool {
        ItemNamespace.isLocal(id) || ItemNamespace.isCatalog(id)
    }

    /// THE switch, and it has two sides that must never both be true.
    ///
    /// An entry started as an ALBUM track is music: it has no place to return
    /// to in the product sense, so it belongs in "Listen Again" and must leave
    /// Continue. Otherwise the same title stands in both rows, and the row
    /// that drops duplicates (Listen Again) would drop it, leaving the feature
    /// with no effect at all.
    ///
    /// **An entry WITHOUT a form is not guessed.** It behaves exactly as it did
    /// before: Continue keeps it, "Listen Again" never shows it. That is what
    /// makes this change invisible for everything already on the device.
    static func belongsInContinue(_ stored: [Double]) -> Bool {
        ProgressMark.markedForm(stored) != .album
    }

    /// "started" must be asked of the SAME won source the start uses,
    /// not of the raw cached progress. Measured: a downloaded book whose cached
    /// detail froze at zero counted as unbegun and fell out of the Continue row
    /// entirely. The third appearance of the frozen zero, after the null start
    /// and the false 00:00 display.
    ///
    /// The flushed witness is what this device last pushed, so it is proof of
    /// having started even when every server-fed value says otherwise.
    static func isStarted(serverSaysStarted: Bool,
                          flushed: [Double]?,
                          finished: Bool = false,
                          minimumSeconds: Double = 30) -> Bool {
        // The witness proves HAVING STARTED. It says nothing about the end,
        // and it must not outvote the finished answer. Measured on a book that
        // stood at exactly its duration with the server flag set: the row kept
        // it anyway, because this device had once pushed a position and the
        // push was read as "started". A witness for the beginning cannot
        // decide a question about the end.
        if finished { return false }
        if serverSaysStarted { return true }
        guard let flushed, flushed.count >= 2 else { return false }
        return flushed[0] >= minimumSeconds
    }

    /// Read the started titles from the second-backup store. Pure over the
    /// passed dictionary so the rule is testable without UserDefaults.
    ///
    /// **Dedupe rule:** an ABS book that is additionally downloaded
    /// stays ONE entry. The server identity leads, so ids the server library
    /// already knows are skipped here. Local sideloads are their own identity.
    static func started(in defaults: [String: Any],
                        serverKnows: Set<String>,
                        minimumSeconds: Double = 30) -> [Extra] {
        started(positions: ListeningStore.positions(inDictionary: defaults),
                serverKnows: serverKnows, minimumSeconds: minimumSeconds)
    }

    /// The same over the position entries by item id, as the store holds them.
    static func started(positions: [String: [Double]],
                        serverKnows: Set<String>,
                        minimumSeconds: Double = 30) -> [Extra] {
        var out: [Extra] = []
        for (id, stored) in positions {
            guard isLocallyTracked(id), !serverKnows.contains(id), stored.count >= 2 else { continue }
            guard belongsInContinue(stored) else { continue }
            // The BOOKS-tab rows ask the ONE membership test. A jam:
            // album and a track-addressed lva: id are music, whatever their
            // (possibly missing) started form says. Unknown stays visible.
            guard MediaFamily.booksTabMember(id, markedForm: ProgressMark.markedForm(stored))
            else {
                if MediaFamily.of(id) == .unknown {
                    Logger.library.notice("CONTINUE unknown namespace filtered: \(id, privacy: .public)")
                }
                continue
            }
            let position = stored[0]
            // A few seconds are a tap, not a started book.
            guard position >= minimumSeconds else { continue }
            let duration = ProgressMark.markedDuration(stored) ?? 0
            // Finished titles belong to "played", not to "keep listening".
            // Asked through the ONE played rule, never re-implemented here
            // (the project fence caught exactly that in the first draft).
            if duration > 0, ProgressMark.isPlayed(stored: stored, currentDuration: duration,
                                                   tail: PlayedTail.seconds(forItemId: id)) {
                continue
            }
            out.append(Extra(id: id, position: position,
                             updatedAtMs: stored[1], duration: duration))
        }
        return out.sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    /// The duration of an entry and whether it counts as heard.
    static func heard(_ id: String, stored: [Double], otherDuration: Double) -> (duration: Double, isHeard: Bool) {
        let duration = ProgressMark.markedDuration(stored) ?? otherDuration
        return (duration, duration > 0 && ProgressMark.isPlayed(stored: stored, currentDuration: duration,
                                                                tail: PlayedTail.seconds(forItemId: id)))
    }

    /// The fourth class: episodes begun of shows nobody follows (browsed,
    /// or a radio play from a feed of the catalogue), newest first. They
    /// join the EPISODE stream of the rows (`SharedRows.continueStreams`),
    /// never the books: the books tab and the preload read the books. An
    /// episode of a followed show comes through its show (`nextUp`), so it
    /// stands once. The same edges as a book: a tap is no beginning, a
    /// heard episode leaves.
    ///
    /// An entry carries a duration only when the player knew one while it
    /// was written; without it the feed's duration (`feedDuration`) speaks.
    /// The played rule is asked every time, so an episode marked as heard
    /// (whose mark needs no duration) leaves too. Only an episode whose
    /// length nobody knows stays, because nothing can tell its end.
    static func startedEpisodes(positions: [String: [Double]],
                                episodeIsFollowed: (String) -> Bool,
                                feedDuration: (String) -> Double = { _ in 0 },
                                minimumSeconds: Double = 30) -> [Extra] {
        var out: [Extra] = []
        for (id, stored) in positions {
            guard ItemNamespace.isRSS(id), !episodeIsFollowed(id), stored.count >= 2,
                  stored[0] >= minimumSeconds else { continue }
            let duration = ProgressMark.markedDuration(stored) ?? feedDuration(id)
            if ProgressMark.isPlayed(stored: stored, currentDuration: duration,
                                     tail: PlayedTail.seconds(forItemId: id)) {
                continue
            }
            out.append(Extra(id: id, position: stored[0], updatedAtMs: stored[1], duration: duration))
        }
        return out.sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    /// The other side of the same switch: titles started as album tracks, newest
    /// first. The catalogue input of the "Listen Again" row.
    ///
    /// Deliberately WITHOUT a minimum-seconds threshold, unlike `started`
    /// above. The sibling class decides it: a radio station tapped and left
    /// after five seconds stands in "recently played" too, because that row
    /// answers "what did I play", not "what did I get into". Inventing a
    /// different number for the same row would be the asymmetry, not the
    /// symmetry.
    static func positionless(in defaults: [String: Any],
                             serverKnows: Set<String>,
                             hiddenMarkers: [String: Double] = [:],
                             deadStore: UserDefaults = .standard) -> [Extra] {
        positionless(positions: ListeningStore.positions(inDictionary: defaults), serverKnows: serverKnows,
                     hiddenMarkers: hiddenMarkers, deadStore: deadStore)
    }

    /// The same over the position entries by item id, as the store holds them.
    static func positionless(positions: [String: [Double]],
                             serverKnows: Set<String>,
                             hiddenMarkers: [String: Double] = [:],
                             deadStore: UserDefaults = .standard) -> [Extra] {
        var out: [Extra] = []
        for (id, stored) in positions {
            guard isLocallyTracked(id), !serverKnows.contains(id), stored.count >= 2 else { continue }
            // "Remove from Listen Again": the same marker the Continue
            // cards use; newer progress brings the tile back on its own.
            guard !ContinueHidden.isHidden(id: id, lastUpdate: stored[1], markers: hiddenMarkers)
            else { continue }
            // The started FORM is the primary witness; the ID FORM is the
            // second: a jam: id or a track-addressed lva: id is music
            // by construction. Pre-form stock (started before the form
            // existed) must reach the music row instead of vanishing when
            // the books tab rightly refuses it.
            let isMusicById = id.hasPrefix(FreeCatalog.jamendoPrefix) || id.hasPrefix(MusopenCatalog.prefix)
                || (id.hasPrefix(FreeCatalog.archivePrefix) && CatalogSongID.isSong(id))
            guard ProgressMark.markedForm(stored) == .album || isMusicById else { continue }
            // A nameless tile that does not play: the dead mark used to be
            // read ONLY while building the catalog rows. This row reads the
            // listening history and passed it by. An item the source no
            // longer knows now leaves this row too.
            //
            // The ENTRY stays: a position belongs to the user, and the mark
            // ages. Only the tile goes.
            guard !DeadCatalogItems.isDead(id, defaults: deadStore) else { continue }
            out.append(Extra(id: id, position: stored[0], updatedAtMs: stored[1],
                             duration: ProgressMark.markedDuration(stored) ?? 0))
        }
        return out.sorted { $0.updatedAtMs > $1.updatedAtMs }
    }
}
