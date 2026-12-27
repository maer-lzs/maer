// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a load failure of a queued item decides. An item whose asset never
/// loads (no network, a dead address) stays failed for good: the player does
/// not try it again, and setting a rate on it plays nothing. Only a new
/// queue plays, so these rules say when the queue is built again.
nonisolated enum FailedLoad {
    /// Whether a load failure stops playback with a hint now: only when the
    /// failed item is the one playing, in the queue that plays now; a late
    /// word from a queue already replaced stops nothing.
    static func stopsPlayback(failedIndex: Int, currentIndex: Int, inCurrentQueue: Bool) -> Bool {
        inCurrentQueue && failedIndex == currentIndex
    }

    /// Whether a load failure further down the queue becomes the point where
    /// playback holds. The queue would never ask it: measured, it skips a
    /// failed item when the one before ends and plays the next file, so the
    /// position jumped a whole file. The queue is cut before the failed
    /// track, and playback stops at its start when the track before ends.
    /// An earlier held point stays: the queue already ends before it.
    static func holdsAhead(failedIndex: Int, currentIndex: Int, inCurrentQueue: Bool,
                           heldAt held: Int?) -> Bool {
        guard inCurrentQueue, failedIndex > currentIndex else { return false }
        return held.map { failedIndex < $0 } ?? true
    }

    /// Whether the queue ran past a file that failed without having played:
    /// the word of the failure is taken on the main actor, and by then the
    /// queue may play the file behind it already. Playback goes back to the
    /// file and holds there, or a whole file is left out without a sign. A
    /// file that was heard and fails afterwards moves nothing, nor does a
    /// word from a queue already replaced, as after a jump over the file. A
    /// song is no chapter: music plays on.
    static func passedUnheard(failedIndex: Int, currentIndex: Int, inCurrentQueue: Bool,
                              heard: Bool, isMusic: Bool) -> Bool {
        inCurrentQueue && failedIndex < currentIndex && !heard && !isMusic
    }

    /// Songs in a row that are left out before playback stops, in an album as
    /// in a list.
    static let lostSongLimit = 3

    /// Whether playback goes on behind the song at `index`, which cannot be
    /// reached (`lost` names it and the ones left out before). Not without a
    /// network or the name of the server, where no song can be reached, and not behind too many in a
    /// row: then something else is wrong than one song.
    static func goesPastASong(at index: Int, lost: Set<Int>, online: Bool, cause: NoticeCause) -> Bool {
        guard online, !cause.concernsEverySong else { return false }
        return !isLastOfTooMany(at: index, lost: lost)
    }

    /// Whether the song at `index` is the last of too many lost in a row.
    static func isLastOfTooMany(at index: Int, lost: Set<Int>) -> Bool {
        (0...max(0, index)).reversed().prefix(while: lost.contains).count >= lostSongLimit
    }

    /// Whether the item that now ends the cut queue has already reached its
    /// end. Measured with a track that fails only after the one before had
    /// ended: the queue does not skip it, it waits at the end of the track
    /// before, whose end signal has passed. Holding at that end would then
    /// wait forever, so playback holds at once. No item left says nothing
    /// by itself: the queue drops an item that played to its end and one
    /// that failed alike, so then the end counts only when it was told.
    static func endHasPassed(position: Double?, duration: Double?, lastTrackEnded: Bool) -> Bool {
        guard let position, let duration else { return lastTrackEnded }
        guard position.isFinite, duration.isFinite, duration > 0 else { return false }
        return position >= duration - 0.1   // progress-fence: the end of a queue item, not the played mark
    }

    /// What a load failure does when the track may have come from a local
    /// file. Measured: a missing or broken local file fails to load and
    /// never fires FailedToPlayToEndTime, so every play built the same file
    /// again and the hint blamed the network.
    enum LocalFallback: Equatable {
        /// Not a local file: the rules above decide as for any item.
        case none
        /// The file is dropped and fetched again in the background; the
        /// track plays on from the server at the same place.
        case stream
        /// Playback stops with the hint that the track is unavailable.
        case unavailable
    }

    /// Only a local file falls back. One way to the server per track
    /// (`retried`: `TrackAttempts.hadItsWayToTheServer`): a local file that
    /// already went that way is unavailable, so is one without network; with
    /// network it streams instead. A streamed track keeps the network rules
    /// after its attempt, because in a dead spot the network is the cause.
    static func localFallback(fromLocalFile: Bool, retried: Bool, online: Bool) -> LocalFallback {
        guard fromLocalFile else { return .none }
        if retried || !online { return .unavailable }
        return .stream
    }

    /// The attempts of the tracks of one item. A track that fails while it
    /// plays gets one retry; a local file gets one way to the server, spent
    /// only when the file is dropped for the server. A retry without network
    /// re-reads the same file and spends no way to the server, so the same
    /// file failing later with network still plays on from the server.
    struct TrackAttempts: Equatable {
        private(set) var retried: Set<Int> = []
        private(set) var sentToServer: Set<Int> = []

        /// A track failed while playing: whether its retry was already
        /// spent (playback stops), and whether to drop its local file now
        /// (only with network, so the server can take over).
        mutating func failedWhilePlaying(_ index: Int, online: Bool) -> (spent: Bool, dropFile: Bool) {
            if retried.contains(index) { return (true, false) }
            retried.insert(index)
            guard online else { return (false, false) }
            sentToServer.insert(index)
            return (false, true)
        }

        /// A local file that failed to load was dropped for the server.
        mutating func sentToServerOnLoad(_ index: Int) {
            retried.insert(index)
            sentToServer.insert(index)
        }

        func hadItsWayToTheServer(_ index: Int) -> Bool { sentToServer.contains(index) }
    }

    /// What a held point does when it fires. A download dropped for the
    /// server needs the network then, not only when the file failed: the
    /// track before plays in between, and without network the track is
    /// unavailable after all.
    static func atFiring(_ held: LocalFallback, online: Bool) -> LocalFallback {
        held == .stream && !online ? .unavailable : held
    }

    /// Whether a play builds the queue anew before it starts: the current
    /// item failed to load, or a stopped failure was not healed yet. The
    /// queue drops a failed item (measured: no current item right after
    /// the failure), so the noted mark carries the case; the status covers
    /// a failed item still in place.
    static func rebuildsBeforePlay(currentItemFailed: Bool, noted: Bool) -> Bool {
        currentItemFailed || noted
    }

    /// Whether a changed network path builds the queue anew, without
    /// starting playback: a stopped failure waits and the path carries again.
    static func rebuildsOnPathChange(noted: Bool, satisfied: Bool) -> Bool {
        noted && satisfied
    }
}
