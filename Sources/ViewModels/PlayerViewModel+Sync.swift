// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import AVFoundation
import MediaPlayer
import UIKit
import OSLog

/// Sync-Politik: periodischer Sync, Reentrancy-Guard, Konflikt-Erkennung,
/// Device reconcile, offline-queue integration and played state.
extension PlayerViewModel {

    /// A silent, loaded player follows a stand of its title that another
    /// device wrote later (`SyncRules.silentFollow`): the jump writes
    /// nothing, claims nothing and sends nothing to the pot, and the own
    /// stand takes that stand's stamp. A running or loading player and every
    /// other stand leave it where it is.
    func followStoredStand() {
        guard let item, let mark = ListeningStore.mark(item.id) else { return }
        guard let target = SyncRules.silentFollow(isPlaying: isPlaying, isLoaded: player != nil && !isStopped && duration > 0,
                                                  position: mark.position, atMs: mark.updatedAtMs,
                                                  ownStandMs: ownStandMs, currentTime: currentTime) else { return }
        ownStandMs = mark.updatedAtMs
        Logger.player.notice("STANDBY follows stand item=\(item.id, privacy: .private(mask: .hash)) to=\(WholeNumber.logged(target)) from=\(WholeNumber.logged(self.currentTime))")
        Task { await seek(to: target, userInitiated: false) }
    }

    // MARK: - Sync (the app's actual reason for existing)

    /// Ends the sync loop. A loop in a round of its own is not cancelled:
    /// the round writes to its end, with the follow-up a stop queued in it,
    /// and the loop ends after it at the look at its generation. A loop that
    /// sleeps, also while a round of a pause runs in its own task, is
    /// cancelled at once. Before, the stop cancelled the loop with its
    /// round, the write threw, and the stop's stand waited in the queue.
    func endSyncLoop() {
        let current = syncLoopGeneration
        syncLoopGeneration += 1
        if syncLoopRound != current { syncTask?.cancel() }
    }

    func startSyncTimer() {
        endSyncLoop()
        let generation = syncLoopGeneration
        let tickNanoseconds = UInt64(syncTickSeconds * 1_000_000_000)
        syncTask = Task { [weak self] in
            var tick = 0
            // The model is bound per pass, after the sleep: bound by the
            // loop it lived through every sleep until a stop.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: tickNanoseconds)
                guard let self, !Task.isCancelled, self.syncLoopGeneration == generation else { break }
                tick += 1
                PerfSignpost.syncLoop(playing: self.isPlaying)
                // The server sync and the own heartbeat keep their 30 s.
                if PlaybackClaimRules.syncDue(tick: tick) {
                    let signpost = PerfSignpost.syncRound(.serverProgress, .server)
                    self.syncLoopRound = generation
                    await self.syncProgress(.tick)
                    if self.syncLoopRound == generation { self.syncLoopRound = nil }
                    signpost.end()
                    // A stop or a new start during the round ended this loop.
                    guard self.syncLoopGeneration == generation else { break }
                    // Takeover channel: refresh the own claim while playing
                    // (a claim that stops growing means "stopped playing").
                    if self.isPlaying { self.refreshClaim(forced: false) }
                }
                // The poll for a foreign claim runs every ten seconds while
                // playing: measured, the takeover reaches a locked,
                // playing device by poll alone, so the poll is the promise;
                // the external-change notification only makes it sooner.
                if PlaybackClaimRules.pollDue(tick: tick, playing: self.isPlaying) {
                    PlaybackClaimSync.shared.poll()
                }
                // The pot's carrier is asked while playing at ITS cadence:
                // every tick on the iCloud carriers (a stand the other
                // device pushed reaches the rows within the tick, measured),
                // less often on a carrier that delivers by itself.
                if self.isPlaying { await PodcastCloudSync.shared.pullIfDue(tick: tick, by: PodcastCloudSync.pullCaller) }
            }
        }
    }

    /// Writes the progress to the server. Reentrancy-safe: there is never more
    /// than one write in flight. Parallel writes could overtake each other on
    /// the network and the older state would win.
    /// - Parameter origin: why the position is written. Every occasion but
    ///   the timer tick forces a sync even without the 5-second threshold
    ///   (e.g. on pause or when the app goes to the background).
    /// - Parameter restoredAt: the moment of the restored stand this write
    ///   flushes, given only by the flush of a start; every other write
    ///   writes at the moment now.
    func syncProgress(_ origin: SyncOrigin, restoredAt: Double? = nil) async {
        if syncInFlight {
            // Drop timer ticks (the next one comes anyway); deliberate syncs
            // (pause/seek) are re-run once with a fresh state after completion.
            // The round carries the LAST deliberate occasion that asked, with
            // its moment.
            if origin.isDeliberate {
                syncFollowUpOrigin = origin
                syncFollowUpRestoredAt = restoredAt
            }
            return
        }
        syncInFlight = true
        defer { syncInFlight = false }

        var runOrigin = origin
        var runRestoredAt = restoredAt
        // Whether a round that began after a pause of a running piece also
        // wrote: only such a round took the stand of that pause. A round
        // already on its way when the pause came wrote the state from before
        // it, and a round that left before the write took nothing.
        var coversPause = false
        repeat {
            syncFollowUpOrigin = nil
            syncFollowUpRestoredAt = nil
            let beganPending = pauseRecordPending
            let wrote = await performSync(runOrigin, restoredAt: runRestoredAt)
            if AccountSwitchHold.clearsPauseMark(roundBeganPending: beganPending, roundWrote: wrote) {
                coversPause = true
            }
            if let next = syncFollowUpOrigin {
                runOrigin = next
                runRestoredAt = syncFollowUpRestoredAt
            }
        } while syncFollowUpOrigin != nil
        if coversPause { pauseRecordPending = false }
    }

    /// What the player knows now, for the plan of one sync.
    private func syncState(for item: LibraryItemDetail) -> SyncState {
        SyncState(startSourceResolved: startSourceResolved,
                  currentTime: currentTime,
                  lastSyncedTime: lastSyncedTime,
                  suspiciousDropThreshold: suspiciousDropThreshold,
                  suppressConflict: suppressConflictForNextSync,
                  conflictPending: pendingServerConflict != nil,
                  progressSync: provider.capabilities.contains(.progressSync),
                  podcastEpisode: ItemNamespace.isPodcastEpisode(item.id),
                  potCarries: PodcastCloudSync.potCarries(item.id),
                  owesStand: isPlaying || pauseRecordPending,
                  // No stand from estimated durations: the place counts
                  // seconds over every track before it.
                  durationsEstimated: !StandWrite.allowed(itemId: item.id, provider: provider),
                  accountReplaced: accountReplaced)
    }

    /// Carries out the plan of `SyncRules.plan`, and decides nothing of its
    /// own: every branch below reads the plan, or the outcome of the write.
    /// Says whether the round wrote (to the server or into the queue); the
    /// exits before the write take nothing.
    @discardableResult
    private func performSync(_ origin: SyncOrigin, restoredAt: Double?) async -> Bool {

        guard let item else { return false }
        let plan = SyncRules.plan(origin: origin, state: syncState(for: item))
        let queue = syncQueue
        switch plan.gate {
        case .accountReplaced:
            noteHeld(origin, item.id, because: "its account was replaced")
            return false
        case .estimatedDurations:
            Logger.player.notice("SYNC skipped: durations before the place are estimated")
            return false
        case .unresolvedStart:
            // A start that no source answered may not push, not even
            // forced: at 00:00 in a fresh session this would overwrite a
            // server that is hours ahead, and the suspicious-drop guard has
            // no reference value to catch it. Held, so it says so.
            noteHeld(origin, item.id, because: "no source answered the start")
            return false
        case .belowThreshold:
            // A tick closer than five seconds to the last stand: nothing to
            // hold, and a line every half minute would bury the others.
            return false
        case .queueOnly:
            await queueUntilAnswered(origin, item.id, in: queue)
            return true
        case .noOwnStand:
            noteHeld(origin, item.id, because: "this device owes no stand")
            return false
        case .conflict(let raise):
            // Core rule: a backward jump the user did NOT initiate is never
            // written silently. One line when the question is raised; while
            // it stands, every tick holds without a line, like a tick below
            // the threshold, so the log keeps the others.
            if raise {
                noteHeld(origin, item.id, because: "lower than the last written stand")
                pendingServerConflict = ServerConflict(itemId: item.id, serverTime: lastSyncedTime, localTime: currentTime)
                showSourceHint(.conflict)
            }
            return false
        case .write:
            break
        }

        // Read once, before the write: the position can move while it is
        // on the way.
        let reportsFinishedNow = self.reportsFinishedNow
        // One line per deliberate write, never per tick: a position on the
        // device can be traced back to the occasion that wrote it.
        if plan.logWrite {
            Logger.player.notice("SYNC write origin=\(origin.rawValue, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
        }
        // What waited in the queue before this write is what the write
        // supersedes; anything queued while it is on the way stays.
        let queuedBefore = queue.pendingUpdate(itemId: item.id)
        do {
            try await provider.updateProgress(
                itemId: item.id,
                currentTime: currentTime,
                duration: duration,
                isFinished: reportsFinishedNow
            )
            lastSyncedTime = currentTime
            suppressConflictForNextSync = false
            // A real ABS progress write happened. Keep the "last
            // checked" stamp current (throttled to disk in the store). Only for
            // progress-sync sources (books); Subsonic scrobbles, radio no-ops.
            if plan.noteServerWrite {
                SyncHistoryStore.shared.noteChecked(.absProgress)
            }
            // Our own write moved the server's lastUpdate forward. Adopt the
            // SERVER's timestamp (not the device clock: the clocks differ),
            // exactly like updateSyncStatusFromQueue does after a queue flush.
            // Otherwise the next reconcile takes our own echo for a foreign
            // device and jumps back after an offline stretch. Only meaningful
            // (and affordable) for real progress-sync sources.
            if plan.noteServerWrite {
                if let fresh = try? await provider.fetchItemDetail(itemId: item.id),
                   let ms = fresh.userMediaProgress?.lastUpdate {
                    lastKnownServerUpdate = max(lastKnownServerUpdate, ms)
                } else {
                    // The write landed, the read after it did not (a dead
                    // spot closing in). The known server moment stays old,
                    // and the reconcile after the reconnect must not take
                    // this write for a foreign one: the echo guard holds it
                    // by position, not by this moment.
                    Logger.player.notice("SYNC post-write refresh failed item=\(item.id, privacy: .private(mask: .hash)) knownMs kept=\(WholeNumber.logged(self.lastKnownServerUpdate))")
                }
            }
            // A queued stand newer than the one written stays for its own
            // flush. The flush of a restored stand writes at that stand's
            // moment, every other write at the moment now.
            if plan.retiresQueued(queuedAtMs: queuedBefore?.queuedAt, queuedTime: queuedBefore?.currentTime,
                                  writtenTime: currentTime,
                                  writtenAtMs: restoredAt ?? Date().timeIntervalSince1970 * 1000) {
                await queue.remove(itemId: item.id, ifStill: queuedBefore)
            } else {
                Logger.player.notice("SYNC kept a newer queued stand origin=\(origin.rawValue, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
            }
            // The library model holds the book's moment for the Continue
            // rows; it learns the written position now (state only, the
            // rows rebuild on the next listening event, never per tick).
            if plan.noteLibrary {
                AppSession.shared.libraryViewModel.noteLocalProgress(
                    itemId: item.id, currentTime: currentTime, duration: duration, isFinished: reportsFinishedNow)
            }
            // Podcasts (rss:/abspod:) keep `localPosition` as the iCloud
            // sync basis. Including ABS podcasts, so iCloud reconciles them
            // across devices. Only for books (server = store of record) is
            // the local crash backup removed after a successful sync.
            switch plan.local(eventSinceLoad: eventSinceLoad) {
            case .flushBackup:
                // The crash backup has done its job and goes.
                // But WHAT we pushed and WHEN stays. A deleted witness is
                // not a fact; that is the same lesson as the `[0, now]`
                // tombstone further down, one level further. Without this
                // a downloaded book has no local source at all (the cached
                // detail keeps the download-time state forever) and starts
                // at 0 whenever the server is missing, late or empty.
                // Under the account it was played in: a switch during the
                // round's waits leaves the new account's stock alone.
                ListeningStore.noteFlushed(
                    item.id, position: currentTime,
                    atMs: ownStampMs(item.id), epoch: standEpoch)
                ListeningStore.clearBackup(item.id, epoch: standEpoch)
            case .recordEpisode:
                // This branch is gated on an EVENT since load. The
                // restore flush used to run through here and re-stamped the
                // RESTORED position with a fresh timestamp, locally and to
                // gpodder. The reviver that beat the user's finished mark
                // twice. Restoring is loading, not listening: a merely-loaded
                // episode writes nothing. (restart and deliberate seeks set
                // the flag before they arrive here, so both still write.
                // Their flush is the user acting.)
                //
                // The duration travels along as the third value: at the
                // natural end `currentTime == duration`, and without that
                // reference a later-grown ad duration would show the
                // finished episode as started again. `advancing`, not
                // `entry`. With an unknown duration this must not drop a
                // reference point that is already there.
                let recordedAtMs = ownStampMs(item.id)
                ListeningStore.record(item.id, position: currentTime,
                                      duration: duration,
                                      atMs: recordedAtMs, epoch: standEpoch)
                ownStandMs = recordedAtMs
                // gpodder: push the podcast position too (periodically + on
                // pause/stop/seek). No-op without config; abspod: is mapped
                // via the feed-guid bridge.
                if plan.gpodder {
                    GPodderSync.shared.notePlayback(itemId: item.id,
                                                    position: currentTime, duration: duration)
                }
                // The pot: a deliberate sync (pause, stop, seek) sends at
                // once, the timer tick only within the cadence.
                sendStateToPot(deliberate: plan.potDeliberate)
            case .nothing:
                break
            }
            // Report only transitions (no 30s spam): offline/queued/failed → saved.
            if syncStatus != .synced {
                showSourceHint(.saved)
            }
            syncStatus = .synced
        } catch {
            // Whatever the error, the current state goes into the offline
            // queue so it survives an app kill instead of being lost. It is
            // flushed automatically on the next start or on reconnect (see
            // SyncQueue) and reconciled against the server there. Only the
            // message and the status differ between the two causes. Only the
            // stand of an account that was replaced waits nowhere: the round
            // took nothing.
            guard await queue.enqueue(
                itemId: item.id,
                currentTime: currentTime,
                duration: duration,
                isFinished: reportsFinishedNow,
                after: error
            ) else { return false }
            if NetworkStatus.isOfflineError(error) {
                // Expected, not a real error: no network right now, e.g. while
                // travelling.
                errorMessage = nil
                if syncStatus != .queued { showSourceHint(.queued) }
                syncStatus = .queued
            } else {
                // A real error (e.g. expired token, server problem). Surface it,
                // over the mini bar too, once per change into the failure.
                errorMessage = String(localized: "Sync failed: \(ErrorSentence.of(error))")
                if syncStatus != .failed { showSourceHint(.syncFailed) }
                syncStatus = .failed
            }
            // The state is persisted in the queue = locally committed: treat it
            // like a successful write for the conflict bookkeeping. Otherwise a
            // user-confirmed rewind that failed to send would re-trigger the
            // conflict dialog on every following tick (lastSyncedTime still on
            // the old higher value), and the suppress flag would stay stuck.
            lastSyncedTime = currentTime
            suppressConflictForNextSync = false
        }
        return true
    }

    /// Connection lost while playing: set the visible sync status to "offline"
    /// immediately instead of waiting for the next sync tick (every 30s).
    /// Deliberately NOTHING is queued. That still happens only when a real
    /// syncProgress attempt fails.
    func markConnectionLostWhilePlaying() {
        guard isPlaying, syncStatus == .synced else { return }
        syncStatus = .offline
        showSourceHint(.offline)
    }

    /// Call after a flush of the offline queue: if our own entry was sent
    /// successfully, move the visible status from .queued to .synced. Otherwise
    /// the "will be sent" hint would stay until the next sync tick, though long
    /// since synced.
    func updateSyncStatusFromQueue() async {
        guard let item, syncStatus != .synced else { return }
        if !syncQueue.hasPendingUpdate(itemId: item.id) {
            if syncStatus == .queued || syncStatus == .failed { showSourceHint(.saved) }
            syncStatus = .synced
            // Adopt the server timestamp of OUR own flushed write without
            // adopting the position. Otherwise the next reconcile mistakes our
            // (older) flush state for a foreign device and jumps back.
            if let fresh = try? await provider.fetchItemDetail(itemId: item.id),
               let ms = fresh.userMediaProgress?.lastUpdate {
                lastKnownServerUpdate = max(lastKnownServerUpdate, ms)
            } else {
                // The same case as after a flushed write: the echo guard
                // holds by position, the known moment stays old.
                Logger.player.notice("SYNC queue-drained refresh failed item=\(item.id, privacy: .private(mask: .hash)) knownMs kept=\(WholeNumber.logged(self.lastKnownServerUpdate))")
            }
        }
    }

    /// User confirmed in the dialog: really write the lower state.
    func confirmLowerProgress() async {
        suppressConflictForNextSync = true
        pendingServerConflict = nil
        await syncProgress(.confirmLower)
    }

    /// User cancelled: jump back to the last saved server state so the conflict
    /// is resolved and does not pop up again.
    func cancelAndRestoreServerPosition() {
        pendingServerConflict = nil
        Task { await seek(to: lastSyncedTime, userInitiated: false) }
    }

    func dismissLowerProgressConflict() {
        pendingServerConflict = nil
    }

    /// User confirmed in the dialog: the jump series was really intended, sync
    /// the current (further-ahead) state immediately.
    func confirmLockscreenJump() async {
        suspiciousLockscreenJump = nil
        suppressConflictForNextSync = true
        await syncProgress(.confirmLockscreenJump)
    }

    /// User cancelled: jump back to the state before the jump series began.
    /// Probably pocket contact, not intended.
    /// The status a reconcile leaves: synced only when nothing of the title
    /// waits in the queue. A waiting stand the flush could not send stays
    /// queued, and the player said it was saved.
    nonisolated static func statusAfterReconcile(stillQueued: Bool) -> SyncStatus {
        stillQueued ? .queued : .synced
    }

    func cancelLockscreenJump() {
        guard let jump = suspiciousLockscreenJump else { return }
        suspiciousLockscreenJump = nil
        // The jump back is the person's answer, not a new suspicious jump:
        // as long as the one before, it asked a second time.
        suppressConflictForNextSync = true
        Task { await seek(to: jump.beforeTime, userInitiated: false) }
    }

    func dismissLockscreenJump() {
        suspiciousLockscreenJump = nil
    }


    /// Respect the same in-flight guard as `syncProgress`: a mark must not
    /// overtake a running position write on the network.
    private func waitForTheRunningWrite() async {
        while syncInFlight {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Runs a mark under the guard of the position writes. A deliberate
    /// write that asked meanwhile (a pause) runs once after the mark, unless
    /// the mark wrote the title finished (`MarkFollowUp`); before, it was
    /// noted and never run, and the pause's position was not written.
    private func underTheMarkGuard<Result>(_ mark: () async -> (result: Result, markedFinished: Bool)) async -> Result {
        await waitForTheRunningWrite()
        syncInFlight = true
        let outcome = await mark()
        syncInFlight = false
        let asked = syncFollowUpOrigin
        let askedAt = syncFollowUpRestoredAt
        syncFollowUpOrigin = nil
        syncFollowUpRestoredAt = nil
        if let origin = MarkFollowUp.origin(asked: asked, markedFinished: outcome.markedFinished) {
            await syncProgress(origin, restoredAt: origin == asked ? askedAt : nil)
        } else if asked != nil {
            Logger.player.notice("SYNC follow-up dropped: the finished mark is the newer stand item=\(self.item?.id ?? "-", privacy: .private(mask: .hash))")
        }
        return outcome.result
    }

    /// The player's mark for a book takes the door of the tile menu and the
    /// detail page (`BookFinishMark`): the same gesture, the same result. A
    /// refused mark changes neither position nor playback nor Up Next, and
    /// its sentence comes back for the person; a written one ends the title
    /// like a natural end inside the door. Episodes keep `toggleFinished`.
    func markWithTheBookDoor(_ entryItem: LibraryItem, coordinator: PlayerCoordinator,
                             libraryViewModel: LibraryViewModel?) async -> String? {
        guard let item, item.id == entryItem.id else {
            Logger.player.notice("MARK book door not run: the player holds item=\(self.item?.id ?? "-", privacy: .private(mask: .hash)), asked item=\(entryItem.id, privacy: .private(mask: .hash))")
            return nil
        }
        return await underTheMarkGuard {
            // With estimated durations the mark reads the real ones first.
            guard await realDurationsForAMark(item.id) else { return (ErrorSentence.of(GutenbergUnavailable()), false) }
            let target = !isFinished
            let progress = BookProgress(fraction: duration > 0 ? min(currentTime / duration, 1) : 0,
                                        isFinished: isFinished,
                                        lastUpdate: Date().timeIntervalSince1970 * 1000,
                                        currentTime: currentTime)
            let outcome = await BookFinishMark.apply(LibraryEntry(item: entryItem, progress: progress), target: target,
                                                     progress: progress, provider: provider,
                                                     coordinator: coordinator, libraryViewModel: libraryViewModel)
            // Every refusal carries its sentence, as on the detail page.
            if let reason = outcome.reason { return (reason, false) }
            isFinished = target
            lastSyncedTime = target ? duration : currentTime
            return (nil, target)
        }
    }

    /// Sets the episode to "finished", or reverses it.
    func toggleFinished() async {
        guard let item else { return }
        await underTheMarkGuard { ((), await toggleFinishedMark(of: item)) }
    }

    /// The mark itself, under the guard; true when it set the title finished.
    private func toggleFinishedMark(of item: LibraryItemDetail) async -> Bool {
        // With estimated durations the mark reads the real ones first.
        guard await realDurationsForAMark(item.id) else { return false }
        let target = !isFinished
        // Marking as finished sets the progress explicitly to the book end;
        // undoing keeps the current state and only flips the flag.
        let writeTime = target ? duration : currentTime
        // Invariant "heard = flies out": marking finished drops it from the
        // global Up-Next queue, whether the server write succeeds now or queues.
        if target { PlayQueue.shared.markedPlayed(item.id) }
        let queue = syncQueue
        let queuedBefore = queue.pendingUpdate(itemId: item.id)
        do {
            try await provider.updateProgress(
                itemId: item.id,
                currentTime: writeTime,
                duration: duration,
                isFinished: target
            )
            await queue.remove(itemId: item.id, ifStill: queuedBefore)
        } catch {
            // Don't lose the user's status decision: queue it, apply locally
            // anyway. The flush sends it later.
            guard await queue.enqueue(
                itemId: item.id,
                currentTime: writeTime,
                duration: duration,
                isFinished: target,
                after: error
            ) else { return false }
            if NetworkStatus.isOfflineError(error) {
                if syncStatus != .queued { showSourceHint(.queued) }
                syncStatus = .queued
            } else {
                errorMessage = ErrorSentence.of(error)
                if syncStatus != .failed { showSourceHint(.syncFailed) }
                syncStatus = .failed
            }
        }
        isFinished = target
        // Providers without server sync (RSS/local): the played state lives in
        // `localPosition`. Set or remove it directly here.
        if !provider.capabilities.contains(.progressSync), StandWrite.allowed(itemId: item.id, provider: provider) {
            let nowMs = ownStampMs(item.id)
            ownStandMs = nowMs
            if target {
                // With an unknown duration `entry(position: 0, duration: 0)`
                // wrote `[0, now]`. Which READS as unplayed. Same sentinel as
                // `PodcastProgressStore.setPlayed`: it needs no duration.
                let position = duration > 0 ? duration : ProgressMark.playedSentinel
                ListeningStore.record(item.id, position: position,
                                      duration: duration, atMs: nowMs)
            } else {
                // A deleted key is not a fact: it loses against the older
                // iCloud value on the next reconcile (newest-wins) and the
                // episode flips back to played. The `[0, now]` tombstone is a
                // decided pattern. `setPlayed` has always used it, this path
                // deviated from it.
                ListeningStore.store(item.id, entry: [0.0, nowMs], epoch: nil)
            }
        }
        if target {
            // Align the local state: jump to the book end and update the sync
            // state. Otherwise the periodic sync would immediately write the old
            // state with isFinished=false again.
            await seek(to: duration, userInitiated: false)
            lastSyncedTime = duration
        } else {
            lastSyncedTime = currentTime
        }
        return target
    }

    /// Whether a stand written or queued now marks the title finished: at
    /// its end, unless a chapter entry holds the book open. One rule for the
    /// write and the queue, so an end heard without an answer keeps it.
    var reportsFinishedNow: Bool {
        let inEntry = ChapterEntryRules.entryHoldsStand(playsEntry: entryKeepsBookOpen, endedAsEntry: bookEndedAsEntry,
                                                        currentTime: currentTime, duration: duration,
                                                        isFinished: isFinished)
        return ChapterEntryRules.reportsFinished(currentTime: currentTime, duration: duration, inChapterEntry: inEntry)
    }

    /// The line of a write the plan held back: the occasion and the reason,
    /// never a value.
    func noteHeld(_ origin: SyncOrigin, _ itemId: String, because reason: String) {
        saysHeld(origin, itemId, reason)
    }

    static func writeHeld(_ origin: SyncOrigin, _ itemId: String, _ reason: String) {
        Logger.player.notice("SYNC held origin=\(origin.rawValue, privacy: .public) item=\(itemId, privacy: .private(mask: .hash)): \(reason, privacy: .public)")
    }

    /// This start has no answer yet, so the device does not know whether
    /// another one is further: what it heard waits in the queue, which asks
    /// the server before it sends (`SyncRules.queuedFate`) and drains at the
    /// answer.
    func queueUntilAnswered(_ origin: SyncOrigin, _ itemId: String, in queue: SyncQueue) async {
        await queue.enqueue(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: reportsFinishedNow)
        Logger.player.notice("SYNC queued origin=\(origin.rawValue, privacy: .public) item=\(itemId, privacy: .private(mask: .hash)): the start has no answer yet")
    }

    func askAboutHeldStart() async {}

    /// The app's wait between two tries of `keepAskingUntilAnswered`.
    static func retryPause(_ seconds: Double) async {
        // bearable, because the tries ask for the cancel right after the wait
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// After a start whose reconcile did not answer: it is asked again while
    /// the title plays, with growing waits (`SyncRules.reconcileRetryDelay`),
    /// until it answers; a pause, a stop or another title ends the tries.
    /// The answer moves the player like any reconcile, and drains the queue.
    func keepAskingUntilAnswered(after first: Task<Void, Never>) {
        guard let id = item?.id else { return }
        reconcileRetry?.cancel()
        reconcileRetry = Task { [weak self] in
            await first.value
            var attempt = 0
            // The model is bound per pass, never through the sleep.
            while !Task.isCancelled {
                let pause: @MainActor (Double) async -> Void
                do {
                    // A scope of its own, so the model is let go before the sleep.
                    guard let model = self, !model.startSourceResolved, model.isPlaying, model.item?.id == id else { break }
                    pause = model.reconcilePause
                }
                let wait = SyncRules.reconcileRetryDelay(attempt: attempt)
                Logger.player.notice("RECONCILE again attempt=\(attempt + 1) in=\(WholeNumber.logged(wait))s item=\(id, privacy: .private(mask: .hash))")
                await pause(wait)
                guard let self, !Task.isCancelled, !self.startSourceResolved, self.isPlaying, self.item?.id == id else { break }
                await self.reconcileWithServer()
                attempt += 1
            }
        }
    }

    /// Called when the app comes back to the foreground. Covers the case that
    /// another device kept listening in the meantime while this app instance was
    /// only in the background (not killed). Adopts the server state ONLY if it is
    /// further ahead than the local position. Never the reverse, which would
    /// discard own progress.
    func reconcileWithServer() async {
        guard let item else { return }
        do {
            let fresh = try await provider.fetchItemDetail(itemId: item.id)
            // The answer travelled. A model stopped meanwhile, or one that
            // holds another title, takes nothing from it: on iOS a title
            // change builds a new model and stops this one, and the answer
            // belongs to neither.
            guard !isStopped, self.item?.id == item.id else {
                Logger.player.notice("RECONCILE stale answer dropped item=\(item.id, privacy: .private(mask: .hash)) stopped=\(self.isStopped)")
                return
            }
            // The server has spoken. Whatever it said. That RESOLVES the
            // start: even "it knows nothing" is an answer, and a genuinely new
            // book must be able to report progress. An answer that closes an
            // open start also drains what that start queued (below).
            let closesAStart = !startSourceResolved
            startSourceResolved = true
            let serverTime = fresh.userMediaProgress?.currentTime ?? 0
            let serverUpdate = fresh.userMediaProgress?.lastUpdate ?? 0
            // Whatever the server says now also goes into
            // the cached detail. That file IS the start source of a
            // downloaded book, and until here it kept the download-time state
            // for good. Covers the case the flushed witness cannot: downloaded
            // on this device, listened to on another one, opened offline.
            if let serverProgress = fresh.userMediaProgress {
                await downloads.updateCachedProgress(itemId: item.id, progress: serverProgress)
            }
            // Newer server entry than the last seen + differing position →
            // another device wrote. Adopt. Also BACKWARDS (a deliberate rewind
            // there is intended). After our own write serverTime ≈ currentTime →
            // no jump. Fallback without lastUpdate (old servers): forward only as
            // before.
            let isNewer = serverUpdate > lastKnownServerUpdate
            // Own-echo guard: if the server holds a state WE gave it (the
            // last synced position, the flushed witness) or one we still
            // owe it (a queued update), it is not a foreign device.
            // Regardless of timestamps (server clocks can run ahead of the
            // device clock, and the known moment goes stale when the read
            // after a write fails in a dead spot).
            let flushedTime = ListeningStore.flushed(item.id)?.first
            let queue = syncQueue
            let queuedTime = queue.pendingUpdate(itemId: item.id)?.currentTime
            let ownEcho = SyncRules.isOwnServerEcho(serverTime: serverTime, lastSyncedTime: lastSyncedTime,
                                                    flushedTime: flushedTime, queuedTime: queuedTime)
            let adopt = !ownEcho && SyncRules.shouldAdoptServerState(
                serverTime: serverTime,
                serverUpdateMs: serverUpdate,
                lastKnownServerUpdateMs: lastKnownServerUpdate,
                currentTime: currentTime
            )
            // Every verdict leaves a line: a jump after a dead spot is
            // diagnosed from these numbers, not from the symptom.
            Logger.player.notice("RECONCILE item=\(item.id, privacy: .private(mask: .hash)) server=\(WholeNumber.logged(serverTime)) local=\(WholeNumber.logged(self.currentTime)) lastSynced=\(WholeNumber.logged(self.lastSyncedTime)) flushed=\(WholeNumber.logged(flushedTime ?? -1)) queued=\(WholeNumber.logged(queuedTime ?? -1)) serverMs=\(WholeNumber.logged(serverUpdate)) knownMs=\(WholeNumber.logged(self.lastKnownServerUpdate)) own=\(ownEcho) adopt=\(adopt)")
            if adopt {
                await seek(to: serverTime, userInitiated: false)
                lastSyncedTime = serverTime
                showSourceHint(.serverAdopted)
            }
            // Also adopt the finished flag from the newer entry. E.g. marked
            // (un)played on another device.
            if isNewer, let serverFinished = fresh.userMediaProgress?.isFinished,
               serverFinished != isFinished {
                isFinished = serverFinished
            }
            lastKnownServerUpdate = max(lastKnownServerUpdate, serverUpdate)
            // What waited for this answer goes now, through this player's
            // own server, asked against it (`SyncRules.queuedFate`): a stand
            // behind another device's is dropped, one ahead goes out and is
            // then this device's last written stand.
            if closesAStart, let queued = queue.pendingUpdate(itemId: item.id) {
                let target = ProgressTarget(key: provider.providerId, client: provider)
                await queue.flush(targetFor: { $0 == item.id ? target : nil })
                if queue.pendingUpdate(itemId: item.id) == nil, queued.currentTime + 5 >= serverTime {
                    lastSyncedTime = queued.currentTime
                    if let ms = try? await provider.fetchItemDetail(itemId: item.id).userMediaProgress?.lastUpdate {
                        lastKnownServerUpdate = max(lastKnownServerUpdate, ms)
                    } else {
                        // The same case as after a write: the echo guard
                        // holds by position, the known moment stays old.
                        Logger.player.notice("SYNC drain refresh failed item=\(item.id, privacy: .private(mask: .hash)) knownMs kept=\(WholeNumber.logged(self.lastKnownServerUpdate))")
                    }
                }
            }
            syncStatus = Self.statusAfterReconcile(stillQueued: queue.pendingUpdate(itemId: item.id) != nil)
        } catch {
            // No network etc.: just continue with the local state, no playback
            // interruption because of a reconcile error; the line says why.
            Logger.player.notice("RECONCILE item=\(item.id, privacy: .private(mask: .hash)) failed reason=\(FailureReason.of(error), privacy: .public), local state kept")
        }
    }
}
