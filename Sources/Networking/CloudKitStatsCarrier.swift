// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CloudKit
import Foundation
import OSLog

/// One device's statistics pot as CloudKit carries it: the device, the
/// pot as bytes (its own JSON, the same wire the service takes) and the
/// moment it was published.
nonisolated struct CloudStatsRecord: Equatable, Sendable {
    var deviceId: String
    var payload: Data
    var t: Double
}

/// The statistics zone: `stats`, one record type `Stats`, one record per
/// device, record name = the device id. The mechanics live in
/// `CKZoneDatabase`; this is the second codec on it.
nonisolated enum CloudStatsCodec: CloudRecordCodec {
    typealias Value = CloudStatsRecord
    static let zoneName = "stats"
    static let recordType = "Stats"
    static let subscriptionID = "stats-zone"

    static func recordName(for value: CloudStatsRecord) -> String { value.deviceId }

    static func fill(_ record: CKRecord, with value: CloudStatsRecord) {
        record["device"] = value.deviceId as CKRecordValue
        record["payload"] = value.payload as CKRecordValue
        record["t"] = value.t as CKRecordValue
    }

    static func value(from record: CKRecord) -> CloudStatsRecord? {
        guard let deviceId = record["device"] as? String,
              let payload = record["payload"] as? Data,
              let t = record["t"] as? Double else { return nil }
        return CloudStatsRecord(deviceId: deviceId, payload: payload, t: t)
    }
}

typealias CKStatsDatabase = CKZoneDatabase<CloudStatsCodec>

/// CloudKit as the statistics' carrier: one record per device in the
/// private database, fetched by change token on the foreground and on the
/// tick while playing, the own record written through a queue of one.
/// The key-value store stays beside it as fallback and legacy reader: a
/// device on an older build still publishes its pot there, and this
/// device keeps publishing there until the cloud has taken its record
/// once. Per device the cloud's record wins where there is one.
///
/// The carrier holds a mirror of what the cloud holds as far as this
/// device knows; `pots()` answers from it at once, so the store's
/// synchronous rule stays untouched.
@MainActor
final class CloudKitStatsCarrier: StatsCarrier {
    /// Under its own name since the records moved into rows: an older build
    /// reads `cloudStatsToken` beside a blob it no longer finds
    /// (`CarrierRows`).
    nonisolated static let tokenKey = "cloudStatsTokenRows"
    /// The owners of the mirror and the queue in `CarrierRecordRows`.
    nonisolated static let mirrorKey = "cloudStatsMirror"
    nonisolated static let queueKey = "cloudStatsQueue"
    nonisolated static let migratedKey = "cloudStatsMigrated"
    nonisolated static let subscribedKey = "cloudStatsSubscribed"

    /// The zone's part: account, zone, push, token, the pages, the stop.
    private let round: CloudZoneRound<CloudStatsRecord>
    private let fallback: KeyValueStatsCarrier
    private let defaults: UserDefaults
    private let carrierRows: CarrierRecordRows
    private var onChange: (@MainActor () -> Void)?

    /// What the cloud holds as far as this device knows, by device.
    private var mirror: [String: CloudStatsRecord]
    /// The own pot written here, not yet accepted by the cloud.
    private var queued: CloudStatsRecord?
    /// The cloud took the own record once; from then on the cloud is the
    /// carrier and the key-value pot is read only.
    private var migrated: Bool
    /// The account said no this session: the key-value carrier runs.
    var fellBack: Bool { round.fellBack }
    private var stopped: Bool { round.stopped }

    init(database: any CloudStatsDatabase, fallback: KeyValueStatsCarrier,
         defaults: UserDefaults = AppStorageKeys.store, rows: CarrierRecordRows? = nil) {
        let round = CloudZoneRound(database: database, defaults: defaults, tokenKey: Self.tokenKey,
                                   subscribedKey: Self.subscribedKey, family: "STATS", fallbackName: "pot")
        self.round = round
        self.fallback = fallback
        self.defaults = defaults
        let rows = rows ?? CarrierRecordRows.matching(defaults)
        carrierRows = rows
        mirror = Self.records(of: rows.rows(Self.mirrorKey))
        queued = Self.records(of: rows.rows(Self.queueKey)).values.first
        migrated = defaults.bool(forKey: Self.migratedKey)
        rows.forgetUntilRead(owner: Self.mirrorKey, { round.forgetToken() }, then: { [weak self] in self?.takeTheReadRows() })
        round.rowsLanded = { await rows.landed() }
        round.onOtherAccount = { [weak self] in self?.startAnew() }
        // A store that waits for the first state asks again: the
        // key-value pot answers from now on.
        round.onNoAccount = { [weak self] in self?.onChange?() }
    }

    /// Another account: its zone is another one, and what waits was meant
    /// for the account before.
    private func startAnew() {
        mirror = [:]
        queued = nil
        formerPots = [:]
        fetchedOnce = false
        migrated = false
        defaults.removeObject(forKey: Self.migratedKey)
        persist()
        carrierRows.dropUntilRead(owner: Self.mirrorKey) { [weak self] in self?.persist() }
    }

    /// The rows read after a start that could not read them, under what
    /// this run learned since: this run wins per device.
    private func takeTheReadRows() {
        mirror = CarrierRecordRows.laterRead(Self.records(of: carrierRows.rows(Self.mirrorKey)), under: mirror)
        queued = queued ?? Self.records(of: carrierRows.rows(Self.queueKey)).values.first
    }

    var name: String { fellBack ? "kvs fallback" : (migrated ? "cloudkit" : "cloudkit migrating") }

    /// CloudKit has room; the key-value pot does not. While the pot still
    /// carries (no account, or the own record not yet taken) the ceiling's
    /// rule applies, so what is published there stays capped.
    var hasRoomLimit: Bool { fellBack || !migrated }

    // MARK: - StatsCarrier

    /// Per device the cloud's record, the key-value pot for the devices
    /// the cloud has none for (a device on an older build).
    func pots() -> [String: ListeningStatsData] {
        if fellBack { return fallback.pots() }
        var out = fallback.pots()
        for (deviceId, record) in mirror {
            if let pot = MaerSyncStatsWire.decode(record.payload) { out[deviceId] = pot }
        }
        if let queued, let pot = MaerSyncStatsWire.decode(queued.payload) { out[queued.deviceId] = pot }
        return out
    }

    func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        guard !stopped else { return }
        if fellBack || !migrated {
            // Before the first round the pot is still the carrier for
            // every device; the cloud gets the same write through the queue.
            fallback.publish(pot, deviceId: deviceId, by: caller)
        }
        guard !stopped, !fellBack else { return }
        do {
            let record = CloudStatsRecord(deviceId: deviceId, payload: try MaerSyncStatsWire.encode(pot),
                                          t: Date().timeIntervalSince1970 * 1000)
            queued = record
            mirror[deviceId] = record
            persist()
        } catch {
            Logger.library.error("STATS cloud pot not encodable by=\(caller, privacy: .public)")
            return
        }
        Task { await self.flush(by: caller) }
    }

    /// Beside the queue, which holds the own record alone, and only in
    /// memory: what does not land is asked anew at the next publish.
    func publishFormer(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        guard !stopped else { return }
        if fellBack || !migrated { fallback.publishFormer(pot, deviceId: deviceId, by: caller) }
        let seen = mirror[deviceId]
        guard !fellBack, seen.map({ MaerSyncStatsWire.decode($0.payload) != nil }) ?? true else { return }
        do {
            let record = CloudStatsRecord(deviceId: deviceId, payload: try MaerSyncStatsWire.encode(pot),
                                          t: Date().timeIntervalSince1970 * 1000)
            formerPots[deviceId] = (record, seen)
        } catch {
            Logger.library.error("STATS cloud former pot not encodable by=\(caller, privacy: .public)")
            return
        }
        Task { await self.flush(by: caller) }
    }

    /// The pots of ids before on their way, each with the record it was made over.
    private var formerPots: [String: (record: CloudStatsRecord, seen: CloudStatsRecord?)] = [:]

    /// Each goes only over the record this device saw: one that a fetch
    /// brought meanwhile stays.
    private func flushFormer(by caller: String) async {
        guard !stopped, !fellBack, round.zoneReady else { return }
        let waits = formerPots
        formerPots = [:]
        for (deviceId, pot) in waits where mirror[deviceId] == pot.seen {
            do {
                try await round.database.modify(save: [pot.record], delete: [])
            } catch {
                round.noteUnsent(error, by: caller, waiting: waiting)
                return
            }
            guard !stopped, mirror[deviceId] == pot.seen else { continue }
            mirror[deviceId] = pot.record
            persist()
            Logger.library.notice("STATS cloud former pot written bytes=\(pot.record.payload.count) by=\(caller, privacy: .public)")
            onChange?()
        }
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        // The pot's own delivery still counts: an older device writes it.
        fallback.start(onChange: onChange)
        // A carrier taken over while the switch is off asks nothing until it
        // is on again; the next occasion then finds it registered.
        let gate: @MainActor () -> Bool = { AppStorageKeys.podcastICloudSyncEnabled }
        CarrierRefreshers.register(self, zone: CloudStatsCodec.zoneName, gate: gate) { [weak self] caller in
            await self?.refresh(by: caller)
        }
        Task { if gate() { await self.refresh(by: "start") } }
    }

    /// No round, no send, no delivery from now on, the blob fallback
    /// included; a send that was queued before finds the carrier stopped.
    func stop() {
        round.stop()
        onChange = nil
        fallback.stop()
        CarrierRefreshers.unregister(self)
    }

    /// One round of the zone (`CloudZoneRound.run`), then the queue and the
    /// changes since the token. A round that finds nothing is a line in
    /// the log, not an event.
    func refresh(by caller: String) async {
        let signpost = PerfSignpost.syncRound(.stats, .cloudKit)
        defer { signpost.end() }
        await round.run(by: caller, waiting: waiting, steps: [
            { [weak self] in await self?.flush(by: caller) },
            { [weak self] in await self?.fetch(by: caller) },
        ])
    }

    /// What still waits to be sent, for the log line of a failure.
    private var waiting: String { "queued=\(queued == nil ? 0 : 1)" }

    // MARK: - The rounds

    /// Flushes form a chain, one in flight at a time (`SendChain`): an older
    /// pot that lands last would stand in the cloud.
    private let sends = SendChain()

    /// Sends the queued own record. What the cloud takes leaves the queue
    /// and marks the fold done; what fails stays for the next round.
    private func flush(by caller: String) async {
        await sends.run { [weak self] in
            await self?.flushNow(by: caller)
            await self?.flushFormer(by: caller)
            return 0
        }
    }

    private func flushNow(by caller: String) async {
        guard !stopped, !fellBack, round.zoneReady, let record = queued else { return }
        do {
            try await round.database.modify(save: [record], delete: [])
        } catch {
            round.noteUnsent(error, by: caller, waiting: waiting)
            return
        }
        if queued == record { queued = nil }
        if !migrated {
            migrated = true
            defaults.set(true, forKey: Self.migratedKey)
            Logger.library.notice("STATS cloud migrate: the own pot is a record, the key-value pot is read only from here by=\(caller, privacy: .public)")
        }
        persist()
        Logger.library.notice("STATS cloud written bytes=\(record.payload.count) by=\(caller, privacy: .public)")
    }

    /// The changes since the token, into the mirror; a deleted record
    /// leaves it.
    private func fetch(by caller: String) async {
        let started = Date()
        var changed = 0
        var deleted = 0
        // A pull from the start names no deletions: it builds the image anew
        // and replaces the one held at its end (`CloudZoneImage`).
        var whole: [String: CloudStatsRecord] = [:]
        let end = await round.pull(by: caller, waiting: waiting, restart: { whole = [:] }) { page in
            for record in page.changed {
                // The own record comes back too; the queued one, when
                // there is one, is newer than anything the cloud sends.
                if let queued, queued.deviceId == record.deviceId { continue }
                MaerSyncStatsWire.arrived(record.payload, of: record.deviceId, over: name)
                mirror[record.deviceId] = record
                whole[record.deviceId] = record
                changed += 1
            }
            for name in page.deletedRecordNames where mirror[name] != nil {
                mirror[name] = nil
                deleted += 1
            }
        }
        guard case .whole(let fromStart) = end else { return }
        if fromStart {
            // The own record that waits stands as queued.
            let image = CloudZoneImage.rebuilt(whole: whole, queued: queued.map { [$0.deviceId: $0] } ?? [:])
            deleted += mirror.keys.filter { image[$0] == nil }.count
            mirror = image
        }
        persist()
        Logger.library.notice("STATS cloud fetch changed=\(changed) deleted=\(deleted) ms=\(Int(Date().timeIntervalSince(started) * 1000)) by=\(caller, privacy: .public)")
        // The first whole fetch is news even when it found nothing: a store
        // that held its pot for it publishes now.
        let first = !fetchedOnce
        fetchedOnce = true
        if changed > 0 || deleted > 0 || first { onChange?() }
    }

    /// Whether one fetch ran to its end since the start. The records are
    /// read before the own one is sent only when the store waits for this.
    private var fetchedOnce = false

    var hasDeliveredFirst: Bool { fellBack ? fallback.hasDeliveredFirst : fetchedOnce }

    /// A whole fetch says that the zone was read; the key-value pot does not.
    var saysFirstRead: Bool { fellBack ? fallback.saysFirstRead : true }

    // MARK: - The door

    /// The mirror and the queue in the rows as `device → [moment, payload
    /// as base64]`: two strings per device, no stored type of their own, so
    /// a field added later is not a silent migration of a document that
    /// only a mirror ever held.
    private func persist() {
        carrierRows.set(Self.mirrorKey, Self.rows(of: Array(mirror.values)))
        carrierRows.set(Self.queueKey, Self.rows(of: queued.map { [$0] } ?? []))
        round.noteToken()
    }

    nonisolated static func rows(of records: [CloudStatsRecord]) -> [String: [String]] {
        Dictionary(records.map { ($0.deviceId, CarrierRowCodec.row(t: $0.t, tombstone: nil, payload: $0.payload)) },
                   uniquingKeysWith: { a, _ in a })
    }

    nonisolated static func records(of rows: [String: [String]]) -> [String: CloudStatsRecord] {
        var out: [String: CloudStatsRecord] = [:]
        for (deviceId, row) in rows {
            guard let read = CarrierRowCodec.record(row, withTombstone: false) else { continue }
            out[deviceId] = CloudStatsRecord(deviceId: deviceId, payload: read.payload, t: read.t)
        }
        return out
    }
}

/// The questions the stats carrier asks its zone.
typealias CloudStatsDatabase = CloudZoneDatabase<CloudStatsRecord>
