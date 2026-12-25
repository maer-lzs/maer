// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// CloudKit as the pot's carrier: one record per
/// stand in the private database, fetched by change token on the
/// foreground and on the 10-s poll while playing, written through an
/// offline queue. The key-value blob stays beside it: it is folded into
/// records once, then only READ (a device on an older build still writes
/// it) and never written again. Without an iCloud account, or before the
/// first successful round, the key-value carrier does the whole job.
///
/// The carrier holds a mirror of what the cloud holds as far as this
/// device knows; `stands()` answers from it at once, so the runner's rule
/// stays synchronous and untouched.
@MainActor
final class CloudKitStandCarrier: StandCarrier {
    /// Under its own name since the stands moved into rows: an older build
    /// reads `cloudStandToken` beside a blob it no longer finds
    /// (`CarrierStandRows`).
    nonisolated static let tokenKey = "cloudStandTokenRows"
    /// The owners of the mirror and the queue in `CarrierStandRows`.
    nonisolated static let mirrorKey = "cloudStandMirror"
    nonisolated static let queueKey = "cloudStandQueue"
    nonisolated static let queueRemovalsKey = "cloudStandQueueRemovals"
    nonisolated static let migratedKey = "cloudStandMigrated"
    nonisolated static let subscribedKey = "cloudStandSubscribed"

    /// The zone's part: account, zone, push, token, the pages, the stop.
    private let round: CloudZoneRound<CloudStandRecord>
    private let fallback: KeyValueStandCarrier
    private let defaults: UserDefaults
    private let rows: CarrierStandRows
    private var onChange: (@MainActor () -> Void)?

    /// What the cloud holds as far as this device knows, by item id.
    private var mirror: [String: [Double]]
    /// Written here, not yet accepted by the cloud.
    private var queue: [String: [Double]]
    private var queuedRemovals: Set<String>
    /// The blob was folded in and read back once; from then on the cloud
    /// is the pot and the blob is read only.
    private var migrated: Bool
    /// The account said no this session: the key-value carrier runs.
    var fellBack: Bool { round.fellBack }
    private var stopped: Bool { round.stopped }

    init(database: any CloudStandDatabase, fallback: KeyValueStandCarrier,
         defaults: UserDefaults = AppStorageKeys.store, rows: CarrierStandRows? = nil,
         accounts: CloudAccountWatch? = nil) {
        let round = CloudZoneRound(database: database, defaults: defaults, tokenKey: Self.tokenKey,
                                   subscribedKey: Self.subscribedKey, family: "STAND", fallbackName: "pot",
                                   accounts: accounts)
        self.round = round
        self.fallback = fallback
        self.defaults = defaults
        let rows = rows ?? CarrierStandRows.matching(defaults)
        self.rows = rows
        mirror = rows.rows(Self.mirrorKey)
        queue = rows.rows(Self.queueKey)
        queuedRemovals = Set(StandMirrorStore.loadList(Self.queueRemovalsKey, defaults: defaults))
        migrated = defaults.bool(forKey: Self.migratedKey)
        rows.forgetUntilRead(owner: Self.mirrorKey, { round.forgetToken() }, then: { [weak self] in self?.takeTheReadRows() })
        round.rowsLanded = { await rows.landed() }
        round.onOtherAccount = { [weak self] in self?.startAnew() }
    }

    /// Another account: its zone is another one, and what waits was meant
    /// for the account before.
    private func startAnew() {
        mirror = [:]
        queue = [:]
        queuedRemovals = []
        migrated = false
        defaults.removeObject(forKey: Self.migratedKey)
        persist()
        rows.dropUntilRead(owner: Self.mirrorKey) { [weak self] in self?.persist() }
    }

    /// The rows read after a start that could not read them, under what
    /// this run learned since.
    private func takeTheReadRows() {
        mirror = CarrierStandRows.laterRead(rows.rows(Self.mirrorKey), under: mirror)
        queue = CarrierStandRows.laterRead(rows.rows(Self.queueKey), under: queue)
    }

    var name: String { fellBack ? "kvs fallback" : (migrated ? "cloudkit" : "cloudkit migrating") }

    /// CloudKit has room; the blob does not. While the blob still carries
    /// (no account, or the fold is not done) the ceiling's rule applies.
    var hasRoomLimit: Bool { fellBack || !migrated }

    // MARK: - StandCarrier

    /// The cloud's stands, with the blob's beside them: per item the newer
    /// moment wins, so a device on an older build is still heard.
    func stands() -> [String: [Double]] {
        if fellBack { return fallback.stands() }
        return Self.union(cloud: CloudZoneImage.shown(image: mirror, removed: queuedRemovals), legacy: fallback.stands())
    }

    func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
        guard !stopped, !upserts.isEmpty || !removing.isEmpty else { return }
        if fellBack || !migrated {
            // Before the first round the blob is still the pot for every
            // device; the cloud gets the same write through the queue.
            fallback.write(upserts: upserts, removing: removing, by: caller)
        }
        guard !fellBack else { return }
        for (id, entry) in upserts {
            mirror[id] = entry
            queue[id] = entry
            queuedRemovals.remove(id)
        }
        // The image keeps what the cloud holds until the removal is sent:
        // an arriving record is compared with it (`CloudZoneRemoval`).
        for id in removing {
            queue[id] = nil
            queuedRemovals.insert(id)
        }
        persist()
        Task { await self.flush(by: caller) }
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        // The blob's own delivery still counts: an older device writes it.
        fallback.start(onChange: onChange)
        // A carrier taken over while the switch is off asks nothing until it
        // is on again; the next occasion then finds it registered.
        let gate: @MainActor () -> Bool = { AppStorageKeys.podcastICloudSyncEnabled }
        CarrierRefreshers.register(self, zone: CloudStandCodec.zoneName, gate: gate) { [weak self] caller in
            await self?.refresh(by: caller)
        }
        Task { if gate() { await self.refresh(by: "start") } }
    }

    /// No round, no send, no delivery from now on, the blob fallback
    /// included; a flush that was queued before finds the carrier stopped.
    func stop() {
        round.stop()
        onChange = nil
        fallback.stop()
        CarrierRefreshers.unregister(self)
    }

    /// One round of the zone (`CloudZoneRound.run`), then the one-time fold
    /// of the blob, the queue and the changes since the token. Runs on the
    /// foreground and on the poll; a round that finds nothing is a line in
    /// the log, not an event.
    func refresh(by caller: String = #function) async {
        let signpost = PerfSignpost.syncRound(.stand, .cloudKit)
        defer { signpost.end() }
        await round.run(by: caller, waiting: waiting, steps: [
            { [weak self] in if let self, !self.migrated { await self.migrate(by: caller) } },
            { [weak self] in await self?.flush(by: caller) },
            { [weak self] in await self?.pull(by: caller) },
        ])
    }

    /// What still waits to be sent, for the log line of a failure.
    private var waiting: String { "queued=\(queue.count) removals=\(queuedRemovals.count)" }

    // MARK: - The rounds

    /// The blob's stands become records once. `offered` is what the blob
    /// held, `written` what the cloud took.
    private func migrate(by caller: String) async {
        let started = Date()
        let blob = fallback.stands()
        for (id, entry) in blob where mirror[id] == nil {
            queue[id] = entry
        }
        persist()
        let offered = blob.count
        let written = await flush(by: caller)
        Logger.library.notice("STAND cloud migrate offered=\(offered) written=\(written) ms=\(Int(Date().timeIntervalSince(started) * 1000)) by=\(caller, privacy: .public)")
    }

    /// Flushes and pulls form a chain, one in flight at a time
    /// (`SendChain`); the guard on the queue alone did not close the
    /// reordering.
    private let sends = SendChain()

    @discardableResult
    private func chained(_ work: @escaping @MainActor (CloudKitStandCarrier) async -> Int) async -> Int {
        await sends.run { [weak self] in
            guard let self else { return 0 }
            return await work(self)
        }
    }

    /// Sends the queue in batches. What the cloud takes leaves the queue;
    /// what fails stays for the next round.
    @discardableResult
    private func flush(by caller: String) async -> Int {
        await chained { await $0.flushNow(by: caller) }
    }

    /// The changes since the token, in the chain of the sends: a send that
    /// asks the cloud first and the round's own pull never run at once.
    private func pull(by caller: String) async {
        await chained { carrier in
            guard await carrier.fetch(by: caller) else { return 0 }
            if carrier.queue.isEmpty, carrier.queuedRemovals.isEmpty { carrier.round.nothingWaits() }
            return 0
        }
    }

    private func flushNow(by caller: String) async -> Int {
        guard !stopped, !fellBack, round.zoneReady else { return 0 }
        // A stand that waited may be older than what another device wrote
        // since; what the cloud holds newer takes the waiting one's place.
        guard await round.compared(waits: !queue.isEmpty || !queuedRemovals.isEmpty, pull: { await self.fetch(by: caller) })
        else { return 0 }
        nameWhatWaits()
        var written = 0
        // The stop is asked on every batch: a carrier stopped while its
        // `modify` hung sent the next batch after it came back.
        // So is the account: under another one the rest was not meant for it.
        while !stopped, round.zoneReady, !queue.isEmpty || !queuedRemovals.isEmpty {
            let batchIds = Array(queue.keys.prefix(CloudStandLimits.batch))
            // A zero position is the pot's tombstone ("unplayed" with a
            // moment); the flag only names it, the entry travels as it is.
            let records = batchIds.map { id in
                CloudStandRecord(itemId: id, entry: queue[id] ?? [0, 0], tombstone: (queue[id]?.first ?? 0) == 0)
            }
            let room = CloudStandLimits.batch - records.count
            let removals = Array(queuedRemovals.prefix(max(0, room)))
            do {
                // A stand is saved under the hash of its id; its removal
                // goes out under that same name, as in the choice carrier.
                try await round.database.modify(save: records, delete: removals.map { CloudStandNaming.recordName(for: $0) })
            } catch {
                round.noteUnsent(error, by: caller, waiting: waiting)
                persist()
                return written
            }
            // Only what was SENT leaves the queue, the same guard the service
            // carrier has: `write` is not chained behind this flush, so an
            // entry that arrived while `modify` was in flight holds a newer
            // value than the one that went out, and clearing by id alone
            // would drop it while the mirror already reports it as stored.
            // A position lost that way had no line anywhere.
            for record in records where queue[record.itemId] == record.entry { queue[record.itemId] = nil }
            for id in removals {
                queuedRemovals.remove(id)
                // Written anew while the removal was on the way: the image
                // holds the new stand, which goes out next.
                if queue[id] == nil { mirror[id] = nil }
            }
            written += records.count
            persist()
        }
        return written
    }

    /// Another device may have brought the outward name of an episode while
    /// its stand waited here under the id (`EpisodeNames.settled`). The
    /// image keeps the id as it was: whether the zone holds it too is known
    /// from records alone, and the later stand under the name wins the read.
    /// The title that plays gives way here too (`stays`); its own stand then
    /// leaves the image, or it would win the read over the further one.
    private func nameWhatWaits() {
        var named = EpisodeNames.settled(queue, in: mirror)
        guard named != queue else { return }
        for id in queue.keys where named[id] == nil {
            guard let name = OutwardEpisodeName.of(id), let entry = named[name], entry != queue[name] else { continue }
            if let held = mirror[name], !Self.stays(waiting: entry, arriving: held, of: name) {
                named[name] = nil
                mirror[id] = nil
            } else {
                mirror[name] = entry
            }
        }
        queue = named
        persist()
    }

    /// The changes since the token, into the mirror. A tombstone is a
    /// stand with position zero and its moment, exactly the zero entry the
    /// pot already speaks; a deleted record leaves the mirror.
    /// Returns whether every page came.
    private func fetch(by caller: String) async -> Bool {
        let started = Date()
        var changed = 0
        var tombstones = 0
        var deleted = 0
        // A pull from the start names no deletions: what was deleted is
        // simply not among the records. So it builds the image anew and
        // replaces the one held at its end; merged into it, a record
        // deleted while the token was stale stayed for good.
        var whole: [String: [Double]] = [:]
        let end = await round.pull(by: caller, waiting: waiting, restart: { whole = [:] }) { page in
            for record in page.changed {
                if !CloudZoneRemoval.stands(held: mirror[record.itemId], arriving: record.entry) {
                    queuedRemovals.remove(record.itemId)
                }
                whole[record.itemId] = record.entry
                if let waiting = queue[record.itemId], Self.stays(waiting: waiting, arriving: record.entry, of: record.itemId) {
                    mirror[record.itemId] = waiting
                } else {
                    queue[record.itemId] = nil
                    mirror[record.itemId] = record.entry
                }
                changed += 1
                if record.tombstone { tombstones += 1 }
            }
            if !page.deletedRecordNames.isEmpty {
                let names = Dictionary(mirror.keys.map { (CloudStandNaming.recordName(for: $0), $0) },
                                       uniquingKeysWith: { a, _ in a })
                for name in page.deletedRecordNames {
                    if let id = names[name] { mirror[id] = nil; deleted += 1 }
                }
            }
        }
        guard case .whole(let fromStart) = end else { return false }
        if fromStart {
            // What this device still has to send stands as queued.
            let image = CloudZoneImage.rebuilt(whole: whole, queued: queue)
            deleted += mirror.keys.filter { image[$0] == nil }.count
            mirror = image
        }
        // Before the change is told: a round reads the image.
        nameWhatWaits()
        // The fold is done only when the cloud has taken all of it: while
        // anything is still queued (a schema not yet in production, a
        // refusal), the blob stays the pot for every device and this one
        // keeps writing it.
        if !migrated, queue.isEmpty, queuedRemovals.isEmpty {
            migrated = true
            defaults.set(true, forKey: Self.migratedKey)
        }
        persist()
        Logger.library.notice("STAND cloud fetch changed=\(changed) tombstones=\(tombstones) deleted=\(deleted) ms=\(Int(Date().timeIntervalSince(started) * 1000)) by=\(caller, privacy: .public)")
        if changed > 0 || deleted > 0 { onChange?() }
        return true
    }

    // MARK: - Pure

    /// Whether a stand that waits to be sent stays against the one the cloud
    /// holds: only when it is the newer one. On a tie the cloud's stands, as
    /// in `union`. The title that plays gives way to a further one also
    /// where its own was written later (`RunningPlay`).
    nonisolated static func stays(waiting: [Double], arriving: [Double], of itemId: String) -> Bool {
        (ProgressMark.timestamp(waiting) ?? -1) > (ProgressMark.timestamp(arriving) ?? -1)
            && RunningPlay.word(on: arriving, of: itemId, epoch: ListeningStore.ownerEpoch()) != .takes
    }

    /// Per item the newer moment wins; the cloud wins a tie.
    nonisolated static func union(cloud: [String: [Double]], legacy: [String: [Double]]) -> [String: [Double]] {
        var out = cloud
        for (id, entry) in legacy {
            guard let mine = out[id] else { out[id] = entry; continue }
            if (ProgressMark.timestamp(entry) ?? -1) > (ProgressMark.timestamp(mine) ?? -1) { out[id] = entry }
        }
        return out
    }

    // MARK: - The door

    private func persist() {
        rows.set(Self.mirrorKey, mirror)
        rows.set(Self.queueKey, queue)
        StandMirrorStore.saveList(Array(queuedRemovals), key: Self.queueRemovalsKey, defaults: defaults)
        round.noteToken()
    }
}
