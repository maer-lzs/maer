// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
@testable import Maer

/// Tests for the pure sync decision rules (SyncRules) and the
/// multi-file time arithmetic (TrackMath). The hardened core of the app.
struct SyncRulesTests {

    // MARK: - Own echo after a dead spot (isOwnServerEcho)

    @Test("Dead spot: the server holds the own write from 35 s ago, the queue is further along, local stays")
    func deadSpotKeepsTheLocalPosition() {
        // The last write the server took: 965. Then the dead spot: the ticks
        // queued 1000 and moved lastSyncedTime on. The server's moment is
        // newer than the moment we know (the read after the write failed).
        let serverTime = 965.0
        let own = SyncRules.isOwnServerEcho(serverTime: serverTime, lastSyncedTime: 1000,
                                            flushedTime: 965, queuedTime: 1000)
        let rawRuleWouldAdopt = SyncRules.shouldAdoptServerState(
            serverTime: serverTime, serverUpdateMs: 2000, lastKnownServerUpdateMs: 1000, currentTime: 1000)
        #expect(rawRuleWouldAdopt, "the timestamps alone say foreign: that was the rewind")
        #expect(own, "the flushed witness says it is ours")
        // Server podcasts have no flushed witness; the queued write alone holds it.
        #expect(SyncRules.isOwnServerEcho(serverTime: serverTime, lastSyncedTime: 1000,
                                          flushedTime: nil, queuedTime: 1000),
                "a server that is not ahead of our queued write is ours")
        // And the reference the guard had before: lastSyncedTime alone no
        // longer matches once the queue moved it on.
        #expect(!SyncRules.isOwnServerEcho(serverTime: serverTime, lastSyncedTime: 1000))
    }

    @Test("a foreign device ahead is still taken over, even with an own queue")
    func aForeignDeviceAheadIsStillAdopted() {
        #expect(!SyncRules.isOwnServerEcho(serverTime: 1200, lastSyncedTime: 1000,
                                           flushedTime: 965, queuedTime: 1000))
        #expect(SyncRules.shouldAdoptServerState(
            serverTime: 1200, serverUpdateMs: 2000, lastKnownServerUpdateMs: 1000, currentTime: 1000))
    }

    @Test("a deliberate rewind on the other device without an own queue is taken over")
    func aForeignRewindWithoutAQueueIsAdopted() {
        #expect(!SyncRules.isOwnServerEcho(serverTime: 500, lastSyncedTime: 1000,
                                           flushedTime: 965, queuedTime: nil))
    }

    /// An entry at `server`, after a claim led the player to `claimed`.
    private static func repeats(_ server: Double, claimed: Double?) -> Bool {
        SyncRules.isOwnServerEcho(serverTime: server, lastSyncedTime: 10, claimedPlace: claimed)
    }

    @Test("an entry within five seconds of the place a claim led to is no news, every other one is", arguments: [
        (server: 100.0, claimed: 100.0, own: true), (104.9, 100, true), (95.1, 100, true),
        (105.1, 100, false), (94.9, 100, false), (400, 100, false), (100, nil, false),
    ] as [(server: Double, claimed: Double?, own: Bool)])
    func theClaimedPlaceIsNoNews(row: (server: Double, claimed: Double?, own: Bool)) {
        #expect(Self.repeats(row.server, claimed: row.claimed) == row.own)
    }

    // MARK: - Device reconcile (shouldAdoptServerState)

    @Test func adoptsNewerServerEntryForward() {
        #expect(SyncRules.shouldAdoptServerState(
            serverTime: 500, serverUpdateMs: 2000, lastKnownServerUpdateMs: 1000, currentTime: 100
        ))
    }

    @Test("Deliberate rewind on another device: the newer entry wins backwards too")
    func adoptsNewerServerEntryBackward() {
        #expect(SyncRules.shouldAdoptServerState(
            serverTime: 100, serverUpdateMs: 2000, lastKnownServerUpdateMs: 1000, currentTime: 500
        ))
    }

    @Test func ignoresOlderServerEntry() {
        #expect(!SyncRules.shouldAdoptServerState(
            serverTime: 500, serverUpdateMs: 1000, lastKnownServerUpdateMs: 2000, currentTime: 100
        ))
    }

    @Test("After an own write: entry newer, but position (almost) identical")
    func ignoresOwnWriteEcho() {
        #expect(!SyncRules.shouldAdoptServerState(
            serverTime: 101, serverUpdateMs: 2000, lastKnownServerUpdateMs: 1000, currentTime: 100
        ))
    }

    @Test("Old servers without a timestamp: take over forwards only")
    func legacyServerWithoutTimestamp() {
        #expect(SyncRules.shouldAdoptServerState(
            serverTime: 500, serverUpdateMs: 0, lastKnownServerUpdateMs: 0, currentTime: 100
        ))
        #expect(!SyncRules.shouldAdoptServerState(
            serverTime: 100, serverUpdateMs: 0, lastKnownServerUpdateMs: 0, currentTime: 500
        ))
    }

    // MARK: - Queue-Flush (queuedFate)

    private func server(fraction: Double, currentTime: Double?) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: false, lastUpdate: 1000, currentTime: currentTime)
    }

    @Test func dropsStaleQueuedUpdateWhenServerIsAhead() {
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: false, duration: 1000,
            server: server(fraction: 0.5, currentTime: 500)
        ) == .drop)
        // Only a fraction: it counts over the queued duration.
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: false, duration: 1000,
            server: server(fraction: 0.5, currentTime: nil)
        ) == .drop)
    }

    @Test func keepsQueuedUpdateWhenServerIsBehind() {
        #expect(SyncRules.queuedFate(
            queuedTime: 600, queuedIsFinished: false, duration: 1000,
            server: server(fraction: 0.5, currentTime: 500)
        ) == .send)
    }

    @Test("Status decision: finished updates are never discarded")
    func neverDropsFinishedUpdates() {
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: true, duration: 1000,
            server: server(fraction: 0.9, currentTime: 900)
        ) == .send)
    }

    @Test("without a server entry the waiting stand goes out, there is nothing to overwrite")
    func sendsQueuedUpdateWithoutServerEntry() {
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: false, duration: 1000, server: nil
        ) == .send)
    }

    @Test("a waiting 0 without a known duration never overrides a further server stand")
    func aQueuedZeroWithoutDurationNeverOverwrites() {
        // The server's time stands, its fraction is stale: a write without a
        // known duration sends no fraction.
        #expect(SyncRules.queuedFate(
            queuedTime: 0, queuedIsFinished: false, duration: 0,
            server: server(fraction: 0, currentTime: 3000)
        ) == .drop)
        #expect(SyncRules.queuedFate(
            queuedTime: 0, queuedIsFinished: false, duration: 1000,
            server: server(fraction: 0.1, currentTime: 3000)
        ) == .drop)
    }

    @Test("a server entry without a known position holds the waiting stand, it does not go out")
    func anUnknownServerPositionHoldsTheUpdate() {
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: false, duration: 0,
            server: server(fraction: 0.9, currentTime: nil)
        ) == .hold)
        // A finished mark is a status decision and still goes out.
        #expect(SyncRules.queuedFate(
            queuedTime: 100, queuedIsFinished: true, duration: 0,
            server: server(fraction: 0.9, currentTime: nil)
        ) == .send)
    }

    @Test("a waiting finish gives way to a place made at the server after it, and to nothing else there")
    func aWaitingFinishGivesWay() {
        let queued = 1_000_000.0
        func fate(after ms: Double, at place: Double? = 40, finished: Bool = false, dated: Bool = true,
                  sent: SyncRules.DeviceStand? = nil, over: SyncRules.DeviceStand? = nil) -> SyncRules.QueuedFate {
            SyncRules.queuedFate(queuedTime: 1_000, queuedIsFinished: true, duration: 1_000,
                                 server: BookProgress(fraction: 0.04, isFinished: finished, lastUpdate: queued + ms, currentTime: place),
                                 queuedAtMs: dated ? queued : nil, sent: sent, goesOver: over)
        }
        #expect(fate(after: 60_000) == .drop, "a title begun anew elsewhere is finished again")
        #expect(fate(after: 60_000, at: nil) == .drop, "an entry that names only its share")
        #expect(fate(after: -60_000) == .send, "the place is from before the finish")
        #expect(fate(after: 20_000) == .send, "the clocks may differ that much")
        #expect(fate(after: 60_000, finished: true) == .send, "finished there as well")
        #expect(fate(after: 60_000, dated: false) == .send, "an entry without its moment stays as before")
        let own = SyncRules.DeviceStand(position: 40, atMs: queued - 5_000)
        #expect(fate(after: 60_000, sent: own) == .send, "this device's own place, dated by a clock that runs ahead")
        #expect(fate(after: 60_000, at: 80, sent: own) == .drop, "another device went on from there")
        #expect(fate(after: 60_000, over: SyncRules.DeviceStand(position: 40, atMs: queued + 60_000)) == .send, "the entry it goes over")
    }

    @Test("a server that still holds what this device sent last is not ahead: a later stand goes out also behind it")
    func aLaterStandBehindTheOwnSentOneGoesOut() {
        func fate(queuedAt: Double?, sent: SyncRules.DeviceStand?, server: Double = 40) -> SyncRules.QueuedFate {
            SyncRules.queuedFate(queuedTime: 8, queuedIsFinished: false, duration: 1000,
                                 server: BookProgress(fraction: 0, isFinished: false, lastUpdate: 1_000, currentTime: server),
                                 queuedAtMs: queuedAt, sent: sent)
        }
        let sent = SyncRules.DeviceStand(position: 40, atMs: 1_000)
        #expect(fate(queuedAt: 2_000, sent: sent) == .send, "the jump back is dropped")
        #expect(fate(queuedAt: 2_000, sent: sent, server: 60) == .drop, "another device went on")
        #expect(fate(queuedAt: 500, sent: sent) == .drop, "the stand was queued before the sent one")
        #expect(fate(queuedAt: nil, sent: sent) == .drop, "an entry without its moment stays as before")
        #expect(fate(queuedAt: 2_000, sent: nil) == .drop)
    }

    @Test("a start over goes out over this device's own end, however late the server dates it; a finished mark set elsewhere stays")
    func aStartOverGoesOverTheOwnEnd() {
        func fate(sent: SyncRules.DeviceStand?, queuedAt: Double = 2_000, place: Double? = 1_000) -> SyncRules.QueuedFate {
            SyncRules.queuedFate(queuedTime: 120, queuedIsFinished: false, duration: 1_000,
                                 server: BookProgress(fraction: 1, isFinished: true, lastUpdate: 300_000, currentTime: place),
                                 queuedAtMs: queuedAt, sent: sent)
        }
        let end = SyncRules.DeviceStand(position: 1_000, atMs: 1_000)
        #expect(fate(sent: end) == .send, "the start over is dropped behind this device's own end")
        #expect(fate(sent: end, place: nil) == .send, "an entry that names only its share stands at the end too")
        #expect(fate(sent: end, queuedAt: 500) == .drop, "the stand is from before the end")
        #expect(fate(sent: SyncRules.DeviceStand(position: 400, atMs: 1_000)) == .drop, "another device's mark is undone")
        #expect(fate(sent: SyncRules.DeviceStand(position: 400, atMs: 1_000), place: 400) == .drop, "a mark set at the sent place is undone")
        #expect(fate(sent: nil) == .drop)
    }

    nonisolated static let apart: [(own: Double, ownMs: Double, heardOn: SyncRules.ApartWinner, restored: SyncRules.ApartWinner)] = [
        (own: 60.0, ownMs: 1_000.0, heardOn: .own, restored: .own),           // ahead, heard earlier
        (own: 60.0, ownMs: 3_000.0, heardOn: .own, restored: .own),           // ahead, heard later
        (own: 36.0, ownMs: 1_000.0, heardOn: .own, restored: .own),           // within the tolerance
        (own: 20.0, ownMs: 1_000.0, heardOn: .server, restored: .server),     // behind, heard earlier
        (own: 20.0, ownMs: 3_000.0, heardOn: .server, restored: .own),        // behind, heard later
    ]

    @Test("a device that listened apart: the place further ahead goes on; only a later stand kept on the device goes over it", arguments: apart)
    func listenedApart(own: Double, ownMs: Double, heardOn: SyncRules.ApartWinner, restored: SyncRules.ApartWinner) {
        func winner(_ way: SyncRules.ApartWay) -> SyncRules.ApartWinner {
            SyncRules.listenedApart(ownTime: own, ownMs: ownMs, serverTime: 40, serverUpdateMs: 2_000, way: way)
        }
        #expect(winner(.heardOn) == heardOn)
        #expect(winner(.restored) == restored)
    }

    @Test("the server's entry is this device's own while it holds the sent place, and a finished mark set elsewhere is not")
    func theOwnEntry() {
        let sent = SyncRules.DeviceStand(position: 40, atMs: 1_000)
        func ours(_ server: Double, _ standMs: Double, marked: Bool = false, sent: SyncRules.DeviceStand? = sent) -> Bool {
            SyncRules.entryIsOurs(serverTime: server, sent: sent, standMs: standMs, markedElsewhere: marked)
        }
        #expect(ours(40.4, 2_000))
        #expect(!ours(43, 2_000), "another device moved on by seconds")
        #expect(!ours(40, 500), "the stand is older than the sent one")
        #expect(!ours(40, 2_000, marked: true))
        #expect(!ours(40, 2_000, sent: nil))
        #expect(SyncRules.markedElsewhere(finished: true, sent: sent, duration: 600))
        #expect(SyncRules.markedElsewhere(finished: true, sent: nil, duration: 600))
        #expect(!SyncRules.markedElsewhere(finished: true, sent: sent, duration: 40), "this device sent the end itself")
        #expect(!SyncRules.markedElsewhere(finished: false, sent: sent, duration: 600))
    }

    nonisolated static let ends: [(at: Double, duration: Double, marked: Double?, ends: Bool)] = [
        (at: 60.0, duration: 60.0, marked: nil, ends: true),
        (at: 120.0, duration: 60.0, marked: 120, ends: true),
        (at: 80.0, duration: 60.0, marked: 120, ends: false),
        (at: 80.0, duration: 60.0, marked: nil, ends: false),
        (at: 30.0, duration: 60.0, marked: nil, ends: false),
        (at: 0.0, duration: 0.0, marked: nil, ends: false),
        (at: ProgressMark.playedSentinel, duration: 60.0, marked: nil, ends: true),
    ]

    @Test("a title stands at its end by the longest length known", arguments: ends)
    func standsAtItsEnd(at position: Double, duration: Double, marked: Double?, ends: Bool) {
        #expect(SyncRules.standsAtItsEnd(position: position, duration: duration, markedDuration: marked) == ends)
    }

    // MARK: - The saved stand at a start (startStand)

    private func begins(saved: Double, at savedAtMs: Double, serverUpdateMs: Double) -> SyncRules.StartStand {
        SyncRules.startStand(serverTime: 100, serverUpdateMs: serverUpdateMs, detailIsKept: false,
                             saved: SyncRules.DeviceStand(position: saved, atMs: savedAtMs), sent: nil)
    }

    @Test func aNewerSavedStandBeginsTheTitle() {
        let start = begins(saved: 200, at: 2000, serverUpdateMs: 1000)
        #expect(start == SyncRules.StartStand(source: .saved, position: 200, atMs: 2000, leavesServer: true))
    }

    @Test func anOlderSavedStandDoesNot() {
        #expect(begins(saved: 200, at: 1000, serverUpdateMs: 2000).source == .server)
    }

    @Test("a newer saved stand beside the server's entry begins the title and is not worth a write")
    func aSavedStandBesideTheEntry() {
        let start = begins(saved: 102, at: 2000, serverUpdateMs: 1000)
        #expect(start.source == .saved && start.position == 102)
        #expect(!start.leavesServer)
    }

    @Test("a start over begins at 0, whatever the device and the server hold")
    func aStartOver() {
        let start = SyncRules.startStand(serverTime: 100, serverUpdateMs: 1000, detailIsKept: true,
                                         saved: SyncRules.DeviceStand(position: 200, atMs: 3000),
                                         sent: SyncRules.DeviceStand(position: 300, atMs: 2000), restart: true)
        #expect(start.source == .beginning && start.position == 0 && start.atMs == nil)
    }

    /// Music keeps the stand on the device after the server took it, so the
    /// same one lies there twice: it waits for nobody.
    @Test("the stand the server took, kept on the device as well, is the sent one; one heard after it is the saved one",
          arguments: [(2_000.0, SyncRules.StartStand.Source.sent), (2_001.0, .saved)])
    func theSentStandKeptAsWell(keptAtMs: Double, source: SyncRules.StartStand.Source) {
        let start = SyncRules.startStand(serverTime: 5, serverUpdateMs: 1_000, detailIsKept: true,
                                         saved: SyncRules.DeviceStand(position: 40, atMs: keptAtMs),
                                         sent: SyncRules.DeviceStand(position: 40, atMs: 2_000))
        #expect(start.source == source && start.position == 40)
    }

    @Test("an entry of the store without its moment is no stand")
    func anEntryWithoutItsMoment() {
        #expect(SyncRules.DeviceStand([40]) == nil && SyncRules.DeviceStand(nil) == nil)
        #expect(SyncRules.DeviceStand([40, 5, 60]) == SyncRules.DeviceStand(position: 40, atMs: 5))
    }

    // MARK: - Suspicious step back (isSuspiciousDrop)

    @Test(arguments: [
        (current: 0.0, expected: true),    // hard reset → suspicious
        (current: 450.0, expected: false), // small step back → ok
        (current: 600.0, expected: false)  // forwards → ok
    ])
    func detectsSuspiciousDrop(current: Double, expected: Bool) {
        #expect(SyncRules.isSuspiciousDrop(
            currentTime: current, lastSyncedTime: 500, threshold: 120
        ) == expected)
    }
}

/// The flushed witness. Every case here is one the MEASUREMENT
/// produced on the simulator, not an invented one.
@Suite("The flushed witness carries the start only when the server says nothing better")
struct FlushedWitnessTests {
    private func sentBegins(flushedTime: Double, flushedAtMs: Double, serverTime: Double, serverUpdateMs: Double,
                            detailIsKept: Bool = false) -> Bool {
        SyncRules.startStand(serverTime: serverTime, serverUpdateMs: serverUpdateMs, detailIsKept: detailIsKept, saved: nil,
                             sent: SyncRules.DeviceStand(position: flushedTime, atMs: flushedAtMs)).source == .sent
    }

    /// The measured incident: downloaded book, crash backup deleted, cached
    /// detail without progress, server silent (offline). Without the witness
    /// the start is 0.
    @Test func serverSilentMakesOurPushTheOnlyTruth() {
        #expect(sentBegins(
            flushedTime: 40, flushedAtMs: 1_000, serverTime: 0, serverUpdateMs: 0))
    }

    /// Third case: the server ANSWERS with a position, but without a date
    /// on it. An answer without a date is not a statement about the
    /// position, so the witness wins even though the server's number is
    /// higher. Until 17.09.2026 this case drove the same inputs as the
    /// silent server above and bore a comment about a case nobody drove.
    @Test func answerWithoutDateDoesNotBeatTheWitness() {
        #expect(sentBegins(
            flushedTime: 40, flushedAtMs: 1_000, serverTime: 90, serverUpdateMs: 0))
    }

    /// The guard that matters: another device that is genuinely ahead keeps
    /// winning. Otherwise the fix would trade a null start for a rollback.
    @Test func newerForeignDeviceStillWins() {
        #expect(!sentBegins(
            flushedTime: 40, flushedAtMs: 1_000, serverTime: 900, serverUpdateMs: 2_000))
    }

    /// Our own echo: the server holds exactly what we pushed, dated later.
    /// Taking the witness here would be pointless, not wrong. But it must
    /// not fire, so the server stays the store of record.
    @Test func ownEchoDoesNotFire() {
        #expect(!sentBegins(
            flushedTime: 40, flushedAtMs: 1_000, serverTime: 40, serverUpdateMs: 1_500))
    }

    /// A witness at 0 is no witness. A fresh install must not be dragged to 0.
    @Test func zeroIsNotAWitness() {
        #expect(!sentBegins(
            flushedTime: 0, flushedAtMs: 9_999, serverTime: 0, serverUpdateMs: 0))
    }

    /// Import is the normal case: every existing install has NO witness. The
    /// nil branch lives at the call site, so the rule only has to stay honest
    /// about a witness that is older than the server's answer.
    @Test func olderOwnPushLosesAgainstADatedServerAnswer() {
        #expect(!sentBegins(
            flushedTime: 300, flushedAtMs: 1_000, serverTime: 100, serverUpdateMs: 5_000))
    }

    /// How near the two lie does not decide where the title begins.
    @Test func aNewerPushBesideTheEntryBegins() {
        #expect(sentBegins(flushedTime: 103, flushedAtMs: 5_000, serverTime: 100, serverUpdateMs: 1_000))
    }

    /// A kept detail can be from before a jump back this device sent; an
    /// answer given now already knows what it took.
    @Test func aPushBehindTheEntryBeginsOnlyOverAKeptDetail() {
        #expect(sentBegins(flushedTime: 40, flushedAtMs: 5_000, serverTime: 100, serverUpdateMs: 1_000, detailIsKept: true))
        #expect(!sentBegins(flushedTime: 40, flushedAtMs: 5_000, serverTime: 100, serverUpdateMs: 1_000))
        #expect(!sentBegins(flushedTime: 40, flushedAtMs: 1_000, serverTime: 100, serverUpdateMs: 5_000, detailIsKept: true))
    }
}

/// The stomp window. The dangerous path needs a test case:
/// fresh session, position near 0, server clearly ahead.
@Suite("A start without an answer must write nothing to the server")
struct StompWindowTests {

    /// The reported real case: full player at 00:00, server at 8:29:33.
    /// A push from here would overwrite eight hours.
    @Test func unresolvedStartMayNotPush() {
        #expect(!SyncRules.mayPushProgress(startSourceResolved: false))
    }

    /// A server that knows nothing IS an answer. A really new book
    /// must be able to report its progress.
    @Test func answeredStartPushesAsBefore() {
        #expect(SyncRules.mayPushProgress(startSourceResolved: true))
    }
}

/// The third appearance of the frozen zero.
@Suite("Continue Listening asks the won source")
struct ContinueStartedTests {

    /// The test case: downloaded, detail progress empty, server ahead.
    /// The card MUST stand. The witness is the proof of having started.
    @Test func frozenZeroDoesNotDeleteTheCard() {
        #expect(ContinueSources.isStarted(serverSaysStarted: false,
                                          flushed: [8_000, 1_000]))
    }

    @Test func serverSaysStartedIsEnough() {
        #expect(ContinueSources.isStarted(serverSaysStarted: true, flushed: nil))
    }

    /// A tap is no begun book. The same 30 s edge as in
    /// `started(in:)`, not a second one invented.
    @Test func aTapIsNotAStartedBook() {
        #expect(!ContinueSources.isStarted(serverSaysStarted: false, flushed: [12, 1_000]))
        #expect(!ContinueSources.isStarted(serverSaysStarted: false, flushed: nil))
    }
}

struct TrackMathTests {

    private func track(index: Int, start: Double? = nil, duration: Double?) -> ABSAudioTrack {
        ABSAudioTrack(index: index, startOffset: start, duration: duration, contentUrl: "t\(index)", metadata: nil)
    }

    /// Three tracks of 100 s each, book duration 300.
    private var tracks: [ABSAudioTrack] {
        [track(index: 0, duration: 100), track(index: 1, duration: 100), track(index: 2, duration: 100)]
    }

    @Test func trackStartSumsDurations() {
        #expect(TrackMath.trackStart(index: 0, tracks: tracks, bookDuration: 300) == 0)
        #expect(TrackMath.trackStart(index: 2, tracks: tracks, bookDuration: 300) == 200)
    }

    @Test func trackStartPrefersServerOffset() {
        let t = [track(index: 0, duration: 100), track(index: 1, start: 90, duration: 100)]
        #expect(TrackMath.trackStart(index: 1, tracks: t, bookDuration: 190) == 90)
    }

    @Test func trackStartOutOfRangeReturnsBookDuration() {
        #expect(TrackMath.trackStart(index: 5, tracks: tracks, bookDuration: 300) == 300)
        #expect(TrackMath.trackStart(index: -1, tracks: tracks, bookDuration: 300) == 300)
    }

    @Test(arguments: [
        (time: 0.0, expected: 0),
        (time: 99.9, expected: 0),
        (time: 100.0, expected: 1),
        (time: 250.0, expected: 2),
        (time: 999.0, expected: 2)  // past the end of the book → last track
    ])
    func trackIndexForAbsoluteTime(time: Double, expected: Int) {
        #expect(TrackMath.trackIndex(for: time, tracks: tracks, bookDuration: 300) == expected)
    }

    @Test("Missing durations must not crash; the rest falls to the last track")
    func trackIndexWithMissingDurations() {
        let t = [track(index: 0, duration: nil), track(index: 1, duration: 100)]
        #expect(TrackMath.trackIndex(for: 50, tracks: t, bookDuration: 100) == 1)
    }
}
/// Grouping of ABS series names (see LibraryViewModel.baseSeriesName).
struct SeriesNameTests {
    @Test(arguments: [
        ("Foundation #2", "Foundation"),
        ("Foundation #2.5", "Foundation"),
        ("Foundation #1-3", "Foundation"),
        ("Reihe A #2, Reihe B #7", "Reihe A"),          // multi-series → first
        ("Krieg und Frieden, Teil 1", "Krieg und Frieden, Teil 1"), // comma inside ONE name
        ("  Foundation #2  ", "Foundation"),
    ])
    func stripsSequenceAndPicksFirstSeries(raw: String, expected: String) {
        #expect(LibraryViewModel.baseSeriesName(raw) == expected)
    }

    @Test func emptyAndNilCountAsNoSeries() {
        #expect(LibraryViewModel.baseSeriesName(nil) == nil)
        #expect(LibraryViewModel.baseSeriesName("   ") == nil)
        #expect(LibraryViewModel.baseSeriesName(" #2") == nil)
    }
}
#endif
