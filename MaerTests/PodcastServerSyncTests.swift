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
        let cloudOfA = UserChoiceFakeCloud()
        let cloudOfB = cloudOfA.anotherDevice()
        let a = device(cloudOfA, now: 1000)
        let b = device(cloudOfB, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        switchOn(AppStorageKeys.gpodderEnabled, on: a)
        a.sync.reconcile()
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        b.sync.reconcile()
        #expect(!a.defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled) && !b.defaults.bool(forKey: AppStorageKeys.gpodderEnabled),
                "the precondition: neither device heard of the other yet")
        // Each round hands one device the sheet of the other.
        for _ in 0..<2 {
            cloudOfA.deliver()
            a.sync.reconcile()
            cloudOfB.deliver()
            b.sync.reconcile()
        }
        for (name, d) in [("A", a), ("B", b)] {
            #expect(d.defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled), "\(name): the later side is off")
            #expect(!d.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "\(name): both servers are on")
        }
    }

    /// The setters of the pages, on a device of the case.
    private func setGpodder(_ on: Bool, on device: (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String)) {
        AppStorageKeys.setGpodderEnabled(on, defaults: device.defaults) { device.sync.noteScalar(key: $1, value: $0) }
    }

    private func setAudiobookshelf(_ on: Bool, on device: (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String)) {
        AppStorageKeys.setABSPodcastsEnabled(on, defaults: device.defaults) { device.sync.noteScalar(key: $1, value: $0) }
    }

    @Test("the later choice wins through the setters: gpodder turned on after Audiobookshelf elsewhere stays on, on both")
    func theLaterChoiceWinsThroughTheSetters() {
        let cloudOfA = UserChoiceFakeCloud()
        let cloudOfB = cloudOfA.anotherDevice()
        let a = device(cloudOfA, now: 2000)
        let b = device(cloudOfB, now: 1000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        // The page's switch stores and notes its own side before the setter.
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        setAudiobookshelf(true, on: b)
        b.sync.reconcile()
        setGpodder(true, on: a)
        a.sync.reconcile()
        #expect(!a.defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled), "the precondition: A has not heard of B")
        for _ in 0..<2 {
            cloudOfA.deliver()
            a.sync.reconcile()
            cloudOfB.deliver()
            b.sync.reconcile()
        }
        for (name, d) in [("A", a), ("B", b)] {
            #expect(d.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "\(name): the later choice lost")
            #expect(!d.defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled), "\(name): both servers are on")
        }
    }

    @Test("a setter notes both sides it changes and nothing it leaves alone")
    func aSetterNotesWhatItChanges() throws {
        let suite = "podcast-servers-notes-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { cleanup(suite) }
        defaults.set(true, forKey: AppStorageKeys.absPodcastsEnabled)
        var noted: [String: Bool] = [:]
        func note(_ value: Any?, _ key: String) { noted[key] = value as? Bool }
        #expect(AppStorageKeys.setGpodderEnabled(true, defaults: defaults, note: note), "the page is not told")
        #expect(noted == [AppStorageKeys.gpodderEnabled: true, AppStorageKeys.absPodcastsEnabled: false], "\(noted)")
        noted = [:]
        #expect(!AppStorageKeys.setGpodderEnabled(true, defaults: defaults, note: note))
        #expect(noted.isEmpty, "a choice that stands gets a new moment: \(noted)")
    }

    @Test("the switch of a music server set on its page reaches the other device, over an older choice there",
          arguments: [AppStorageKeys.subsonicEnabled, AppStorageKeys.jellyfinEnabled], [true, false])
    func theSwitchOfAMusicServerTravels(_ key: String, on: Bool) {
        let cloudOfA = UserChoiceFakeCloud()
        let cloudOfB = cloudOfA.anotherDevice()
        let a = device(cloudOfA, now: 2000)
        let b = device(cloudOfB, now: 1000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        b.defaults.set(!on, forKey: key)
        b.sync.noteScalar(key: key, value: !on)
        b.sync.reconcile()
        AppStorageKeys.setMusicServerEnabled(on, key: key, defaults: a.defaults) { a.sync.noteScalar(key: $1, value: $0) }
        for _ in 0..<2 {
            cloudOfA.deliver()
            a.sync.reconcile()
            cloudOfB.deliver()
            b.sync.reconcile()
        }
        #expect(a.defaults.bool(forKey: key) == on, "the older choice came back over the one just made")
        #expect(b.defaults.bool(forKey: key) == on, "the choice did not reach the other device")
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
        // The rest is the rest of a sheet that carries the turn-off, not of
        // one that never heard it.
        #expect(UserChoiceEntry.from(plist: settled[AppStorageKeys.gpodderEnabled])?.value == .bool(false),
                "the sheet came to rest without the turn-off")
        for _ in 0..<3 { a.sync.reconcile(); b.sync.reconcile() }
        let after = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        #expect(NSDictionary(dictionary: after).isEqual(to: settled), "a device writes again after settling")
        #expect(!a.defaults.bool(forKey: AppStorageKeys.gpodderEnabled) && !b.defaults.bool(forKey: AppStorageKeys.gpodderEnabled))
    }

    @Test("the turn-off travels: after settling, the sheet in the cloud carries the losing side off with a newer stamp")
    func theTurnOffTravels() throws {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        switchOn(AppStorageKeys.gpodderEnabled, on: a)
        a.sync.reconcile()
        let before = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let on = try #require(UserChoiceEntry.from(plist: before[AppStorageKeys.gpodderEnabled]), "the precondition: gpodder on travelled")
        #expect(on.value == .bool(true))
        // B turned the other side on later: adopting A's gpodder it holds
        // both, settles itself, and its turn-off is what travels.
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        b.sync.reconcile()
        #expect(!b.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "the precondition: B settled")
        let after = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let off = UserChoiceEntry.from(plist: after[AppStorageKeys.gpodderEnabled])
        #expect(off?.value == .bool(false), "the turn-off stayed on the device that decided")
        #expect((off?.t ?? 0) > on.t, "the turn-off carries no newer stamp")
        // A then adopts the turn-off instead of deciding again.
        a.sync.reconcile()
        #expect(!a.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "A still holds both servers on")
    }

    @Test("the sources hear the turn-off: the last announcement after a settling sees the losing side off")
    func theSourcesHearTheTurnOff() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        switchOn(AppStorageKeys.gpodderEnabled, on: a)
        a.sync.reconcile()
        switchOn(AppStorageKeys.absPodcastsEnabled, on: b)
        b.sync.reconcile()
        var heard: [Bool] = []
        let defaults = a.defaults
        a.sync.sourcesAdopted = { heard.append(defaults.bool(forKey: AppStorageKeys.gpodderEnabled)) }
        a.sync.reconcile()
        #expect(!a.defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "the precondition: A settled")
        #expect(heard.last == false, "the sources were last told with gpodder still on: \(heard)")
    }

    /// The other way choices are adopted: an account comes back, and what
    /// rested for it holds both servers on.
    @Test("an account whose rest holds both servers on settles too: the older side goes off, travels, and the sources hear it")
    func theSyncAsksTheRule() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let suite = "podcast-servers-rest-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { cleanup(suite) }
        let shelf = RestingShelf(directory: folder.url)
        func laid(_ value: Any) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        let rest = UserChoiceCloudSync.Resting(values: [
            AppStorageKeys.gpodderEnabled: try laid(true),
            AppStorageKeys.absPodcastsEnabled: try laid(true),
            UserChoiceCloudSync.stampsKey: try laid([AppStorageKeys.gpodderEnabled: 500.0, AppStorageKeys.absPodcastsEnabled: 900.0]),
        ])
        try shelf.lay(rest, of: "choices", owner: "account-b")
        try shelf.setHolding(.init(owner: "account-a"), of: "choices")
        let cloud = UserChoiceFakeCloud()
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true }, now: { 3000 },
                                       identity: { "account-b" }, shelf: shelf, idFormSettled: { true })
        var heard: [Bool] = []
        sync.sourcesAdopted = { heard.append(defaults.bool(forKey: AppStorageKeys.gpodderEnabled)) }
        sync.reconcile()
        #expect(defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled), "the later side is off")
        #expect(!defaults.bool(forKey: AppStorageKeys.gpodderEnabled), "both servers are on")
        #expect(heard.last == false, "the sources were last told with gpodder still on: \(heard)")
        let sheet = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let off = UserChoiceEntry.from(plist: sheet[AppStorageKeys.gpodderEnabled])
        #expect(off?.value == .bool(false) && off?.t == 3000, "the turn-off stayed on this device")
    }
}
#endif
