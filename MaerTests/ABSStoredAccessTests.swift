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

/// Address, access and renewal token of an Audiobookshelf sign-in belong
/// together at every start, wherever the app ended before and whatever an
/// older build wrote. The values are made for each case.
extension SignOutSuites {
@MainActor
@Suite("The stored access of Audiobookshelf", .serialized, .ownStores)
struct ABSStoredAccessTests {
    /// The end of the app after a number of writes: every later one answers
    /// as done and reaches nothing. What the keychain holds then is what the
    /// next start finds.
    nonisolated final class Ending: Sendable {
        private let left: Mutex<Int>
        private let ended = Mutex(false)
        private let atTheEnd: @Sendable () -> Void

        /// `atTheEnd` runs once, in the first write that reaches nothing.
        init(after writes: Int, atTheEnd: @escaping @Sendable () -> Void = {}) {
            left = Mutex(writes)
            self.atTheEnd = atTheEnd
        }

        /// Whether a write came after the end.
        var hasEnded: Bool { ended.withLock { $0 } }

        private func write(_ call: () -> OSStatus) -> OSStatus {
            guard left.withLock({ $0 > 0 }) else {
                let isFirst = ended.withLock { ended in
                    defer { ended = true }
                    return !ended
                }
                if isFirst { atTheEnd() }
                return errSecSuccess
            }
            let status = call()
            if status == errSecSuccess { left.withLock { $0 -= 1 } }
            return status
        }

        /// The keychain of the case until the end.
        func calls(over before: KeychainCalls) -> KeychainCalls {
            var calls = before
            calls.add = { attributes in self.write { before.add(attributes) } }
            calls.update = { query, changes in self.write { before.update(query, changes) } }
            // One that finds nothing to delete is no write.
            calls.delete = { query in
                before.copy(query).0 == errSecItemNotFound ? errSecItemNotFound : self.write { before.delete(query) }
            }
            return calls
        }
    }

    /// One sign-in as the keychain of the app holds it.
    struct SignIn {
        var address: String
        var access = Secret("access-\(UUID().uuidString)")
        var renewal: Secret?

        /// The three places every build knows, the renewal token only the
        /// later ones.
        func store() {
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            KeychainStore.save(access.reveal(), forKey: KeychainKey.apiToken)
            if let renewal { KeychainStore.save(renewal.reveal(), forKey: KeychainKey.apiRefreshToken) }
        }

        @MainActor
        func stands(in auth: AuthViewModel) -> Bool {
            auth.isLoggedIn && !ServerAddressSwitch.isSwitch(from: address, to: auth.apiClient.baseURL.absoluteString)
                && auth.apiClient.token == access && auth.apiClient.renewal == renewal
        }
    }

    private static func freshRenewal() -> Secret { Secret("renewal-\(UUID().uuidString)") }

    private func model() -> AuthViewModel {
        AuthViewModel(syncQueue: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
    }

    private func signIn(_ auth: AuthViewModel, at server: ABSLoopback) async {
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "listener"
        auth.password = UUID().uuidString
        await auth.connect()
    }

    /// A server that hands out `access` and `renewal`, and that sign-in.
    private func startedServer() async throws -> (server: ABSLoopback, gives: SignIn) {
        let (access, renewal) = ("access-\(UUID().uuidString)", Self.freshRenewal())
        let server = try await ABSLoopback.start(login: .acceptExpiring(access: access, renewal: renewal.reveal()), libraries: .accept)
        return (server, SignIn(address: server.address, access: Secret(access), renewal: renewal))
    }

    // MARK: The end of the app

    @Test("wherever the app ends in a sign-in to another server, the next start holds one of the two sign-ins whole: address, access and renewal token",
          arguments: 0...9, [true, false])
    func anEndInASignIn(writes: Int, signedInBefore: Bool) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let former = SignIn(address: "https://abs.a.example", renewal: Self.freshRenewal())
        if signedInBefore { former.store() }
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        let auth = model()
        try #require(auth.isLoggedIn == signedInBefore, "the precondition")
        let ending = Ending(after: writes)
        await KeychainCalls.$own.withValue(ending.calls(over: .current)) { await signIn(auth, at: server) }

        let next = model()
        let isWhole = fresh.stands(in: next) || (signedInBefore ? former.stands(in: next) : !next.isLoggedIn)
        #expect(isWhole, "after \(writes) writes the start mixes two sign-ins, at \(next.apiClient.baseURL.host() ?? "-")")
        if !ending.hasEnded { #expect(fresh.stands(in: next), "the sign-in that went through is not the one that stands") }
        #expect(writes < 9 || !ending.hasEnded, "the sign-in writes more often than this case ends it")
        // Whatever the first start put right stays so.
        #expect(fresh.stands(in: model()) == fresh.stands(in: next))
    }

    /// The settings and the queue as they stood when the app ended. The
    /// sign-in of the case runs on after it, and what it notes then goes.
    @MainActor
    private final class Moment {
        private let suite: String
        private let storage: SyncQueueSwitchTests.Storage
        private var settings: [String: Any]?
        private var waiting: [String: SyncQueue.PendingUpdate] = [:]

        init(suite: String, storage: SyncQueueSwitchTests.Storage) {
            self.suite = suite
            self.storage = storage
        }

        private var domain: [String: Any] { AppStorageKeys.store.persistentDomain(forName: suite) ?? [:] }

        func take() {
            settings = domain
            waiting = storage.dict
        }

        func putBack() throws {
            let settings = try #require(settings, "the app did not end")
            for key in domain.keys where settings[key] == nil { AppStorageKeys.store.removeObject(forKey: key) }
            for (key, value) in settings { AppStorageKeys.store.set(value, forKey: key) }
            storage.dict = waiting
        }
    }

    @Test("the app ends after the access of another person is stored, before their sign-in stands: the one before is back, and the stand and the mark that waited are theirs and go on",
          arguments: [true, false])
    func whatWaitedGoesOnAfterAnEnd(atAnotherServer: Bool) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (anna, ben) = (SyncQueueSignInTests.answers(SyncQueueSignInTests.anna), SyncQueueSignInTests.answers(SyncQueueSignInTests.ben))
        let home = try await LoopbackServer.start { $0.header("Authorization") == "Bearer token-of-before" ? anna($0) : ben($0) }
        defer { home.stop() }
        let other = try await LoopbackServer.start(ben)
        defer { other.stop() }
        let device = SyncQueueSignInTests.Device(at: home, user: SyncQueueSignInTests.anna)
        let former = SignIn(address: home.url().absoluteString, access: "token-of-before")
        let mark = ["abspod:show:before": true]
        AppStorageKeys.set(mark, for: AppStorageKeys.absPendingPlayedWrites)

        let moment = Moment(suite: try #require(OwnStores.current).suite, storage: device.storage)
        // The end after the new access: the sign-in is not finished.
        let ending = Ending(after: 3) { MainActor.assumeIsolated { moment.take() } }
        try await KeychainCalls.$own.withValue(ending.calls(over: .current)) { try await device.signIn(at: atAnotherServer ? other : home) }
        try #require(KeychainStore.read(forKey: KeychainKey.apiToken).secret == "token-new", "the precondition: the end lies elsewhere")
        try moment.putBack()

        let queue = SyncQueue(storage: device.storage, defaults: AppStorageKeys.store)
        #expect(former.stands(in: AuthViewModel(syncQueue: queue)), "the sign-in before is not back")
        let api = SyncQueueSwitchTests.API()
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written == ["a"], "the stand that waited for the one signed in is gone or held")
        queue.leftAccounts.settleMarks()
        #expect(AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] == mark, "their mark is gone or held")
    }

    @Test("the keychain refuses the last step of another person's sign-in: the next start has the access of the one before, under nobody's name until the server says whose it is, and what waits for each goes to them alone",
          arguments: [true, false])
    func anAccessPutBackIsNotUnderTheNextName(atAnotherServer: Bool) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (anna, ben) = (SyncQueueSignInTests.answers(SyncQueueSignInTests.anna), SyncQueueSignInTests.answers(SyncQueueSignInTests.ben))
        let home = try await LoopbackServer.start { $0.header("Authorization") == "Bearer token-of-before" ? anna($0) : ben($0) }
        defer { home.stop() }
        let other = try await LoopbackServer.start(ben)
        defer { other.stop() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database()
        let history = ListenHistory(database: database, identity: { nil })
        let held = HeldHistory(history: history, log: PodcastListenLog(database: database, identity: { nil }), ablage: Ablage(directory: folder.url))
        let device = SyncQueueSignInTests.Device(at: home, user: SyncQueueSignInTests.anna, heldHistory: held)
        history.noteHeard(id: "li_heard_before", family: .book, title: "A", subtitle: "", at: 1_700_000_000_000)
        let former = SignIn(address: home.url().absoluteString, access: "token-of-before")
        let (mark, later) = (["abspod:show:before": true], ["abspod:show:since": true])
        AppStorageKeys.set(mark, for: AppStorageKeys.absPendingPlayedWrites)

        // The item of the whole sign-in can neither be finished nor go.
        let before = KeychainCalls.current
        var refusing = before
        refusing.update = { Self.isOther($0) ? errSecDiskFull : before.update($0, $1) }
        refusing.delete = { Self.isOther($0) ? errSecInteractionNotAllowed : before.delete($0) }
        try await KeychainCalls.$own.withValue(refusing) { try await device.signIn(at: atAnotherServer ? other : home) }
        try #require(device.auth.signInNotKept != nil, "the precondition: the sign-in was finished")
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SyncQueueSignInTests.ben)
        // What the next person leaves on the device in this run.
        AppStorageKeys.set(later, for: AppStorageKeys.absPendingPlayedWrites)
        await device.queue.enqueue(itemId: "li_ben", currentTime: 5, duration: 100, isFinished: false)
        ListeningStore.record("li_ben", position: 31, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        history.noteHeard(id: "li_heard_since", family: .book, title: "B", subtitle: "", at: 1_700_000_001_000)
        #expect(history.entries.keys.sorted() == ["li_heard_since"], "the next person reads what the one before heard")
        // The lists the server named; the app has one shelf of them.
        let listed = "li_\(UUID().uuidString)"
        defer { BookmarkQueue.shared.forgetLists { $0 == listed } }
        BookmarkQueue.shared.cache([ABSBookmark(libraryItemId: listed, title: "of the next one", time: 10, createdAt: nil)], forItemId: listed)

        func queued() -> [String: Bool] { AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:] }
        let queue = SyncQueue(storage: device.storage, defaults: AppStorageKeys.store)
        let next = AuthViewModel(syncQueue: queue, heldHistory: held)
        #expect(former.stands(in: next), "the sign-in before is not back")
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInServer) == ABSServerScope.identity(of: former.address))
        #expect(AccountStamp.now(.audiobookshelf)?.user == nil, "the access of one person lies under the name of another")
        let api = SyncQueueSwitchTests.API()
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written.isEmpty, "a stand went out before anybody knew whose access it is: \(api.written)")
        #expect(queued().isEmpty, "a mark of the next person goes out with the access of the one before")
        #expect(ListeningStore.position("li_ben") == nil, "a title begins where the next person stopped")

        await next.learnUser()
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SyncQueueSignInTests.anna, "the server is not asked whose access it is")
        #expect(history.entries.keys.sorted() == ["li_heard_before"], "the history on the pages is not the one of who is signed in")
        #expect(!BookmarkQueue.shared.holdsList(forItemId: listed), "the bookmarks of the next person are shown to the one before")
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written == ["a"], "what waited for the one before is held, or something of the next one went")
        queue.leftAccounts.settleMarks()
        #expect(queued() == mark, "their mark is gone or held, or one of the next person's is with it")
        // Put right once: a later start takes the name for theirs.
        #expect(former.stands(in: AuthViewModel(syncQueue: queue)))
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == SyncQueueSignInTests.anna)
    }

    @Test("wherever the app ends in a renewal, the next start never holds the renewed access beside the renewal token the server turned over",
          arguments: 0...6)
    func anEndInARenewal(writes: Int) async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        // The access and the renewal token this server takes and gives.
        SignIn(address: server.address, access: "old", renewal: "r1").store()
        let auth = model()
        let ending = Ending(after: writes)
        try await KeychainCalls.$own.withValue(ending.calls(over: .current)) { _ = try await auth.apiClient.fetchLibraries() }

        let next = model()
        #expect(next.isLoggedIn)
        #expect(next.apiClient.token != "new" || next.apiClient.renewal == "r2", "after \(writes) writes the sign-in ends with its access")
        if !ending.hasEnded { #expect(next.apiClient.token == "new" && next.apiClient.renewal == "r2") }
        #expect(writes < 6 || !ending.hasEnded, "the renewal writes more often than this case ends it")
    }

    @Test("wherever the app ends in a sign-out, no renewal token stays behind without its access", arguments: 0...5)
    func anEndInASignOut(writes: Int) {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        SignIn(address: "https://abs.a.example", renewal: Self.freshRenewal()).store()
        let auth = model()
        let ending = Ending(after: writes)
        KeychainCalls.$own.withValue(ending.calls(over: .current)) { auth.logout() }
        let next = model()
        #expect(next.isLoggedIn || KeychainStore.read(forKey: KeychainKey.apiRefreshToken) == .missing,
                "after \(writes) writes the renewal token of who left stays")
        if !ending.hasEnded { #expect(!next.isLoggedIn) }
    }

    // MARK: Older builds

    /// The build of v3.11 writes the address, then the access, and knows
    /// nothing else.
    @Test("after the update a person with one account stays signed in, with what the older build wrote, and again at the start after it")
    func theOldFormHolds() {
        let former = SignIn(address: "https://abs.a.example")
        former.store()
        for _ in 0..<2 {
            #expect(former.stands(in: model()), "the update signed out or changed the sign-in")
        }
        #expect(KeychainStore.read(forKey: KeychainKey.serverURL).secret == Secret(former.address))
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken).secret == former.access)
    }

    @Test("an older build signs in at another server or as somebody else at the same one: that sign-in stands, and the renewal token of the one before goes nowhere",
          arguments: [true, false])
    func anOlderBuildSignsIn(atAnotherServer: Bool) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        await signIn(model(), at: server)
        try #require(fresh.stands(in: model()), "the precondition: signed in with this build")
        let older = SignIn(address: atAnotherServer ? "https://abs.b.example" : server.address)
        older.store()
        #expect(older.stands(in: model()), "the sign-in of the older build does not stand alone")
        #expect(older.stands(in: model()), "it does not stand at the start after")
        #expect(KeychainStore.read(forKey: KeychainKey.apiRefreshToken) == .missing, "the renewal token of the one before stays")
    }

    @Test("an older build signs in after the app ended in a sign-in: the renewal token of the one before that goes nowhere either")
    func anOlderBuildSignsInAfterAnEnd() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let former = SignIn(address: "https://abs.a.example", renewal: Self.freshRenewal())
        former.store()
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        let auth = model()
        // The end after the new access, before its renewal token.
        let ending = Ending(after: 3)
        await KeychainCalls.$own.withValue(ending.calls(over: .current)) { await signIn(auth, at: server) }
        try #require(KeychainStore.read(forKey: KeychainKey.apiToken).secret == fresh.access
                     && KeychainStore.read(forKey: KeychainKey.apiRefreshToken).secret == former.renewal, "the precondition: the end lies elsewhere")
        let older = SignIn(address: "https://abs.c.example")
        older.store()
        #expect(older.stands(in: model()), "the sign-in of the older build does not stand alone")
        #expect(KeychainStore.read(forKey: KeychainKey.apiRefreshToken) == .missing, "the renewal token of the one before stays")
    }

    @Test("an older build signs out: nobody is signed in, and no renewal token stays")
    func anOlderBuildSignsOut() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        await signIn(model(), at: server)
        try #require(fresh.stands(in: model()), "the precondition: signed in with this build")
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        #expect(!model().isLoggedIn, "the sign-out of the older build is undone")
        #expect(KeychainStore.read(forKey: KeychainKey.apiRefreshToken) == .missing, "the renewal token of who left stays")
    }

    // MARK: A keychain that does not read or write

    /// Everything but the three places every build knows.
    nonisolated private static func isOther(_ query: CFDictionary) -> Bool {
        let account = (query as NSDictionary)[kSecAttrAccount as String] as? String
        return ![KeychainKey.serverURL, KeychainKey.apiToken, KeychainKey.apiRefreshToken].contains(account)
    }

    @Test("an entry that cannot be read now is unknown: signed in is kept and nothing is sent, until it reads")
    func anUnreadableEntryIsUnknown() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        await signIn(model(), at: server)
        let before = KeychainCalls.current
        var locked = before
        locked.copy = { Self.isOther($0) ? (errSecInteractionNotAllowed, nil) : before.copy($0) }
        let auth = KeychainCalls.$own.withValue(locked) { model() }
        #expect(auth.isLoggedIn && auth.accessUnknown, "an entry nobody can read counts as an answer")
        #expect(auth.apiClient.token == nil, "an access nobody can place was handed to the client")
        #expect(auth.rereadIfUnknown())
        #expect(fresh.stands(in: auth))
    }

    @Test("the first start after an update cannot read the access yet: read again it notes the server, as a start does")
    func aLateReadNotesTheServer() {
        let former = SignIn(address: "https://abs.a.example")
        former.store()
        var locked = KeychainCalls.current
        locked.copy = { _ in (errSecInteractionNotAllowed, nil) }
        let auth = KeychainCalls.$own.withValue(locked) { model() }
        #expect(auth.accessUnknown && AppStorageKeys.string(AppStorageKeys.absSignedInServer) == nil, "the precondition: nothing reads yet")
        #expect(auth.rereadIfUnknown())
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInServer) == ABSServerScope.identity(of: former.address),
                "no account is known until the next start")
    }

    @Test("an access the keychain does not take leaves no renewal token there alone; this run keeps both")
    func noRenewalWithoutItsAccess() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        let auth = AuthViewModel(storeToken: { _ in .none },
                                 syncQueue: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        await signIn(auth, at: server)
        #expect(fresh.stands(in: auth) && auth.signInNotKept != nil, "the precondition: the sign-in holds for this run only")
        #expect(KeychainStore.read(forKey: KeychainKey.apiRefreshToken) == .missing, "a renewal token lies in the keychain without its access")
    }

    @Test("a keychain that takes the whole sign-in and refuses only the last write of it: the new one stands at the next start, as the app noted it")
    func aRefusedLastWriteKeepsTheNew() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        SignIn(address: "https://abs.a.example", renewal: Self.freshRenewal()).store()
        let (server, fresh) = try await startedServer()
        defer { server.stop() }
        let auth = model()
        let before = KeychainCalls.current
        var full = before
        full.update = { Self.isOther($0) ? errSecDiskFull : before.update($0, $1) }
        await KeychainCalls.$own.withValue(full) { await signIn(auth, at: server) }
        try #require(auth.isLoggedIn, "\(auth.errorMessage ?? "-")")
        #expect(auth.signInNotKept == nil, "a sign-in that stands is said not to")
        #expect(fresh.stands(in: model()), "the sign-in before is back beside what the app noted of the new one")
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInServer) == ABSServerScope.identity(of: server.address))
    }

    @Test("a keychain that does not take the whole sign-in leaves the one before whole, and the form says so")
    func aRefusedEntryKeepsTheFormer() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let former = SignIn(address: "https://abs.a.example", renewal: Self.freshRenewal())
        former.store()
        let (server, _) = try await startedServer()
        defer { server.stop() }
        let auth = model()
        let before = KeychainCalls.current
        var full = before
        full.add = { Self.isOther($0) ? errSecDiskFull : before.add($0) }
        await KeychainCalls.$own.withValue(full) { await signIn(auth, at: server) }
        #expect(auth.errorMessage == AuthViewModel.notStoredSentence(status: errSecDiskFull), "\(auth.errorMessage ?? "-")")
        #expect(former.stands(in: auth) && former.stands(in: model()), "the sign-in before is no longer whole")
    }
}
}
#endif
