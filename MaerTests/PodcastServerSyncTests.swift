// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// gpodder and the podcasts of Audiobookshelf are one podcast server at a
/// time. The setters keep that on one device, but both switches travel one
/// by one: two devices that each turned one side on came out with both on
/// after the sync, and two truths of progress for the same show.
@MainActor
struct PodcastServerSyncTests {
    private func device(_ cloud: UserChoiceFakeCloud, now: Double)
        -> (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String) {
        let suite = "podcast-servers-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = now
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud,
                                       syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        return (sync, defaults, suite)
    }

    private func cleanup(_ suite: String) { UserDefaults().removePersistentDomain(forName: suite) }

    /// The way a setter on a device switches one side on.
    private func switchOn(_ key: String, on device: (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String)) {
        device.defaults.set(true, forKey: key)
        device.sync.noteScalar(key: key, value: true)
    }

    @Test("the rule: with both on the newer stays, on a tie gpodder stays, one or none on changes nothing")
    func theRule() {
        typealias E = PodcastServerExclusivity
        #expect(E.afterSync(gpodder: true, abs: true, gpodderStamp: 5, absStamp: 9) == .gpodder)
        #expect(E.afterSync(gpodder: true, abs: true, gpodderStamp: 9, absStamp: 5) == .abs)
        #expect(E.afterSync(gpodder: true, abs: true, gpodderStamp: 7, absStamp: 7) == .abs)
        #expect(E.afterSync(gpodder: true, abs: true, gpodderStamp: nil, absStamp: 3) == .gpodder)
        #expect(E.afterSync(gpodder: true, abs: false, gpodderStamp: 1, absStamp: 2) == nil)
        #expect(E.afterSync(gpodder: false, abs: true, gpodderStamp: 1, absStamp: 2) == nil)
        #expect(E.afterSync(gpodder: false, abs: false, gpodderStamp: nil, absStamp: nil) == nil)
    }

    @Test("two devices each turn one side on: after the sync one server is on on both, the later one")
    func twoDevicesSettleOnOne() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        switchOn(AppStorageKeys.gpodderEnabled, on: a)
        a.sync.reconcile()
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        b.sync.reconcile()
        a.sync.reconcile()
        for (name, d) in [("A", a), ("B", b)] {
            #expect(d.defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled), "\(name): the later side is off")
            #expect(!d.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "\(name): both servers are on")
        }
    }

    @Test("after settling, the two devices write nothing more")
    func theDevicesComeToRest() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        switchOn(AppStorageKeys.gpodderEnabled, on: a)
        a.sync.reconcile()
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        b.sync.reconcile()
        a.sync.reconcile()
        b.sync.reconcile()
        let settled = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        for _ in 0..<3 { a.sync.reconcile(); b.sync.reconcile() }
        let after = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        #expect(NSDictionary(dictionary: after).isEqual(to: settled), "a device writes again after settling")
        #expect(!a.defaults.bool(forKey: AppStorageKeys.gpodderEnabled) && !b.defaults.bool(forKey: AppStorageKeys.gpodderEnabled))
    }

    @Test("both ways of adopting ask the rule before the sources are announced, and the turn-off says so in a line", .needsTheSources)
    func theSyncAsksTheRule() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(sync.components(separatedBy: "settlePodcastServers() if UserChoiceCatalog.touchesSources(keys) { sourcesAdopted() }").count - 1 == 2)
        #expect(sync.contains("CHOICE podcast servers settled"))
    }

    @Test("the inventory row of the exclusivity names the sync", .needsTheSources)
    func theInventoryNamesTheSync() throws {
        let rows = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/components.md"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.contains("`PodcastServerExclusivity`") })
        #expect(row.contains("`PodcastServerExclusivity.afterSync`"))
    }
}
#endif
