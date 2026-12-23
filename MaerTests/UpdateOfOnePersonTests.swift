// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Synchronization
import Testing
@testable import Maer

/// One person with one account, whose entries were made before entries named
/// their account. What waits is theirs: nothing is laid away, nothing asks
/// for a proof. The stores stand as the version before wrote them: a row of
/// the queue names its server and no account (none at all for an episode of
/// the server), a kept place is place, moment and duration, and the place
/// noted as sent is the player's alone, for the queue never noted one.
extension SignOutSuites {
@MainActor
@Suite("Update of a person with one account", .serialized, .ownStores)
struct UpdateOfOnePersonTests {
    private typealias SignIn = SyncQueueSignInTests
    private static let server = "https://abs.example"

    /// The settings of a device signed in at `server`. `noted`: the user's id
    /// was asked for already.
    private static func signedIn(noted: Bool = true, at server: String = server) {
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(noted ? SignIn.anna : nil, for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.set(RestoreAsksFirstTests.ago(600), for: AppStorageKeys.absServerSwitchedAt)
    }

    /// A row as the queue stored it.
    private static func row(_ place: Double, server: String?, finished: Bool = false) throws -> SyncQueue.PendingUpdate {
        let named = server.map { #","server":"\#($0)""# } ?? ""
        let text = #"{"currentTime":\#(place),"duration":10000,"isFinished":\#(finished),"queuedAt":\#(RestoreAsksFirstTests.ago(10))\#(named)}"#
        return try JSONDecoder().decode(SyncQueue.PendingUpdate.self, from: Data(text.utf8))
    }

    /// The first start after the update; answers its queue with `rows`.
    private static func firstStart(_ rows: [String: SyncQueue.PendingUpdate]) -> (queue: SyncQueue, storage: SyncQueueSwitchTests.Storage) {
        let storage = SyncQueueSwitchTests.Storage()
        storage.dict = rows
        let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: queue)
        return (queue, storage)
    }

    private static func pass(_ queue: SyncQueue, _ api: any ProgressSyncAPI) async {
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
    }

    /// How the book was heard before the update.
    nonisolated enum Heard: CaseIterable, Sendable {
        /// Sent at 1000, then by the queue at 5000, which noted nothing, and
        /// on without a network to 9000.
        case onAfterTheQueueSent
        /// Never while the server was in reach.
        case onlyOnTheRoad
        /// Sent at 1000, then by the queue at 5000; nothing since.
        case sentByTheQueue

        var sent: Double? { self == .onlyOnTheRoad ? nil : 1000 }
        var kept: Double { self == .sentByTheQueue ? 5000 : 9000 }
        var atTheServer: Double? { self == .onlyOnTheRoad ? nil : 5000 }
    }

    private static func keep(_ heard: Heard) -> String {
        let id = "li_\(UUID().uuidString)"
        ListeningStore.record(id, position: heard.kept, duration: 10000, atMs: RestoreAsksFirstTests.ago(10))
        if let sent = heard.sent { ListeningStore.noteFlushed(id, position: sent, atMs: RestoreAsksFirstTests.ago(300), epoch: nil) }
        return id
    }

    @Test("a book heard on the road before the update keeps its place without a network, and what was not sent goes out once there is one",
          arguments: Heard.allCases)
    func thePlaceStaysAndGoesOut(_ heard: Heard) async throws {
        Self.signedIn()
        let id = Self.keep(heard)
        let waits = heard != .sentByTheQueue
        let (queue, storage) = Self.firstStart(waits ? [id: try Self.row(heard.kept, server: Self.server)] : [:])
        #expect(ListeningStore.position(id) == heard.kept && queue.hasPendingUpdate(itemId: id) == waits, "without a network the book begins elsewhere")

        let api = SignIn.Knowing(id, at: heard.atTheServer)
        HeldStands(defaults: AppStorageKeys.store).judgeOld(answer: api.answer)
        await Self.pass(queue, api)
        #expect(api.written == (waits ? [id] : []), "the place heard on the road does not reach the server")
        #expect(ListeningStore.position(id) == heard.kept, "the server's answer took the place away")
        #expect(storage.dict.isEmpty && HeldStands(defaults: AppStorageKeys.store).entries.isEmpty, "a place of the person is laid away")
    }

    @Test("a book marked finished without a network before the update is finished at the server after it")
    func theFinishGoesOut() async throws {
        Self.signedIn()
        let id = "li_\(UUID().uuidString)"
        let (queue, storage) = Self.firstStart([id: try Self.row(10000, server: Self.server, finished: true)])
        let api = SignIn.Knowing(id, at: 5000)
        await Self.pass(queue, api)
        #expect(api.written == [id] && storage.dict.isEmpty)
    }

    /// The version before noted a move from http to https, and any new
    /// address, as another server.
    @Test("a change of the server's address before the update is no change of person: rows, places and bookmarks made before it stay the person's",
          arguments: ["http://abs.example", "https://home.example"])
    func anotherAddressIsNobodyElse(before: String) async throws {
        Self.signedIn()
        AppStorageKeys.set(RestoreAsksFirstTests.ago(5), for: AppStorageKeys.absServerSwitchedAt)
        AppStorageKeys.set(true, for: AppStorageKeys.absMoreThanOneServer)
        let id = Self.keep(.onAfterTheQueueSent)
        AppStorageKeys.heardLastItemIdValue = id
        AppStorageKeys.lastPlayedItemIdValue = id
        let sameServer = before.hasPrefix("http:")
        let made = BookmarkQueue.Operation.create(itemId: id, time: 40, title: "a", server: before)
        AppStorageKeys.set(try JSONEncoder().encode([made]), for: AppStorageKeys.pendingBookmarkOps)
        let (queue, storage) = Self.firstStart([id: try Self.row(9000, server: before)])
        let api = SignIn.Knowing(id, at: 5000)
        await Self.pass(queue, api)
        #expect(ListeningStore.position(id) == 9000, "the place from before the new address is laid away")
        #expect(AppStorageKeys.heardLastItemIdValue == id && AppStorageKeys.lastPlayedItemIdValue == id, "the last titles are gone")
        // A row and a bookmark of another host wait for it, as before the update.
        #expect(api.written == (sameServer ? [id] : []) && storage.dict.isEmpty == sameServer)
        let (marks, source) = (BookmarkQueue(store: AppStorageKeys.store), BookmarkQueueTests.HookProvider())
        await marks.flush(provider: source)
        #expect(source.created == (sameServer ? [40] : []), "a bookmark made under http waits for ever, or went to another host")
        #expect(marks.pendingOps().isEmpty == sameServer)
    }

    @Test("a first start without a network, and nobody ever asked who is signed in: the place is usable, nothing goes out until the server has said who that is",
          .ownWidgetFiles, arguments: [true, false])
    func nobodyAskedYet(namesAUser: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answers(""))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil)
        let id = Self.keep(.onAfterTheQueueSent)
        device.storage.dict = [id: try Self.row(9000, server: ABSServerScope.identity(of: server.url().absoluteString))]
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        await device.auth.learnUser()
        #expect(ListeningStore.position(id) == 9000 && device.queue.hasPendingUpdate(itemId: id))
        #expect(await device.sent().isEmpty, "a row went out before anybody knew whose access it is")

        server.reply(SignIn.answers(namesAUser ? SignIn.anna : nil))
        await device.auth.learnUser()
        #expect(await device.sent() == [id], "the person is known, or the server names nobody, and the row waits for good")
        #expect(ListeningStore.position(id) == 9000)
    }

    @Test("a first start before the device was unlocked judges nothing: the place is usable, and once the access reads the row goes out")
    func beforeTheFirstUnlock() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil)
        let id = Self.keep(.onlyOnTheRoad)
        device.storage.dict = [id: try Self.row(9000, server: ABSServerScope.identity(of: server.url().absoluteString))]
        var calls = try #require(OwnStores.current).keychain.calls
        calls.copy = { _ in (errSecInteractionNotAllowed, nil) }
        await KeychainCalls.$own.withValue(calls) {
            let locked = AuthViewModel(syncQueue: device.queue)
            #expect(locked.accessUnknown, "the precondition: the access does not read")
            HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
            await locked.learnUser()
            #expect(await device.sent().isEmpty)
        }
        #expect(ListeningStore.position(id) == 9000)
        await device.auth.learnUser()
        #expect(await device.sent() == [id])
        #expect(ListeningStore.position(id) == 9000)
    }

    @Test("somebody else signs in before anybody was asked: what waits is of the one the access before names, an episode of the server too, and comes back with them",
          .ownWidgetFiles)
    func somebodyElseComesFirst() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answersTheNewAccess(SignIn.ben))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil, access: SignIn.access(of: SignIn.anna, name: "anna"))
        let id = Self.keep(.onAfterTheQueueSent)
        let episode = "abspod:show:one"
        device.storage.dict = [id: try Self.row(9000, server: ABSServerScope.identity(of: server.url().absoluteString)),
                               episode: try Self.row(300, server: nil)]
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        try await device.signIn(at: server)
        #expect(await device.sent().isEmpty, "a row of the person before went into the next one's account")
        #expect(ListeningStore.position(id) == nil && device.queue.allPending().isEmpty)

        server.reply(SignIn.answers(SignIn.anna))
        try await device.signIn(at: server)
        #expect(await device.sent().sorted() == [episode, id].sorted(), "what waited for its person is lost")
        #expect(ListeningStore.position(id) == 9000)
    }

    @Test("nobody was signed in at the first start and nobody knows who was before: the places are usable for the next one, nothing that waits goes out by itself, what they hear on does",
          .ownWidgetFiles)
    func nobodyWasSignedIn() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(SignIn.answers(SignIn.anna))
        defer { server.stop() }
        let device = SignIn.Device(at: server, user: nil)
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        let id = Self.keep(.onAfterTheQueueSent)
        let address = ABSServerScope.identity(of: server.url().absoluteString)
        device.storage.dict = [id: try Self.row(9000, server: address)]
        let made = BookmarkQueue.Operation.create(itemId: id, time: 40, title: "a", server: address)
        AppStorageKeys.set(try JSONEncoder().encode([made]), for: AppStorageKeys.pendingBookmarkOps)
        let (marks, source) = (BookmarkQueue(store: AppStorageKeys.store), BookmarkQueueTests.HookProvider())
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        marks.nameOwn()

        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == 9000, "the place is gone from the device")
        #expect(await device.sent().isEmpty, "a row of nobody known went into an account")
        marks.rejoin(changes: device.queue.leftAccounts.changes(.same))
        await marks.flush(provider: source)
        #expect(source.created.isEmpty && marks.pendingOps().count == 1, "a bookmark of nobody known went into an account, or is lost")
        #expect(device.queue.sendableCount { _ in true } == 1, "something waits unseen")
        await device.queue.enqueue(itemId: id, currentTime: 9100, duration: 10000, isFinished: false, account: AccountStamp.now(.audiobookshelf))
        #expect(await device.sent() == [id], "what was heard since is held back")
    }

    @Test("the access had ended before the update: an episode of the server that waits does not go to the next person")
    func anEpisodeWithAnEndedAccess() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(SignIn.answersTheNewAccess(SignIn.ben))
        let second = try await LoopbackServer.start(SignIn.answers(SignIn.ben))
        defer { first.stop(); second.stop() }
        let device = SignIn.Device(at: first, user: SignIn.anna)
        let episode = "abspod:show:one"
        device.storage.dict = [episode: try Self.row(300, server: nil)]
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        #expect(device.storage.dict[episode]?.account?.user == SignIn.anna, "the first start does not name it")
        // By way of another address: no note there says whose it is.
        try await device.signIn(at: second)
        #expect(await device.sent().isEmpty && device.queue.pendingUpdate(itemId: episode) == nil)
        try await device.signIn(at: first)
        #expect(await device.sent().isEmpty)
    }

    @Test("an old bookmark is of the one signed in at the first start, not of whoever reads it first", arguments: [true, false])
    func anOldBookmarkIsNamedAtTheFirstStart(noted: Bool) async throws {
        Self.signedIn(noted: noted)
        let made = BookmarkQueue.Operation.create(itemId: "li_waiting", time: 40, title: "a", server: Self.server)
        AppStorageKeys.set(try JSONEncoder().encode([made]), for: AppStorageKeys.pendingBookmarkOps)
        let marks = BookmarkQueue(store: AppStorageKeys.store)
        marks.nameOwn()
        AppStorageKeys.noteABSAccountChange(at: Self.server)
        AppStorageKeys.set(SignIn.ben, for: AppStorageKeys.absSignedInUser)
        let source = BookmarkQueueTests.HookProvider()
        await marks.flush(provider: source)
        #expect(source.created.isEmpty, "a bookmark went into another account")
    }

    /// `another`: a person noted at the server before the update.
    @Test("a bookmark whose name is empty is nobody's, and one without an account waits where another person was noted before; that one is counted",
          arguments: [("", false, false), ("", true, false), ("https://abs.example", false, true), ("https://abs.example", true, false)])
    func aBookmarkOfNobodyWaits(name: String, another: Bool, goes: Bool) async throws {
        Self.signedIn()
        if another { SignIn.noteAChange(at: Self.server) }
        _ = Self.firstStart([:])
        let made = BookmarkQueue.Operation.create(itemId: "li_waiting", time: 40, title: "a", server: name)
        AppStorageKeys.set(try JSONEncoder().encode([made]), for: AppStorageKeys.pendingBookmarkOps)
        let (marks, source) = (BookmarkQueue(store: AppStorageKeys.store), BookmarkQueueTests.HookProvider())
        await marks.flush(provider: source)
        #expect(source.created == (goes ? [40] : []))
        #expect(marks.pendingOps().count == (goes ? 0 : 1), "a bookmark that waits is lost")
        #expect(marks.unplacedCount(changes: [], open: false) == (name.isEmpty || goes ? 0 : 1))
    }

    // MARK: A change of person the version before noted

    /// Sent at 1000, kept at 9000, waiting at 8000: each proves the rest
    /// where the server knows it.
    @Test("another person was noted at the server before the update: a place goes out only where the server knows the one sent, the one kept or the one that waits; else it stays here unsent",
          arguments: [1000, 9000, 8000, 5000, nil] as [Double?], [false, true])
    func anOldPlaceNeedsAProofAfterAChange(known: Double?, episode: Bool) async throws {
        Self.signedIn()
        SignIn.noteAChange(at: Self.server)
        let id = episode ? "abspod:show:one" : Self.keep(.onAfterTheQueueSent)
        let (queue, storage) = Self.firstStart([id: try Self.row(8000, server: episode ? nil : Self.server)])
        #expect(queue.hasPendingUpdate(itemId: id), "without an answer the title begins at 0")
        #expect(episode || ListeningStore.position(id) == 9000)

        let api = SignIn.Knowing(id, at: known)
        await Self.pass(queue, api)
        // An episode carries only the place that waits.
        let proven = episode ? known == 8000 : known.map { [1000.0, 9000, 8000].contains($0) } ?? false
        // At 9000 the server is further than what waits: nothing to send.
        #expect(api.written == (proven && known != 9000 ? [id] : []))
        #expect((storage.dict[id] == nil) == proven, "a row without a proof is gone, or one with it waits")
        #expect(queue.hasPendingUpdate(itemId: id) == false)
        #expect(episode || (ListeningStore.position(id) == 9000) == proven)
        await Self.pass(queue, api)
        #expect(api.written.count == (proven && known != 9000 ? 1 : 0), "a later pass sends it without a proof")

        // Heard since by the one signed in.
        await queue.enqueue(itemId: id, currentTime: 9500, duration: 10000, isFinished: false)
        await Self.pass(queue, api)
        #expect(api.written.last == id, "what was heard since is held back")
    }

    /// How often a table was read.
    private final class Asked: Sendable { let count = Mutex(0) }

    @Test("after such a change a table that reads only later, or at the second try of the look itself, is looked at in the same run", arguments: [false, true])
    func aTableThatReadsLateIsLookedAt(atTheSecondRead: Bool) {
        let (defaults, table, asked) = (AppStorageKeys.store, SignIn.LateTable(), Asked())
        Self.signedIn()
        SignIn.noteAChange(at: Self.server)
        defaults.set(true, forKey: ListeningStore.movedKey)
        let id = "li_\(UUID().uuidString)"
        let kept: [Double] = [9000, RestoreAsksFirstTests.ago(10), 10000]
        ListeningStore.installTable(for: defaults) {
            let time = asked.count.withLock { count in
                count += 1
                return count
            }
            guard table.reads.withLock({ $0 }) || (atTheSecondRead && time > 1) else { throw URLError(.cannotOpenFile) }
            return ListeningStore.Stock(backups: [id: kept])
        }
        _ = Self.firstStart([:])
        table.reads.withLock { $0 = true }
        #expect(ListeningStore.readAgainAfterFailure(in: defaults) != atTheSecondRead, "the precondition: which read succeeds")
        HeldStands(defaults: defaults).judgeOld(where: { $0 == id }) { _ in 5000 }
        #expect(ListeningStore.position(id) == nil, "a place nobody can place is read as the person's until the next start")
    }

    /// The register names the server of the last full load, which may be the
    /// address the person left.
    @Test("a place from before the update of a book known at the address its person left goes with them, one of any other server waits there",
          arguments: [("https://before.example", true), ("https://other.example", false)])
    func aPlaceOfTheAddressBefore(owner: String, isTheirs: Bool) {
        let (defaults, user) = (AppStorageKeys.store, "0b7f6a52-3c1d-4e8f-9a2b-5d6c7e8f9a0b")
        AppStorageKeys.set(Self.server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
        let id = Self.keep(.onlyOnTheRoad)
        _ = Self.firstStart([:])
        AddressMoves(defaults: defaults).note(from: "https://before.example", to: Self.server, user: user, atMs: RestoreAsksFirstTests.ago(1))
        HeldStands(defaults: defaults).layOldOfOtherServers(than: Self.server) { _ in owner }
        #expect((ListeningStore.position(id) == 9000) == isTheirs)
        #expect(HeldStands(defaults: defaults).entries.isEmpty == isTheirs, "a place of the person is laid down for nobody")
    }

    // MARK: The music servers

    /// An older build left the place of the other server in the stock.
    @Test("a place comes back to a Subsonic server while the stock holds another server's under the same id: it waits, neither is shown as the other or written over",
          arguments: [5.0, 30])
    func twoSubsonicServersShareAnId(otherHeard ago: Double) throws {
        func use(_ server: String, _ user: String) {
            AppStorageKeys.set(server, for: AppStorageKeys.subsonicServerURL)
            AppStorageKeys.set(user, for: AppStorageKeys.subsonicUsername)
        }
        let (one, other, id) = ("https://one.example", "https://other.example", "sub:album:\(UUID().uuidString)")
        let held = HeldStands(defaults: AppStorageKeys.store)
        func leave() throws {
            let account = try #require(AccountStamp.now(.subsonic))
            held.takeLastTitles(from: account, playing: nil, owns: ItemNamespace.isSubsonic)
            held.take(from: account, playing: nil, owns: ItemNamespace.isSubsonic)
        }
        func comeBack() {
            held.settleLastTitles()
            held.settle()
        }
        use(one, "anna")
        ListeningStore.record(id, position: 50, duration: 60, atMs: RestoreAsksFirstTests.ago(20))
        try leave()
        use(other, "ben")
        ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(ago))
        use(one, "anna")
        comeBack()
        #expect(ListeningStore.position(id) == nil, "a place goes over another server's, or is shown as this one's")
        use(other, "ben")
        #expect(ListeningStore.position(id) == 12, "the other server's place is written over")
        try leave()
        use(one, "anna")
        comeBack()
        #expect(ListeningStore.position(id) == 50, "the place that waited is lost")
    }

    @Test("Jellyfin and Subsonic under another scheme, the default port or with a slash: the places stay", arguments: ["jellyfin", "subsonic"],
          ["http://music.example", "https://music.example/", "https://music.example:443", "https://MUSIC.example"])
    func anotherSpellingOfAMusicServer(kind: String, typed: String) {
        let id = (kind == "subsonic" ? "sub:album:" : "jf:album:") + UUID().uuidString
        let stored = "https://music.example"
        if kind == "subsonic" {
            AppStorageKeys.set(stored, for: AppStorageKeys.subsonicServerURL)
            AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
        } else {
            AppStorageKeys.set(stored, for: AppStorageKeys.jellyfinServerURL)
            AppStorageKeys.set("anna", for: AppStorageKeys.jellyfinUsername)
        }
        ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        let left = kind == "subsonic" ? SubsonicProvider.forgetAccessOnSwitch(to: typed, user: "anna")
            : JellyfinProvider.forgetAccessOnSwitch(to: typed, user: "anna")
        #expect(!left)
        #expect(ListeningStore.position(id) == 31, "another spelling of the address counts as another server")
    }

    @Test("a place of one Subsonic server is not held for the account of another, and one that comes back is shown there again")
    func aPlaceIsOfItsSubsonicServer() throws {
        func use(_ server: String, _ user: String) {
            AppStorageKeys.set(server, for: AppStorageKeys.subsonicServerURL)
            AppStorageKeys.set(user, for: AppStorageKeys.subsonicUsername)
        }
        let (one, other, defaults) = ("https://one.example", "https://other.example", AppStorageKeys.store)
        let (ofOne, ofBoth) = ("sub:album:\(UUID().uuidString)", "sub:album:\(UUID().uuidString)")
        let held = HeldStands(defaults: defaults)
        func leave() throws {
            let account = try #require(AccountStamp.now(.subsonic))
            held.takeLastTitles(from: account, playing: nil, owns: ItemNamespace.isSubsonic)
            held.take(from: account, playing: nil, owns: ItemNamespace.isSubsonic)
        }
        use(one, "anna")
        ListeningStore.record(ofOne, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(20))
        use(other, "anna")
        ListeningStore.record(ofBoth, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        try leave()
        #expect(ListeningStore.position(ofBoth) == nil)
        #expect(!held.entries.contains { $0.stands.backups[ofOne] != nil }, "a place of the first server is held for the account of the other")
        use(one, "anna")
        #expect(ListeningStore.position(ofOne) == 31)
        // The first server has another title under the same id.
        ListeningStore.record(ofBoth, position: 50, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        try leave()
        use(other, "anna")
        held.settleLastTitles()
        held.settle()
        #expect(ListeningStore.position(ofBoth) == 12)
        #expect(!MusicServerStampBook.isElsewhere(ofBoth, kind: .stand), "the place that came back counts as another server's")
    }
}
}
#endif
