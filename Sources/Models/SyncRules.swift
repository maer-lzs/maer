// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Pure, stateless decision rules of the sync core. Extracted here so they are
/// unit-testable without player/network/file system. Behaviour is identical to
/// the former inline versions in PlayerViewModel/SyncQueue. `nonisolated`: pure
/// Foundation logic, callable from background/test contexts under the project's
/// default MainActor isolation.
nonisolated enum SyncRules {

    /// Whether the answer to a mark sent while the person waits is a refusal
    /// with a sentence instead of a queued write: the title is not there
    /// (404, 410) or the write was forbidden (403). The person sees it and
    /// can mark again, so nothing is lost in silence. 401 is the access and
    /// stays queued for after the next sign-in.
    static func refusesTheMark(status: Int) -> Bool {
        switch StatusMeaning.from(status: status) {
        case .notFound: return true
        // 401 asks for the access again, 403 forbids this write.
        case .signIn: return status == 403
        case .throttled, .server: return false
        }
    }

    /// Whether the queue drops a waiting write after this answer: only when
    /// the host said the title is not there. A 403 can come from in front of
    /// the server (a proxy rule, a block on this network) and says nothing
    /// about the title, so the entry waits for the next flush like a 401.
    static func queueDrops(status: Int) -> Bool {
        StatusMeaning.from(status: status).isAbsence
    }

    /// May the player write a podcast's LOCAL state (localPosition +
    /// gpodder push)?
    ///
    /// A restore that wrote the RESTORED position with a FRESH timestamp,
    /// locally and to gpodder, on every app start of whichever device still
    /// holds the episode, would outvote a finished mark made elsewhere on
    /// every sync.
    ///
    /// **The restore is a witness of LOADING, not of LISTENING.** A state may only be written
    /// when something actually happened. Playback, a deliberate restart, or
    /// a deliberate seek. Merely holding an episode in the player is not an
    /// event, and writing it re-stamps old knowledge as new.
    static func mayWritePodcastLocalState(playedSinceLoad: Bool,
                                          deliberateRestart: Bool,
                                          deliberateSeek: Bool) -> Bool {
        playedSinceLoad || deliberateRestart || deliberateSeek
    }


    /// `finished` is DERIVED from the position, at exactly one place. That
    /// is what makes marking a running item as heard safe:
    /// `finalizeAsFinished()` moves the position to the end, so the stop's
    /// final sync writes `finished`. Never the old position behind it.
    /// One second of tolerance because the last tick rarely lands exactly on
    /// the duration.
    static func isFinished(currentTime: Double, duration: Double) -> Bool {
        // The TRUE end, never the person's "counts as played" choice: a
        // server learns "finished" at the end, as before.
        ProgressMark.reachedEnd(position: currentTime, duration: duration)
    }

    /// A pause shorter than this is short: play goes on at the place it was
    /// left at, and a skip counts from it without a question.
    static let shortPause: TimeInterval = 120

    /// Whether a skip asks for the place of another device before it counts,
    /// as play does. `knownFor` is how long ago the place here was last the
    /// newest one for certain; while it plays, it is. Pure.
    static func asksBeforeASkip(isPlaying: Bool, knownFor: TimeInterval) -> Bool {
        !isPlaying && knownFor >= shortPause
    }

    /// How the stand in the local store relates to the player's own before
    /// it plays on. `ownStandMs` is the moment of the player's own stand of
    /// the loaded item (its last own write or its pause), nil while it has
    /// not listened since the load.
    enum StoredStand: Equatable {
        /// Within the tolerance of where the player stands.
        case same
        /// Stamped at or before the player's own stand: it never moves it.
        case older
        /// Stamped after it, so another device wrote it: the player moves.
        case newer
    }

    static func storedStand(position: Double, atMs: Double, ownStandMs: Double?,
                            currentTime: Double, tolerance: Double = 2) -> StoredStand {
        guard abs(position - currentTime) > tolerance else { return .same }
        guard let ownStandMs else { return .newer }
        return atMs > ownStandMs ? .newer : .older
    }

    /// Where a silent, loaded player moves when the store holds a stand of
    /// its title that another device wrote later than its own (`storedStand`
    /// says `.newer`); nil for a running or loading player and for every
    /// other stand. A loading player takes the store at the end of its load.
    static func silentFollow(isPlaying: Bool, isLoaded: Bool, position: Double, atMs: Double,
                             ownStandMs: Double?, currentTime: Double) -> Double? {
        guard !isPlaying, isLoaded else { return nil }
        let verdict = storedStand(position: position, atMs: atMs, ownStandMs: ownStandMs, currentTime: currentTime)
        return verdict == .newer ? position : nil
    }

    /// The stamp of an own stand or claim: past everything this device has
    /// seen of the title (`seenMs`), else its own clock. What a device has
    /// seen it always passes, so a clock that runs ahead on another device
    /// does not win over a later hand-over; what it has not seen the clocks
    /// decide, so an hour heard offline still wins by its time. The field
    /// stays milliseconds: an older app reads it as time.
    static func hybridStamp(nowMs: Double, seenMs: Double?) -> Double {
        guard let seenMs else { return nowMs }
        return max(nowMs, seenMs + 1)
    }

    /// Whether the entry a server names after a write is that write: the
    /// place that went out and the mark that went with it. A place close to
    /// the end the server calls finished by itself (`MarkTakenBack`).
    static func isOwnEcho(_ held: MediaProgress, wrote place: Double, finished: Bool, duration: Double) -> Bool {
        guard abs((held.currentTime ?? 0) - place) < 1 else { return false }
        let namedFinished = held.isFinished ?? false
        return namedFinished == finished || (namedFinished && duration > 0 && duration - place < MarkTakenBack.finishesItself)
    }

    /// Whether the start of a load is answered, so that its first write may
    /// go to the server. Where a server keeps the place nothing that lies
    /// on the device is an answer, neither its stands nor a detail kept with
    /// a download: only a detail the server gave now is, or the person who
    /// starts over. Every other source has no server to ask.
    static func startAnswered(serverPlace: ServerPlace, restart: Bool, detailHasProgress: Bool, detailIsKept: Bool,
                              fromBackup: Bool, fromFlushed: Bool) -> Bool {
        guard serverPlace.isAsked else { return fromBackup || fromFlushed || detailHasProgress }
        if restart { return true }
        return detailHasProgress && !detailIsKept
    }

    /// Whose stand a start takes once the server answered it.
    enum OpenStart: Equatable {
        /// The device's stand is the younger one: it stays and goes out,
        /// also when it lies behind the server's.
        case own
        /// The server's stand is the younger one: the player takes it, also
        /// backwards, and what waited of the device goes.
        case server
        /// The device held no stand of its own back, or it played on past an
        /// older one: the rules of every reconcile decide.
        case usual
    }

    /// `standMs` is the moment of the stand the start was held back with (a
    /// restored backup, a start over, a jump of the person meanwhile), nil
    /// without one. A server entry without a moment decides nothing here,
    /// except that a start over the person chose stays.
    /// `entryIsOurs`: the entry is what this device sent before that stand.
    /// `entrySeen`: the start knew the entry already.
    /// `serverAtItsEnd`: the entry is finished or stands at the end. For a
    /// start over, chosen or concluded, that is no place to go on to, however
    /// late the server dates it: this device's own end can arrive there after
    /// the start over set here.
    static func openStart(standMs: Double?, serverUpdateMs: Double, playedOn: Bool, entryIsOurs: Bool = false,
                          kind: OpenStandKind = .restored, entrySeen: Bool = false,
                          ownTime: Double = 0, serverTime: Double = 0, serverAtItsEnd: Bool = false) -> OpenStart {
        guard let standMs else { return .usual }
        if kind == .chosen || kind == .concluded, serverAtItsEnd { return .own }
        guard serverUpdateMs > 0 else { return kind == .chosen ? .own : .usual }
        if entryIsOurs { return .own }
        let goesOver = switch kind {
        case .chosen, .jumpedRestored, .concluded, .tapped: true
        case .jumped: entrySeen
        case .restored: listenedApart(ownTime: ownTime, ownMs: standMs, serverTime: serverTime,
                                      serverUpdateMs: serverUpdateMs, way: .restored) == .own
        }
        if standMs >= serverUpdateMs, goesOver { return .own }
        return playedOn ? .usual : .server
    }

    /// What a start holds back until its server answers.
    enum OpenStandKind: Equatable, Sendable {
        /// A stand kept on the device before the app ended.
        case restored
        /// The person starts over.
        case chosen
        /// A jump in a start that shows a stand kept before the app ended.
        /// That place is meant.
        case jumpedRestored
        /// A place tapped to play from there. It goes over what is older
        /// than the tap; a later jump does not renew its moment.
        case tapped
        /// The player began a title at its end anew by itself. A jump after
        /// it does not make it the person's word against another device.
        case concluded
        /// A jump alone. The person has not seen what another device wrote
        /// meanwhile, so a tap on a skip key does not go over an entry this
        /// start did not know.
        case jumped
    }

    /// Device reconcile: adopt the server state?
    /// With timestamp: newer entry + noticeable difference (also backwards).
    /// Without timestamp (old servers): forward only.
    static func shouldAdoptServerState(
        serverTime: Double,
        serverUpdateMs: Double,
        lastKnownServerUpdateMs: Double,
        currentTime: Double,
        tolerance: Double = 5
    ) -> Bool {
        if serverUpdateMs > 0 {
            return serverUpdateMs > lastKnownServerUpdateMs
                && abs(serverTime - currentTime) > tolerance
        }
        return serverTime > currentTime + tolerance
    }

    /// Device reconcile: is the server entry (within tolerance) a state WE
    /// gave it, or one we are about to give it? A reconcile must not mistake
    /// our own echo for a foreign device. Server clocks can run ahead of the
    /// device clock, so a pure timestamp comparison is not enough after an
    /// offline stretch. Three own states count: the last synced position
    /// (which the queue moves on while offline, for the conflict rule), the
    /// last position the server actually took from us (`flushedTime`, the
    /// flushed witness), and a position still queued for the server
    /// (`queuedTime`): a server that is not ahead of our queued write holds
    /// what we knew before the dead spot, never another device's play.
    /// Measured: after a dead spot the server held the write from
    /// thirty seconds before, `lastSyncedTime` had moved on with the queue,
    /// and the reconcile rewound the listener by that much.
    /// `claimedPlace` is where the claim of another device led this start: the
    /// other device writes that very place to the server too, a moment later.
    static func isOwnServerEcho(
        serverTime: Double,
        lastSyncedTime: Double,
        flushedTime: Double? = nil,
        queuedTime: Double? = nil,
        claimedPlace: Double? = nil,
        tolerance: Double = 5
    ) -> Bool {
        if abs(serverTime - lastSyncedTime) <= tolerance { return true }
        if let flushedTime, abs(serverTime - flushedTime) <= tolerance { return true }
        if let queuedTime, serverTime <= queuedTime + tolerance { return true }
        if let claimedPlace, abs(serverTime - claimedPlace) <= tolerance { return true }
        return false
    }

    /// What a queue flush does with a pending update, and whether the
    /// library shows it over the server state.
    enum QueuedFate: Equatable {
        /// Goes out: the server has nothing further ahead.
        case send
        /// Leaves the queue unsent: the server is further ahead.
        case drop
        /// Stays queued unsent: the server has an entry whose position is
        /// unknown. It ends when the server names a position or a newer write
        /// of the title replaces the entry.
        case hold
    }

    /// How long after a wish an own mark sent before it may still reach the
    /// server, in milliseconds: the bounded tries of a request, and some
    /// difference of the clocks. A stand of a later moment is another
    /// device's.
    static let ownMarkMayLandMs: Double = 600_000

    /// The server's position is its `currentTime`; only without one the
    /// fraction over the queued duration. The fraction alone can be stale: a
    /// write without a known duration sends no fraction, so the server keeps
    /// the old one while its time moves on. A finished update is a status
    /// decision: it goes out however far ahead the server lies, and gives way
    /// only to a later place there (`finishedFate`); without a server entry
    /// there is nothing to overwrite. A stand whose server entry was not read now
    /// (`serverKnown` false: an entry from an earlier listing, or none
    /// because the listing did not read) holds; before, it was sent over a
    /// server nobody asked. A title the server marked finished after the
    /// stand was queued stays finished: the mark is the younger word, and its
    /// position may lie anywhere. A stand queued after the mark goes out,
    /// however far the end lies ahead, when this device knew the title
    /// finished (`overFinished`): it was begun anew, or its mark taken back.
    ///
    /// `sent` is the last stand the server took from this device. A server
    /// that still holds it was not moved on by anyone else, so a stand
    /// queued after it goes out also when it lies behind: the person jumped
    /// back without network. So does a start over behind the end this device
    /// sent, whatever moment the server gave that end (`entryIsOurs`).
    ///
    /// `goesOver` is the entry of another device a stand goes over, however
    /// far ahead that one lies: a minute was heard here since its place could
    /// not be reached (`MissedPlace`). Any later entry decides as ever.
    ///
    /// `beforeMove`: queued before its user went on under this address
    /// (`AddressMoves`). It may be another server, set up from a backup, so
    /// whatever is younger there wins, over a finished update too.
    static func queuedFate(
        queuedTime: Double,
        queuedIsFinished: Bool,
        duration: Double,
        server: BookProgress?,
        serverKnown: Bool = true,
        queuedAtMs: Double? = nil,
        sent: DeviceStand? = nil,
        overFinished: Bool = false,
        goesOver: DeviceStand? = nil,
        beforeMove: Bool = false,
        tolerance: Double = 5
    ) -> QueuedFate {
        if beforeMove {
            guard serverKnown else { return .hold }
            if let server, server.lastUpdate > queuedAtMs ?? 0 { return .drop }
        }
        guard serverKnown else { return .hold }
        guard let server else { return .send }
        let place = server.currentTime ?? (duration > 0 ? server.fraction * duration : nil)
        if queuedIsFinished {
            return finishedFate(server: server, place: place, queuedAtMs: queuedAtMs, sent: sent, goesOver: goesOver, tolerance: tolerance)
        }
        if server.isFinished, let queuedAtMs, server.lastUpdate > queuedAtMs {
            let isOwnEnd = entryIsOurs(serverTime: place ?? -1, sent: sent, standMs: queuedAtMs,
                                       markedElsewhere: markedElsewhere(finished: true, sent: sent, duration: duration))
            return isOwnEnd ? .send : .drop
        }
        if server.isFinished, overFinished, let queuedAtMs, server.lastUpdate > 0, queuedAtMs > server.lastUpdate { return .send }
        // No missed place is an end, so a finished entry is another one.
        if let goesOver, !server.isFinished, goesOver.isNotOlder(thanEntryAt: place, updatedAtMs: server.lastUpdate, tolerance: tolerance) { return .send }
        guard let serverTime = place else { return .hold }
        guard serverTime > queuedTime + tolerance else { return .send }
        if let sent, let queuedAtMs, sent.atMs <= queuedAtMs, abs(serverTime - sent.position) <= tolerance { return .send }
        switch listenedApart(ownTime: queuedTime, ownMs: queuedAtMs ?? 0, serverTime: serverTime,
                             serverUpdateMs: server.lastUpdate, way: .heardOn, tolerance: tolerance) {
        case .own: return .send
        case .server: return .drop
        }
    }

    /// A waiting finish gives way to a place the server got after it: the
    /// title was begun anew on another device. The moment has the slack a
    /// waiting mark of an episode has (`ABSPlayedWriteRetry.clockTolerance`).
    /// No later place are a finish there, the place this device sent last,
    /// however late the server dates it, and the entry it goes over.
    private static func finishedFate(server: BookProgress, place: Double?, queuedAtMs: Double?, sent: DeviceStand?,
                                     goesOver: DeviceStand?, tolerance: Double) -> QueuedFate {
        guard !server.isFinished, let queuedAtMs,
              server.lastUpdate > queuedAtMs + ABSPlayedWriteRetry.clockTolerance else { return .send }
        if let place, let sent, sent.atMs <= queuedAtMs, abs(place - sent.position) <= tolerance { return .send }
        if goesOver?.isNotOlder(thanEntryAt: place, updatedAtMs: server.lastUpdate, tolerance: tolerance) == true { return .send }
        return .drop
    }

    /// A landed write retires the queued stand of the same title only when
    /// that stand is not newer than the one written: queued at or before the
    /// written stand's moment, or at the same position. A newer queued stand
    /// stays for its own flush; newer by time, not by a larger position, so a
    /// rewind is newer too. An entry from before the queue kept its moment
    /// carries none and goes, as it always did.
    static func writeRetiresQueued(queuedAtMs: Double?, queuedTime: Double,
                                   writtenAtMs: Double, writtenTime: Double) -> Bool {
        guard let queuedAtMs else { return true }
        return queuedAtMs <= writtenAtMs || abs(queuedTime - writtenTime) < 0.5
    }

    /// A stand this device holds of a title, and its moment.
    struct DeviceStand: Codable, Equatable, Sendable {
        let position: Double
        let atMs: Double

        init(position: Double, atMs: Double) {
            self.position = position
            self.atMs = atMs
        }

        /// Whether an entry of the server is this one or an earlier one. Of
        /// the same moment, or of none, its place tells: a server can move
        /// the place and leave the moment.
        func isNotOlder(thanEntryAt place: Double?, updatedAtMs: Double, tolerance: Double = 5) -> Bool {
            if updatedAtMs != atMs { return updatedAtMs < atMs }
            return place.map { abs($0 - position) <= tolerance } ?? false
        }

        /// From an entry of the store; nil without one that carries its moment.
        init?(_ entry: [Double]?) {
            guard let entry, entry.count >= 2 else { return nil }
            self.init(position: entry[0], atMs: entry[1])
        }
    }

    /// Where a title begins, and whose stand that is.
    struct StartStand: Equatable, Sendable {
        enum Source: Equatable, Sendable {
            /// The server's entry, or no stand at all.
            case server
            /// The stand kept on the device while it played or paused, which
            /// no server took yet.
            case saved
            /// The last stand the server took from this device.
            case sent
            /// The person starts over.
            case beginning
        }

        let source: Source
        let position: Double
        /// The moment of a stand of this device, nil for the other two.
        let atMs: Double?
        /// Whether the place lies noticeably away from the server's entry.
        /// It decides only whether a saved stand is sent at once and said,
        /// never where the title begins.
        let leavesServer: Bool
    }

    /// Where a title begins: at the newest stand this device knows. The
    /// player and the diagnosis both ask here.
    ///
    /// The saved stand counts when it is newer than the server's entry,
    /// however near it lies: a jump back made without network lands near the
    /// entry when the person returns to where the session began. The sent
    /// stand counts by `sentStandCounts`, and never over a newer saved one.
    /// A downloaded book often has the sent stand alone: the saved one goes
    /// after every write the server took, and its kept detail stays as old
    /// as the last answer.
    ///
    /// A server that holds what this device sent dates it by its arrival, so
    /// a stand heard after the sent one but before that arrival looks older
    /// than the entry. It counts all the same (`entryIsOurs`).
    static func startStand(serverTime: Double, serverUpdateMs: Double, detailIsKept: Bool,
                           saved: DeviceStand?, sent: DeviceStand?, markedElsewhere: Bool = false,
                           restart: Bool = false, tolerance: Double = 5) -> StartStand {
        func start(_ source: StartStand.Source, at position: Double, _ atMs: Double?) -> StartStand {
            StartStand(source: source, position: position, atMs: atMs,
                       leavesServer: abs(position - serverTime) > tolerance)
        }
        if restart { return start(.beginning, at: 0, nil) }
        let countingSaved = saved.flatMap {
            savedStandCounts($0, serverTime: serverTime, serverUpdateMs: serverUpdateMs, detailIsKept: detailIsKept)
                || entryIsOurs(serverTime: serverTime, sent: sent, standMs: $0.atMs, markedElsewhere: markedElsewhere) ? $0 : nil
        }
        let countingSent = sent.flatMap {
            sentStandCounts($0, serverTime: serverTime, serverUpdateMs: serverUpdateMs, detailIsKept: detailIsKept) ? $0 : nil
        }
        // The very stand the server took is no saved one that still waits.
        if let countingSaved, countingSaved != countingSent, countingSaved.atMs >= (countingSent?.atMs ?? 0) {
            return start(.saved, at: countingSaved.position, countingSaved.atMs)
        }
        if let countingSent { return start(.sent, at: countingSent.position, countingSent.atMs) }
        return start(.server, at: serverTime, nil)
    }

    /// Whether the stand kept on the device goes over an entry that is not
    /// this device's own. Against a kept detail only its moment is asked:
    /// the answer decides later (`openStart`).
    private static func savedStandCounts(_ saved: DeviceStand, serverTime: Double, serverUpdateMs: Double,
                                         detailIsKept: Bool) -> Bool {
        guard saved.atMs > serverUpdateMs else { return false }
        return detailIsKept || serverUpdateMs <= 0
            || listenedApart(ownTime: saved.position, ownMs: saved.atMs, serverTime: serverTime,
                             serverUpdateMs: serverUpdateMs, way: .restored) == .own
    }

    /// Whether the last stand the server took from this device says more
    /// than the server's entry at hand. Without a date the entry says
    /// nothing. A newer entry is another device's. Behind the entry the sent
    /// stand counts only against a kept detail, which can be from before it:
    /// an answer given now already knows what it took, so there only a clock
    /// that runs ahead makes the sent stand look newer.
    private static func sentStandCounts(_ sent: DeviceStand, serverTime: Double, serverUpdateMs: Double,
                                        detailIsKept: Bool) -> Bool {
        // The very beginning counts only against a dated kept detail: a jump
        // there that was sent. Without a date it is no stand.
        guard sent.position > 0 || (detailIsKept && serverUpdateMs > 0) else { return false }
        if serverUpdateMs <= 0 { return true }
        return sent.atMs > serverUpdateMs && (detailIsKept || sent.position > serverTime)
    }

    /// Whether the server's entry is the last stand this device sent, and the
    /// device's stand of `standMs` is not older than that one: then nobody
    /// else wrote, whatever moment the server gave the entry. A finished
    /// mark another device set at the same place is a word of its own
    /// (`markedElsewhere`).
    static func entryIsOurs(serverTime: Double, sent: DeviceStand?, standMs: Double, markedElsewhere: Bool) -> Bool {
        guard let sent, !markedElsewhere else { return false }
        return abs(serverTime - sent.position) <= 1 && standMs >= sent.atMs
    }

    /// Whether the entry's finished mark came from elsewhere: this device's
    /// last sent stand did not lie at the end.
    static func markedElsewhere(finished: Bool, sent: DeviceStand?, duration: Double) -> Bool {
        finished && !(sent.map { ProgressMark.reachedEnd(position: $0.position, duration: duration) } ?? false)
    }

    /// Whose place goes on when this device listened without an answer and
    /// the server's entry is not its own.
    enum ApartWinner: Equatable, Sendable { case own, server }

    /// How the device's stand meets the server's entry.
    enum ApartWay: CaseIterable, Equatable, Sendable {
        /// Heard on while the start had no answer, or waiting in the queue.
        case heardOn
        /// Kept on the device before the app ended.
        case restored
    }

    /// The one decision for a device that listened apart: the place further
    /// ahead goes on, and `youngerButBehind` says what a later one behind it
    /// does. Asked by every way a stand of it meets the server's entry: the
    /// player's reconcile, the queue, and a start at a kept stand
    /// (`startStand`, `openStart`).
    static func listenedApart(ownTime: Double, ownMs: Double, serverTime: Double, serverUpdateMs: Double,
                              way: ApartWay, tolerance: Double = 5) -> ApartWinner {
        guard serverTime > ownTime + tolerance else { return .own }
        return ownMs >= serverUpdateMs ? youngerButBehind(way) : .server
    }

    /// Heard later here, and still behind the other device's place. While
    /// the app stays open that place goes on; a kept stand can be a jump
    /// back made on purpose, and begins the title.
    static func youngerButBehind(_ way: ApartWay) -> ApartWinner {
        switch way {
        case .heardOn: .server
        case .restored: .own
        }
    }

    /// Whether a loaded title stands at its true end, so a play starts it
    /// over. The end is the longest length known: a feed often names too
    /// short a one, and a stand carries the length it was heard against. A
    /// place past both is no end. A mark set without a length is one.
    static func standsAtItsEnd(position: Double, duration: Double, markedDuration: Double?) -> Bool {
        if position >= ProgressMark.playedSentinel { return true }
        let length = max(duration, markedDuration ?? 0)
        return position > 0 && position <= length + ProgressMark.trueEndTolerance
            && ProgressMark.reachedEnd(position: position, duration: length)
    }

    /// The stomp window. In a FRESH session `lastSyncedTime` is 0,
    /// so the suspicious-drop guard has no reference: if the start found no
    /// source at all (no witness, no local backup, no server answer yet) and
    /// somebody presses play at 00:00, the next periodic sync pushes that
    /// near-zero value and OVERWRITES a server that was hours ahead. That is
    /// the measured overwrite pattern, now understood as mechanics.
    ///
    /// So a push needs a start that was ANSWERED. By any source. Until then
    /// the device only listens. A resolved start pushes as before; this rule
    /// never delays a normal session, because a normal session resolves at
    /// load time.
    /// No tolerance escape on purpose: letting an unresolved start push once
    /// it has played past 5 s is exactly the stomp this prevents, only five
    /// seconds later. A brand-new book is not
    /// blocked by this, because "the server answered, and it knows nothing"
    /// RESOLVES the start just as much as an adopted position does.
    static func mayPushProgress(startSourceResolved: Bool) -> Bool {
        startSourceResolved
    }

    /// A non-user-initiated backward jump considered suspicious?
    static func isSuspiciousDrop(
        currentTime: Double,
        lastSyncedTime: Double,
        threshold: Double
    ) -> Bool {
        currentTime < lastSyncedTime - threshold
    }
}

/// Multi-file time math: absolute book time ↔ track index. Pure and
/// unit-testable; PlayerViewModel delegates here.
/// `nonisolated`: pure track-offset math, callable from background/nonisolated
/// contexts (e.g. ChapterModel's track fallback).
nonisolated enum TrackMath {

    /// Cumulative start time of a track: startOffset from the server, else the
    /// sum of the individual durations. Out of range: book duration.
    static func trackStart(index: Int, tracks: [ABSAudioTrack], bookDuration: Double) -> Double {
        guard index >= 0, index < tracks.count else { return bookDuration }
        if let offset = tracks[index].startOffset { return offset }
        return tracks[..<index].reduce(0) { $0 + ($1.duration ?? 0) }
    }

    /// Track that an absolute book time falls into (last track catches the rest).
    static func trackIndex(for absoluteTime: Double, tracks: [ABSAudioTrack], bookDuration: Double) -> Int {
        for index in tracks.indices {
            let start = trackStart(index: index, tracks: tracks, bookDuration: bookDuration)
            let end = start + (tracks[index].duration ?? 0)
            if absoluteTime < end || index == tracks.count - 1 {
                return index
            }
        }
        return 0
    }
}
