// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the player knows when a sync starts, as values. Every fact here is
/// fixed for the length of one sync: the provider is a constant, and the pot
/// and the podcast namespace are rules over the item id. The one fact that
/// can change during the write, whether anything happened since the load,
/// is not part of it (see `SyncPlan.local(eventSinceLoad:)`).
nonisolated struct SyncState: Equatable, Sendable {
    var startSourceResolved: Bool
    var currentTime: Double
    var lastSyncedTime: Double
    var suspiciousDropThreshold: Double
    var suppressConflict: Bool
    var conflictPending: Bool
    /// The source is Audiobookshelf, whose write is followed by a read of the
    /// moment and which takes the crash backup of a book over.
    var progressSync: Bool
    /// Whether the server keeps the title's place, and is asked first.
    var serverPlace: ServerPlace
    var podcastEpisode: Bool
    var potCarries: Bool
    /// The device plays, or it stopped a running piece and the write of
    /// that stand has not landed yet. A device that only holds the item
    /// owes no stand.
    var owesStand: Bool = true
    /// Nothing sounded since the last play began, and no pause of the person
    /// still waits to go out.
    var playsUnheard: Bool = false
    /// Durations before the place are estimated (a Gutenberg work started
    /// before all were read): the place is not a stand yet.
    var durationsEstimated: Bool = false
    /// The source's access is another account's now: this title was heard
    /// by the one before.
    var accountReplaced: Bool = false
    /// The title starts over and nobody heard a second of it.
    var startOverUnheard: Bool = false
    /// Another device's place won and is not reached yet, also after a try
    /// that missed one behind the player: the one here lost. A title at its
    /// end is not meant: finished is a word of its own.
    var isOnTheWay: Bool = false
    /// The title stands at a place of a person nobody ever named, and
    /// nothing was heard since it was loaded.
    var placeIsUnnamed: Bool = false
    /// Another device's further place is held while the title plays on
    /// behind it (`RunningPlay`).
    var holdsAnothersPlace: Bool = false
}

/// Everything a sync does, decided before it does it. The player only
/// carries it out; a table of occasions and states is its behaviour witness.
nonisolated struct SyncPlan: Equatable, Sendable {
    enum Gate: Equatable, Sendable {
        case write
        /// Another account holds the source: nothing of this title goes to
        /// the server or into the queue, the device keeps its stand.
        case accountReplaced
        /// The title starts over and nothing of it was heard: it stays as it
        /// was, on the device, in the queue and everywhere else.
        case unheardStartOver
        /// A place of a person nobody ever named, not heard on yet: it is
        /// usable here and goes into nobody's account by itself, also not
        /// by the timer or into the queue.
        case unnamedPlace
        /// Durations before the place are estimated: no stand is written
        /// from them, not even a deliberate one.
        case estimatedDurations
        /// No source answered the start; not even a deliberate sync pushes.
        case unresolvedStart
        /// No source answered this start yet: the stand the device heard
        /// goes into the queue, not to the server. The queue's flush asks
        /// the server first (`SyncRules.queuedFate`).
        case queueOnly
        /// Another device's further place is held while this one plays on
        /// behind it: the stock, the pot and gpodder keep that one.
        case holdsAnothersPlace
        /// Another device's place won and is not reached yet. Queued, the
        /// one here would go out over an earlier place.
        case onTheWay
        /// A tick, less than five seconds from the last written position, of
        /// a player that owes no stand, or at the place of a play nobody
        /// heard, which may have gone back a few seconds.
        case belowThreshold
        /// A backward jump the user did not ask for is never written
        /// silently. `raise` is false while a conflict is already shown.
        case conflict(raise: Bool)
        /// A pause, stop, background or interruption on a device that owes
        /// no stand: it would stamp a stand it did not hear anew and carry
        /// it over another device's newer one.
        case noOwnStand
    }

    enum Local: Equatable, Sendable {
        /// Books on a progress source: the crash backup goes, the flushed
        /// witness stays.
        case flushBackup
        /// Everything else: the local position is written, the episode
        /// state follows.
        case recordEpisode
        case nothing
    }

    var gate: Gate
    /// One log line per deliberate write, or per one held before the first
    /// second of a start over; never per tick.
    var logWrite: Bool
    /// After a landed write: the history stamp and the server's moment.
    var noteServerWrite: Bool
    /// After a landed write: the library model learns the position.
    var noteLibrary: Bool
    var flushesBackup: Bool
    /// After a landed write: the stand is this device's last sent one, so a
    /// later start knows the server's entry for its own.
    var notesSent: Bool
    /// When the episode state is recorded, gpodder hears it too.
    var gpodder: Bool
    /// When the episode state is recorded, the pot is sent at once rather
    /// than within its cadence.
    var potDeliberate: Bool
    /// Whether the landed write retires the stand queued before it
    /// (`SyncRules.writeRetiresQueued`), with the moment of the stand it
    /// wrote. Nothing queued (no queued time) has nothing to retire.
    func retiresQueued(queuedAtMs: Double?, queuedTime: Double?, writtenTime: Double, writtenAtMs: Double) -> Bool {
        guard let queuedTime else { return true }
        return SyncRules.writeRetiresQueued(queuedAtMs: queuedAtMs, queuedTime: queuedTime,
                                            writtenAtMs: writtenAtMs, writtenTime: writtenTime)
    }

    /// The local write after a landed write. `eventSinceLoad` is read by the
    /// caller at THAT moment, as it always was: a play or a seek during the
    /// write counts. Restoring is loading, not listening.
    func local(eventSinceLoad: Bool) -> Local {
        if flushesBackup { return .flushBackup }
        return SyncRules.mayWritePodcastLocalState(playedSinceLoad: eventSinceLoad,
                                                   deliberateRestart: false,
                                                   deliberateSeek: false)
            ? .recordEpisode : .nothing
    }
}

nonisolated extension SyncRules {
    /// How the person jumps: to a place they chose (the scrubber, a chapter,
    /// a bookmark), or a few seconds on or back with a key.
    enum PersonsJump: Equatable, Sendable { case chosen, skip }

    /// Whether a jump the person makes while the player is on its way to
    /// another device's place wins over that place.
    static func winsOnTheWay(_ jump: PersonsJump) -> Bool {
        switch jump {
        case .chosen, .skip: true
        }
    }

    /// The wait before the next try of a start's reconcile that did not
    /// answer, by the number of tries already made.
    /// 2, 4, 8 and 16 seconds, then every 30: soon after a dead spot, and
    /// never a loop without a pause.
    static func reconcileRetryDelay(attempt: Int) -> Double {
        attempt < 4 ? Double(2 << max(attempt, 0)) : 30
    }

    /// The plan of one sync. A deliberate occasion passes the five-second
    /// threshold and sends the pot at once; an occasion that needs its own
    /// stand writes only on a device that owes one. While no source has
    /// answered the start, nothing goes to the server: the tick, the
    /// occasions of the own stand and the end of the book go into the
    /// queue (`queueOnly`) where
    /// they would write, the person's own jumps wait as before.
    static func plan(origin: SyncOrigin, state: SyncState) -> SyncPlan {
        let deliberate = origin.isDeliberate
        let answered = mayPushProgress(startSourceResolved: state.startSourceResolved)
        var gate: SyncPlan.Gate
        // Only a title whose server keeps its place has a queue to wait in;
        // any other unanswered start writes nothing, as before.
        if state.accountReplaced {
            gate = .accountReplaced
        } else if state.startOverUnheard {
            gate = .unheardStartOver
        } else if state.holdsAnothersPlace {
            gate = .holdsAnothersPlace
        } else if state.placeIsUnnamed {
            gate = .unnamedPlace
        } else if !answered, !(origin.queuesUntilAnswered && state.serverPlace.isAsked) {
            gate = .unresolvedStart
        } else if state.durationsEstimated {
            gate = .estimatedDurations
        } else if origin.needsOwnStand, !state.owesStand {
            gate = .noOwnStand
        } else if !(deliberate || abs(state.currentTime - state.lastSyncedTime) >= 5)
                    || (origin == .tick && (state.playsUnheard || !state.owesStand)) {
            // The timer runs while nothing plays. Written or queued by such
            // a tick, a place nobody hears, such as another device's this
            // one followed in silence, would carry the moment of now and go
            // over what was heard elsewhere since. The person's own acts
            // while it is silent write by themselves.
            // In the former form on purpose: `< 5` is the same for every
            // number but not for NaN, where a tick used to stop and would
            // then write.
            gate = .belowThreshold
        } else if !state.suppressConflict,
                  isSuspiciousDrop(currentTime: state.currentTime,
                                   lastSyncedTime: state.lastSyncedTime,
                                   threshold: state.suspiciousDropThreshold) {
            gate = .conflict(raise: !state.conflictPending)
        } else {
            gate = .write
        }
        if !answered, gate == .write { gate = state.isOnTheWay ? .onTheWay : .queueOnly }
        return SyncPlan(gate: gate,
                        logWrite: deliberate,
                        noteServerWrite: state.progressSync,
                        noteLibrary: !state.potCarries,
                        flushesBackup: state.progressSync && !state.podcastEpisode,
                        notesSent: state.serverPlace.isAsked && !state.podcastEpisode,
                        gpodder: state.podcastEpisode,
                        potDeliberate: deliberate)
    }
}

/// Whether a change of account records the stand of the player under the
/// account before: when a piece plays, or when a piece was paused and the
/// record of that pause still waits for the server. A stand recorded long
/// ago is not stamped anew; it may be older than another device's.
nonisolated enum AccountSwitchHold {
    static func records(isPlaying: Bool, pauseRecordPending: Bool) -> Bool {
        isPlaying || pauseRecordPending
    }

    /// Whether a sync round clears the mark of a pause whose record waits:
    /// only a round that began with the mark set and wrote. A round that
    /// left before its write (no item, an unanswered start, a conflict)
    /// took nothing, so the mark stays for the hold.
    static func clearsPauseMark(roundBeganPending: Bool, roundWrote: Bool) -> Bool {
        roundBeganPending && roundWrote
    }

    /// The stamp of a halt's stand. A running title stamps fresh: what it
    /// played is new. A paused one keeps the stamp of its pause; stamped
    /// fresh, its old position would outrank a newer stand another device
    /// wrote since, and the pot would carry it to every device.
    static func haltStampMs(isPlaying: Bool, ownStandMs: Double?, freshMs: Double) -> Double {
        isPlaying ? freshMs : (ownStandMs ?? freshMs)
    }

    /// Whether a play that ends at `place` told nothing: nobody heard more
    /// than `told` seconds since it began at `began`. Without that place
    /// nothing says so.
    static func nothingWasHeard(at place: Double, since began: Double?, told: Double) -> Bool {
        guard let began else { return false }
        return abs(place - began) < told
    }

    /// Whether a halt writes its stand: never over a stand in the stock
    /// that is newer than the halt's stamp.
    static func haltWrites(storedMs: Double?, haltMs: Double) -> Bool {
        guard let storedMs else { return true }
        return storedMs <= haltMs
    }
}
