// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// The sign-ins and settings of one test: a keychain in memory and settings
/// of its own, both empty at the start, in the place of the app's. The app
/// code runs unchanged: `KeychainStore`, the door of `AppStorageKeys` and
/// the header table read and write here. With the trait, each case (and
/// each argument of a case) has its own and nothing is put back:
///
///     @Test("a sign-out clears the token", .ownStores)
///     func aSignOut() {
///         KeychainStore.save("t", forKey: KeychainKey.apiToken)
///         AppStorageKeys.set("abs.example", for: AppStorageKeys.absSignedInServer)
///     }
///
/// It holds for the task of the test and the tasks that task starts. A
/// detached task and an object of the app that took its settings when it
/// was made reach the app's own.
nonisolated final class OwnStores: Sendable {
    /// The stores of the running case; nil outside of one.
    @TaskLocal static var current: OwnStores?

    let keychain = OwnKeychain()
    let suite: String
    // unsafe because the class is documented as safe from every thread and only lacks the mark
    nonisolated(unsafe) let defaults: UserDefaults

    init() {
        let own = OwnDefaults()
        suite = own.suite
        defaults = own.defaults
        Self.made.withLock { $0.append(self) }
    }

    /// Kept to the end of the run: the app keeps registers per defaults
    /// object, and a later object at the same address would find this one's.
    private static let made = Mutex<[OwnStores]>([])

    /// The settings read through a new object, as the app does after a restart.
    var reopened: UserDefaults { UserDefaults(suiteName: suite)! }

    /// Runs `body` with these stores, on the caller's isolation. A second
    /// device is a second `OwnStores`; a restart is a second `run`.
    nonisolated(nonsending)
    func run<T>(_ body: nonisolated(nonsending) () async throws -> T) async rethrows -> T {
        await Self.makeTheAppsObjects()
        return try await OwnSettings.$store.withValue({ self.defaults }) {
            try await KeychainCalls.$own.withValue(keychain.calls) {
                try await ServerHeaders.$witness.withValue(ServerHeaders.device) {
                    try await Self.$current.withValue(self, operation: body)
                }
            }
        }
    }

    /// The settings leave the disk; the keychain was never on it.
    func remove() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The objects of the app that read settings or a sign-in when they are
    /// made are made before a case's stand, so none of them keeps a case's
    /// after its end.
    @MainActor
    private static func makeTheAppsObjects() {
        // They hold the settings themselves.
        _ = MaerSyncCarriers.session
        _ = SyncQueue.shared
        _ = CatalogStockService.shared
        _ = FeedArtworkService.shared
        _ = RadioLogoService.shared
        // They keep what they read: the id of this device, a client, the
        // order of the library, the archived shows.
        _ = SyncHistoryStore.deviceId
        _ = AppSession.shared.libraryViewModel
        _ = AppSession.shared.playerCoordinator
        _ = SubsonicProvider.shared
        _ = JellyfinProvider.shared
        _ = ABSPodcastProvider.shared
        // They choose their carrier by the sign-in.
        _ = UserChoiceCloudSync.shared
        _ = PodcastCloudSync.shared
        _ = MaerPlaylistCloudSync.shared
        _ = ListeningStatsStore.shared
        _ = PlaybackClaimSync.shared
    }
}

/// `.ownStores` on a case or a suite: every case runs with stores of its own.
nonisolated struct OwnStoresTrait: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable @concurrent () async throws -> Void) async throws {
        let stores = OwnStores()
        defer { stores.remove() }
        try await stores.run { try await function() }
    }
}

extension Trait where Self == OwnStoresTrait {
    nonisolated static var ownStores: Self { Self() }
}
#endif
