// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A new phone set up from the backup of the one before: the rows come
/// along, the device id does not, and the pot under the old id stays where
/// it travels. What the rows brought along stands in both.
@MainActor
@Suite(.ownStores)
struct RestoredBackupStatsTests {
    /// The far side every phone sees: one pot per id, for each account.
    @MainActor final class Service {
        var pots: [String: [String: ListeningStatsData]] = [:]
        /// Every write, by id, in order.
        var writes: [(id: String, seconds: Int)] = []
        var hasRoomLimit = false

        /// What a build without the rule for ids before reads: each pot once.
        func seconds(_ account: String = "-") -> Int {
            (pots[account] ?? [:]).values.reduce(0) { $0 + $1.secondsPerDay.values.reduce(0, +) }
        }
    }

    private final class View: StatsCarrier {
        let name = "backup-fake"
        var hasRoomLimit: Bool { service.hasRoomLimit }
        let hasDeliveredFirst = true
        let service: Service
        let account: () -> String?
        init(_ service: Service, _ account: @escaping () -> String?) { (self.service, self.account) = (service, account) }
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
            service.pots[account() ?? "-", default: [:]][deviceId] = pot
            service.writes.append((deviceId, pot.secondsPerDay.values.reduce(0, +)))
        }
        func pots() -> [String: ListeningStatsData] { service.pots[account() ?? "-"] ?? [:] }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    /// The id and the account of a phone, which can change while it runs.
    @MainActor final class Who {
        var id: String?
        var account: String?
        var left = false
    }

    /// A phone: a folder with its rows and what rests beside them, and an id
    /// that is not in the folder.
    @MainActor final class Phone {
        let who = Who()
        let folder: URL
        let database: MaerDatabase
        let store: ListeningStatsStore

        init(_ service: Service, id: String?, account: String? = nil, folder: URL? = nil) throws {
            let folder = try folder ?? NavidromeRekeyTests.temporaryDirectory("backup-phone")
            self.folder = folder
            let who = who
            (who.id, who.account) = (id, account)
            database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
            store = ListeningStatsStore(carrier: View(service) { who.account }, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { who.account }, shelf: database.restingShelf,
                                        deviceIds: StatsDeviceIds(lasting: { who.id }, leave: {
                                            (who.id, who.left) = (nil, true)
                                            return true
                                        }))
            store.start()
        }

        func listen(_ seconds: Int, _ title: String = RestoredBackupStatsTests.title) async {
            store.addSeconds(seconds, itemId: title)
            store.flush()
            await store.awaitPendingWrites()
        }

        /// The total as it stands once the far side was read again.
        var total: Int {
            store.cloudChanged()
            return store.totalSeconds()
        }

        /// The folder as a backup takes it: without what is marked to stay.
        func backup() async throws -> URL {
            store.flush()
            await store.awaitPendingWrites()
            await database.checkpoint()
            let copy = try NavidromeRekeyTests.temporaryDirectory("backup")
            for file in SourceTree.files(under: folder) where !BackupExclusion.isMarked(file) {
                let parts = file.standardizedFileURL.pathComponents.dropFirst(folder.standardizedFileURL.pathComponents.count)
                let target = parts.reduce(copy) { $0.appendingPathComponent($1) }
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file, to: target)
            }
            return copy
        }

        /// A phone set up from that backup, or from the folder as it lies.
        static func from(_ backup: URL, _ service: Service, id: String?, account: String? = nil) throws -> Phone {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("restored-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: backup, to: folder)
            return try Phone(service, id: id, account: account, folder: folder)
        }
    }

    nonisolated static let title = "rss:restore:a"

    /// A phone that heard 100 seconds, and its backup.
    private func old(_ service: Service, account: String? = nil) async throws -> (phone: Phone, backup: URL) {
        let phone = try Phone(service, id: "A", account: account)
        await phone.listen(100)
        return (phone, try await phone.backup())
    }

    private func syncs(_ on: Bool) { AppStorageKeys.set(on, for: AppStorageKeys.podcastICloudSync) }

    @Test("a new phone from a backup: the time from before counts once on it, on a third device and for an earlier build, and its own goes on top")
    func aNewPhone() async throws {
        let service = Service()
        let (_, backup) = try await old(service)
        let before = service.writes.count
        let new = try Phone.from(backup, service, id: "B")
        await new.store.awaitPendingWrites()
        let third = try Phone(service, id: "third")
        #expect(new.total == 100 && third.total == 100 && service.seconds() == 100,
                "new \(new.total), third \(third.total), pots \(service.seconds())")
        #expect(new.store.seconds(forItemId: Self.title) == 100)
        await new.listen(5)
        #expect(new.total == 105 && third.total == 105 && service.seconds() == 105,
                "new \(new.total), third \(third.total), pots \(service.seconds())")
        let again = try Phone(service, id: "B", folder: new.folder)
        #expect(again.total == 105, "after a start: \(again.total)")
        #expect(!service.writes[before...].contains { $0.id == "A" }, "the old pot was written over")
    }

    @Test("the old phone is used on: both new times count, the old one once")
    func theOldPhoneGoesOn() async throws {
        let service = Service()
        let (phone, backup) = try await old(service)
        let new = try Phone.from(backup, service, id: "B")
        await phone.listen(10)
        await new.listen(5)
        let third = try Phone(service, id: "third")
        #expect(phone.total == 115 && new.total == 115 && third.total == 115 && service.seconds() == 115,
                "old \(phone.total), new \(new.total), third \(third.total), pots \(service.seconds())")
        #expect(!phone.who.left, "the old phone takes the new one for another device under its id")
    }

    @Test("the old phone never sent anything: its time is there, once, also when it sends later")
    func theOldPhoneNeverSent() async throws {
        let service = Service()
        syncs(false)
        let (phone, backup) = try await old(service)
        try #require(service.seconds() == 0, "the precondition: nothing was sent")
        syncs(true)
        let new = try Phone.from(backup, service, id: "B")
        await new.store.awaitPendingWrites()
        let third = try Phone(service, id: "third")
        #expect(new.total == 100 && third.total == 100 && service.seconds() == 100,
                "new \(new.total), third \(third.total), pots \(service.seconds())")
        phone.store.start()
        await phone.listen(10)
        #expect(phone.total == 110 && new.total == 110 && third.total == 110, "old \(phone.total), new \(new.total), third \(third.total)")
        #expect(!phone.who.left, "the old phone takes its own pot, sent by the new one, for another device's")
    }

    @Test("the same phone from an older backup: what it sent since never sinks, and comes back")
    func theSamePhone() async throws {
        let service = Service()
        let (phone, backup) = try await old(service)
        await phone.listen(50)
        try #require(service.seconds() == 150, "the precondition: the later time was sent")
        let before = service.writes.count
        let back = try Phone.from(backup, service, id: "A")
        await back.listen(5)
        #expect(!service.writes[before...].contains { $0.seconds < 150 }, "its pot sank to \(service.writes[before...].map(\.seconds))")
        #expect(back.total == 155 && service.seconds() == 155, "back \(back.total), pots \(service.seconds())")
    }

    @Test("two new phones from one backup: the old time counts once, whether it was sent before or not", arguments: [true, false])
    func twoNewPhones(sentBefore: Bool) async throws {
        let service = Service()
        syncs(sentBefore)
        let (_, backup) = try await old(service)
        syncs(true)
        let one = try Phone.from(backup, service, id: "B")
        let two = try Phone.from(backup, service, id: "C")
        await one.listen(5)
        await two.listen(3)
        #expect(one.total == 108 && two.total == 108 && service.seconds() == 108,
                "one \(one.total), two \(two.total), pots \(service.seconds())")
    }

    @Test("while the id cannot be read nothing goes out and nothing counts twice; what is heard meanwhile is the new phone's")
    func theIdComesLate() async throws {
        let service = Service()
        let (phone, backup) = try await old(service)
        let before = service.writes.count
        let new = try Phone.from(backup, service, id: nil)
        await new.listen(5)
        #expect(new.total == 105, "without the id: \(new.total)")
        #expect(service.writes.count == before, "something went out without an id")
        await phone.listen(10)
        new.who.id = "B"
        new.store.cloudChanged()
        await new.listen(1)
        #expect(new.total == 116 && phone.total == 116 && service.seconds() == 116,
                "new \(new.total), old \(phone.total), pots \(service.seconds())")
    }

    @Test("a backup from before the note counts as it always did, and loses nothing")
    func aBackupWithoutTheNote() async throws {
        let service = Service()
        let (_, backup) = try await old(service)
        let resting = backup.appendingPathComponent("resting")
        if FileManager.default.fileExists(atPath: resting.path) { try FileManager.default.removeItem(at: resting) }
        let new = try Phone.from(backup, service, id: "B")
        await new.listen(5)
        #expect(service.pots["-"]?["B"]?.secondsPerDay.values.reduce(0, +) == 105, "the time from before is lost")
        #expect(new.total == 205, "total \(new.total)")
    }

    @Test("two accounts on the phone before the backup: each keeps its own time, once, and gets none of the other's")
    func twoAccounts() async throws {
        let service = Service()
        let phone = try Phone(service, id: "A", account: "x")
        await phone.listen(100)
        phone.who.account = "y"
        phone.store.flush()
        await phone.listen(30, "rss:restore:y")
        let new = try Phone.from(try await phone.backup(), service, id: "B", account: "y")
        await new.listen(3, "rss:restore:y")
        #expect(new.total == 33 && service.seconds("y") == 33, "y: \(new.total), pots \(service.seconds("y"))")
        #expect(new.store.seconds(forItemId: Self.title) == 0, "y got the time of x")
        new.who.account = "x"
        new.store.flush()
        await new.listen(7)
        #expect(new.total == 107 && service.seconds("x") == 107, "x: \(new.total), pots \(service.seconds("x"))")
        #expect(new.store.seconds(forItemId: "rss:restore:y") == 0, "x got the time of y")
        new.who.account = "y"
        new.store.flush()
        #expect(new.total == 33 && service.seconds("y") == 33, "y again: \(new.total), pots \(service.seconds("y"))")
    }

    @Test("a phone from the backup of a phone that came from a backup: every part once")
    func aSecondBackup() async throws {
        let service = Service()
        let (_, backup) = try await old(service)
        let second = try Phone.from(backup, service, id: "B")
        await second.listen(20)
        let third = try Phone.from(try await second.backup(), service, id: "C")
        await third.listen(3)
        await second.listen(1)
        #expect(third.total == 124 && second.total == 124 && service.seconds() == 124,
                "third \(third.total), second \(second.total), pots \(service.seconds())")
    }

    @Test("back onto the first phone from the backup of the second: its id counts its own part again")
    func backOntoTheFirst() async throws {
        let service = Service()
        let (_, backup) = try await old(service)
        let second = try Phone.from(backup, service, id: "B")
        await second.listen(20)
        let first = try Phone.from(try await second.backup(), service, id: "A")
        await first.listen(3)
        #expect(first.total == 123 && service.seconds() == 123, "first \(first.total), pots \(service.seconds())")
        #expect(service.pots["-"]?["A"]?.secondsPerDay.values.reduce(0, +) == 103)
    }

    @Test("a keychain that lost the id, without a backup: the time from before counts once")
    func theIdIsLost() async throws {
        let service = Service()
        let (phone, _) = try await old(service)
        let next = try Phone(service, id: "B", folder: phone.folder)
        await next.listen(5)
        #expect(next.total == 105 && service.seconds() == 105, "next \(next.total), pots \(service.seconds())")
    }

    @Test("an id left to another device keeps none of this device's time: it goes on under the next id, whole")
    func anIdThatIsLeft() async throws {
        let service = Service()
        let phone = try Phone(service, id: "shared")
        await phone.listen(100)
        phone.store.cloudChanged()
        // The other device under the same id writes its pot over this one's.
        service.pots["-"]?["shared"] = ListeningStatsData(secondsPerDay: ["2026-01-02": 150], secondsPerItem: ["rss:restore:b": 150])
        phone.store.cloudChanged()
        try #require(phone.who.left, "the precondition: the id is left")
        let next = try Phone(service, id: "fresh", folder: phone.folder)
        await next.store.awaitPendingWrites()
        #expect(next.total == 250 && service.seconds() == 250, "next \(next.total), pots \(service.seconds())")
    }

    @Test("titles that moved to other ids meet the pot from before under them, and count once")
    func theTitlesMoved() async throws {
        let service = Service()
        let phone = try Phone(service, id: "A")
        await phone.listen(100, "sub:song:old")
        let new = try Phone.from(try await phone.backup(), service, id: "B")
        let moved: (String) -> String = { $0 == "sub:song:old" ? "sub:song:new" : $0 }
        new.store.titleNow = moved
        #expect(await new.store.rekeyItems(moved) != nil, "the precondition: the move ran")
        await new.listen(5, "sub:song:new")
        new.store.cloudChanged()
        #expect(new.store.seconds(forItemId: "sub:song:new") == 105 && new.store.seconds(forItemId: "sub:song:old") == 0,
                "new \(new.store.seconds(forItemId: "sub:song:new")), old \(new.store.seconds(forItemId: "sub:song:old"))")
    }

    @Test("while the carrier has little room for the own pot, the pot from before goes out once and whole, not at every pause")
    func aCarrierWithLittleRoom() async throws {
        let service = Service()
        service.hasRoomLimit = true
        syncs(false)
        let phone = try Phone(service, id: "A")
        await phone.listen(100)
        await phone.listen(40, "radio:rb:restore")
        let backup = try await phone.backup()
        syncs(true)
        let new = try Phone.from(backup, service, id: "B")
        for _ in 0..<3 { await new.listen(1) }
        #expect(service.writes.filter { $0.id == "A" }.map(\.seconds) == [140])
        #expect(service.pots["-"]?["A"]?.secondsPerItem == [Self.title: 100, "radio:rb:restore": 40], "nobody sends the rest later")
        #expect(new.total == 143 && new.store.seconds(forItemId: Self.title) == 103, "total \(new.total)")
    }

    @Test("a start that ends before the id could be read: what was heard in it is the new phone's, and the old phone keeps its id")
    func theIdStaysAwayOverAStart() async throws {
        let service = Service()
        let (phone, backup) = try await old(service)
        phone.store.cloudChanged()
        let locked = try Phone.from(backup, service, id: nil)
        await locked.listen(5)
        let new = try Phone(service, id: "B", folder: locked.folder)
        await new.listen(1)
        #expect(service.pots["-"]?["A"]?.secondsPerDay.values.reduce(0, +) == 100, "the old pot holds what the new phone heard")
        phone.store.cloudChanged()
        #expect(!phone.who.left, "the old phone gives its id up")
        await phone.listen(10)
        #expect(new.total == 116 && phone.total == 116 && service.seconds() == 116,
                "new \(new.total), old \(phone.total), pots \(service.seconds())")
    }

    @Test("the old phone holds titles the new one has moved, and sent less than the backup: its pot stays its own, and so does its id")
    func theOldPhoneKeepsItsId() async throws {
        let service = Service()
        let phone = try Phone(service, id: "A")
        await phone.listen(90, "sub:song:old")
        syncs(false)
        await phone.listen(10, "sub:song:old")
        let new = try Phone.from(try await phone.backup(), service, id: "B")
        let moved: (String) -> String = { $0 == "sub:song:old" ? "sub:song:new" : $0 }
        new.store.titleNow = moved
        #expect(await new.store.rekeyItems(moved) != nil, "the precondition: the move ran")
        syncs(true)
        phone.store.cloudChanged()
        let before = service.writes.count
        new.store.start()
        await new.listen(5, "sub:song:new")
        #expect(new.total == 105, "the time never sent is missing: \(new.total)")
        phone.store.cloudChanged()
        #expect(!phone.who.left, "the old phone takes its own pot for another device's")
        #expect(!service.writes[before...].contains { $0.id == "A" }, "a pot that stands was written over")
        await phone.listen(1, "sub:song:old")
        #expect(service.seconds() == 106 && new.total == 106, "pots \(service.seconds()), new \(new.total)")
    }
}
#endif
