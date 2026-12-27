// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Syncs podcast progress (`localPosition`) across your own Apple devices via
/// iCloud. So "continue on the iPad" works without an ABS server too (and in
/// addition to it).
///
/// The runner of the pot: it reads every stand the carrier holds, merges
/// against the device's own, and writes what moved. The transport is a
/// `StandCarrier`; the key-value store is the first (one consolidated key
/// for every pot item), CloudKit the next.
///
/// Merge rule: per episode the newer `updatedAtMs` wins; the winner is written
/// back to the stale side (local OR iCloud). No ping-pong, because writes only
/// happen on a real timestamp lag.
///
/// Without the iCloud switch the runner stays silent. Then everything runs
/// purely locally as before (no crash, no data loss).
@MainActor
final class PodcastCloudSync {
    static let shared = AccessFollowers.enrolled(PodcastCloudSync(
        identity: { AccessFollowers.identity },
        shelf: MaerDatabase.restingShelf))

    private var carrier: any StandCarrier
    private var generation = CarrierGeneration()
    /// The stock this runner reads and writes; a witness hands in its own.
    private let defaults: UserDefaults
    /// The account signed in now (`AccessFollowers.identity`), nil when none
    /// is, and where the stands of another account rest. Only the app's
    /// runner has them; every other one keeps no owner and never touches a
    /// shelf.
    private let identity: () -> String?
    /// The family's way through the shelf (`ShelfFollower`); nil without one.
    private let follower: ShelfFollower?

    /// The episodes an outward name of the pot is matched against; a witness
    /// hands in its own.
    var episodes = KnownEpisodes.app

    /// Whether the rows of the stands carry the mark of a replacement
    /// (`OwnerMark`); the app's rows by default, a witness hands in its own.
    private let standsMarked: (_ replacement: String) throws -> Bool

    init(carrier: any StandCarrier = StandCarriers.make(),
         defaults: UserDefaults = .standard,
         identity: @escaping () -> String? = { nil },
         shelf: RestingShelf? = nil,
         standsMarked: @escaping (_ replacement: String) throws -> Bool = {
             try OwnerMark.stands(family: PodcastCloudSync.shelfFamily, replacement: $0, database: .shared)
         },
         serverWord: @escaping (String) -> StandPerson.ServerWord = { _ in .unanswered }) {
        self.carrier = carrier
        self.defaults = defaults
        self.identity = identity
        self.standsMarked = standsMarked
        self.serverWord = serverWord
        self.follower = shelf.map { ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "STAND", isOfAListener: true) }
    }

    /// What Audiobookshelf said about an episode in this run.
    private var serverWord: (String) -> StandPerson.ServerWord
    /// A stand that names nobody waits in the pot for that word.
    private var waitsForTheServer = false

    /// Audiobookshelf answered, and `word` says what it holds: a stand that
    /// waited for it is taken in.
    func serverAnswered(_ word: ((String) -> StandPerson.ServerWord)? = nil) {
        if let word { serverWord = word }
        guard waitsForTheServer else { return }
        reconcile(pushing: false, caller: "server answered")
    }

    /// Whether a newer stand of the pot is left where it is: another person
    /// heard it, or nobody can say yet. Only over Mär Sync, which several
    /// people can share; the entries of iCloud name nobody.
    private func leaves(_ itemId: String, _ entry: [Double]) -> Bool {
        guard carrier.historyService == .maerSync, ItemNamespace.isABSPodcast(itemId) else { return false }
        let word = serverWord(itemId)
        guard !StandPerson.takes(entry, of: itemId, for: StandPerson.now(for: itemId, in: defaults), word: word) else { return false }
        if StandPerson.number(in: entry) == nil, word == .unanswered { waitsForTheServer = true }
        return true
    }

    static let shelfFamily = "stands"

    /// The progress store re-reads the stock this runner changed.
    private func reloadProgress() { PodcastProgressStore.shared.reload() }

    /// Where a stand that came in and that a person heard is noted.
    private var listenLog: PodcastListenLog { .shared }

    /// Whether the stands belong to the account signed in now, handing the
    /// travelling part over first by the shelf's one rule
    /// (`RestingShelf.handOver`). False while it cannot (the stock not read
    /// whole, a rest not laid or unreadable); nothing then is merged, taken
    /// in or sent, since a round would carry the holder's stands to the
    /// account and the account's into the holder's stock.
    private func followsTheAccount(previous: String? = nil) -> Bool {
        guard let follower, let scope = identity() else { return true }
        let defaults = self.defaults
        guard let step = follower.follow(
            to: scope, previous: previous, unread: ListeningStore.readFailed(in: defaults), landing: .marked,
            landed: standsMarked,
            current: { ListeningStore.resting(where: Self.potCarries, in: defaults) },
            keeping: { rest, left, begunAtMs in
                (rest ?? .init()).keeping(writtenSince: begunAtMs, in: ListeningStore.resting(where: Self.potCarries, in: defaults),
                                          left: left)
            },
            replace: { [weak follower] rest, _, name in
                let landed: @Sendable () -> Void = { Task { @MainActor in follower?.markLanded(name) } }
                ListeningStore.replaceForNewOwner(
                    with: rest, where: Self.potCarries, in: defaults,
                    replacement: .init(family: Self.shelfFamily, name: name, travels: Self.potCarries, landed: landed))
            }) else { return false }
        switch step {
        case .kept, .first: break
        case .unread:
            Logger.library.notice("STAND owner held: stock not read whole")
            return false
        case .moved:
            Logger.library.notice("STAND owner moved")
            reloadProgress()
        }
        // Places that came back while somebody else is signed in at
        // Audiobookshelf wait for the one who heard them, before a round
        // merges or a start sends them.
        if let former = follower.formerListener() {
            guard HeldStands(defaults: defaults).layTravelling(for: former) else { return false }
            follower.formerSettled()
            reloadProgress()
        }
        return true
    }

    /// Whether the stands here are still another account's than the one
    /// signed in now (`ShelfFollower.awaits`).
    func awaitsHandOver() throws -> Bool {
        guard let follower, let scope = identity() else { return false }
        return try follower.awaits(scope)
    }

    /// The feed keys of the subscribed shows, nil while the subscriptions
    /// are not loaded (an empty store at cold start would read every show
    /// as unsubscribed).
    private func subscribedShowKeys() -> Set<String>? {
        let subscriptions = PodcastSubscriptions.shared
        guard subscriptions.isLoaded else { return nil }
        return Set(subscriptions.shows.map { PodcastIdentity.feedKey($0.feedURL) })
    }

    /// Asks the carrier for the other side's changes now: the foreground
    /// and the poll while playing. What arrived comes in through the
    /// carrier's `onChange` as a receive-only pass; nothing is written.
    func pull(by caller: String) async {
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        await carrier.refresh(by: caller)
    }

    /// Whether the player's tick asks the carrier now: the cadence is the
    /// carrier's, the player only counts ticks.
    func pullDue(tick: Int) -> Bool {
        PlaybackClaimRules.due(tick: tick, everySeconds: carrier.pullSeconds)
    }

    /// The name of the pull while playing, the occasion a carrier knows it
    /// by: a carrier whose socket carries reads less at it.
    nonisolated static let pullCaller = "tick"

    /// The tick's pull, when the carrier's cadence says so.
    func pullIfDue(tick: Int, by caller: String) async {
        guard pullDue(tick: tick) else { return }
        await pull(by: caller)
    }

    /// How often the playing device sends its state to the pot; the
    /// carrier's number, asked rather than assumed.
    var sendCadenceSeconds: Double { carrier.sendCadenceSeconds }

    /// When the playing device last sent its state to the pot without a
    /// deliberate occasion. Held here and not in the player: the runner
    /// knows the carrier's cadence, the player only knows that it plays.
    private(set) var lastSendAtMs: Double = 0

    /// The playing device's state to the pot: at a deliberate occasion
    /// always, on the tick only when the carrier's cadence is due. The pot
    /// is no longer written as an answer to foreign changes, so this is
    /// the one sender while playing.
    /// `epoch` is the owner epoch the sender's stand was taken under
    /// (`ListeningStore.ownerEpoch`): a send of the account before writes
    /// nothing. The pause an account switch makes sends only after the
    /// server answered, under the next account, and where that account's
    /// pot held the episode and its stock not, it wrote a zero over it on
    /// every device. As the claim does (`PlaybackClaimSync.claimIfDue`).
    func sendState(changedId id: String, deliberate: Bool, epoch: Int?,
                   nowMs: Double = Date().timeIntervalSince1970 * 1000) {
        if let epoch, epoch != ListeningStore.ownerEpoch(in: defaults) {
            Logger.library.notice("STAND send of the account before not sent")
            return
        }
        guard CloudSendRules.shouldSend(deliberate: deliberate, lastSentAtMs: lastSendAtMs, nowMs: nowMs,
                                        cadenceSeconds: carrier.sendCadenceSeconds) else { return }
        // The cadence counts from a send that ran past its gates: one held
        // by the switch or another account made the next wait a minute.
        if reconcile(changedId: id) { lastSendAtMs = nowMs }
    }
    /// The EXISTING progress channel now also carries the
    /// classes that have no server behind them. Catalog works and local
    /// sideloads keep their position in the very same `localPosition` store,
    /// so every device shows the same state. A second channel for the same
    /// question would be a second version of it.
    ///
    /// Server-owned ids (ABS books) stay out: they travel with the server
    /// sync, which owns their truth.
    ///
    /// **Edge, deliberately not filtered:** a `local:` sideload only exists
    /// on the device that holds the file. Its POSITION still travels. That
    /// is harmless and right: device B shows the book once the file is there,
    /// and then the position is already correct.
    /// The ONE answer to "does this item's stand live in the pot": feeds,
    /// server podcasts, sideloads and every catalogue prefix. The start
    /// pull before playback asks it too, so a catalogue book on the other
    /// device starts at the pot's stand and not at the mark of the last
    /// full reconcile. A new catalogue prefix inherits the way.
    nonisolated static let potItemPrefixes = ["rss:", "abspod:", "local:"] + FreeCatalog.allPrefixes

    nonisolated static func potCarries(_ itemId: String) -> Bool {
        potItemPrefixes.contains(where: { itemId.hasPrefix($0) })
    }

    /// Guard against double observer registration (start() can run again when
    /// the library view is recreated, e.g. logout→login). A second observer
    /// would double every reconcile on external iCloud changes.
    private var didStart = false
    /// How many times the observer was actually registered. Must never exceed
    /// 1 (exposed for tests).
    private(set) var observerRegistrations = 0

    /// Call once at app start: listen for iCloud changes + reconcile immediately.
    func start() {
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        guard !didStart else { reconcile(); return }
        didStart = true
        observerRegistrations += 1
        // Who is signed in at Audiobookshelf is answered: what waited goes out.
        NotificationCenter.default.addObserver(forName: StandPerson.answered, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile(caller: "person answered") }
        }
        startCarrier(by: "start")
        reconcile()
    }

    /// The places that go out now. One heard while nobody can say who is
    /// signed in at Audiobookshelf stays here until that is answered.
    private func going(_ places: [String: [Double]]) -> [String: [Double]] {
        let out = places.filter { !StandPerson.waits($0.value, of: $0.key, in: defaults) }
        if out.count < places.count {
            Logger.library.notice("STAND \(places.count - out.count) positions wait: the server has not said who is signed in")
        }
        return out
    }

    private func startCarrier(by caller: String) {
        Logger.library.notice("STAND carrier=\(self.carrier.name, privacy: .public) by=\(caller, privacy: .public)")
        // A foreign change is taken in, never answered with a write:
        // while this device plays, its local position is always newer
        // than the pot, so answering every foreign change (the other
        // device's claim beats among them) wrote the whole pot back
        // each time, and that write was the next foreign change over
        // there. Sending has its own occasions.
        carrier.start(onChange: generation.guarded({ [weak self] in self?.generation }) { [weak self] in
            self?.reconcile(pushing: false)
        })
    }

    /// The carrier the access of this moment asks for, when it travels
    /// another way than the held one. A running runner starts it as at a
    /// cold start; the old carrier leaves the register of refreshers, and
    /// whatever it still delivers lands in an old generation.
    func follow(_ next: @autoclosure () -> any StandCarrier, signedIn: Bool, identityChanged: Bool = false, by caller: String) {
        let held = carrier
        guard CarrierFollow.change(&carrier, to: next, name: held.name, stop: { held.stop() },
                                   generation: &generation, signedIn: signedIn, identityChanged: identityChanged) else { return }
        guard didStart else { return }
        startCarrier(by: caller)
        reconcile()
    }

    /// Merge local podcast positions and the iCloud blob (newest-wins) and bring
    /// both sides to the shared state.
    /// `pushing: false` takes the pot in and writes nothing back; the
    /// explicit callers (start, foreground, background, import, refresh)
    /// keep pushing.
    func reconcile(pushing: Bool = true, caller: String = #function) {
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        guard followsTheAccount() else {
            Logger.library.notice("STAND round held: the stands wait for their owner")
            return
        }

        // Local positions, from the store's stock, and what the carrier
        // holds, both under the ids of this device (`EpisodeNames`).
        var held = ListeningStore.positions(in: defaults)
        let pot = carrier.stands()
        let names = episodes.names(in: pot.keys, device: Array(held.keys), family: Self.shelfFamily) { [weak self] in
            self?.reconcile(pushing: false, caller: "episodes known")
        }
        if held.keys.contains(where: { names.own($0) != $0 }) {
            // Taken in under its name by a build before this one.
            _ = ListeningStore.rekey(names.own, in: defaults)
            held = ListeningStore.positions(in: defaults)
            reloadProgress()
        }
        let local = held.filter { Self.potCarries($0.key) && !names.isUnknown($0.key) }
        let signpost = PerfSignpost.standMerge(entries: local.count)
        defer { signpost.end() }
        let cloud = names.stands(pot)

        // The travel-set cleanup (finished episodes of unsubscribed shows
        // leave the pot; the device and the history keep theirs). Only
        // with the subscriptions LOADED: an empty store at cold start
        // would read every show as unsubscribed and clear what it must not
        // (the loading-state class).
        // Only where room is the reason: the blob holds one megabyte for
        // everything, CloudKit holds a record per stand. In a roomy pot a
        // stand stays, because "unsubscribed here" is not "unsubscribed
        // anywhere".
        let subscribed = carrier.hasRoomLimit ? subscribedShowKeys() : nil
        let words = Self.wordsOfThePlays(local: local, cloud: cloud, in: defaults)
        waitsForTheServer = false
        var outcome = Self.exchange(local: local, cloud: cloud, isSubscribedShow: subscribed.map { keys in { keys.contains($0) } },
                                    words: words, leaves: leaves)
        // The pot still has the places of a user who left; they wait here
        // for them and begin nothing for the next one.
        outcome.toLocal = HeldStands(defaults: defaults).withoutHeld(outcome.toLocal)
        let toCloud = pushing ? going(outcome.toCloud) : outcome.toCloud
        var removed = names.entries(of: outcome.removed, in: pot.keys)
        if let subscribed {
            // The cleanup asks the show, and a name nobody knows here names it too.
            removed.formUnion(pot.filter {
                names.isUnknown($0.key) && !Self.travels(id: $0.key, entry: $0.value, isSubscribedShow: { subscribed.contains($0) })
            }.keys)
        }
        let droppedCount = removed.count
        // Tombstones in mass clear their import marks together, one write
        // per list instead of one per episode.
        ForeignMarks.clearingTogether {
            for (id, value) in outcome.toLocal {
                // iCloud newer → local, through the stock's door: a position
                // written past it would escape the row copy and the rules
                // every other write path carries.
                ListeningStore.store(id, entry: value, epoch: nil, in: defaults)
                Self.noteAdoption(id, before: local[id], after: value, by: caller, onlyBackward: true)
            }
        }
        if pushing, !toCloud.isEmpty || droppedCount > 0 {
            // local newer → the carrier, the cleaned entries leave with it
            carrier.write(upserts: names.written(toCloud), removing: removed, by: caller)
            if droppedCount > 0 {
                Logger.library.notice("KVS cleanup: \(droppedCount) finished episodes of unsubscribed shows left the travel set")
            }
        }
        if !outcome.toLocal.isEmpty {
            // Have the UI/sections and ABS provider display re-evaluate.
            reloadProgress()
            // What a person heard: reconciled transitions land in the listen log.
            listenLog.noteReconciled(guids: outcome.toLocal.keys, before: local)
        }
        // Record only what MOVED: positions taken in, positions actually
        // pushed. A receive-only pass (every foreign claim beat while the
        // other device plays) always finds the local side "newer" and
        // would write a ring entry every ten seconds without a change; it
        // only notes the check. Single-key writes stay out as well.
        let moved = Self.ringCounters(down: outcome.toLocal.count,
                                      up: toCloud.count, pushing: pushing)
        SyncHistoryStore.shared.record(SyncHistory.entry(
            service: carrier.historyService, direction: .both,
            counters: [.init(key: .positionsDown, value: moved?.down ?? 0),
                       .init(key: .positionsUp, value: moved?.up ?? 0)],
            duration: 0,
            deviceId: SyncHistoryStore.entryDeviceId), moved: moved != nil)
        if let moved {
            Logger.library.notice("SYNC history icloud down=\(moved.down) up=\(moved.up) by=\(caller, privacy: .public)")
        } else {
            // A clean full-scan merge leaves no ring entry, only the stamp.
            Logger.library.debug("SYNC check icloud pushing=\(pushing) localNewer=\(toCloud.count) by=\(caller, privacy: .public)")
        }
    }

    /// What a full-scan merge writes into the ring: nil when nothing moved.
    /// Positions the local side holds newer count only when they were
    /// pushed; on a receive-only pass they are not a change.
    nonisolated static func ringCounters(down: Int, up: Int, pushing: Bool) -> (down: Int, up: Int)? {
        let pushed = pushing ? up : 0
        guard down > 0 || pushed > 0 else { return nil }
        return (down, pushed)
    }

    /// Travel membership is DERIVED, never a tombstone: an entry travels
    /// unless it is FINISHED and its show is UNSUBSCRIBED. Re-subscribing
    /// simply makes the condition false again, and the next reconcile
    /// carries the still-local position back into the travel set; nothing
    /// to migrate, nothing that could shadow a comeback.
    ///
    /// Only rss episodes have an unsubscribe concept; server shows
    /// (abspod), catalog works and sideloads always travel. "Finished" is
    /// the ONE derived rule (`ProgressMark.isPlayed`); without a stored
    /// duration or sentinel the doubt keeps the entry aboard. Membership is
    /// judged on the SHOW, never on episode presence in the feed: a rotated-
    /// out episode of a subscribed show must not read as unsubscribed.
    nonisolated static func travels(id: String, entry: [Double],
                                    isSubscribedShow: (String) -> Bool) -> Bool {
        guard ItemNamespace.isRSS(id) else { return true }
        let parts = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[1].isEmpty else { return true }
        if isSubscribedShow(String(parts[1])) { return true }
        return !ProgressMark.reachedEnd(stored: entry, currentDuration: 0)
    }

    /// One round between this device and the pot: the merge, then the travel
    /// rule. The merge sees the pot whole: a stand that leaves the pot may
    /// be newer than the one here, and taken out first the older one here
    /// would go up in its place. What leaves is still taken in by a device
    /// that holds the title; one that never heard it stays without. What no
    /// longer travels is not written up either, or the next merge would undo
    /// the cleanup. `isSubscribedShow` is nil where nothing has to leave.
    nonisolated static func exchange(local: [String: [Double]], cloud: [String: [Double]], isSubscribedShow: ((String) -> Bool)?,
                                     words: [String: RunningPlay.Word] = [:],
                                     leaves: (String, [Double]) -> Bool = { _, _ in false })
        -> (toLocal: [String: [Double]], toCloud: [String: [Double]], removed: Set<String>) {
        let merged = merge(local: local, cloud: cloud, words: words, leaves: leaves)
        guard let isSubscribedShow else { return (merged.toLocal, merged.toCloud, []) }
        let leaving = Set(cloud.keys).subtracting(cleaned(cloud: cloud, isSubscribedShow: isSubscribedShow).kept.keys)
        let toCloud = merged.toCloud.filter { travels(id: $0.key, entry: $0.value, isSubscribedShow: isSubscribedShow) }
        return (merged.toLocal.filter { !leaving.contains($0.key) || local[$0.key] != nil }, toCloud,
                leaving.subtracting(toCloud.keys))
    }

    /// The cleanup over the CLOUD blob only. Local positions and the
    /// listen log are the device's own and are never touched here:
    /// positions leave the travel pot, never the device, never the history.
    nonisolated static func cleaned(cloud: [String: [Double]],
                                    isSubscribedShow: (String) -> Bool)
        -> (kept: [String: [Double]], droppedCount: Int) {
        var kept: [String: [Double]] = [:]
        var dropped = 0
        for (id, entry) in cloud {
            if travels(id: id, entry: entry, isSubscribedShow: isSubscribedShow) {
                kept[id] = entry
            } else {
                dropped += 1
            }
        }
        return (kept, dropped)
    }

    /// Pure newest-wins merge (testable): per id the newer `updatedAtMs` wins;
    /// equal timestamps produce NO write on either side (no ping-pong).
    /// Only a title heard here has a word of its own (`RunningPlay`).
    /// `leaves` names a newer entry of the pot that is not this person's
    /// (`StandPerson`): neither side is written.
    nonisolated static func merge(local: [String: [Double]], cloud: [String: [Double]],
                                  words: [String: RunningPlay.Word] = [:],
                                  leaves: (String, [Double]) -> Bool = { _, _ in false })
        -> (toLocal: [String: [Double]], toCloud: [String: [Double]]) {
        var toLocal: [String: [Double]] = [:]
        var toCloud: [String: [Double]] = [:]
        for id in Set(local.keys).union(cloud.keys) {
            let lts = ProgressMark.timestamp(local[id]) ?? -1
            let cts = ProgressMark.timestamp(cloud[id]) ?? -1
            let word = words[id]
            if word == .leaves { continue }
            // The winner brings position and timestamp; the marked duration
            // survives from EITHER side. A device on an older build writes
            // two-value marks with a fresh timestamp. Without this it would
            // wipe the reference point on every reconcile, silently.
            // The FORM travels exactly like the duration: the winner brings its
            // own if it has one, otherwise the other side's survives. Without
            // passing it the merge would rebuild the entry from the LOSING
            // side and the form would never leave this device. Measured, not
            // assumed (StartedFormAcrossDevicesTests).
            if cts > lts || word == .takes, let c = cloud[id] {
                if leaves(id, c) { continue }
                toLocal[id] = ProgressMark.advancing(local[id], position: c[0],
                                                     duration: ProgressMark.markedDuration(c) ?? 0,
                                                     nowMs: c[1],
                                                     form: ProgressMark.markedForm(c),
                                                     person: StandPerson.number(in: c))
            } else if lts > cts, let l = local[id] {
                toCloud[id] = ProgressMark.advancing(cloud[id], position: l[0],
                                                     duration: ProgressMark.markedDuration(l) ?? 0,
                                                     nowMs: l[1],
                                                     form: ProgressMark.markedForm(l),
                                                     person: StandPerson.number(in: l))
            }
        }
        return (toLocal, toCloud)
    }

    /// What the titles heard here say to their entries of the pot. None of a
    /// title the pot has nothing of, or whose moment is the same on both sides.
    private static func wordsOfThePlays(local: [String: [Double]], cloud: [String: [Double]], in defaults: UserDefaults) -> [String: RunningPlay.Word] {
        var words: [String: RunningPlay.Word] = [:]
        RunningPlay.comesBack(in: defaults)
        for id in RunningPlay.titles {
            guard let arriving = cloud[id], ProgressMark.timestamp(arriving) != ProgressMark.timestamp(local[id]) else { continue }
            let word = RunningPlay.word(on: arriving, of: id, epoch: ListeningStore.ownerEpoch(in: defaults))
            words[id] = word
            if word == .takes {
                Logger.library.notice("STAND held for the next start item=\(id, privacy: .private(mask: .hash)) place=\(WholeNumber.logged(arriving[0])): the own place lies behind it")
            }
        }
        return words
    }

    /// Decision of the single-id merge (pure, testable). Matches `merge` for
    /// value-vs-value cases; the local-nil case deliberately differs from the
    /// full scan: a deleted local key means "mark unplayed", so instead of
    /// restoring the old cloud value a fresh zero tombstone is pushed.
    enum SingleMergeOutcome: Equatable {
        case adoptCloud([Double])
        case pushLocal([Double])
        case pushTombstone
        case none
    }

    /// One line per stand taken from the carrier, with both sides, so a
    /// resume that jumps back is traced to the stand that came in. The full
    /// scan names only stands that move a position back; forward is its
    /// normal case.
    private static func noteAdoption(_ id: String, before: [Double]?, after: [Double],
                                     by caller: String, onlyBackward: Bool = false) {
        let old = before?.first ?? -1
        let new = after.first ?? -1
        if onlyBackward, old <= new + 2 { return }
        Logger.library.notice("STAND adopt item=\(id, privacy: .private(mask: .hash)) old=\(WholeNumber.logged(old))@\(WholeNumber.logged(ProgressMark.timestamp(before) ?? -1)) new=\(WholeNumber.logged(new))@\(WholeNumber.logged(ProgressMark.timestamp(after) ?? -1)) by=\(caller, privacy: .public)")
    }

    nonisolated static func mergeSingle(local: [Double]?, cloud: [Double]?, word: RunningPlay.Word = .usual) -> SingleMergeOutcome {
        let lts = ProgressMark.timestamp(local) ?? -1
        let cts = ProgressMark.timestamp(cloud) ?? -1
        if word == .leaves { return .none }
        if cts > lts || word == .takes, let c = cloud {
            if local == nil { return .pushTombstone }
            return .adoptCloud(ProgressMark.advancing(local, position: c[0],
                                                      duration: ProgressMark.markedDuration(c) ?? 0,
                                                      nowMs: c[1],
                                                      form: ProgressMark.markedForm(c),
                                                      person: StandPerson.number(in: c)))
        }
        if lts > cts, let l = local {
            return .pushLocal(ProgressMark.advancing(cloud, position: l[0],
                                                     duration: ProgressMark.markedDuration(l) ?? 0,
                                                     nowMs: l[1],
                                                     form: ProgressMark.markedForm(l),
                                                     person: StandPerson.number(in: l)))
        }
        return .none
    }

    /// Targeted single-episode merge. For the frequent per-write callers
    /// (mark played/unplayed, position saves). The full `reconcile()` enumerates
    /// the ENTIRE UserDefaults per call, which is far too expensive to run per
    /// episode (mark-all on a 200-episode show = 200 full scans).
    /// `pushing: false` only adopts a newer cloud entry (the play start
    /// asks for the freshest stand and writes nothing: a play is not a
    /// change of state, and the stand travels in the claim). `caller`
    /// names the writer in the pot's log line.
    /// Answers whether the round ran past its gates (switch, pot, account).
    @discardableResult
    func reconcile(changedId id: String, pushing: Bool = true, caller: String = #function) -> Bool {
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return false }
        guard Self.potCarries(id) else { return false }
        guard followsTheAccount() else { return false }
        let localArr = ListeningStore.backup(id, in: defaults)
        // The pot may hold the episode under its outward name, alone or
        // beside the id (`EpisodeNames`).
        let named = OutwardEpisodeName.of(id)
        let pot = carrier.stands().filter { $0.key == id || $0.key == named }
        let names = EpisodeNames(document: pot.keys, known: { [id] })
        let cloudArr = names.stands(pot)[id]
        if let cloudArr, (ProgressMark.timestamp(cloudArr) ?? -1) > (ProgressMark.timestamp(localArr) ?? -1), leaves(id, cloudArr) { return true }
        let word = Self.wordsOfThePlays(local: localArr.map { [id: $0] } ?? [:], cloud: cloudArr.map { [id: $0] } ?? [:], in: defaults)[id]
        var step = Self.mergeSingle(local: localArr, cloud: cloudArr, word: word ?? .usual)
        if step == .pushTombstone, !pushing, !names.named.isEmpty, let cloudArr {
            // No round could place the name before this title was known, so
            // its missing stand here is no mark as unplayed.
            step = .adoptCloud(cloudArr)
        }
        switch step {
        case .adoptCloud(let value):
            guard !HeldStands(defaults: defaults).withoutHeld([id: value]).isEmpty else { break }
            ListeningStore.store(id, entry: value, epoch: nil, in: defaults)
            Self.noteAdoption(id, before: localArr, after: value, by: caller)
            reloadProgress()
            listenLog.noteReconciled(guids: [id], before: localArr.map { [id: $0] } ?? [:])
        case .pushLocal(let value):
            guard pushing else { break }
            // EVERY write path runs through the travel rule, or this one
            // would put a cleaned entry straight back into the pot and the
            // next full reconcile would remove it again (blob churn). With
            // the subscriptions not loaded the doubt travels, like before.
            if let keys = subscribedShowKeys() {
                guard Self.travels(id: id, entry: value,
                                   isSubscribedShow: { keys.contains($0) }) else { break }
            }
            guard !going([id: value]).isEmpty else { break }
            carrier.write(upserts: names.written([id: value]), removing: [], by: caller)
        case .pushTombstone:
            // Local delete (mark unplayed) wins only with a fresh timestamp we
            // don't have. Write an explicit zero, past the one it answers, so
            // other devices follow.
            // A receive-only pass never writes: the play start of an item
            // this device holds no stand for yet would otherwise wipe the
            // other device's stand with a zero.
            guard pushing else { break }
            // Gone here because its user left, not because it was unmarked.
            if let cloudArr, HeldStands(defaults: defaults).withoutHeld([id: cloudArr]).isEmpty { break }
            let nowMs = SyncRules.hybridStamp(nowMs: Date().timeIntervalSince1970 * 1000, seenMs: ProgressMark.timestamp(cloudArr))
            let zero = ProgressMark.entry(position: 0, duration: 0, nowMs: nowMs, person: StandPerson.now(for: id, in: defaults))
            guard !going([id: zero]).isEmpty else { break }
            carrier.write(upserts: names.written([id: zero]), removing: [], by: caller)
        case .none:
            break
        }
        return true
    }
}

extension PodcastCloudSync: AccessFollower {
    var followerName: String { "stands" }

    /// The stock follows a change of account at the moment of the change,
    /// with the sync switch off as well (`AccessFollower.followOwner`).
    func followOwner(previous: String?) {
        _ = followsTheAccount(previous: previous)
    }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        follow(StandCarriers.make(), signedIn: signedIn, identityChanged: identityChanged, by: caller)
    }
}

/// When the playing device SENDS its podcast state to the pot. Pure, so
/// the budget is testable: during playback without a change of phase the
/// pot is written at most once a minute. Measured before this rule: four
/// whole-pot writes of 325 KB in 25 seconds, one per foreign change, which
/// is the class the key-value store throttles.
nonisolated enum CloudSendRules {
    /// The cadence while playing, in seconds. The rest is events.
    static let cadenceSeconds: Double = 60

    /// A deliberate occasion (pause, stop, seek, a change of phase,
    /// import, adoption) always sends; the tick only when the cadence is
    /// due. The cadence is the carrier's (`StandCarrier.sendCadenceSeconds`).
    static func shouldSend(deliberate: Bool, lastSentAtMs: Double, nowMs: Double,
                           cadenceSeconds: Double) -> Bool {
        deliberate || nowMs - lastSentAtMs >= cadenceSeconds * 1000
    }

    /// The least spacing between two whole-pot writes, in seconds. A burst
    /// of writers within it becomes one trailing write with the latest
    /// state. Measured: four pots in six seconds, one per writer.
    static let minSpacingSeconds: Double = 5

    /// How long a write has to wait, or nil to write now. The spacing is
    /// a parameter so a witness can drive the carrier without waiting.
    static func trailingWait(lastWriteAtMs: Double, nowMs: Double,
                             spacingSeconds: Double = minSpacingSeconds) -> Double? {
        let since = (nowMs - lastWriteAtMs) / 1000
        return since >= spacingSeconds ? nil : spacingSeconds - since
    }
}
