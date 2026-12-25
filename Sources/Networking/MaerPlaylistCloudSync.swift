// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The runner of the Mär playlists across a person's own devices: it reads
/// the local lists, reads what the carrier holds, asks the ONE rule
/// (`MaerPlaylistMerge`) to unite them, applies the result and hands the
/// merged state back to the carrier. The transport is a `PlaylistCarrier`;
/// the key-value store is the first, sharing the ONE iCloud switch with the
/// podcast progress (one 1 MB budget, so a second switch would suggest an
/// independence that does not exist). The rule stays pure and tested; this
/// type only orchestrates.
@MainActor
final class MaerPlaylistCloudSync {
    static let shared = AccessFollowers.enrolled(MaerPlaylistCloudSync(afterMerge: { PodcastFolderMigration.run(store: $0) }))

    private var carrier: any PlaylistCarrier
    private var generation = CarrierGeneration()
    private let playlists: MaerPlaylists
    /// An item id in the form the music server answers to (Navidrome's new
    /// ids); the identity where the rule does not hold. A witness hands in
    /// its own, so two devices on different builds can share one carrier.
    private let itemIdMap: (String) -> String
    /// This device, by the name the system hands out (see `DeviceIdentity`).
    /// Travels with every version, so a rescue copy can say where it came
    /// from. A witness hands in its own, so two devices can share one run.
    private let deviceName: () -> String
    /// The account signed in now (`MaerSyncIdentity.scope`), nil when none
    /// is: the lists follow it before a round (`MaerPlaylists.follow`).
    /// A witness hands in its own.
    private let identity: () -> String?
    /// Whether rounds that carry the music server's ids may run
    /// (`SubsonicProvider.idFormSettled`).
    private let idFormSettled: () -> Bool
    /// Whether the person lets the devices sync; a witness hands in its own.
    private let syncEnabled: () -> Bool
    /// Runs after a merge changed the lists: on the device's store, a list of
    /// episodes from a device before folders becomes a folder
    /// (`PodcastFolderMigration`). A witness's store of its own runs nothing,
    /// so its lists and this device's Up Next stay as they are.
    private let afterMerge: (MaerPlaylists) -> Void
    private var didStart = false
    private var reconciling = false
    private var sendScheduled = false
    /// The send of the last local change, kept so a witness can wait for
    /// it; the app does not.
    private(set) var sendTask: Task<Void, Never>?

    /// The episodes an outward name of the document is matched against; a
    /// witness hands in its own.
    var episodes = KnownEpisodes.app

    /// The carrier is chosen at start-up and again when the access changes
    /// (`follow`); a witness hands in a recording carrier and a store of
    /// its own.
    init(carrier: any PlaylistCarrier = PlaylistCarriers.make(),
         playlists: MaerPlaylists = .shared,
         itemIdMap: @escaping (String) -> String = { SubsonicProvider.canonicalItemId($0) },
         deviceName: @escaping () -> String = { DeviceIdentity.name },
         identity: @escaping () -> String? = { AccessFollowers.identity },
         idFormSettled: @escaping () -> Bool = { SubsonicProvider.idFormSettled() },
         syncEnabled: @escaping () -> Bool = { AppStorageKeys.syncAcrossDevicesEnabled },
         afterMerge: @escaping (MaerPlaylists) -> Void = { _ in }) {
        self.afterMerge = afterMerge
        self.carrier = carrier
        self.playlists = playlists
        self.itemIdMap = itemIdMap
        self.deviceName = deviceName
        self.identity = identity
        self.idFormSettled = idFormSettled
        self.syncEnabled = syncEnabled
    }

    func start() {
        guard syncEnabled() else { return }
        guard !didStart else { reconcile(); return }
        didStart = true
        startCarrier(by: "start")
        playlists.changed = { [weak self] in self?.noteLocalChange() }
        reconcile()
    }

    private func startCarrier(by caller: String) {
        Logger.library.notice("PLAYLIST-SYNC carrier=\(self.carrier.name, privacy: .public) by=\(caller, privacy: .public)")
        carrier.start(onChange: generation.guarded({ [weak self] in self?.generation }) { [weak self] in
            self?.reconcile()
        })
    }

    /// The carrier the access of this moment asks for, when it travels
    /// another way than the held one; see `PodcastCloudSync.follow`.
    func follow(_ next: @autoclosure () -> any PlaylistCarrier, signedIn: Bool, identityChanged: Bool = false, by caller: String) {
        let held = carrier
        guard CarrierFollow.change(&carrier, to: next, name: held.name, stop: { held.stop() },
                                   generation: &generation, signedIn: signedIn, identityChanged: identityChanged) else { return }
        guard didStart else { return }
        startCarrier(by: caller)
        reconcile()
    }

    /// A local change (a list made, renamed, filled, emptied or deleted)
    /// reaches the carrier on the next turn of the main actor, not at the
    /// next start; the saves of one turn (a new list and its titles) become
    /// one reconcile. A change the reconcile applied itself is not a local
    /// change.
    func noteLocalChange() {
        guard !reconciling, !sendScheduled else { return }
        sendScheduled = true
        sendTask = Task { [weak self] in
            self?.sendScheduled = false
            self?.reconcile()
        }
    }

    func reconcile() {
        guard syncEnabled() else { return }
        reconciling = true
        defer { reconciling = false }
        let playlists = self.playlists
        // Another account than the lists' owner: its lists replace the
        // owner's first, or the round would carry them to it.
        if let scope = identity(), !playlists.follow(owner: scope) {
            Logger.library.notice("PLAYLIST-SYNC round held: the lists wait for their owner")
            return
        }
        // Rows the start could not read are unknown, not empty: a round over
        // them would take the carrier's older version for the only one, and
        // it would win over the row once that is read.
        guard playlists.rowsAreRead() else {
            Logger.library.notice("PLAYLIST-SYNC round held: the lists are not read yet")
            return
        }
        // Lists carrying the music server's ids, anywhere the move reads
        // them (entries, titles, carried items, removals, adds), wait while
        // the form of those ids is undecided (a new address before its first
        // answer): read as old ids they would meet the other devices' new
        // ones as strangers. The wait ends (`idFormSettled`); it is asked
        // only when such ids are here, so a round without them starts no clock.
        if playlists.carriesId(where: SubsonicProvider.owns(itemId:)), !idFormSettled() {
            Logger.library.notice("PLAYLIST-SYNC round held: the music server's id form is not settled yet")
            return
        }
        // An episode can stand there under its outward name (`EpisodeNames`);
        // one this device does not know keeps it, and its place.
        let held = carrier.held()
        let names = episodes.names(in: held.lists.values.flatMap(NavidromeRekey.ids(of:)),
                                   device: playlists.playlists.flatMap { NavidromeRekey.ids(of: Self.entry(of: $0, device: nil)) },
                                   family: "playlists") { [weak self] in self?.reconcile() }
        let form = itemIdMap
        let map: (String) -> String = { names.own(form($0)) }
        playlists.rekey(map)

        var local = MaerPlaylistMerge.Snapshot(tombstones: playlists.tombstones)
        let device = deviceName()
        for list in playlists.syncable { local.lists[list.id] = Self.entry(of: list, device: device) }

        // The carrier read with its entries in the form this device keeps.
        // An old form a device on an older build wrote stays there: written
        // is only what differs from this reading, or two builds would
        // answer each other on every round.
        let cloud = NavidromeRekey.playlists(held, map)
        let outcome = MaerPlaylistMerge.merge(local: local, cloud: cloud)
        // The same answer as for the carrier below: the device name is no
        // change here either. The store keeps no device name, so a merge
        // that only took the other side's name has nothing to apply.
        var settled = outcome.snapshot
        let changedLocally = MaerPlaylistMerge.differs(outcome.snapshot, local) || !outcome.rescued.isEmpty
        if changedLocally {
            // Every rescue says in the log WHY it exists: which list, both
            // clocks, both contents. Without that a copy on a person's
            // device is a riddle. Only the ones the store will keep are
            // counted: the log used to say `rescued=1` for an empty loser
            // the store then dropped. Asked as the store asks, against the
            // lists after the merge: before it, a loser of this device still
            // stands in the stock and would go unsaid.
            let kept = outcome.lists.values.map(\.itemIds)
                + playlists.playlists.filter(\.isRescue).map(\.itemIds)
            let rescued = outcome.rescued.filter { MaerPlaylistMerge.needsRescue($0, existing: kept) }
            for loser in rescued {
                let id = MaerPlaylistMerge.sourceId(of: loser, local: local, cloud: cloud) ?? "?"
                let winner = outcome.lists[id]
                Logger.library.notice("PLAYLIST merge rescue list=\(LogId.of(id), privacy: .public) name=\(loser.name, privacy: .public) loser.t=\(WholeNumber.logged(loser.updatedAt)) loser.device=\(loser.device ?? "-", privacy: .public) loser.items=\(loser.itemIds.count) hash=\(loser.itemIds.hashValue) winner.t=\(WholeNumber.logged(winner?.updatedAt ?? 0)) winner.device=\(winner?.device ?? "-", privacy: .public) winner.items=\(winner?.itemIds.count ?? 0) hash=\(winner?.itemIds.hashValue ?? 0) reason=content-differs")
            }
            playlists.apply(merged: outcome.lists, rescued: outcome.rescued,
                            tombstones: outcome.tombstones, rescueName: Self.rescueName,
                            rescueReason: Self.rescueReason)
            let applied = Dictionary(playlists.syncable.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            afterMerge(playlists)
            // What the store made of a merged list belongs to this round: its
            // own change notice is not heard while the round runs.
            for list in playlists.syncable where applied[list.id] != list {
                var entry = Self.entry(of: list, device: device)
                if let merged = settled.lists[list.id] { entry.passedFields = merged.passedFields }
                settled.lists[list.id] = entry
            }
        }

        // Hand the merged state back only when it differs from what the
        // carrier holds. An unconditional write would ping-pong between
        // devices; the carrier does not decide, it stores. The device name
        // is no difference: each device stamps its own, and comparing it
        // made two devices rewrite the same content after each other.
        if MaerPlaylistMerge.differs(settled, cloud) {
            carrier.store(names.named.isEmpty ? settled : NavidromeRekey.playlists(settled) { names.written($0) })
        }
        if changedLocally {
            let kept = playlists.playlists.filter(\.isRescue).count
            Logger.library.notice("PLAYLIST-SYNC merged lists=\(outcome.lists.count) rescued=\(outcome.rescued.count) rescueCopies=\(kept)")
        }
    }

    /// A list of this device as the merge and the carrier know it.
    private static func entry(of list: MaerPlaylists.Playlist, device: String?) -> MaerPlaylistMerge.Entry {
        .init(name: list.name, updatedAt: list.updatedAt, itemIds: list.itemIds, titles: list.titles,
              nameUpdatedAt: list.nameUpdatedAt, snapshots: list.snapshots, removed: list.removed,
              added: list.added, device: device)
    }

    /// The name a rescued version gets: it must say WHAT it is and WHEN it is
    /// from, because the user has to decide between two versions of the same
    /// list without remembering which device did what.
    nonisolated static func rescueName(_ entry: MaerPlaylistMerge.Entry) -> String {
        let date = Date(timeIntervalSince1970: entry.updatedAt)
        let text = date.formatted(date: .abbreviated, time: .shortened)
        let device = entry.device ?? String(localized: "another device")
        return String(localized: "Copy of \(entry.name) (\(device), \(text))")
    }

    /// The line under a rescue copy's name: what happened, in one sentence.
    nonisolated static func rescueReason(_ entry: MaerPlaylistMerge.Entry) -> String {
        String(localized: "Both devices changed this list. This is the version that lost; rename it to keep it.")
    }
}

extension MaerPlaylistCloudSync: AccessFollower {
    var followerName: String { "playlists" }

    /// The stock follows a change of account at the moment of the change,
    /// with the sync switch off as well (`AccessFollower.followOwner`).
    func followOwner(previous: String?) {
        guard let scope = identity() else { return }
        _ = playlists.follow(owner: scope, previous: previous)
    }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        follow(PlaylistCarriers.make(), signedIn: signedIn, identityChanged: identityChanged, by: caller)
    }
}
