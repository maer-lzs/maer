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

/// The player's sync: the periodic write, the guard against a second round,
/// the question about a lower place, the reconcile with the server, the
/// offline queue and the played state.
extension PlayerViewModel {

    /// A silent, loaded player follows a stand of its title that another
    /// device wrote later (`SyncRules.silentFollow`): the jump writes
    /// nothing, claims nothing and sends nothing to the pot, and the own
    /// stand takes that stand's stamp. A running or loading player, a jump of
    /// the person on its way and every other stand leave it where it is.
    func followStoredStand() {
        // A jump of the person on its way decides. Asked before the stamp is
        // taken: the stand is offered again.
        guard personsJump == nil else { return }
        guard let item, let mark = ListeningStore.mark(item.id) else { return }
        guard let target = SyncRules.silentFollow(isPlaying: isPlaying, isLoaded: player != nil && !isStopped && duration > 0,
                                                  position: mark.position, atMs: mark.updatedAtMs,
                                                  ownStandMs: ownOrHeldMs, currentTime: currentTime) else { return }
        ownStandMs = mark.updatedAtMs
        guard !endsTheStartOver(target, markedDuration: mark.duration) else { return }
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
            if wrote, let item {
                serverSave.standWritten(itemId: item.id, duration: knownDuration)
            }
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
                  conflictPending: pendingServerConflict != nil && pendingServerConflict?.heldMs == nil,
                  progressSync: provider.capabilities.contains(.progressSync),
                  serverPlace: provider.serverPlace(itemId: item.id),
                  podcastEpisode: ItemNamespace.isPodcastEpisode(item.id),
                  potCarries: PodcastCloudSync.potCarries(item.id),
                  owesStand: isPlaying || pauseRecordPending,
                  playsUnheard: playsUnheard && (isPlaying || !pauseRecordPending),
                  // No stand from estimated durations: the place counts
                  // seconds over every track before it.
                  durationsEstimated: !StandWrite.allowed(itemId: item.id, provider: provider) || durationsEstimated,
                  accountReplaced: isOfAnotherAccount,
                  startOverUnheard: startsOverUnheard,
                  isOnTheWay: adoptionOnTheWay != nil && !reportsFinishedNow,
                  placeIsUnnamed: !eventSinceLoad && HeldStands(defaults: AppStorageKeys.store).isUnnamed(item.id),
                  holdsAnothersPlace: holdsAnothersPlace)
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
        case .unheardStartOver:
            if plan.logWrite { noteHeld(origin, item.id, because: "nothing was heard since the title started over") }
            return false
        case .holdsAnothersPlace:
            if plan.logWrite { noteHeld(origin, item.id, because: "another device's further place is held") }
            return false
        case .unnamedPlace:
            // No line per tick: the timer runs while nothing plays.
            if plan.logWrite { noteHeld(origin, item.id, because: "nobody knows whose place it is, and nothing was heard since") }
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
        case .onTheWay:
            if plan.logWrite { noteHeld(origin, item.id, because: "another device's place won and is not reached yet") }
            return false
        case .queueOnly:
            await queueUntilAnswered(origin, item.id, restoredAt: restoredAt, in: queue)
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

        // Read once, before the write: the position moves on while it is on
        // the way, and only what was handed over is what the server took.
        let reportsFinishedNow = self.reportsFinishedNow
        let length = knownDuration
        let written = SyncRules.DeviceStand(position: currentTime, atMs: restoredAt ?? ownStampMs(item.id))
        // The leave to write a lower stand is this write's. A jump made
        // while it is on the way gives the next one its own.
        suppressConflictForNextSync = false
        // One line per deliberate write, never per tick: a position on the
        // device can be traced back to the occasion that wrote it.
        if plan.logWrite {
            Logger.player.notice("SYNC write origin=\(origin.rawValue, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
        }
        // What waited in the queue before this write is what the write
        // supersedes; anything queued while it is on the way stays. And whose
        // stand it is, should it fail: another person may be signed in then.
        let queuedBefore = queue.pendingUpdate(itemId: item.id)
        let account = queue.stamp(of: item.id)
        do {
            try await provider.updateProgress(
                itemId: item.id,
                currentTime: written.position,
                duration: length,
                isFinished: reportsFinishedNow
            )
            // What the queue sent before is not the last word any more.
            noteWhatTheQueueSent()
            ownSends += 1
            lastSyncedTime = written.position
            lastLandedTime = written.position
            // The server says now what this write said.
            knewFinished = reportsFinishedNow
            forgetTheGivenUpPlace()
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
                if let held = try? await provider.serverProgress(itemId: item.id) {
                    learnTheOwnMoment(held, wrote: written.position, finished: reportsFinishedNow, duration: length, of: item.id)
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
                                  writtenTime: written.position, writtenAtMs: written.atMs) {
                await queue.remove(itemId: item.id, ifStill: queuedBefore)
            } else {
                Logger.player.notice("SYNC kept a newer queued stand origin=\(origin.rawValue, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
            }
            // The library model holds the book's moment for the Continue
            // rows; it learns the written position now (state only, the
            // rows rebuild on the next listening event, never per tick).
            // One that landed after the account was replaced is no word in
            // the next one's list.
            if plan.noteLibrary, !isOfAnotherAccount {
                bookLibrary.noteLocalProgress(
                    itemId: item.id, currentTime: written.position, duration: length, isFinished: reportsFinishedNow)
            }
            // Podcasts (rss:/abspod:) keep `localPosition` as the iCloud
            // sync basis. Including ABS podcasts, so iCloud reconciles them
            // across devices. Only for books (server = store of record) is
            // the local crash backup removed after a successful sync.
            // WHAT we pushed and WHEN stays, for a book of a music server
            // too: its server dates the entry by its own clock, and the next
            // start knows it by this. Under the account it was played in: a
            // switch during the round's waits leaves the new account's stock
            // alone, of the sync account and of the server.
            if plan.notesSent, !isOfAnotherAccount {
                ListeningStore.noteFlushed(item.id, position: written.position, atMs: written.atMs, epoch: standEpoch)
            }
            switch plan.local(eventSinceLoad: eventSinceLoad) {
            case .flushBackup:
                // The crash backup has done its job and goes; the sent stand
                // noted above stays. Without that one a downloaded book has
                // no local source at all (the cached detail keeps the
                // download-time state forever) and starts at 0 whenever the
                // server is missing, late or empty.
                guard !isOfAnotherAccount else { break }
                clearBackup(of: item.id, writtenAtMs: written.atMs)
            case .recordEpisode:
                // Only after an EVENT since the load. Restoring is loading,
                // not listening: a merely loaded episode writes nothing, or
                // its old position would take a fresh stamp and beat a newer
                // finished mark, here and at gpodder. A restart and a
                // deliberate jump set the flag before they arrive here.
                //
                // The duration travels along as the third value: at the
                // natural end `currentTime == duration`, and without that
                // reference a later-grown ad duration would show the
                // finished episode as started again. `advancing`, not
                // `entry`. With an unknown duration this must not drop a
                // reference point that is already there.
                // One that landed after the account was replaced is nothing
                // for the stock of the next person, as for a book; its own
                // server has it. A stand kept while the write was on its way
                // is the later one and stays.
                guard !isOfAnotherAccount else { break }
                let kept = laterStand(of: item.id, than: written)
                ListeningStore.record(item.id, position: kept.position,
                                      duration: knownDuration,
                                      atMs: kept.atMs, person: listenerNumber, epoch: standEpoch)
                ownStandMs = max(ownStandMs ?? 0, written.atMs)
                // gpodder: push the podcast position too (periodically + on
                // pause/stop/seek). No-op without config; abspod: is mapped
                // via the feed-guid bridge.
                if plan.gpodder {
                    GPodderSync.shared.notePlayback(itemId: item.id,
                                                    position: written.position, duration: length, epoch: standEpoch)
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
            // took nothing. What waits is the place of now, not the one the
            // failed write carried.
            let (waiting, waitsFinished) = standOfNow(after: written, finished: reportsFinishedNow, restoredAt: restoredAt)
            let lostMeanwhile = adoptionOnTheWay != nil && !waitsFinished
            if lostMeanwhile {
                noteHeld(origin, item.id, because: "its write failed, and another device's place won meanwhile")
                return false
            }
            guard await queue.enqueue(
                itemId: item.id,
                currentTime: waiting.position,
                duration: knownDuration,
                isFinished: waitsFinished,
                account: account,
                after: error,
                atMs: waiting.atMs,
                // A restored stand that nothing moved was heard before now.
                yieldsToLater: waiting.atMs == restoredAt,
                overFinished: knewFinished,
                goesOver: missedPlace?.goesOver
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
            // the old higher value).
            lastSyncedTime = waiting.position
        }
        return true
    }

    /// The stand that waits after a write failed: the place of now at the
    /// moment now, or the restored stand at its own while nothing moved. The
    /// finished mark belongs to the place: once that moved, it is read anew.
    private func standOfNow(after written: SyncRules.DeviceStand, finished: Bool,
                            restoredAt: Double?) -> (stand: SyncRules.DeviceStand, finished: Bool) {
        let moved = currentTime != written.position
        if restoredAt != nil, !moved { return (written, finished) }
        return (SyncRules.DeviceStand(position: currentTime, atMs: ownStampMs(item?.id)), moved ? reportsFinishedNow : finished)
    }

    /// The crash backup goes once the server took its stand. One the clock
    /// or a pause kept while the write was on its way is newer and stays.
    private func clearBackup(of itemId: String, writtenAtMs: Double) {
        if let kept = SyncRules.DeviceStand(ListeningStore.backup(itemId)), kept.atMs > writtenAtMs { return }
        ListeningStore.clearBackup(itemId, epoch: standEpoch)
    }

    /// The stand the device keeps after a write landed: the written one, or
    /// a later one that lies there already.
    private func laterStand(of itemId: String, than written: SyncRules.DeviceStand) -> SyncRules.DeviceStand {
        guard let kept = SyncRules.DeviceStand(ListeningStore.backup(itemId)), kept.atMs > written.atMs else { return written }
        return kept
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
    /// since synced. A server that keeps places is asked, whatever the queue sent:
    /// its word tells which place came from here, not whose the entry is now.
    /// Another device can have gone on since, and the queue can have dropped
    /// the entry behind its place.
    func updateSyncStatusFromQueue() async {
        let wasSent = noteWhatTheQueueSent() != nil
        guard let item, syncStatus != .synced else { return }
        if !syncQueue.hasPendingUpdate(itemId: item.id) {
            // Another device's place won and is not reached: a moment noted as
            // known here would hide it. Every other open start goes on below.
            if adoptionOnTheWay != nil || asksTheServerFirst {
                let (waited, ways) = (syncStatus == .queued || syncStatus == .failed, adoptions)
                await reconcileWithServer()
                if wasSent, waited, syncStatus == .synced, adoptions == ways { showSourceHint(.saved) }
                return
            }
            if syncStatus == .queued || syncStatus == .failed { showSourceHint(.saved) }
            syncStatus = .synced
            // Adopt the server timestamp of OUR own flushed write without
            // adopting the position. Otherwise the next reconcile mistakes our
            // (older) flush state for a foreign device and jumps back.
            if let held = try? await provider.serverProgress(itemId: item.id) {
                learnTheOwnMoment(held, wrote: lastLandedTime, finished: knewFinished, duration: knownDuration, of: item.id)
            } else {
                // The same case as after a flushed write: the echo guard
                // holds by position, the known moment stays old.
                Logger.player.notice("SYNC queue-drained refresh failed item=\(item.id, privacy: .private(mask: .hash)) knownMs kept=\(WholeNumber.logged(self.lastKnownServerUpdate))")
            }
        }
    }

    /// The server's entry after a write of this device: its moment is known
    /// from here on, but only while the entry still says what was written.
    /// Another device can have written between the write and the question
    /// after it; its moment taken for the own one would hide its entry from
    /// every later answer. Without a place to compare the moment counts.
    private func learnTheOwnMoment(_ held: MediaProgress, wrote place: Double?, finished: Bool, duration: Double, of itemId: String) {
        guard let place, !SyncRules.isOwnEcho(held, wrote: place, finished: finished, duration: duration) else {
            lastKnownServerUpdate = max(lastKnownServerUpdate, held.lastUpdate ?? 0)
            // Close to the end the server set it by itself.
            if held.isFinished == true { knewFinished = true }
            return
        }
        Logger.player.notice("SYNC the server holds another entry than the one written item=\(itemId, privacy: .private(mask: .hash)): the next answer decides")
    }

    /// Takes the place the queue sent of this title for the last one the
    /// server has from here, and returns it. The queue notes no sent stand of
    /// an episode, so an answer that names the place would look like another
    /// device's. Counted, so an answer given before the send is known for old
    /// (`reconcileWithServer`).
    @discardableResult
    private func noteWhatTheQueueSent() -> Double? {
        guard let item, let sent = syncQueue.takeSent(itemId: item.id) else { return nil }
        ownSends += 1
        lastLandedTime = sent.currentTime
        // The server says now what that stand said.
        knewFinished = sent.isFinished
        forgetTheGivenUpPlace()
        return sent.currentTime
    }

    /// User confirmed in the dialog: really write the lower state. The dialog
    /// hands in the question it answers: it may have closed it already.
    func confirmLowerProgress(of answered: ServerConflict? = nil) async {
        let isHeld = (answered ?? pendingServerConflict)?.heldMs != nil
        suppressConflictForNextSync = true
        pendingServerConflict = nil
        if isHeld, let id = item?.id, !isOfAnotherAccount {
            // The place here is the person's word from now on.
            ownStandMs = ownStampMs(id)
            runningPlay?.chooses(currentTime, atMs: ownStandMs ?? 0)
            saveLocalStand(id)
        }
        await syncProgress(.confirmLower)
    }

    /// User cancelled: jump back to the last saved server state so the conflict
    /// is resolved and does not pop up again.
    @discardableResult
    func cancelAndRestoreServerPosition(of answered: ServerConflict? = nil) -> Task<Void, Never> {
        if let asked = answered ?? pendingServerConflict, asked.heldMs != nil {
            pendingServerConflict = nil
            // The person chose that place: it counts, and is written.
            return Task { await seek(to: asked.serverTime) }
        }
        pendingServerConflict = nil
        return Task { await seek(to: lastSyncedTime, userInitiated: false) }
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

    /// The status a reconcile leaves: synced only when nothing of the title
    /// waits in the queue. A waiting stand the flush could not send stays
    /// queued, and the player said it was saved.
    nonisolated static func statusAfterReconcile(stillQueued: Bool) -> SyncStatus {
        stillQueued ? .queued : .synced
    }

    /// User cancelled: jump back to the state before the jump series began.
    /// Probably pocket contact, not intended.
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
    func waitForTheRunningWrite() async {
        while syncInFlight {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Runs a mark under the guard of the position writes. A deliberate
    /// write that asked meanwhile (a pause) runs once after the mark, unless
    /// the mark wrote the title finished (`MarkFollowUp`); before, it was
    /// noted and never run, and the pause's position was not written.
    private func underTheMarkGuard<Result>(_ mark: () async -> (result: Result, markedFinished: Bool)) async -> Result {
        marksUnderWay += 1
        defer { marksUnderWay -= 1 }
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
        // Whose mark it is, before any wait.
        let owner = BookFinishMark.Owner()
        // A jump still on its way is older than the mark.
        if !isFinished { jumpToKeep = nil }
        return await underTheMarkGuard {
            // With estimated durations the mark reads the real ones first.
            guard await realDurationsForAMark(item.id) else { return (ErrorSentence.of(GutenbergUnavailable()), false) }
            // The wait before may have outlived the account of the title.
            guard !isOfAnotherAccount else {
                Logger.player.notice("MARK not written at the door, the account of the title was replaced item=\(item.id, privacy: .private(mask: .hash))")
                return (ErrorSentence.of(SignInLeft()), false)
            }
            let target = !isFinished
            let place = currentTime
            let length = knownDuration
            let progress = BookProgress(fraction: length > 0 ? min(place / length, 1) : 0,
                                        isFinished: isFinished,
                                        lastUpdate: ownStampMs(item.id),
                                        currentTime: place)
            let outcome = await BookFinishMark.apply(LibraryEntry(item: entryItem, progress: progress), target: target,
                                                     progress: progress, provider: provider,
                                                     coordinator: coordinator, libraryViewModel: libraryViewModel, owner: owner)
            if outcome.step != .refuse { endsTheWayWithTheirWord() }
            // Every refusal carries its sentence, as on the detail page.
            if let reason = outcome.reason { return (reason, false) }
            // What the queue sent before is not the last word any more.
            noteWhatTheQueueSent()
            ownSends += 1
            if target { endIsNamed(at: place, byAMark: true) } else { endIsOpenAgain() }
            isFinished = target
            knewFinished = target
            if target { startOverHeard = nil }
            lastSyncedTime = target ? duration : place
            return (nil, target)
        }
    }

    /// Sets the episode to "finished", or reverses it.
    func toggleFinished() async {
        guard let item else { return }
        // The mark is the account's of the tap, before the wait for a write
        // that runs and for the real durations.
        let epoch = ListeningStore.ownerEpoch()
        // A jump still on its way is older than the mark.
        if !isFinished { jumpToKeep = nil }
        await underTheMarkGuard { ((), await toggleFinishedMark(of: item, epoch: epoch)) }
    }

    /// The mark itself, under the guard; true when it set the title finished.
    private func toggleFinishedMark(of item: LibraryItemDetail, epoch: Int) async -> Bool {
        // With estimated durations the mark reads the real ones first.
        guard await realDurationsForAMark(item.id) else { return false }
        // The wait before may have outlived the account of the title.
        guard !isOfAnotherAccount else {
            Logger.player.notice("MARK not written, the account of the title was replaced item=\(item.id, privacy: .private(mask: .hash))")
            return false
        }
        // A mark that stays on the device goes with the stock of the tap;
        // the next one's would drop it in silence.
        guard provider.capabilities.contains(.progressSync) || epoch == ListeningStore.ownerEpoch() else {
            Logger.player.notice("MARK not written, another account is signed in since item=\(item.id, privacy: .private(mask: .hash))")
            errorMessage = ErrorSentence.of(SignInLeft())
            return false
        }
        let target = !isFinished
        // Marking as finished sets the progress explicitly to the book end;
        // undoing leaves the player where it is and sends the server the
        // place `MarkTakenBack` names. Without a
        // known length the place is the end the person means, and taking the
        // mark back makes it unknown again.
        let wasOpen = target && knownDuration <= 0
        let end = wasOpen ? max(duration, currentTime) : duration
        let writeTime = target ? end : MarkTakenBack.place(from: currentTime, duration: knownDuration, held: lastLandedTime)
        let length = target ? end : (markNamedTheEnd ? 0 : knownDuration)
        // Invariant "heard = flies out": marking finished drops it from the
        // global Up-Next queue, whether the server write succeeds now or queues.
        if target { PlayQueue.shared.markedPlayed(item.id) }
        let queue = syncQueue
        let queuedBefore = queue.pendingUpdate(itemId: item.id)
        let account = queue.stamp(of: item.id)
        endsTheWayWithTheirWord()
        runningPlay?.chooses(currentTime, atMs: ownStampMs(item.id))
        finishedMarkTravels = target
        do {
            try await provider.updateProgress(
                itemId: item.id,
                currentTime: writeTime,
                duration: length,
                isFinished: target
            )
            // The server stands where this write put it: an answer that
            // names the place is the own echo, no other device's.
            lastLandedTime = writeTime
            ownSends += 1
            await queue.remove(itemId: item.id, ifStill: queuedBefore)
        } catch {
            // Don't lose the user's status decision: queue it, apply locally
            // anyway. The flush sends it later.
            guard await queue.enqueue(
                itemId: item.id,
                currentTime: writeTime,
                duration: length,
                isFinished: target,
                account: account,
                after: error,
                atMs: ownStampMs(item.id),
                overFinished: !target
            ) else {
                finishedMarkTravels = false
                return false
            }
            if NetworkStatus.isOfflineError(error) {
                if syncStatus != .queued { showSourceHint(.queued) }
                syncStatus = .queued
            } else {
                errorMessage = ErrorSentence.of(error)
                if syncStatus != .failed { showSourceHint(.syncFailed) }
                syncStatus = .failed
            }
        }
        // What the queue sent before is not the last word any more.
        noteWhatTheQueueSent()
        if target { endIsNamed(at: end, byAMark: true) } else { endIsOpenAgain() }
        isFinished = target
        knewFinished = target
        if target { startOverHeard = nil }
        // Providers without server sync (RSS/local): the played state lives in
        // `localPosition`. Set or remove it directly here.
        // The write was a wait: the stock can be the next person's by now.
        if !provider.capabilities.contains(.progressSync), !isOfAnotherAccount,
           StandWrite.allowed(itemId: item.id, provider: provider) {
            let nowMs = ownStampMs(item.id)
            ownStandMs = nowMs
            if target {
                // With an unknown duration `entry(position: 0, duration: 0)`
                // wrote `[0, now]`. Which READS as unplayed. Same sentinel as
                // `PodcastProgressStore.setPlayed`: it needs no duration.
                let position = duration > 0 ? duration : ProgressMark.playedSentinel
                ListeningStore.record(item.id, position: position,
                                      duration: duration, atMs: nowMs, person: listenerNumber, epoch: epoch)
            } else {
                // A deleted key is not a fact: it loses against the older
                // iCloud value on the next reconcile (newest-wins) and the
                // episode flips back to played. The `[0, now]` tombstone is a
                // decided pattern. `setPlayed` has always used it, this path
                // deviated from it.
                ListeningStore.store(item.id, entry: ProgressMark.entry(position: 0, duration: 0, nowMs: nowMs, person: listenerNumber), epoch: epoch)
            }
        }
        if target {
            // Align the local state: jump to the book end and update the sync
            // state. Otherwise the periodic sync would immediately write the old
            // state with isFinished=false again.
            // A title without a player has nothing to move in, and loading
            // it for the jump would take the mark back.
            if !needsLoadAgain { await seek(to: duration, userInitiated: false) }
            // Until here the title stood at the place before its mark.
            finishedMarkTravels = false
            // A last track that cannot be built now leaves the player where
            // it was; the mark is the person's, so the title stands at its
            // end all the same and nothing plays on from the old place. A
            // title without a known length plays on past the end the person
            // named, so it stops there.
            let stoodShort = currentTime < duration - 1
            if stoodShort { currentTime = duration }
            if stoodShort || (wasOpen && duration > 0), isPlaying { pause(caller: "marked as finished") }
            lastSyncedTime = duration
        } else {
            lastSyncedTime = writeTime
        }
        return target
    }

    /// Whether a stand written or queued now marks the title finished: at
    /// its end, unless a chapter entry holds the book open. One rule for the
    /// write and the queue, so an end heard without an answer keeps it.
    var reportsFinishedNow: Bool {
        let length = knownDuration
        let inEntry = ChapterEntryRules.entryHoldsStand(playsEntry: entryKeepsBookOpen, endedAsEntry: bookEndedAsEntry,
                                                        currentTime: currentTime, duration: length,
                                                        isFinished: isFinished)
        return ChapterEntryRules.reportsFinished(currentTime: currentTime, duration: length, inChapterEntry: inEntry)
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
    /// answer. A restored stand waits at its own moment and never takes the
    /// place of a newer one that waits already.
    func queueUntilAnswered(_ origin: SyncOrigin, _ itemId: String, restoredAt: Double? = nil, in queue: SyncQueue) async {
        if let restoredAt, let waiting = queue.pendingUpdate(itemId: itemId),
           !SyncRules.writeRetiresQueued(queuedAtMs: waiting.queuedAt, queuedTime: waiting.currentTime,
                                         writtenAtMs: restoredAt, writtenTime: currentTime) {
            Logger.player.notice("SYNC kept a newer queued stand origin=\(origin.rawValue, privacy: .public) item=\(itemId, privacy: .private(mask: .hash))")
            return
        }
        // Asked here: both callers come in one step from the gate of the account.
        // The song counts now, it goes over nothing. A restored place was not
        // heard, nor was a jump in a title that does not play.
        if origin != .restoreFlush, origin != .seek || isPlaying {
            provider.countPlay(itemId: itemId, currentTime: currentTime, duration: knownDuration)
        }
        await queue.enqueue(itemId: itemId, currentTime: currentTime, duration: knownDuration, isFinished: reportsFinishedNow,
                            account: queue.stamp(of: itemId), atMs: restoredAt ?? ownStampMs(itemId), overFinished: knewFinished,
                            goesOver: missedPlace?.goesOver)
        Logger.player.notice("SYNC queued origin=\(origin.rawValue, privacy: .public) item=\(itemId, privacy: .private(mask: .hash)): the start has no answer yet")
    }

    /// A jump of the person while the start has no answer: the place is the
    /// person's now, on the device and in the queue. In a start that holds
    /// a stand back it takes that one's place against the answer; alone it
    /// is weaker (`SyncRules.OpenStandKind`). Nothing waits of a title whose
    /// account was replaced or whose durations are estimated. After a way
    /// ahead that was missed the jump does not go over the other device's
    /// place either: a place here is the later word only after a heard minute
    /// (`MissedPlace`), and a jump is not heard. Until then it waits like
    /// any other place, and the answer can go over it.
    func holdJumpUntilAnswered() async {
        // Unheard still after the jump: a finished mark is on its way, and a
        // place that waits would be the later word.
        guard !startsOverUnheard, let id = item?.id else { return }
        // Before anything is kept: the jump waited for the player, and the
        // stock may be the next person's by now.
        guard !personIsLeft() else {
            noteHeld(.seek, id, because: "its account was replaced")
            return
        }
        let nowMs = ownStampMs(id)
        if openStandMs == nil {
            openStandKind = .jumped
        } else if openStandKind == .restored {
            openStandKind = .jumpedRestored
        }
        if openStandKind != .concluded, openStandKind != .tapped { openStandMs = nowMs }
        ownStandMs = nowMs
        recordHaltStand()
        guard !isOfAnotherAccount, StandWrite.allowed(itemId: id, provider: provider) else {
            noteHeld(.seek, id, because: "its account was replaced or its durations are estimated")
            return
        }
        await queueUntilAnswered(.seek, id, in: syncQueue)
    }

    /// Asks the server about a start nobody answered in a player that does
    /// not play: a title restored at the start of the app, whose play may
    /// come much later. Without an answer a stand held back waits in the queue.
    func askAboutHeldStart() async {
        guard asksTheServerFirst, !startSourceResolved else { return }
        await reconcileWithServer()
    }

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

    /// Whether the player goes to another device's place. Heard here while
    /// the start had no answer, that is the one decision of
    /// `SyncRules.listenedApart`; only a place ahead of the player is asked.
    private func goesToTheServersPlace(_ serverTime: Double, _ serverUpdateMs: Double, heardApart: Bool) -> Bool {
        guard heardApart, serverTime > currentTime else { return true }
        return SyncRules.listenedApart(ownTime: currentTime, ownMs: ownStandMs ?? 0, serverTime: serverTime,
                                       serverUpdateMs: serverUpdateMs, way: .heardOn) == .server
    }

    /// The player went to another device's place, and the stand kept here
    /// lost against it. Left on the device it is still the later one, and the
    /// next start would write it over that place. A book's goes; an episode's
    /// entry carries its stand to other devices and takes the place, a moment
    /// after the one that lost. A stand kept since stays.
    private func retireLostStand(_ lost: SyncRules.DeviceStand?, place: Double, updatedAtMs: Double) {
        guard let item, let lost, lost.atMs > updatedAtMs else { return }
        guard ItemNamespace.isPodcastEpisode(item.id) else { return clearBackup(of: item.id, writtenAtMs: lost.atMs) }
        let entry = ProgressMark.entry(position: place, duration: knownDuration, nowMs: lost.atMs + 1, person: listenerNumber)
        let taken = ListeningStore.merge(item.id, epoch: standEpoch) { SyncRules.DeviceStand($0) == lost ? entry : nil }
        if taken != nil { ownStandMs = max(ownStandMs ?? 0, lost.atMs + 1) }
    }

    /// Whether an answer may still be taken after a wait on its way: the
    /// model plays the title it was asked for, under the same account.
    private func stillAnswers(for itemId: String) -> Bool {
        if !isStopped, item?.id == itemId, !isOfAnotherAccount { return true }
        Logger.player.notice("RECONCILE ends after a wait item=\(itemId, privacy: .private(mask: .hash)): stopped, another title or another account")
        return false
    }

    /// The player does not stand at the place it set out for: the older one
    /// here must not go over the server's, so the start counts as unanswered
    /// and is asked again. A way back stays set, and nothing of what is heard
    /// on is kept until the place is reached, the person decides or a minute
    /// was heard here (`missedPlaceSounds`). A way ahead ends: the title can
    /// play on past that place. The minute counts from the first miss of an
    /// entry; a later entry counts anew.
    func placeWasMissed() {
        guard let way = adoptionOnTheWay else { return }
        Logger.player.notice("RECONCILE the server's place was not reached or the account was replaced item=\(LogId.of(self.item?.id ?? "-"), privacy: .public) back=\(way.leadsBack)")
        let missedBefore = way.place != nil && missedPlace?.entry == way.place?.entry
        if !missedBefore {
            missedPlace = way.place
            missedPlace?.clock(at: currentTime, now: listeningClock(), rate: 1, sounds: false)
        }
        if way.leadsBack {
            adoptionOnTheWay?.isMissed = true
            adoptionOnTheWay?.waitsForTheJump = false
        } else {
            adoptionOnTheWay = nil
            // A jump that came meanwhile holds its own place.
            if openStandMs == nil {
                openStandMs = way.heldMs
                openStandKind = way.heldKind
            }
        }
        if way.hasNoAsker { keepAskingUntilAnswered(after: Task {}) }
    }

    /// The person decides while another device's place won and is not reached:
    /// a jump that lands, a finished mark. That answers the start and goes
    /// over the entry the way led to.
    func endsTheWayWithTheirWord() {
        guard let way = adoptionOnTheWay else { return }
        adoptionOnTheWay = nil
        missedPlace = nil
        startSourceResolved = true
        openStandMs = nil
        lastKnownServerUpdate = max(lastKnownServerUpdate, way.updatedAtMs)
        Logger.player.notice("RECONCILE the person's word wins over the server's place item=\(LogId.of(self.item?.id ?? "-"), privacy: .public)")
    }

    /// The clock played on to `place` while another device's place is missed.
    /// With the heard minute the place here is the later word than that one,
    /// also when it lies further ahead: no answer goes there again, the
    /// device keeps the place here, and it waits for the server as the stand
    /// that goes over that entry. The minute does not answer the start: the
    /// last answer can be hours old, and another device can have gone on
    /// since. So the server is asked at once, and its answer sends the place
    /// here or goes to a later one. A way that is being tried, a jump, a mark
    /// on its way and a start over nobody heard decide first.
    func missedPlaceSounds(to place: Double) {
        runningPlay?.goes(to: place, now: listeningClock(), rate: Double(playbackRate), sounds: isPlaying)
        missedPlace?.clock(at: place, now: listeningClock(), rate: Double(playbackRate), sounds: isPlaying)
        asksAboutTheHeldPlace()
        guard let missed = missedPlace, missed.isHeardOut, !missed.isOver, isPlaying, jumpTarget == nil,
              marksUnderWay == 0, !finishedMarkTravels, !startsOverUnheard, adoptionOnTheWay?.isMissed != false,
              !isOfAnotherAccount, let id = item?.id else { return }
        missedPlace?.giveUp()
        adoptionOnTheWay = nil
        openStandMs = nil
        Logger.player.notice("RECONCILE a minute was heard since the server's place was missed, the place here counts item=\(LogId.of(id), privacy: .public)")
        saveLocalStand(id)
        refreshClaim(forced: true)
        // The place here is meant, however low: it asks no question.
        suppressConflictForNextSync = true
        Task {
            await syncProgress(.heardOn)
            await reconcileWithServer()
        }
    }

    /// Whether the place here is not kept for the next start: a missed place
    /// further ahead is still the later word. A way back holds it by itself
    /// (`adoptionOnTheWay`).
    var givesWayToAMissedPlace: Bool { missedPlace?.holdsBack(currentTime) == true || holdsAnothersPlace }

    /// The question on the screen. One about a held place is shown only while
    /// that place is held (a jump, a mark, or another person ends it), and
    /// names where the title is now: it plays on.
    var shownConflict: ServerConflict? {
        guard let asked = pendingServerConflict, asked.heldMs != nil else { return pendingServerConflict }
        guard RunningPlay.isSamePlace(runningPlay?.heldStand, asked.serverTime) else { return nil }
        return ServerConflict(itemId: asked.itemId, serverTime: asked.serverTime, localTime: currentTime, heldMs: asked.heldMs)
    }

    /// The person was further along elsewhere, and that place came after the
    /// start: they are asked once for each such place, while the title plays
    /// on. No answer changes nothing. How far it lies ahead is asked once
    /// too, when it is there: the title closes in on it as it plays, and a
    /// key back for some seconds asks nothing later.
    private func asksAboutTheHeldPlace() {
        let held = runningPlay?.heldStand
        if let asked = pendingServerConflict, asked.heldMs != nil, !RunningPlay.isSamePlace(held, asked.serverTime) { pendingServerConflict = nil }
        guard let held, held != lookedAt, pendingServerConflict?.heldMs != nil || pendingServerConflict == nil,
              let id = item?.id, !isOfAnotherAccount else { return }
        // The same place told again, with a later moment, is no new one.
        let isKnown = lookedAt.map { RunningPlay.isSamePlace(held, $0.position) } ?? false
        lookedAt = held
        guard !isKnown, held.position - currentTime > suspiciousDropThreshold else { return }
        pendingServerConflict = ServerConflict(itemId: id, serverTime: held.position, localTime: currentTime, heldMs: held.atMs)
        Logger.player.notice("HELD another device's further place is asked about item=\(LogId.of(id), privacy: .public)")
        showSourceHint(.conflict)
    }

    /// Whether another device's further place is held while the title stands
    /// behind it (`RunningPlay`).
    var holdsAnothersPlace: Bool { runningPlay?.holdsBack(at: currentTime) == true }

    /// The moment a stand in the store has to pass to move the player: that
    /// of its own stand, or of the server's place it began at, and of a held
    /// place, which waits for the next start.
    var ownOrHeldMs: Double? { [ownStandMs ?? beganAtMs, runningPlay?.heldMs].compactMap { $0 }.max() }

    /// Play was pressed: from here on a further place of another device is
    /// held instead of lost, for a title whose stand lives in the pot alone.
    func beginsRunningPlay(of itemId: String) {
        guard PodcastCloudSync.potCarries(itemId), !asksTheServerFirst else { return }
        let play = runningPlay ?? RunningPlay.left(itemId, at: currentTime, epoch: standEpoch) ?? RunningPlay(itemId: itemId, place: currentTime)
        runningPlay = play
        play.stands(sinceMs: ownStandMs ?? 0)
        play.plays(at: currentTime, beganMs: max(ownStandMs ?? 0, ListeningStore.mark(itemId)?.updatedAtMs ?? 0), epoch: standEpoch,
                   now: listeningClock())
    }

    /// The server has the place here: the one given up says nothing any more.
    private func forgetTheGivenUpPlace() {
        if missedPlace?.isOver == true { missedPlace = nil }
    }

    /// Called when the app comes back to the foreground. Covers the case that
    /// another device kept listening in the meantime while this app instance was
    /// only in the background (not killed). Adopts the server state ONLY if it is
    /// further ahead than the local position. Never the reverse, which would
    /// discard own progress.
    func reconcileWithServer() async {
        guard let item else { return }
        noteWhatTheQueueSent()
        let sendsBefore = ownSends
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
            // A place of the title went to the server while it was asked, from
            // the player or the queue: the answer can be from before it, and
            // would set the player back. Not every server says which moment it
            // gave a write, so the moments alone do not tell.
            // Before the question of the account, which has to follow the last
            // wait.
            noteWhatTheQueueSent()
            guard ownSends == sendsBefore else {
                Logger.player.notice("RECONCILE asks again item=\(item.id, privacy: .private(mask: .hash)), a place went out meanwhile")
                return await reconcileWithServer()
            }
            // Asked with the access of another sign-in, also of one nobody
            // knows yet: the answer is that account's. It neither moves this
            // title nor takes away what waits or is kept for its own; the
            // start stays unanswered until it is known to be the same person.
            if isOfAnotherAccount {
                Logger.player.notice("RECONCILE answer not taken item=\(item.id, privacy: .private(mask: .hash)), the account of the title was replaced")
                return
            }
            // The title came, its progress did not read: no answer about the
            // place. The start stays unanswered and nothing goes over a stand
            // nobody knows.
            if fresh.progressIsUnread {
                Logger.player.notice("RECONCILE item=\(item.id, privacy: .private(mask: .hash)): the server's progress did not read, local state kept")
                return
            }
            // The server has spoken. Whatever it said. That RESOLVES the
            // start: even "it knows nothing" is an answer, and a genuinely new
            // book must be able to report progress. An answer that closes an
            // open start also drains what that start queued (below).
            let closesAStart = !startSourceResolved
            let serverTime = fresh.userMediaProgress?.currentTime ?? 0
            let serverUpdate = fresh.userMediaProgress?.lastUpdate ?? 0
            // An old place the start began at without the server is this
            // person's only with a proof in the answer. Without it, and with
            // nothing heard since, the server's place counts.
            let held = HeldStands(defaults: AppStorageKeys.store)
            held.judgeOld(where: { $0 == item.id }) { _ in fresh.userMediaProgress?.currentTime }
            let beganAtNobodys = closesAStart && !eventSinceLoad && (openStandMs.map { held.refuses(item.id, atMs: $0) } ?? false)
            // What the start held back meets the answer once: the younger of
            // the two stands is taken, forwards as well as backwards.
            let sent = SyncRules.DeviceStand(ListeningStore.flushed(item.id))
            let entryIsOurs = SyncRules.entryIsOurs(
                serverTime: serverTime, sent: sent, standMs: openStandMs ?? 0,
                markedElsewhere: SyncRules.markedElsewhere(finished: fresh.userMediaProgress?.isFinished == true, sent: sent, duration: knownDuration))
            // A start over that waits meets every answer, and one that names
            // the end is no place to go to: that is what the tap answered,
            // whoever's the stand it began at.
            let atItsEnd = fresh.userMediaProgress?.isFinished == true
                || SyncRules.standsAtItsEnd(position: serverTime, duration: knownDuration, markedDuration: nil)
            let start: SyncRules.OpenStart = startsOverUnheard && atItsEnd ? .own
                : beganAtNobodys ? .server : closesAStart || startsOverUnheard
                ? SyncRules.openStart(standMs: openStandMs, serverUpdateMs: serverUpdate, playedOn: eventSinceLoad, entryIsOurs: entryIsOurs,
                                      kind: openStandKind, entrySeen: serverUpdate <= lastKnownServerUpdate,
                                      ownTime: currentTime, serverTime: serverTime,
                                      serverAtItsEnd: atItsEnd)
                : .usual
            let heldMs = openStandMs
            let heldKind = openStandKind
            // Newer server entry than the last seen + differing position →
            // another device wrote. Adopt. Also BACKWARDS (a deliberate rewind
            // there is intended). After our own write serverTime ≈ currentTime →
            // no jump. Fallback without lastUpdate (old servers): forward only as
            // before.
            let isNewer = serverUpdate > lastKnownServerUpdate
            // After a heard minute the entry of a missed place says nothing
            // any more, also one without a moment.
            let isSettled = fresh.userMediaProgress?.isFinished != true
                && missedPlace?.settles(position: serverTime, updatedAtMs: serverUpdate) == true
            // Own-echo guard: if the server holds a state WE gave it (the
            // last synced position, the flushed witness) or one we still
            // owe it (a queued update), it is not a foreign device.
            // Regardless of timestamps (server clocks can run ahead of the
            // device clock, and the known moment goes stale when the read
            // after a write fails in a dead spot).
            let flushedTime = sent?.position ?? lastLandedTime
            let queue = syncQueue
            let queuedNow = queue.pendingUpdate(itemId: item.id)
            // What the queue would drop against this answer is owed no more:
            // the entry is another device's, also where it lies behind. A
            // finished one names no place to go on at, and moves nobody back.
            let length = knownDuration
            let entry = fresh.userMediaProgress.map {
                BookProgress(fraction: length > 0 ? min(serverTime / length, 1) : 0, isFinished: $0.isFinished == true,
                             lastUpdate: serverUpdate, currentTime: $0.currentTime)
            }
            let losing = queuedNow.flatMap {
                entry?.isFinished != true && queue.fate(of: item.id, $0, against: entry, by: provider) == .drop ? $0 : nil
            }
            let queuedTime = losing == nil ? queuedNow?.currentTime : nil
            // The person's later word over a finish this device knew waits:
            // the answer neither moves the player to the end nor takes it.
            let goesOverTheFinish = queuedNow?.overFinished == true && serverUpdate > 0
                && fresh.userMediaProgress?.isFinished == true && (queuedNow?.queuedAt ?? 0) > serverUpdate
            if fresh.userMediaProgress?.isFinished == false { knewFinished = false }
            // The place the claim led to is no news either, and takes back
            // nothing heard since. A finished mark is a word of its own.
            let led = closesAStart && fresh.userMediaProgress?.isFinished != true ? claimedPlace : nil
            let ownEcho = SyncRules.isOwnServerEcho(serverTime: serverTime, lastSyncedTime: lastSyncedTime,
                                                    flushedTime: flushedTime, queuedTime: queuedTime, claimedPlace: led)
            let differs = abs(serverTime - currentTime) > 5
            let adopt: Bool
            switch start {
            case .own: adopt = false
            case .server: adopt = differs && !goesOverTheFinish
            case .usual:
                adopt = !ownEcho && !goesOverTheFinish && !isSettled && SyncRules.shouldAdoptServerState(
                    serverTime: serverTime,
                    serverUpdateMs: serverUpdate,
                    lastKnownServerUpdateMs: lastKnownServerUpdate,
                    currentTime: currentTime
                ) && goesToTheServersPlace(serverTime, serverUpdate, heardApart: closesAStart && eventSinceLoad)
            }
            // The start is answered with the verdict when the player stays,
            // and otherwise only once it stands at the server's place: until
            // then a tick, a pause or a stop would write the one that lost.
            // Another answer that arrives meanwhile meets the same stand held
            // back. A missed way gives nothing on.
            let wasOnTheWay = adoptionOnTheWay?.isMissed == true ? nil : adoptionOnTheWay
            if adopt {
                adoptions += 1
                adoptionOnTheWay = Adoption(number: adoptions, updatedAtMs: serverUpdate,
                                            hasNoAsker: !closesAStart || wasOnTheWay?.hasNoAsker == true,
                                            heldMs: heldMs, heldKind: heldKind,
                                            overlapsAWrite: syncInFlight || wasOnTheWay?.overlapsAWrite == true,
                                            leadsBack: serverTime < currentTime,
                                            place: atItsEnd ? nil : MissedPlace(SyncRules.DeviceStand(position: serverTime, atMs: serverUpdate)))
                startSourceResolved = false
                // Before the way: the app can end on it, and the next start
                // would begin at the place that lost and send it.
                retireLostStand(SyncRules.DeviceStand(ListeningStore.backup(item.id)), place: serverTime, updatedAtMs: serverUpdate)
            } else if wasOnTheWay == nil {
                startSourceResolved = true
                adoptionOnTheWay = nil
                if missedPlace?.isOver == false { missedPlace = nil }
                if closesAStart { openStandMs = nil }
                lastKnownServerUpdate = max(lastKnownServerUpdate, serverUpdate)
            }
            let way = adoptions
            // Every verdict leaves a line: a jump after a dead spot is
            // diagnosed from these numbers, not from the symptom.
            Logger.player.notice("RECONCILE item=\(item.id, privacy: .private(mask: .hash)) server=\(WholeNumber.logged(serverTime)) local=\(WholeNumber.logged(self.currentTime)) lastSynced=\(WholeNumber.logged(self.lastSyncedTime)) flushed=\(WholeNumber.logged(flushedTime ?? -1)) queued=\(WholeNumber.logged(queuedTime ?? -1)) serverMs=\(WholeNumber.logged(serverUpdate)) knownMs=\(WholeNumber.logged(self.lastKnownServerUpdate)) own=\(ownEcho) start=\(String(describing: start), privacy: .public) adopt=\(adopt)")
            // Asked after every write to the disk below: what waits or is
            // kept under the title can be the next person's by then. The
            // start stays open for its own.
            func goesOn() -> Bool {
                guard stillAnswers(for: item.id) else {
                    if adopt {
                        if adoptionOnTheWay?.number == way { placeWasMissed() }
                    } else if closesAStart, self.item?.id == item.id {
                        startSourceResolved = false
                        openStandMs = heldMs
                        openStandKind = heldKind
                    }
                    return false
                }
                // The person jumped meanwhile, or a later answer set out.
                return !adopt || adoptionOnTheWay?.number == way
            }
            // Whatever the server says now also goes into the cached detail,
            // after the verdict, so nothing of the older place goes out while
            // it is written. That file IS the start source of a downloaded
            // book. Covers the case the flushed witness cannot: downloaded on
            // this device, listened to on another one, opened offline.
            if let serverProgress = fresh.userMediaProgress {
                await downloads.updateCachedProgress(itemId: item.id, progress: serverProgress)
                guard goesOn() else { return }
            }
            // What waited here lost with the verdict, also where the other
            // device went back: the queue sends a place that lies ahead. What
            // was heard without a network further than the entry never comes
            // here, it is our echo. A finished title is a word of its own and
            // goes only where the queue would drop it.
            if let waiting = queue.pendingUpdate(itemId: item.id) {
                let isOlder = SyncRules.writeRetiresQueued(queuedAtMs: waiting.queuedAt, queuedTime: waiting.currentTime,
                                                           writtenAtMs: serverUpdate, writtenTime: serverTime)
                if (adopt && (!waiting.isFinished || waiting == losing)) || (start == .server && isOlder) {
                    await queue.remove(itemId: item.id, ifStill: waiting)
                    guard goesOn() else { return }
                }
            }
            // The way of the answer before decides.
            if !adopt, wasOnTheWay != nil { return }
            if start == .server {
                // The stand in the store does not move the player back.
                suppressConflictForNextSync = false
                ownStandMs = max(ownStandMs ?? 0, serverUpdate)
            }
            if adopt {
                if adoptionOnTheWay?.number == way, personsJump == nil {
                    await seek(to: serverTime, userInitiated: false)
                }
                // A jump of the person ended the way, another answer set out
                // later, or another title was loaded: that one decides.
                guard adoptionOnTheWay?.number == way, self.item?.id == item.id else { return }
                guard personsJump == nil else {
                    adoptionOnTheWay?.waitsForTheJump = true
                    return
                }
                guard !isOfAnotherAccount, abs(currentTime - landing(of: serverTime)) <= 5 else {
                    // The place could not be built. The same when another
                    // person signed in on the way: what lies under the title
                    // is theirs, and nothing of it goes.
                    placeWasMissed()
                    return
                }
                let repairs = adoptionOnTheWay?.overlapsAWrite == true && !isFinished
                adoptionOnTheWay = nil
                missedPlace = nil
                startSourceResolved = true
                openStandMs = nil
                lastSyncedTime = serverTime
                // The leave to write lower belonged to the place just left.
                suppressConflictForNextSync = false
                showSourceHint(.serverAdopted)
                if repairs {
                    // The older place was on its way to the server already and
                    // lands over the newer one, which goes out once more. No
                    // question about a lower place: nobody chose the other.
                    suppressConflictForNextSync = true
                    await syncProgress(.arrival)
                    guard !isOfAnotherAccount, self.item?.id == item.id else { return }
                }
            }
            if start == .own, differs, !startsOverUnheard {
                // A beginning the player concluded is a stand of now, never
                // of the moment it ended.
                await flushRestoredStand(eventSinceLoad || heldKind == .concluded ? nil : heldMs)
            }
            // Also adopt the finished flag from the newer entry. E.g. marked
            // (un)played on another device.
            if isNewer, start != .own, !goesOverTheFinish, let serverFinished = fresh.userMediaProgress?.isFinished,
               serverFinished != isFinished {
                isFinished = serverFinished
                knewFinished = serverFinished
            }
            lastKnownServerUpdate = max(lastKnownServerUpdate, serverUpdate)
            // What waited for this answer goes now, through this player's
            // own server, asked against it (`SyncRules.queuedFate`): a stand
            // behind another device's is dropped, one ahead goes out and is
            // then this device's last written stand.
            if closesAStart, queue.pendingUpdate(itemId: item.id) != nil {
                let target = ProgressTarget(key: provider.providerId, client: provider)
                await queue.flush(targetFor: { $0 == item.id ? target : nil })
                if let place = noteWhatTheQueueSent() {
                    lastSyncedTime = place
                    if let held = try? await provider.serverProgress(itemId: item.id) {
                        learnTheOwnMoment(held, wrote: place, finished: knewFinished, duration: knownDuration, of: item.id)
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
