// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The transport behind the travelling user choices. A carrier holds the
/// blob the far side has and takes the one this device merged, nothing
/// more: every rule (per key the last user action wins by its event time,
/// tombstones, adoption) stays in
/// `UserChoiceCloudSync`. The key-value store, the Mär sync
/// service and CloudKit are its carriers, the same three as for the pot, the
/// claim, the statistics and the playlists.
///
/// The unit is the whole blob (`cloudKey → {v, t, d}` as plist values),
/// because the merge decides per key over the union of both sides and a
/// carrier that spoke single keys could not tell a cleared key from an
/// unknown one.
@MainActor
protocol ChoiceCarrier: AnyObject {
    /// A short name for the log line that says which carrier runs.
    var name: String { get }
    /// The blob as the far side holds it, as far as this carrier knows.
    func loadBlob() -> [String: Any]
    /// Store the merged blob. Whole or as a difference is the carrier's
    /// business; the runner hands over the state it wants held.
    func storeBlob(_ blob: [String: Any])
    /// Flush what is pending now. The key-value store coalesces by itself,
    /// so there this only nudges.
    func flush()
    /// Starts delivery. `onChange` fires on main whenever the far side
    /// moved; the runner re-reads, merges and decides.
    func start(onChange: @escaping @MainActor () -> Void)
    /// The runner took another carrier: from now on this one stores,
    /// flushes and delivers nothing.
    func stop()
    /// The sign-ins of stations leave a store this carrier only reads beside
    /// its own; asked before every round. The runner cleans what it stores.
    func takeOutSecrets()
}

extension ChoiceCarrier {
    func takeOutSecrets() {}
}

/// Which carrier the choices run on: the Mär sync service when the person
/// set one up, otherwise CloudKit on a device (the key-value store as its
/// fallback, and the reader of a blob an older build wrote there), and the
/// key-value store alone on a DEBUG
/// simulator so no test writes a person's CloudKit container. The same
/// question the pot, the claim, the statistics and the playlists ask,
/// answered the same way.
@MainActor
enum ChoiceCarriers {
    static func make(access: MaerSyncAccess?) -> any ChoiceCarrier {
        make(read: access.map { .access($0) } ?? .absent)
    }

    /// An unknown access keeps the family with the service (`servesFamilies`).
    static func make(read: MaerSyncAccessRead = MaerSyncAccess.read()) -> any ChoiceCarrier {
        if read.servesFamilies { return MaerSyncChoiceCarrier(session: MaerSyncCarriers.session) }
        let keyValue = KeyValueChoiceCarrier()
        // The one door: in a simulator DEBUG build the shared store is in memory.
        if !CloudKeyValue.isLive { return keyValue }
        return CloudKitChoiceCarrier(database: SwitchedZoneDatabase(CKChoiceDatabase()), fallback: keyValue)
    }
}

/// The key-value store as carrier: ONE consolidated key holding the blob,
/// via the same `NSUbiquitousKeyValueStore` the podcast progress uses. One
/// key, not a key per choice, stays clear of the store's 1024-key limit.
/// Without the iCloud capability the store stays silent and everything
/// keeps working locally.
@MainActor
final class KeyValueChoiceCarrier: ChoiceCarrier {
    let name = "kvs"
    nonisolated static let blobKey = "userChoices"
    private let store: any UserChoiceCloudStore
    private var onChange: (@MainActor () -> Void)?
    /// Must never exceed 1. A second observer would double every reconcile.
    private(set) var observerRegistrations = 0

    private let roomLimitBytes: Int
    private let onRefusal: @MainActor (RoomLimit.Reckoning) -> Void

    /// `roomLimitBytes` is the ceiling the blob must fit under, and
    /// `onRefusal` is where a blob that does not fit is said out loud; a
    /// witness passes a small ceiling and a recorder.
    init(store: any UserChoiceCloudStore = CloudKeyValue.store,
         roomLimitBytes: Int = RoomLimit.potLimitBytes,
         onRefusal: @escaping @MainActor (RoomLimit.Reckoning) -> Void = { CloudQuotaWatch.refuse(pot: blobKey, $0) }) {
        self.store = store
        self.roomLimitBytes = roomLimitBytes
        self.onRefusal = onRefusal
    }

    func loadBlob() -> [String: Any] {
        store.dictionary(forKey: Self.blobKey) ?? [:]
    }

    func storeBlob(_ blob: [String: Any]) {
        guard !stopped else { return }
        // The ceiling is reckoned BEFORE the write: the store refuses a
        // blob that does not fit without a word.
        if let refused = RoomLimit.refusal(writing: [Self.blobKey: blob], beside: store.dictionaryRepresentation,
                                           limit: roomLimitBytes) {
            Logger.library.error("KVS write REFUSED key=\(Self.blobKey, privacy: .public) bytes=\(refused.bytes) others=\(refused.otherBytes) limit=\(refused.limit)")
            onRefusal(refused)
            return
        }
        store.set(blob, forKey: Self.blobKey)
        // No per-write synchronize: the store coalesces on its own; the
        // explicit flush runs at start and reconcile, where it pays.
    }

    func flush() {
        guard !stopped else { return }
        _ = store.synchronize()
    }

    func stop() {
        stopped = true
        onChange = nil
        NotificationCenter.default.removeObserver(self)
    }
    private var stopped = false

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        guard observerRegistrations == 0 else { return }
        observerRegistrations += 1
        // Observes the store it was given, so a fake never listens to the
        // real one; an in-memory store posts nothing and is observed as
        // "any sender", which no test host ever posts.
        NotificationCenter.default.addObserver(
            self, selector: #selector(cloudChanged),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store.appleStore)
        _ = store.synchronize()
        takeOutLogins()
        takeOutSecrets()
    }

    /// The keys taken out in this run; a device on an earlier build puts its
    /// own back, and answering it each time would not end.
    private var loginKeysGone: Set<String> = []

    /// The address of a station loses its sign-in in the blob, and the
    /// statement keeps its time. The known servers are not asked again before
    /// each round (`takeOutLogins`): the runner answers a key put back too,
    /// and two devices would answer each other.
    func takeOutSecrets() {
        guard !stopped else { return }
        let blob = loadBlob()
        let bared = StationStatement.bared(in: blob) { UserChoiceCloudSync.stationValue($0) }
        guard !bared.isEmpty else { return }
        storeBlob(blob.merging(bared.mapValues(\.plist)) { $1 })
        Logger.library.notice("CHOICE stations with a sign-in made bare in the key-value blob count=\(bared.count)")
    }

    /// The known servers whose key holds a login leave the blob. Here and
    /// not only in the runner: beside CloudKit the blob is folded, and the
    /// runner is no longer shown what lies in it since before.
    private func takeOutLogins() {
        guard !stopped else { return }
        let blob = loadBlob()
        let logins = Set(blob.keys.filter { UserChoiceCatalog.carriesLogin(cloudKey: $0) }).subtracting(loginKeysGone)
        guard !logins.isEmpty else { return }
        storeBlob(blob.filter { !logins.contains($0.key) })
        let held = loadBlob()
        loginKeysGone.formUnion(logins.filter { held[$0] == nil })
        Logger.library.notice("CHOICE known servers with a login taken out of the key-value blob count=\(logins.count)")
    }

    /// The reason goes through the ONE watch. Every observer of this
    /// notification asks WHY, none re-implements the comparison.
    @objc private nonisolated func cloudChanged(_ note: Notification) {
        let reason = CloudQuotaWatch.reason(of: note)
        Task { @MainActor in
            CloudQuotaWatch.note(reason: reason)
            self.takeOutLogins()
            self.takeOutSecrets()
            self.onChange?()
        }
    }
}
