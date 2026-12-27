// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The transport behind the listening statistics. One pot per device: a
/// carrier delivers this device's pot and holds every device's, nothing
/// more. Which pots count, how they add up and that the own mirror is
/// skipped stay the ONE rule in `ListeningStatsSync`. The key-value store
/// is the first carrier, the Mär sync service the second, CloudKit the
/// third; the seam is cut against all three at once, so no carrier's
/// habit (a ceiling, a cadence) becomes the store's.
@MainActor
protocol StatsCarrier: AnyObject {
    /// A short name for the log line that says which carrier runs.
    var name: String { get }
    /// Delivers this device's pot. Another device's is untouchable, but for
    /// `publishFormer`.
    func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String)
    /// Delivers the pot of an id this device's rows were counted under
    /// before (`FormerPots`), where the far side holds less of it. Tried
    /// once: the next publish asks again. What stands there and does not
    /// read is never replaced.
    func publishFormer(_ pot: ListeningStatsData, deviceId: String, by caller: String)
    /// Every pot the carrier holds, by device, the own one included when
    /// the carrier has it (the rule skips it).
    func pots() -> [String: ListeningStatsData]
    /// Starts delivery. `onChange` fires on main whenever a foreign pot
    /// arrived; the store re-reads and recomposes.
    func start(onChange: @escaping @MainActor () -> Void)
    /// The store took another carrier: from now on this one writes,
    /// fetches and delivers nothing.
    func stop()
    /// One round of asking the other side now.
    func refresh(by caller: String) async
    /// Does this carrier have a ceiling that makes room matter? The
    /// key-value store holds one megabyte for everything, so there the
    /// item pot is capped and only the live items travel. A carrier with
    /// room carries every item: the caps are a price for a ceiling, not a
    /// rule about listening.
    var hasRoomLimit: Bool { get }
    /// Whether the far side's state has arrived at least once since
    /// `start`. A store that starts with no rows publishes nothing before
    /// it: the far side may hold this device's own pot from before, and a
    /// pot written first would replace it unread. `onChange` fires when
    /// it turns true.
    var hasDeliveredFirst: Bool { get }
    /// Whether `hasDeliveredFirst` turns true once the far side was read,
    /// also when it holds nothing. While such a carrier has not delivered,
    /// the own pot there is unread. The key-value store of iCloud speaks
    /// only when something changed, so its silence says nothing.
    var saysFirstRead: Bool { get }
}

extension StatsCarrier {
    var saysFirstRead: Bool { true }
    func publishFormer(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        publish(pot, deviceId: deviceId, by: caller)
    }
}

/// Which carrier the statistics run on: the Mär sync service when the
/// person set one up. Otherwise a DEBUG build on the simulator keeps to
/// the key-value carrier over the door's in-memory store, so no test and
/// no harness run ever writes a person's CloudKit container; the device
/// gets CloudKit with the key-value store as fallback and legacy reader.
/// The same three answers the pot gives.
@MainActor
enum StatsCarriers {
    static func make(access: MaerSyncAccess?) -> any StatsCarrier {
        make(read: access.map { .access($0) } ?? .absent)
    }

    /// An unknown access keeps the family with the service (`servesFamilies`).
    static func make(read: MaerSyncAccessRead = MaerSyncAccess.read()) -> any StatsCarrier {
        if read.servesFamilies { return MaerSyncStatsCarrier(session: MaerSyncCarriers.session) }
        let keyValue = KeyValueStatsCarrier()
        // The one door: in a simulator DEBUG build the shared store is in memory.
        if !CloudKeyValue.isLive { return keyValue }
        return CloudKitStatsCarrier(database: SwitchedZoneDatabase(CKStatsDatabase()), fallback: keyValue)
    }
}

/// The key-value store as carrier: one key per device
/// (`listeningStats.<deviceId>`), this device writes only its own, reads
/// all. No device ever touches a foreign value, so there is no write race
/// to lose time to. The same store as the podcast pot, and the same ONE
/// switch, whose reason is no longer the shared megabyte: since 3.0 the
/// statistics travel over their own CloudKit zone or over the service, and
/// the switch is one because the decision is one (see
/// `AppStorageKeys.syncAcrossDevicesEnabled`).
@MainActor
final class KeyValueStatsCarrier: StatsCarrier {
    let name = "kvs"
    let hasRoomLimit = true
    private let store: any UserChoiceCloudStore
    private let roomLimitBytes: Int
    private let onRefusal: @MainActor (RoomLimit.Reckoning) -> Void
    private var onChange: (@MainActor () -> Void)?

    /// `roomLimitBytes` is the ceiling the pot must fit under, and
    /// `onRefusal` is where a pot that does not fit is said out loud; a
    /// witness passes a small ceiling and a recorder.
    init(store: any UserChoiceCloudStore = CloudKeyValue.store,
         roomLimitBytes: Int = RoomLimit.potLimitBytes,
         onRefusal: @escaping @MainActor (RoomLimit.Reckoning) -> Void = { CloudQuotaWatch.refuse(pot: "listeningStats", $0) }) {
        self.store = store
        self.roomLimitBytes = roomLimitBytes
        self.onRefusal = onRefusal
    }

    func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        guard !stopped else { return }
        // bearable, because two dictionaries of text and numbers always encode
        guard let encoded = try? JSONEncoder().encode(pot) else { return }
        let key = ListeningStatsSync.key(forDeviceId: deviceId)
        // The ceiling is reckoned BEFORE the write, beside what the store
        // holds under every other key; a pot that does not fit is refused
        // out loud instead of silently by the store.
        let reckoning = RoomLimit.reckon(bytes: encoded.count,
                                         otherBytes: RoomLimit.otherBytes(in: store.dictionaryRepresentation, besides: key),
                                         limit: roomLimitBytes)
        guard reckoning.fits else {
            Logger.library.error("KVS write REFUSED key=\(key, privacy: .public) bytes=\(reckoning.bytes) others=\(reckoning.otherBytes) limit=\(reckoning.limit) by=\(caller, privacy: .public)")
            onRefusal(reckoning)
            return
        }
        store.set(encoded, forKey: key)
    }

    func publishFormer(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        guard store.dictionaryRepresentation[ListeningStatsSync.key(forDeviceId: deviceId)] == nil || pots()[deviceId] != nil else { return }
        publish(pot, deviceId: deviceId, by: caller)
    }

    func pots() -> [String: ListeningStatsData] {
        var out: [String: ListeningStatsData] = [:]
        for (key, value) in store.dictionaryRepresentation {
            guard let deviceId = ListeningStatsSync.deviceId(fromKey: key),
                  let data = value as? Data else { continue }
            out[deviceId] = MaerSyncStatsWire.arrived(data, of: deviceId, over: name)
        }
        return out
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        NotificationCenter.default.addObserver(
            self, selector: #selector(cloudChanged),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store.appleStore)
        _ = store.synchronize()
    }

    func stop() {
        stopped = true
        onChange = nil
        NotificationCenter.default.removeObserver(self)
    }
    private var stopped = false

    /// The store delivers by itself; asking only nudges it.
    func refresh(by caller: String) async {
        guard !stopped else { return }
        let signpost = PerfSignpost.syncRound(.stats, .keyValue)
        defer { signpost.end() }
        _ = store.synchronize()
    }

    /// Only the REASON crosses the actor boundary, not the notification: a
    /// `Notification` is not `Sendable`, and the code is all this needs.
    /// It goes through the ONE watch, like every observer of the store.
    @objc private nonisolated func cloudChanged(_ note: Notification) {
        let reason = CloudQuotaWatch.reason(of: note)
        Task { @MainActor in
            CloudQuotaWatch.note(reason: reason)
            self.deliveredExternally = true
            self.onChange?()
        }
    }

    /// The iCloud store delivers the far side through its change note; a
    /// store that is not iCloud's has no far side to wait for.
    var hasDeliveredFirst: Bool { deliveredExternally || store.appleStore == nil }
    private var deliveredExternally = false
    var saysFirstRead: Bool { false }
}
