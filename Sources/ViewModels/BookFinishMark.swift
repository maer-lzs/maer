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
    /// Whose mark it is: the account signed in at the person's tap. What
    /// waits after it may outlast that account, and neither the stand on
    /// this device nor the line of the history lands with the next one.
    struct Owner {
        let epoch: Int
        private let listener: String?

        init(history: ListenHistory = .shared) {
            epoch = ListeningStore.ownerEpoch()
            listener = history.identity()
        }

        /// Whether the stock went to another account since. The first
        /// sign-in and a sign-out leave it where it is.
        func isLeft(_ history: ListenHistory) -> Bool {
            if epoch != ListeningStore.ownerEpoch() { return true }
            guard let listener, let now = history.identity() else { return false }
            return now != listener
        }
    }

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
            return .send(currentTime: target ? duration : MarkTakenBack.place(from: currentTime, duration: duration), duration: duration)
        case .offline:
            return .queue(currentTime: target ? knownDuration : MarkTakenBack.place(from: knownFraction * knownDuration, duration: knownDuration),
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
                      upNext: PlayQueue = .shared, owner tapped: Owner? = nil) async -> Outcome {
        let owner = tapped ?? Owner(history: history)
        // A jump of the player still on its way is older than the mark.
        if target, let player = coordinator.viewModel, player.item?.id == entry.id { player.jumpToKeep = nil }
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
        // For the queue, which outlives this run.
        let stamp = sync.stamp(of: entry.id)
        /// Whether another account took the place of the one at the server.
        func serverIsLeft() -> Bool {
            MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: entry.id))
        }
        /// The list learns the mark; one that landed after the change is no
        /// word in the next list.
        func noteInTheList(_ currentTime: Double, _ duration: Double) {
            guard !serverIsLeft() else { return }
            libraryViewModel?.noteLocalProgress(itemId: entry.id, currentTime: currentTime, duration: duration, isFinished: target)
        }
        var fetch = Fetch.failed
        var reason: String?
        // The latest entry of the server this mark was set in sight of.
        var seenMs = progress?.lastUpdate ?? 0
        /// The moment a mark waits with, set or taken back: past what was
        /// seen, also where the clock of this device is behind the server's.
        func wishMs() -> Double {
            SyncRules.hybridStamp(nowMs: Date().timeIntervalSince1970 * 1000, seenMs: seenMs)
        }
        if !keptHere {
            // A fresh state instead of the possibly stale one on screen.
            do {
                let fresh = try await provider.fetchItemDetail(itemId: entry.id)
                fetch = .fresh(duration: fresh.media.duration ?? 0,
                               currentTime: fresh.userMediaProgress?.currentTime ?? 0)
                seenMs = max(seenMs, fresh.userMediaProgress?.lastUpdate ?? 0)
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
        guard !serverIsLeft() else {
            Logger.library.notice("BOOK finish mark not written, the account of the title was replaced")
            return Outcome(step: .refuse, reason: ErrorSentence.of(SignInLeft()))
        }
        let duration = realDuration ?? entry.item.media?.duration ?? 0
        let step = step(keptHere: keptHere, target: target, fetch: fetch,
                        knownDuration: duration, knownFraction: progress?.fraction ?? 0)
        switch step {
        case .local(let position, let duration):
            // The stock would drop it in silence; the person hears it.
            guard !owner.isLeft(history) else {
                Logger.library.notice("BOOK finish mark not written, another account is signed in since")
                return Outcome(step: .refuse, reason: ErrorSentence.of(SignInLeft()))
            }
            ListeningStore.storeMark(entry.id, entry: ProgressMark.entry(
                position: position, duration: duration,
                nowMs: SyncRules.hybridStamp(nowMs: wishMs(), seenMs: PlaybackClaimSync.shared.seenStampMs(entry.id))), epoch: owner.epoch)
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
                                         duration: duration, isFinished: target, account: stamp, after: error,
                                         atMs: wishMs(), overFinished: !target) else {
                    return Outcome(step: .refuse, reason: ErrorSentence.of(error))
                }
            }
            noteInTheList(currentTime, duration)
        case .queue(let currentTime, let duration):
            await sync.enqueue(itemId: entry.id, currentTime: currentTime,
                               duration: duration, isFinished: target, account: stamp, atMs: wishMs(), overFinished: !target)
            noteInTheList(currentTime, duration)
        case .refuse:
            return Outcome(step: step, reason: reason)
        }
        // Out of Up Next only once the mark is written or queued, and not
        // for a person who signed in meanwhile.
        if target, !serverIsLeft() { upNext.markedPlayed(entry.id) }
        // The listening history the same way: finished comes in, taken
        // back leaves the page until a newer hearing.
        if owner.isLeft(history) {
            Logger.library.notice("BOOK finish mark not in the history: another account is signed in since")
        } else {
            history.noteFinished(target, id: entry.id, title: entry.item.media?.metadata?.title ?? "",
                                 subtitle: entry.item.media?.metadata?.authorName ?? "")
        }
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
