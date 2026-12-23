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
                      suppress: Bool = false, pending: Bool = false, progressSync: Bool = true,
                      podcast: Bool = false, pot: Bool = false) -> SyncState {
        SyncState(startSourceResolved: resolved, currentTime: currentTime, lastSyncedTime: last,
                  suspiciousDropThreshold: 120, suppressConflict: suppress, conflictPending: pending,
                  progressSync: progressSync, podcastEpisode: podcast, potCarries: pot)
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
                        noteLibrary: plan.noteLibrary, flushesBackup: plan.flushesBackup,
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

    /// `performSync` carries the plan out and decides nothing of its own:
    /// each branch reads the plan, or the outcome of the write (the item
    /// exists, the refresh read answered, the status changed, the error was
    /// an offline one). Named here, one line each.
    nonisolated static let outcomeBranches = [
        "guard let item else { return false }",
        "if raise {",
        "guard await queue.enqueue(",
        "if let fresh = try? await provider.fetchItemDetail(itemId: item.id),",
        "if syncStatus != .synced {",
        "if NetworkStatus.isOfflineError(error) {",
        "if syncStatus != .queued { showSourceHint(.queued) }",
        "if syncStatus != .failed { showSourceHint(.syncFailed) }",
    ]

    nonisolated static func ownDecisions(in body: String) -> [String] {
        body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                ["if ", "guard ", "switch ", "} else if ", "else if ", "while "].contains { line.hasPrefix($0) }
                    || line.contains(" ? ")
            }
            .filter { !$0.contains("plan.") && !outcomeBranches.contains($0) }
    }

    @Test("the execution decides nothing itself", .needsTheSources)
    func theExecutionDecidesNothing() throws {
        let text = try String(contentsOf: SourceTree.root.appendingPathComponent(
            "Sources/ViewModels/PlayerViewModel+Sync.swift"), encoding: .utf8)
        let body = try #require(functionBody(of: "private func performSync(_ origin: SyncOrigin, restoredAt: Double?) async -> Bool {", in: text))
        #expect(body.contains("SyncRules.plan(origin: origin"), "die Ausfuehrung fragt den Plan nicht mehr")
        #expect(Self.ownDecisions(in: body).isEmpty, "eigene Entscheidungen: \(Self.ownDecisions(in: body))")
        #expect(Self.ownDecisions(in: "        if provider.capabilities.contains(.progressSync) {").count == 1,
                "der Zaun sieht eine Entscheidung nach Art der Quelle")
        #expect(Self.ownDecisions(in: "        guard force || abs(currentTime - lastSyncedTime) >= 5 else { return }").count == 1)
    }

    @Test("the end of a book without an answer waits in the queue like a pause")
    func theEndWaitsForTheAnswer() {
        #expect(SyncOrigin.bookEnd.queuesUntilAnswered)
        #expect(!SyncOrigin.seek.queuesUntilAnswered, "a jump of the person still waits as before")
        #expect(SyncRules.plan(origin: .bookEnd, state: Self.state(resolved: false, at: 60, last: 25)).gate == .queueOnly)
        #expect(SyncRules.plan(origin: .bookEnd, state: Self.state(resolved: false, at: 60, last: 25, progressSync: false)).gate
                == .unresolvedStart, "a source without a progress server has no queue to wait in")
    }

    @Test("the queue carries the end by the same rule as the write", .needsTheSources)
    func theQueueCarriesTheEnd() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel+Sync.swift")
        #expect(sync.contains("await queue.enqueue(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: reportsFinishedNow)"),
                "the queue lays down a fixed false")
        #expect(!sync.contains("duration: duration, isFinished: false)"))
        #expect(sync.ranges(of: "isFinished: reportsFinishedNow").count >= 2,
                "the write does not ask the same rule")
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
