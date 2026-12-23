// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// A statement of another kind than its family holds is not a tombstone:
/// a known server, a subscription and a hidden marker stay as they are here,
/// and a real tombstone still removes them.
@MainActor
@Suite(.serialized)
struct OtherKindStatementTests {
    private func device(_ cloud: UserChoiceFakeCloud)
        -> (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String) {
        let suite = "other-kind-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = 100_000.0
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        return (sync, defaults, suite)
    }

    private static func entry(_ value: UserChoiceValue?, t: Double, unknownKind: Bool = false) -> UserChoiceEntry {
        UserChoiceEntry(value: value, t: t, unknownKind: unknownKind)
    }

    @Test("a statement of one kind: its value, a tombstone, or unreadable")
    func theRule() {
        #expect(ChoiceStatement.read(Self.entry(.double(5), t: 1), \.number) == .value(5))
        #expect(ChoiceStatement.read(Self.entry(.int(5), t: 1), \.number) == .value(5), "a whole number is a number")
        #expect(ChoiceStatement.read(Self.entry(.string("a"), t: 1), \.text) == .value("a"))
        #expect(ChoiceStatement<Double>.read(Self.entry(nil, t: 1), \.number) == .tombstone)
        #expect(ChoiceStatement.read(Self.entry(.string("a"), t: 1), \.number) == .unreadable)
        #expect(ChoiceStatement<String>.read(Self.entry(nil, t: 1, unknownKind: true), \.text) == .unreadable)
    }

    // MARK: A known server

    private static let server = "https://music.example.test/sub"
    private static var serverKey: String { UserChoiceCatalog.knownServerPrefix + "subsonic|" + server }

    private func knownServerDevice(statement: UserChoiceValue?)
        -> (known: Bool, headers: Bool, suite: String) {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        let keychain = ServerHeaderMomentsTests.Device()
        keychain.run { _ = ServerHeaders.set([ServerHeaderMomentsTests.gate], for: URL(string: Self.server)!) }
        KnownServers.remember(Self.server, service: .subsonic, now: 1_700_000_000, defaults: b.defaults)
        cloud.storage[UserChoiceCloudSync.blobKey] = [Self.serverKey: Self.entry(statement, t: 50_000).plist]
        keychain.run { b.sync.reconcile() }
        let known = KnownServers.all(defaults: b.defaults).contains { $0.url == Self.server }
        let headers = keychain.keychain.state.withLock {
            !$0.items.keys.filter { $0.hasPrefix(ServerHeaders.accountPrefix) }.isEmpty
        }
        return (known, headers, b.suite)
    }

    @Test("a known server statement of another kind keeps the server and its headers")
    func serverOfAnotherKindStays() {
        let b = knownServerDevice(statement: .string("a later form"))
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        #expect(b.known, "the server was forgotten")
        #expect(b.headers, "the headers left the keychain")
    }

    @Test("a known server tombstone still forgets the server and its headers")
    func serverTombstoneForgets() {
        let b = knownServerDevice(statement: nil)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        #expect(!b.known, "the tombstone did not forget the server")
        #expect(!b.headers, "the tombstone left the headers")
    }

    // MARK: A subscription

    private static let feed = "https://example.org/feed.xml"

    private func subscriptionRemoved(statement: UserChoiceValue?) -> (added: [String], removed: [String]) {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        let feedKey = PodcastIdentity.feedKey(Self.feed)
        cloud.storage[UserChoiceCloudSync.blobKey] = [
            UserChoiceCatalog.subscriptionPrefix + feedKey: Self.entry(statement, t: 50_000).plist,
        ]
        var added: [String] = []
        var removed: [String] = []
        b.sync.localSubscriptions = { [feedKey: Self.feed] }
        b.sync.subscriptionAdopter = { a, r in added += a.map(\.feedURL); removed += r }
        b.sync.reconcile()
        return (added, removed)
    }

    @Test("a subscription statement of another kind is no unsubscribe")
    func subscriptionOfAnotherKindStays() {
        let round = subscriptionRemoved(statement: .bool(true))
        #expect(round.removed.isEmpty, "the feed was unsubscribed")
        #expect(round.added.isEmpty, "the feed was offered again")
    }

    @Test("a subscription tombstone still unsubscribes")
    func subscriptionTombstoneRemoves() {
        #expect(subscriptionRemoved(statement: nil).removed == [PodcastIdentity.feedKey(Self.feed)])
    }

    @Test("the count of a round: a statement of another kind is neither subscribed nor removed")
    func countOfAnotherKind() {
        let blob: [String: Any] = [
            UserChoiceCatalog.subscriptionPrefix + "k1": Self.entry(.bool(true), t: 1).plist,
            UserChoiceCatalog.subscriptionPrefix + "k2": Self.entry(nil, t: 1).plist,
        ]
        let count = UserChoiceMerge.subscriptionCount(local: [], localEntries: [:], blob: blob)
        #expect(count.document == 0)
        #expect(count.removed == 1, "a statement of another kind counted as removed")
    }

    // MARK: A hidden marker

    private func hiddenMarker(statement: UserChoiceValue?) -> Double? {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        b.defaults.set(["item-1": 4_000.0], forKey: AppStorageKeys.continueHiddenMarkers)
        cloud.storage[UserChoiceCloudSync.blobKey] = [
            UserChoiceCatalog.hiddenPrefix + "item-1": Self.entry(statement, t: 50_000).plist,
        ]
        b.sync.reconcile()
        return ContinueHiddenStore.markers(defaults: b.defaults)["item-1"]
    }

    @Test("a hidden marker statement of another kind keeps the marker")
    func hiddenOfAnotherKindStays() {
        #expect(hiddenMarker(statement: .string("a later form")) == 4_000, "the marker was taken away")
    }

    @Test("a hidden marker tombstone still takes the marker away, a marker is still taken")
    func hiddenTombstoneRemoves() {
        #expect(hiddenMarker(statement: nil) == nil)
        #expect(hiddenMarker(statement: .double(6_000)) == 6_000)
    }

    // MARK: The chosen stream of a station

    /// The chosen stream after a round in which the cloud holds `statement`.
    private func chosenStream(statement: UserChoiceValue?) -> String? {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud)
        defer { UserDefaults().removePersistentDomain(forName: b.suite) }
        RadioStore.setSelectedVariantAdopted(key: "station", streamURL: "https://radio.example.test/here", defaults: b.defaults)
        cloud.storage[UserChoiceCloudSync.blobKey] = [
            UserChoiceCatalog.variantPrefix + "station": Self.entry(statement, t: 50_000).plist,
        ]
        b.sync.reconcile()
        return RadioStore.allVariantSelections(defaults: b.defaults)["station"]
    }

    @Test("a chosen stream statement of another kind keeps the choice; a tombstone clears it, an address is taken")
    func chosenStreamOfAnotherKindStays() {
        #expect(chosenStream(statement: .bool(true)) == "https://radio.example.test/here", "the choice was taken away")
        #expect(chosenStream(statement: nil) == nil)
        #expect(chosenStream(statement: .string("https://radio.example.test/there")) == "https://radio.example.test/there")
    }

    // MARK: A comment in its place
}
#endif
