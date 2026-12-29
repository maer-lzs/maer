// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The behaviour witness of the player's position writes: which occasion,
/// in which state, leads to which write. Built on the pure plan, without a
/// player.
struct SyncPlanTests {
    static let deliberate = SyncOrigin.allCases.filter(\.isDeliberate)

    static func state(resolved: Bool = true, at currentTime: Double = 110, last: Double = 100,
                      suppress: Bool = false, pending: Bool = false, progressSync: Bool = true, serverPlace: ServerPlace? = nil,
                      podcast: Bool = false, pot: Bool = false, owes: Bool = true) -> SyncState {
        var state = SyncState(startSourceResolved: resolved, currentTime: currentTime, lastSyncedTime: last,
                  suspiciousDropThreshold: 120, suppressConflict: suppress, conflictPending: pending,
                  progressSync: progressSync, serverPlace: serverPlace ?? (progressSync ? .kept : .notKept),
                  podcastEpisode: podcast, potCarries: pot)
        state.owesStand = owes
        return state
    }

    /// Every state the rule tells apart: the start answered or not; six
    /// distances (equal, five ahead, a small step back, a big drop, and an
    /// unknown number on either side, where a comparison turned around
    /// answers differently); the conflict suppressed and pending; the kind
    /// of source; podcast; pot.
    static var allStates: [SyncState] {
        var out: [SyncState] = []
        let positions: [(Double, Double)] = [(100, 100), (105, 100), (97, 100), (0, 500),
                                             (.nan, 100), (100, .nan)]
        for resolved in [true, false] {
            for (now, last) in positions {
                for suppress in [true, false] {
                    for pending in [true, false] {
                        for progressSync in [true, false] {
                            for podcast in [true, false] {
                                for pot in [true, false] {
                                    out.append(state(resolved: resolved, at: now, last: last, suppress: suppress,
                                                     pending: pending, progressSync: progressSync,
                                                     podcast: podcast, pot: pot))
                                }
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    /// The branches of `performSync(force:)` as they stood before the plan,
    /// transcribed in their own order: guard, guard, drop
    /// check, then the effects after a landed write.
    static func former(force: Bool, _ s: SyncState) -> SyncPlan {
        var gate = SyncPlan.Gate.write
        if !s.startSourceResolved {
            gate = .unresolvedStart
        } else if !(force || abs(s.currentTime - s.lastSyncedTime) >= 5) {
            gate = .belowThreshold
        } else if !s.suppressConflict && s.currentTime < s.lastSyncedTime - s.suspiciousDropThreshold {
            gate = .conflict(raise: !s.conflictPending)
        }
        return SyncPlan(gate: gate, logWrite: force, noteServerWrite: s.progressSync,
                        noteLibrary: !s.potCarries, flushesBackup: s.progressSync && !s.podcastEpisode,
                        notesSent: s.progressSync && !s.podcastEpisode,
                        gpodder: s.podcastEpisode, potDeliberate: force)
    }

    static func formerLocal(_ s: SyncState, eventSinceLoad: Bool) -> SyncPlan.Local {
        if s.progressSync && !s.podcastEpisode { return .flushBackup }
        return eventSinceLoad ? .recordEpisode : .nothing
    }

    /// The same state with the start answered.
    static func answered(_ s: SyncState) -> SyncState {
        state(resolved: true, at: s.currentTime, last: s.lastSyncedTime, suppress: s.suppressConflict,
              pending: s.conflictPending, progressSync: s.progressSync, podcast: s.podcastEpisode, pot: s.potCarries)
    }

    /// The plan of an occasion that queues until the start is answered: the
    /// answered plan, a write turned into the queue.
    static func queued(_ plan: SyncPlan) -> SyncPlan {
        guard plan.gate == .write else { return plan }
        return SyncPlan(gate: .queueOnly, logWrite: plan.logWrite, noteServerWrite: plan.noteServerWrite,
                        noteLibrary: plan.noteLibrary, flushesBackup: plan.flushesBackup, notesSent: plan.notesSent,
                        gpodder: plan.gpodder, potDeliberate: plan.potDeliberate)
    }

    @Test("every deliberate occasion has the same plan in every answered state, the tick the earlier one without force; unanswered, the tick and the own stand queue")
    func theOccasionDecidesOnlyWhatForceDecided() {
        let states = Self.allStates
        #expect(states.count == 384)
        for s in states where s.startSourceResolved {
            let plans = Self.deliberate.map { SyncRules.plan(origin: $0, state: s) }
            #expect(Set(plans.map { "\($0)" }).count == 1, "bewusste Anlaesse unterscheiden sich in \(s)")
            #expect(plans.first == Self.former(force: true, s), "bewusst weicht vom frueheren force ab in \(s)")
            #expect(SyncRules.plan(origin: .tick, state: s) == Self.former(force: false, s),
                    "der Tick weicht vom frueheren Plan ohne force ab in \(s)")
        }
        for s in states where !s.startSourceResolved {
            for origin in SyncOrigin.allCases {
                let plan = SyncRules.plan(origin: origin, state: s)
                if origin.queuesUntilAnswered && s.progressSync {
                    #expect(plan == Self.queued(SyncRules.plan(origin: origin, state: Self.answered(s))),
                            "\(origin) ohne Antwort legt nicht in die Warteschlange in \(s)")
                } else {
                    #expect(plan.gate == .unresolvedStart, "\(origin) ohne Antwort schreibt in \(s)")
                }
            }
        }
        for s in states {
            for event in [true, false] {
                #expect(SyncRules.plan(origin: .pause, state: s).local(eventSinceLoad: event)
                        == Self.formerLocal(s, eventSinceLoad: event), "lokaler Schrieb weicht ab in \(s)")
            }
        }
    }

    // Each branch of the plan, named once, so a probe on one branch tears
    // one line here.

    @Test("a start without an answer writes nothing to the server: the tick and the pause queue, a jump waits")
    func anUnansweredStartDoesNotWrite() {
        #expect(SyncRules.plan(origin: .pause, state: Self.state(resolved: false)).gate == .queueOnly)
        #expect(SyncRules.plan(origin: .tick, state: Self.state(resolved: false)).gate == .queueOnly)
        #expect(SyncRules.plan(origin: .seek, state: Self.state(resolved: false)).gate == .unresolvedStart,
                "a deliberate jump keeps today's gate")
        #expect(SyncRules.plan(origin: .tick, state: Self.state(resolved: false, at: 102, last: 100)).gate == .belowThreshold,
                "the tick still waits its five seconds")
    }

    @Test("a tick of a still player queues and writes nothing, before and after the answer of the start; one that owes its stand does")
    func aStillTickQueuesNothing() {
        #expect(SyncRules.plan(origin: .tick, state: Self.state(resolved: false, owes: false)).gate == .belowThreshold,
                "a place nobody hears gets the moment of now")
        #expect(SyncRules.plan(origin: .tick, state: Self.state(resolved: false, owes: true)).gate == .queueOnly)
        #expect(SyncRules.plan(origin: .tick, state: Self.state(owes: false)).gate == .belowThreshold,
                "a place nobody hears goes to the server")
        #expect(SyncRules.plan(origin: .tick, state: Self.state(owes: true)).gate == .write)
    }

    @Test("the reconcile of an unanswered start tries again with growing waits")
    func theRetryWaitsGrow() {
        #expect((0..<7).map(SyncRules.reconcileRetryDelay(attempt:)) == [2, 4, 8, 16, 30, 30, 30])
    }

    @Test("the tick waits five seconds, a deliberate occasion does not")
    func theTickWaitsFiveSeconds() {
        let near = Self.state(at: 103, last: 100)
        #expect(SyncRules.plan(origin: .tick, state: near).gate == .belowThreshold)
        #expect(SyncRules.plan(origin: .seek, state: near).gate == .write)
        #expect(SyncRules.plan(origin: .tick, state: Self.state(at: 105, last: 100)).gate == .write)
        #expect(SyncRules.plan(origin: .tick, state: Self.state(at: .nan, last: 100)).gate == .belowThreshold,
                "ein Tick ohne bekannte Position schreibt nicht, wie vorher")
        #expect(SyncRules.plan(origin: .tick, state: Self.state(at: 100, last: .nan)).gate == .belowThreshold)
    }

    @Test("a big jump back is never written silently, unless it is confirmed")
    func aBigDropIsNeverWrittenSilently() {
        #expect(SyncRules.plan(origin: .pause, state: Self.state(at: 0, last: 500)).gate == .conflict(raise: true))
        #expect(SyncRules.plan(origin: .pause, state: Self.state(at: 0, last: 500, pending: true)).gate
                == .conflict(raise: false), "ein gezeigter Konflikt wird nicht noch einmal gezeigt")
        #expect(SyncRules.plan(origin: .confirmLower, state: Self.state(at: 0, last: 500, suppress: true)).gate
                == .write, "ein bestaetigter Ruecksprung wird geschrieben")
    }

    @Test("a book clears the crash safeguard, an episode writes only after an event")
    func booksFlushEpisodesRecordOnlyAfterAnEvent() {
        let book = SyncRules.plan(origin: .pause, state: Self.state())
        #expect(book.local(eventSinceLoad: false) == .flushBackup)
        let episode = SyncRules.plan(origin: .restoreFlush, state: Self.state(podcast: true))
        #expect(episode.local(eventSinceLoad: false) == .nothing, "nur geladen ist nicht gehoert")
        #expect(episode.local(eventSinceLoad: true) == .recordEpisode)
        #expect(episode.gpodder, "eine Folge meldet gpodder")
        #expect(!book.gpodder)
        let scrobbler = SyncRules.plan(origin: .pause, state: Self.state(progressSync: false))
        #expect(scrobbler.local(eventSinceLoad: true) == .recordEpisode && !scrobbler.noteServerWrite)
    }

    @Test("the pot and the log hear deliberate occasions at once, the tick not")
    func theTickIsQuiet() {
        let tick = SyncRules.plan(origin: .tick, state: Self.state())
        let pause = SyncRules.plan(origin: .pause, state: Self.state())
        #expect(!tick.potDeliberate && !tick.logWrite)
        #expect(pause.potDeliberate && pause.logWrite)
    }

    @Test("what the pot carries, the library model does not learn")
    func whatThePotCarriesSkipsTheLibrary() {
        #expect(!SyncRules.plan(origin: .pause, state: Self.state(pot: true)).noteLibrary)
        #expect(SyncRules.plan(origin: .pause, state: Self.state(pot: false)).noteLibrary)
    }

    @Test("a title whose account was replaced writes nothing, on every occasion and in every state")
    func aReplacedAccountWritesNothing() {
        for state in Self.allStates {
            var replaced = state
            replaced.accountReplaced = true
            for origin in SyncOrigin.allCases {
                #expect(SyncRules.plan(origin: origin, state: replaced).gate == .accountReplaced, "\(origin)")
                #expect(SyncRules.plan(origin: origin, state: state).gate != .accountReplaced, "\(origin)")
            }
        }
    }

    @Test("a place of a person nobody named writes nothing, on every occasion and in every state; an account that was replaced says so first")
    func anUnnamedPlaceWritesNothing() {
        for state in Self.allStates {
            var unnamed = state
            unnamed.placeIsUnnamed = true
            for origin in SyncOrigin.allCases {
                #expect(SyncRules.plan(origin: origin, state: unnamed).gate == .unnamedPlace, "\(origin)")
            }
            unnamed.accountReplaced = true
            #expect(SyncRules.plan(origin: .tick, state: unnamed).gate == .accountReplaced)
        }
    }

    /// What an occasion meets at the real player, and how many writes reach
    /// the server for it.
    nonisolated struct Occasion: Sendable, CustomTestStringConvertible {
        let origin: SyncOrigin
        /// The place now, and the last written stand.
        let at: Double
        var last: Double = 20
        var plays = true
        var answered = true
        var episode = false
        let writes: Int
        /// Whether the round asks the person about a lower place.
        var asks = false
        var testDescription: String {
            "\(origin) at \(at) after \(last)\(plays ? "" : ", silent")\(answered ? "" : ", start unanswered")\(episode ? ", an episode" : "")"
        }
    }

    nonisolated static let occasions: [Occasion] = [
        Occasion(origin: .tick, at: 22, writes: 0),
        Occasion(origin: .tick, at: 26, writes: 1),
        Occasion(origin: .pause, at: 22, writes: 1),
        Occasion(origin: .pause, at: 22, plays: false, writes: 0),
        Occasion(origin: .background, at: 40, plays: false, writes: 0),
        Occasion(origin: .seek, at: 5, plays: false, writes: 1),
        Occasion(origin: .tick, at: 26, answered: false, writes: 0),
        Occasion(origin: .pause, at: 26, answered: false, writes: 0),
        Occasion(origin: .seek, at: 26, answered: false, writes: 0),
        Occasion(origin: .stop, at: 22, writes: 1),
        Occasion(origin: .interruption, at: 22, writes: 1),
        Occasion(origin: .bookEnd, at: 60, writes: 1),
        Occasion(origin: .pause, at: 22, episode: true, writes: 1),
        Occasion(origin: .tick, at: 26, episode: true, writes: 1),
        // Far below the last stand and not asked for: a question, no write.
        Occasion(origin: .tick, at: 5, last: 500, writes: 0, asks: true),
    ]

    /// The rows are samples; that no branch of the round reads anything but
    /// the plan is held over its whole body by `PlayerDoorsFenceTests`.
    @Test("the player writes exactly what the plan says for its occasion and its state", .heldTrack, .ownStores, arguments: occasions)
    @MainActor
    func theExecutionDecidesNothing(occasion: Occasion) async throws {
        let id = occasion.episode ? "rss:plan-\(UUID().uuidString):ep" : "plan-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 20)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        try #require(model.startSourceResolved, "the precondition: the server answered the start")
        // The stand is set by hand; the player's own ticks would write theirs.
        model.player = nil
        model.lastSyncedTime = occasion.last
        model.startSourceResolved = occasion.answered
        model.isPlaying = occasion.plays
        model.currentTime = occasion.at
        let gate = SyncRules.plan(origin: occasion.origin, state: Self.state(resolved: occasion.answered, at: occasion.at, last: occasion.last,
                                                                             podcast: occasion.episode, owes: occasion.plays)).gate
        #expect((gate == .write) == (occasion.writes == 1), "the precondition: the plan says what this row says")
        #expect((gate == .conflict(raise: true)) == occasion.asks, "the precondition: the plan says what this row says")
        let before = server.writes, positionBefore = server.position
        await model.syncProgress(occasion.origin)
        #expect(server.writes - before == occasion.writes)
        #expect(server.position == (occasion.writes == 1 ? occasion.at : positionBefore))
        #expect((model.pendingServerConflict != nil) == occasion.asks)
        model.stop()
        // may be nil: a stop of a silent player keeps no round, nothing is asked of it here
        await model.stopRound?.value
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    @Test("a music server that keeps places, or may: an open start waits in the queue, and a landed stand is noted and stays on the device",
          arguments: [ServerPlace.kept, .unknown])
    func aMusicServerWaitsToo(_ place: ServerPlace) {
        let open = SyncRules.plan(origin: .pause, state: Self.state(resolved: false, progressSync: false, serverPlace: place))
        #expect(open.gate == .queueOnly)
        let landed = SyncRules.plan(origin: .pause, state: Self.state(progressSync: false, serverPlace: place))
        #expect(landed.gate == .write && landed.notesSent)
        #expect(!landed.flushesBackup && !landed.noteServerWrite, "the parts of Audiobookshelf alone")
        let without = SyncRules.plan(origin: .pause, state: Self.state(resolved: false, progressSync: false))
        #expect(without.gate == .unresolvedStart && !without.notesSent)
    }

    @Test("a source without a progress server gets the stand of a pause as well, and a tick below the threshold gets nothing there either", .ownStores)
    @MainActor
    func aSourceWithoutAProgressServerIsWritten() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        #expect(!host.capabilities.contains(.progressSync), "the precondition: this source has no progress server")
        let model = try await host.player("plain-\(UUID().uuidString)")
        defer { model.stop() }
        model.player = nil
        model.startSourceResolved = true
        model.lastSyncedTime = 20
        model.isPlaying = true
        model.currentTime = 22
        await model.syncProgress(.tick)
        #expect(host.written.isEmpty, "a tick two seconds on wrote")
        await model.syncProgress(.pause)
        #expect(host.written == [22])
    }

    @Test("the end of a book without an answer waits in the queue like a pause")
    func theEndWaitsForTheAnswer() {
        #expect(SyncOrigin.bookEnd.queuesUntilAnswered)
        #expect(!SyncOrigin.seek.queuesUntilAnswered, "a jump of the person still waits as before")
        #expect(SyncRules.plan(origin: .bookEnd, state: Self.state(resolved: false, at: 60, last: 25)).gate == .queueOnly)
        #expect(SyncRules.plan(origin: .bookEnd, state: Self.state(resolved: false, at: 60, last: 25, progressSync: false)).gate
                == .unresolvedStart, "a source without a progress server has no queue to wait in")
    }

    @Test("a stand that waits in the queue carries the end as the write does", .heldTrack, .ownStores, arguments: [(20.0, false), (60.0, true)])
    @MainActor
    func theQueueCarriesTheEnd(at: Double, finished: Bool) async throws {
        let id = "queue-end-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        var sent: [Bool] = []
        server.write = { _, _, _, isFinished in sent.append(isFinished); throw URLError(.notConnectedToInternet) }
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.player = nil
        model.isPlaying = true
        model.currentTime = at
        await model.syncProgress(.pause)
        let queued = SyncQueue.shared.pendingUpdate(itemId: id)
        #expect(sent.first == finished, "the write says \(sent)")
        #expect(queued?.isFinished == finished && queued?.currentTime == at, "the queue lays down another end: \(String(describing: queued))")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, nothing is asked of it here
        await model.stopRound?.value
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    @Test("a queued finish always goes out, and an entry's end finishes nothing")
    func theAnchorsOfTheQueuedEnd() {
        #expect(SyncRules.queuedFate(queuedTime: 60, queuedIsFinished: true, duration: 60,
                                     server: BookProgress(fraction: 1, isFinished: false, lastUpdate: 0, currentTime: 120)) == .send)
        let inEntry = ChapterEntryRules.entryHoldsStand(playsEntry: false, endedAsEntry: true, currentTime: 60,
                                                        duration: 60, isFinished: false)
        #expect(inEntry)
        #expect(!ChapterEntryRules.reportsFinished(currentTime: 60, duration: 60, inChapterEntry: inEntry))
    }
}
#endif
