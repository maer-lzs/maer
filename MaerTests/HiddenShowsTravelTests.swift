// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// The shows a person hid travel one by one: two devices that each hide one
/// keep both. Builds without these statements read and write the whole list,
/// so it stays in the document and names every hidden show.
@MainActor
@Suite(.serialized)
struct HiddenShowsTravelTests {
    private static let list = AppStorageKeys.coListenedHidden

    private struct Device {
        let sync: UserChoiceCloudSync
        let defaults: UserDefaults
        let suite: String
        var hidden: Set<String> { CoListenedHiddenStore.feedKeys(defaults: defaults) }
        func hide(_ show: String) { CoListenedShows.hide(feedKey: show, defaults: defaults, sync: sync) }
        func remove() { UserDefaults().removePersistentDomain(forName: suite) }
    }

    private func device(_ cloud: UserChoiceFakeCloud, clock start: Double) throws -> Device {
        let suite = "hidden-shows-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        var clock = start
        return Device(sync: UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                                now: { clock += 1; return clock }, idFormSettled: { true }),
                      defaults: defaults, suite: suite)
    }

    private func blob(_ cloud: UserChoiceFakeCloud) -> [String: Any] {
        cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
    }

    /// The whole list as the document holds it, for a build that reads it.
    private func listed(_ cloud: UserChoiceFakeCloud) -> [String]? {
        UserChoiceEntry.from(plist: blob(cloud)[Self.list])?.value.flatMap { $0.plist as? [String] }
    }

    @Test("two devices that each hide a show without having seen the other keep both")
    func bothStayHidden() throws {
        let cloud = UserChoiceFakeCloud()
        let a = try device(cloud, clock: 1_000), b = try device(cloud, clock: 2_000)
        defer { a.remove(); b.remove() }
        a.hide("moor")
        b.hide("hafen")
        for _ in 1...2 { a.sync.reconcile(); b.sync.reconcile() }
        #expect(a.hidden == ["hafen", "moor"], "the later list of the other device replaced the one here")
        #expect(b.hidden == ["hafen", "moor"])
        #expect(listed(cloud) == ["hafen", "moor"], "a build that reads the whole list misses one")
    }

    @Test("the newer whole list of a build without the statements adds its shows and takes none away; then nothing is written any more")
    func anOlderBuildAddsAndTakesNothing() throws {
        let cloud = UserChoiceFakeCloud()
        let a = try device(cloud, clock: 1_000)
        defer { a.remove() }
        a.hide("moor")
        var document = blob(cloud)
        document[Self.list] = UserChoiceEntry(value: .stringList(["hafen"]), t: 50_000).plist
        cloud.storage[UserChoiceCloudSync.blobKey] = document
        a.sync.reconcile()
        #expect(a.hidden == ["hafen", "moor"])
        #expect(listed(cloud) == ["hafen", "moor"])
        for show in ["hafen", "moor"] {
            #expect(UserChoiceEntry.from(plist: blob(cloud)[UserChoiceCatalog.hiddenShowPrefix + show])?.value == .bool(true), "\(show) has no statement")
        }
        let settled = NSDictionary(dictionary: blob(cloud))
        a.sync.reconcile()
        #expect(settled.isEqual(to: blob(cloud)), "a round without news writes")
    }

    @Test("a show hidden here before the other device's whole list was read does not drop that list's shows from the document")
    func hidingKeepsTheListOfTheOther() throws {
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = [Self.list: UserChoiceEntry(value: .stringList(["hafen"]), t: 500).plist]
        let a = try device(cloud, clock: 1_000)
        defer { a.remove() }
        a.hide("moor")
        #expect(listed(cloud) == ["hafen", "moor"])
        #expect(a.hidden == ["hafen", "moor"])
    }

    /// No build takes a show back yet; one that does says it in the
    /// statement, and the whole list must not bring the show back.
    @Test("a show whose statement is taken back leaves, and the whole list that still names it does not bring it back")
    func theStatementDecides() throws {
        let cloud = UserChoiceFakeCloud()
        let a = try device(cloud, clock: 1_000)
        defer { a.remove() }
        a.hide("moor")
        a.hide("hafen")
        var document = blob(cloud)
        document[UserChoiceCatalog.hiddenShowPrefix + "moor"] = UserChoiceEntry(value: nil, t: 50_000).plist
        cloud.storage[UserChoiceCloudSync.blobKey] = document
        for round in 1...3 {
            a.sync.reconcile()
            #expect(a.hidden == ["hafen"], "round \(round)")
        }
        #expect(listed(cloud) == ["hafen"])
    }

    @Test("a hidden show taken from another device is announced, so the open rows leave it out at once", arguments: [true, false])
    func theRowsHearOfIt(asStatement: Bool) throws {
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = asStatement
            ? [UserChoiceCatalog.hiddenShowPrefix + "hafen": UserChoiceEntry(value: .bool(true), t: 500).plist]
            : [Self.list: UserChoiceEntry(value: .stringList(["hafen"]), t: 500).plist]
        let a = try device(cloud, clock: 1_000)
        defer { a.remove() }
        let heard = Mutex(0)
        let observer = NotificationCenter.default.addObserver(forName: .coListenedChanged, object: a.sync, queue: nil) { _ in
            heard.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        a.sync.reconcile()
        #expect(a.hidden == ["hafen"])
        #expect(heard.withLock { $0 } == 1)
        a.sync.reconcile()
        #expect(heard.withLock { $0 } == 1, "a round without news makes the rows recompute")
    }
}
#endif
