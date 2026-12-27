// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The positions of an earlier sign-in at this server that nobody can tell
/// whose they are: counted, and sent or removed by the person signed in.
@MainActor
@Suite(.ownStores)
struct UnplacedStandsTests {
    private static let server = "https://abs.example"

    /// Knows the places given, and what was written.
    private final class API: ProgressSyncAPI {
        var answer: [String: BookProgress] = [:]
        private(set) var written: [String: Double] = [:]
        func fetchAllProgress() async throws -> [String: BookProgress] { answer }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            written[itemId] = currentTime
        }
    }

    /// Ben is signed in, with a queue of the case's own.
    private struct Device {
        let ben = UUID().uuidString.lowercased(), anna = UUID().uuidString.lowercased()
        let book = "li_\(UUID().uuidString)", moment = RestoreAsksFirstTests.ago(600)
        let storage = SyncQueueSwitchTests.Storage()
        let queue: SyncQueue

        init() {
            queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
            AppStorageKeys.set(UnplacedStandsTests.server, for: AppStorageKeys.absSignedInServer)
            signIn(ben)
        }

        func signIn(_ user: String) { AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser) }
        var held: HeldStands { HeldStands(defaults: AppStorageKeys.store) }
        func stamp(_ user: String?, at server: String = UnplacedStandsTests.server) -> AccountStamp {
            AccountStamp(service: .audiobookshelf, server: server, user: user)
        }
        func waiting(_ place: Double, of user: String?) -> SyncQueue.PendingUpdate {
            .init(currentTime: place, duration: 10_000, isFinished: false, queuedAt: moment, server: UnplacedStandsTests.server, account: stamp(user))
        }
        /// `book` lies there at 900 s, never sent, for `account`.
        func hold(for account: AccountStamp) throws {
            let entry = HeldStands.Entry(account: account, playing: nil, stands: .init(backups: [book: [900, moment, 10_000]]))
            try #require(held.save(held.entries + [entry]))
        }
        /// What the page counted of `ids`, all of one moment.
        func seen(_ ids: [String]) throws -> UnplacedStands {
            UnplacedStands(account: try #require(AccountStamp.now(.audiobookshelf)), moments: Dictionary(uniqueKeysWithValues: ids.map { ($0, moment) }))
        }
        func pass(_ api: API) async { await queue.flush { _ in ProgressTarget(key: "main", client: api) } }
    }

    @Test("a kept position and one that waited to be sent count, each title once; what was sent does not")
    func theyAreCounted() throws {
        let device = Device()
        let (waited, sent) = ("li_\(UUID().uuidString)", "li_\(UUID().uuidString)")
        var entry = HeldStands.Entry(account: device.stamp(nil), playing: nil,
                                     stands: .init(backups: [device.book: [900, device.moment, 10_000], sent: [50, device.moment, 10_000]],
                                                   flushed: [sent: [50, device.moment]]))
        entry.waiting = [device.book: device.waiting(900, of: nil)]
        try #require(device.held.save([entry]))
        device.storage.dict = [waited: device.waiting(300, of: nil)]
        let expected = try device.seen([device.book, waited])
        #expect(device.queue.unplaced() == expected)
    }

    nonisolated enum Whose: CaseIterable, Sendable { case annas, ofAnotherServer, ofAQuestionStillOpen }

    @Test("a position whose person is known, one of another server, and one while the server did not say who signed in are not offered",
          arguments: Whose.allCases)
    func theOthersAreNotOffered(_ whose: Whose) throws {
        let device = Device()
        try device.hold(for: whose == .annas ? device.stamp(device.anna) : device.stamp(nil, at: whose == .ofAnotherServer ? "https://other.example" : Self.server))
        if whose == .ofAQuestionStillOpen { AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered) }
        #expect(device.queue.unplaced() == nil)
    }

    @Test("sent, they reach the account signed in, begin their titles here and wait no more", arguments: [false, true])
    func theyAreSent(waitsInTheQueue: Bool) async throws {
        let device = Device()
        if waitsInTheQueue { device.storage.dict = [device.book: device.waiting(900, of: nil)] } else { try device.hold(for: device.stamp(nil)) }
        await device.queue.sendUnplaced(try device.seen([device.book]))
        let api = API()
        await device.pass(api)
        #expect(api.written == [device.book: 900], "written: \(api.written)")
        #expect(device.held.entries.isEmpty && device.storage.dict.isEmpty, "something still waits")
        if !waitsInTheQueue { #expect(ListeningStore.position(device.book) == 900) }
    }

    @Test("a later position of the account stays, at the server and on the device, also one further back", arguments: [false, true])
    func aLaterOneStays(onTheDevice: Bool) async throws {
        let device = Device()
        try device.hold(for: device.stamp(nil))
        let api = API()
        let later = RestoreAsksFirstTests.ago(60)
        if onTheDevice {
            ListeningStore.record(device.book, position: 200, duration: 10_000, atMs: later)
        } else {
            api.answer = [device.book: BookProgress(fraction: 0.02, isFinished: false, lastUpdate: later, currentTime: 200)]
        }
        await device.queue.sendUnplaced(try device.seen([device.book]))
        await device.pass(api)
        #expect(api.written.isEmpty, "the older position went over the later one: \(api.written)")
        if onTheDevice { #expect(ListeningStore.position(device.book) == 200) }
        #expect(device.held.entries.isEmpty && device.storage.dict.isEmpty, "something still waits")
    }

    @Test("somebody else signed in since they were counted: nothing is sent and nothing removed", arguments: [false, true])
    func anotherPersonMeanwhile(removes: Bool) async throws {
        let device = Device()
        try device.hold(for: device.stamp(nil))
        let (seen, before) = (try device.seen([device.book]), device.held.entries)
        device.signIn(device.anna)
        if removes { await device.queue.removeUnplaced(seen) } else { await device.queue.sendUnplaced(seen) }
        #expect(device.held.entries == before && device.storage.dict.isEmpty && ListeningStore.position(device.book) == nil)
    }

    @Test("somebody else signs in while the sending waits for the disk: they get no position")
    func anotherPersonDuringTheWait() async throws {
        let device = Device()
        try device.hold(for: device.stamp(nil))
        device.storage.onAwait = { device.signIn(device.anna) }
        await device.queue.sendUnplaced(try device.seen([device.book]))
        let api = API()
        await device.pass(api)
        #expect(ListeningStore.position(device.book) == nil, "the next person's title begins there")
        #expect(api.written.isEmpty, "it went into the next person's account")
        #expect(!device.held.entries.isEmpty, "the position is lost")
    }

    @Test("removed, exactly what was counted goes: a later position and those of a person who is known stay")
    func onlyWhatWasCountedGoes() async throws {
        let device = Device()
        let (row, later) = ("li_\(UUID().uuidString)", "li_\(UUID().uuidString)")
        try device.hold(for: device.stamp(nil))
        try device.hold(for: device.stamp(device.anna))
        device.storage.dict = [row: device.waiting(300, of: nil)]
        let after = HeldStands.Entry(account: device.stamp(nil), playing: nil, stands: .init(backups: [later: [70, device.moment + 1, 10_000]]))
        try #require(device.held.save(device.held.entries + [after]))
        await device.queue.removeUnplaced(try device.seen([device.book, row, later]))
        #expect(device.storage.dict.isEmpty, "the one in the queue stayed")
        let left = device.held.entries.map { Set($0.stands.backups.keys) }
        #expect(left == [[device.book], [later]], "there are left: \(left)")
        #expect(device.held.entries.first?.account.user == device.anna)
        let api = API()
        await device.pass(api)
        #expect(api.written.isEmpty && ListeningStore.position(device.book) == nil)
    }
}
#endif
