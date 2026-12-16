// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// The coordinator of a witness: its own Up Next and its own context, held
/// in memory, so nothing an earlier run left in the app's store reaches it
/// and nothing it does reaches the app's store. The one place the tests
/// build a coordinator (`WitnessStateFenceTests`).
@MainActor
enum CoordinatorRig {
    static func make(provider: any AudioProvider, notices: PlaybackNotices? = nil) -> PlayerCoordinator {
        PlayerCoordinator(provider: provider, notices: notices,
                          orders: PlayQueue(isPlayable: { _ in true }), context: PlaybackContext())
    }

    /// The app's own coordinator, for the witness that the app keeps its
    /// shared Up Next and context.
    static func theApps(provider: any AudioProvider) -> PlayerCoordinator {
        PlayerCoordinator(provider: provider)
    }
}

/// A database of a witness's own: a file of its own in the temporary
/// directory, empty at the start, never the app's. A library model a
/// witness builds keeps and reads its library there
/// (`WitnessStateFenceTests`).
enum OwnDatabase {
    static func make() -> MaerDatabase {
        MaerDatabase(path: FileManager.default.temporaryDirectory
            .appendingPathComponent("own-\(UUID().uuidString).sqlite").path)
    }
}

/// Listening statistics of a witness's own: a carrier that keeps and
/// delivers nothing and a database of its own, never the person's
/// listening time in the app's statistics.
enum OwnStats {
    final class StillCarrier: StatsCarrier {
        let name = "witness-still"
        var hasRoomLimit = false
        let hasDeliveredFirst = true
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {}
        func pots() -> [String: ListeningStatsData] { [:] }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    static func make() -> ListeningStatsStore {
        ListeningStatsStore(carrier: StillCarrier(), database: OwnDatabase.make())
    }
}

/// State an earlier run leaves behind, planted in the app's own store for a
/// witness and put back afterwards to exactly what it was before.
@MainActor
enum Leftover {
    /// An entry an earlier run left at the head of the app's Up Next.
    static func queue<T>(_ body: () async throws -> T) async rethrows -> T {
        let queue = PlayQueue.shared
        let planted = "sub:song:leftover-\(UUID().uuidString)"
        queue.playNext(planted)
        defer { queue.remove(planted) }
        return try await body()
    }

    /// A context an earlier run left in the app's store. Its title is a
    /// catalogue id, which resolves without the network, as the title of
    /// an earlier run would.
    static func context<T>(_ body: () async throws -> T) async rethrows -> T {
        let context = PlaybackContext.shared
        let ids = context.ids, source = context.sourceTitle, whole = context.whole
        let planted = FreeCatalog.librivoxPrefix + "leftover-\(UUID().uuidString)"
        context.replace(ids: [planted], source: "Leftover", whole: [planted])
        defer { context.replace(ids: ids, source: source, whole: whole) }
        return try await body()
    }

    /// Values an earlier run left in `UserDefaults.standard`. Every key in
    /// `keeping` (the planted ones among them) is put back to what it held
    /// before, an absent key to absent.
    static func defaults<T>(_ planted: [String: Any], keeping: [String] = [],
                            _ body: () async throws -> T) async rethrows -> T {
        let standard = UserDefaults.standard
        let keys = Set(planted.keys).union(keeping)
        let before = Dictionary(uniqueKeysWithValues: keys.map { ($0, standard.object(forKey: $0)) })
        for (key, value) in planted { standard.set(value, forKey: key) }
        defer {
            for (key, value) in before {
                if let value { standard.set(value, forKey: key) } else { standard.removeObject(forKey: key) }
            }
        }
        return try await body()
    }

    /// A Mär Sync access an earlier run left: the address and the token.
    static func maerSyncAccess<T>(_ body: () async throws -> T) async rethrows -> T {
        let stand = MaerSyncAccessStand()
        AppStorageKeys.maerSyncURLValue = "https://leftover.example.test"
        AppStorageKeys.setMaerSyncToken("leftover-\(UUID().uuidString)")
        defer { stand.putBack() }
        return try await body()
    }

    /// An access token an earlier sign-in left in the keychain.
    static func apiToken<T>(_ body: (_ planted: String) async throws -> T) async rethrows -> T {
        let before = KeychainStore.read(forKey: KeychainKey.apiToken)
        let planted = "leftover-\(UUID().uuidString)"
        KeychainStore.save(planted, forKey: KeychainKey.apiToken)
        defer {
            if case .value(let value) = before {
                KeychainStore.save(value.reveal(), forKey: KeychainKey.apiToken)
            } else if before == .missing {
                KeychainStore.delete(forKey: KeychainKey.apiToken)
            }
        }
        return try await body(planted)
    }
}

/// The Mär Sync access of the host as it stands: address, owner, token and
/// the one item of the access, read raw and put back exactly.
@MainActor
struct MaerSyncAccessStand {
    let url = UserDefaults.standard.object(forKey: AppStorageKeys.maerSyncURL)
    let owner = UserDefaults.standard.object(forKey: AppStorageKeys.maerSyncOwner)
    let token = KeychainStore.read(forKey: KeychainKey.maerSyncToken)
    let item = KeychainStore.read(forKey: KeychainKey.maerSyncAccess)

    /// No access at all, for a case that measures from none.
    func clear() {
        UserDefaults.standard.removeObject(forKey: AppStorageKeys.maerSyncURL)
        UserDefaults.standard.removeObject(forKey: AppStorageKeys.maerSyncOwner)
        KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
        KeychainStore.delete(forKey: KeychainKey.maerSyncAccess)
        MaerSyncCarriers.session.reloadAccess()
    }

    /// Every part of the access back to what it was, an absent part absent.
    func putBack() {
        for (key, value) in [(AppStorageKeys.maerSyncURL, url), (AppStorageKeys.maerSyncOwner, owner)] {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        for (key, read) in [(KeychainKey.maerSyncToken, token), (KeychainKey.maerSyncAccess, item)] {
            if case .value(let value) = read {
                KeychainStore.save(value.reveal(), forKey: key)
            } else if read == .missing {
                KeychainStore.delete(forKey: key)
            }
        }
        MaerSyncCarriers.session.reloadAccess()
    }
}
#endif
