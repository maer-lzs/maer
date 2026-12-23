// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// "Mark as finished" and back for a book: the one door for the detail page
/// and the tile menu of every book cell. Where the mark goes is decided by
/// `step` (pure); `apply` carries it out and owes the queue and the player
/// their consequence.
enum BookFinishMark {
    /// What the provider said about the title before the mark is written.
    enum Fetch: Equatable, Sendable {
        case fresh(duration: Double, currentTime: Double)
        case offline
        case failed
    }

    /// The mark a page set itself, shown before its progress says the same.
    /// It speaks for the progress it was set over (`over`, read after the
    /// write); a newer one, from listening on, a new beginning or another
    /// device, speaks for itself again.
    nonisolated struct OnPage: Equatable, Sendable {
        let finished: Bool
        let over: BookProgress?

        /// The mark where it still holds for `now`, else nil.
        func holds(for now: BookProgress?) -> Bool? {
            guard let now else { return finished }
            return now.lastUpdate > (over?.lastUpdate ?? 0) ? nil : finished
        }
    }

    /// Where the mark goes.
    enum Step: Equatable, Sendable {
        /// A catalogue title: its mark lives on the device, beside every
        /// other local position. The catalogue's provider writes nothing, so
        /// a mark sent there would vanish without a trace.
        case local(position: Double, duration: Double)
        /// A server title the server answered for: the whole record (time,
        /// duration, flag), never the flag alone, or the server decides what
        /// becomes of the time. A failed send is queued.
        case send(currentTime: Double, duration: Double)
        /// The server cannot be reached: the decision is queued with the
        /// values known here, so it is not lost.
        case queue(currentTime: Double, duration: Double)
        /// The server answered with a fault: nothing is written, and the
        /// reason is shown or logged.
        case refuse
    }

    /// `knownDuration` and `knownFraction` are what the device knows when
    /// the server does not answer; for a title kept on the device the
    /// duration is its only source. `keptHere`: a catalogue title or one
    /// whose source keeps no positions (a local file), whose mark lives in
    /// the local positions; its provider writes nothing.
    nonisolated static func step(keptHere: Bool, target: Bool, fetch: Fetch,
                                 knownDuration: Double, knownFraction: Double) -> Step {
        if keptHere {
            // Without a known length the mark that needs none.
            let end = knownDuration > 0 ? knownDuration : ProgressMark.playedSentinel
            return .local(position: target ? end : 0, duration: knownDuration)
        }
        switch fetch {
        case .fresh(let duration, let currentTime):
            return .send(currentTime: target ? duration : currentTime, duration: duration)
        case .offline:
            return .queue(currentTime: target ? knownDuration : knownFraction * knownDuration,
                          duration: knownDuration)
        case .failed:
            return .refuse
        }
    }

    struct Outcome {
        let step: Step
        /// The sentence for the person when the mark was refused.
        let reason: String?
    }

    /// Writes the mark where `step` says. Every way that records it drops a
    /// finished title from Up Next and ends it like a natural end when it is
    /// the running one (a no-op otherwise); a refused mark does neither.
    @MainActor
    static func apply(_ entry: LibraryEntry, target: Bool, progress: BookProgress?,
                      provider: any AudioProvider, coordinator: PlayerCoordinator,
                      libraryViewModel: LibraryViewModel?,
                      history: ListenHistory = .shared, sync: SyncQueue = .shared,
                      upNext: PlayQueue = .shared) async -> Outcome {
        let isCatalog = FreeCatalog.isCatalogId(entry.id)
        // The source says whether it writes a stand at all: a local file's
        // does not, and a mark sent there was gone at the next start.
        let keptHere = isCatalog || provider.keepsMarksOnDevice
        // A mark is a person's act: with estimated durations it reads the
        // real ones first and writes with them, never with the estimate.
        var realDuration: Double?
        if !StandWrite.allowed(itemId: entry.id, provider: provider) {
            guard await provider.resolveDurations(itemId: entry.id) else {
                Logger.library.error("BOOK finish mark waits: the real durations could not be read")
                return Outcome(step: .refuse, reason: ErrorSentence.of(GutenbergUnavailable()))
            }
            do {
                realDuration = try await provider.fetchItemDetail(itemId: entry.id).media.duration
            } catch {
                return Outcome(step: .refuse, reason: ErrorSentence.of(error))
            }
        }
        let account = MusicAccountSwitch.stored(for: entry.id)
        var fetch = Fetch.failed
        var reason: String?
        if !keptHere {
            // A fresh state instead of the possibly stale one on screen.
            do {
                let fresh = try await provider.fetchItemDetail(itemId: entry.id)
                fetch = .fresh(duration: fresh.media.duration ?? 0,
                               currentTime: fresh.userMediaProgress?.currentTime ?? 0)
            } catch {
                fetch = NetworkStatus.isOfflineError(error) ? .offline : .failed
                if fetch == .failed {
                    reason = ErrorSentence.of(error)
                    Logger.library.error("BOOK finish mark refused reason=\(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        // Another account signed in while the title was asked for: the mark
        // is neither written with its access nor queued under its name.
        guard !MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: entry.id)) else {
            Logger.library.notice("BOOK finish mark not written, the account of the title was replaced")
            return Outcome(step: .refuse, reason: ErrorSentence.of(SignInLeft()))
        }
        let duration = realDuration ?? entry.item.media?.duration ?? 0
        let step = step(keptHere: keptHere, target: target, fetch: fetch,
                        knownDuration: duration, knownFraction: progress?.fraction ?? 0)
        switch step {
        case .local(let position, let duration):
            ListeningStore.store(entry.id, entry: ProgressMark.entry(
                position: position, duration: duration, nowMs: Date().timeIntervalSince1970 * 1000), epoch: nil)
        case .send(let currentTime, let duration):
            // What waited before this mark is what the mark supersedes.
            let queuedBefore = sync.pendingUpdate(itemId: entry.id)
            do {
                try await provider.updateProgress(itemId: entry.id, currentTime: currentTime,
                                                  duration: duration, isFinished: target)
                await sync.remove(itemId: entry.id, ifStill: queuedBefore)
            } catch {
                // A refused write is said to the person, who can mark again,
                // instead of being queued for ever (`SyncRules.refusesTheMark`).
                if SyncQueue.httpStatus(of: error).map(SyncRules.refusesTheMark(status:)) ?? false {
                    Logger.library.error("BOOK finish mark refused on send reason=\(FailureReason.of(error), privacy: .public)")
                    return Outcome(step: .refuse, reason: ErrorSentence.of(error))
                }
                guard await sync.enqueue(itemId: entry.id, currentTime: currentTime,
                                         duration: duration, isFinished: target, after: error) else {
                    return Outcome(step: .refuse, reason: ErrorSentence.of(error))
                }
            }
            libraryViewModel?.noteLocalProgress(itemId: entry.id, currentTime: currentTime,
                                                duration: duration, isFinished: target)
        case .queue(let currentTime, let duration):
            await sync.enqueue(itemId: entry.id, currentTime: currentTime,
                               duration: duration, isFinished: target, account: nil)
            libraryViewModel?.noteLocalProgress(itemId: entry.id, currentTime: currentTime,
                                                duration: duration, isFinished: target)
        case .refuse:
            return Outcome(step: step, reason: reason)
        }
        // Out of Up Next only once the mark is written or queued.
        if target { upNext.markedPlayed(entry.id) }
        // The listening history the same way: finished comes in, taken
        // back leaves the page until a newer hearing.
        history.noteFinished(target, id: entry.id, title: entry.item.media?.metadata?.title ?? "",
                             subtitle: entry.item.media?.metadata?.authorName ?? "")
        // The list shows the mark at once, from what it already holds and
        // without the network: a catalogue mark is read from the device, a
        // server mark was just noted. The server's own answer follows when
        // it can be asked; offline that refresh gives up and the list stands.
        await libraryViewModel?.refreshContinueRows()
        if case .send = step { await libraryViewModel?.refreshProgress() }
        if target { coordinator.markPlayedAndAdvance(itemId: entry.id) }
        return Outcome(step: step, reason: nil)
    }
}
