// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Another user at the same server: no stand the user before queued goes
/// out with the new user's token, neither in the window of the sign-in,
/// nor after a late read of the queue, nor after the app was ended in
/// between. The hold and an owed forget stand on the device.
@MainActor
struct SyncQueueSwitchTests {
    static let server = "https://abs.example.com"

    final class Storage: SyncQueueStorage {
        var dict: [String: SyncQueue.PendingUpdate] = [:]
        var unread = false
        func load() -> [String: SyncQueue.PendingUpdate] { unread ? [:] : dict }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { dict = pending }
        /// Runs once inside the wait for the writes: a seam for what may
        /// happen while the queue waits.
        var onAwait: (() -> Void)?
        func awaitPendingWrites() async {
            let hook = onAwait
            onAwait = nil
            hook?()
        }
        var startReadFailed: Bool { unread }
        func readAgainNow() -> Bool { !unread }
    }

    final class API: ProgressSyncAPI {
        var written: [String] = []
        var onFetch: (() async -> Void)?
        func fetchAllProgress() async throws -> [String: BookProgress] { await onFetch?(); return [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            written.append(itemId)
        }
    }

    /// Runs the body with a defaults suite of its own, the signed-in server
    /// set there: the queue stamps and judges by its own store, so the
    /// app's settings stay untouched, and the suite goes afterwards.
    func withServer(_ body: (UserDefaults) async throws -> Void) async throws {
        let name = "switch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Self.server, forKey: AppStorageKeys.absSignedInServer)
        try await body(defaults)
    }

    static func entry(_ server: String?) -> SyncQueue.PendingUpdate {
        SyncQueue.PendingUpdate(currentTime: 10, duration: 100, isFinished: false, queuedAt: 1, server: server)
    }

    func flush(_ queue: SyncQueue, _ api: API) async {
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
    }

    @Test("1: a held server sends nothing; released, its stands go")
    func held() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server), "b": Self.entry(Self.server)]
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            queue.holdForSwitch(server: Self.server, toUser: "b")
            await flush(queue, api)
            #expect(api.written.isEmpty, "a stand of the user before went out")
            queue.release(server: Self.server)
            await flush(queue, api)
            #expect(Set(api.written) == ["a", "b"])
        }
    }

    @Test("2: a flush that waited for the server while the sign-in held it sends nothing of it")
    func flushInTheWindow() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            api.onFetch = { queue.holdForSwitch(server: Self.server, toUser: "b") }
            await flush(queue, api)
            #expect(api.written.isEmpty, "the flush sent with the new token")
        }
    }

    @Test("3 and 4: a start that did not read owes the forget; unread, nothing of the server goes; read late, its stands are gone before any send")
    func lateRead() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.unread = true
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            #expect(await queue.forgetPending(onServer: Self.server) == 0)
            #expect(queue.owedForgets == [Self.server])
            await flush(queue, api)
            #expect(api.written.isEmpty)
            // The rows come late, two of the server, one without one.
            storage.dict = ["a": Self.entry(Self.server), "b": Self.entry(Self.server), "c": Self.entry(nil)]
            storage.unread = false
            await flush(queue, api)
            #expect(api.written == ["c"], "a stand of the user before went out after the late read")
            #expect(storage.dict["a"] == nil && storage.dict["b"] == nil)
            #expect(queue.owedForgets.isEmpty)
        }
    }

    @Test("5: after the forget and the release a stand the new user queues goes out")
    func afterTheRelease() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            queue.holdForSwitch(server: Self.server, toUser: "b")
            await queue.forgetPending(onServer: Self.server)
            queue.release(server: Self.server)
            await queue.enqueue(itemId: "new", currentTime: 5, duration: 100, isFinished: false)
            await flush(queue, api)
            #expect(api.written == ["new"])
        }
    }

    @Test("6: a sign-in that failed before the token releases, and the stands of the user before go with that user's token")
    func failedBeforeTheToken() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            queue.holdForSwitch(server: Self.server, toUser: "b")
            queue.release(server: Self.server)
            await flush(queue, api)
            #expect(api.written == ["a"])
        }
    }

    @Test("9: ended after the hold and the stored token, before the forget: the first flush after the start forgets and releases by itself")
    func endedInTheWindow() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server), "c": Self.entry(nil)]
            let first = SyncQueue(storage: storage, defaults: defaults)
            first.holdForSwitch(server: Self.server, toUser: "b")
            first.markSwitched(server: Self.server)
            // The app ends; a new start reads the same rows and the same device.
            let again = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            await flush(again, api)
            #expect(api.written == ["c"], "the first flush after the start sent the user before")
            #expect(storage.dict["a"] == nil, "the forget was not made after the start")
            await again.enqueue(itemId: "new", currentTime: 5, duration: 100, isFinished: false)
            await flush(again, api)
            #expect(api.written.last == "new", "the server stayed held for ever")
        }
    }

    @Test("c: a hold found at the start without the mark of a switch: the first flush releases without a forget, the stands go with the user before")
    func endedBeforeTheToken() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            SyncQueue(storage: storage, defaults: defaults).holdForSwitch(server: Self.server, toUser: "b")
            let again = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            await flush(again, api)
            #expect(api.written == ["a"])
        }
    }

    @Test("c: a music server knows the switch by its stored user name after the start")
    func musicAfterTheStart() async throws {
        try await withServer { defaults in
            for (stored, sent) in [("b", [String]()), ("a", ["a"])] {
                let storage = Storage()
                storage.dict = ["a": Self.entry(Self.server)]
                SyncQueue(storage: storage, defaults: defaults).holdForSwitch(server: Self.server, toUser: "b")
                let again = SyncQueue(storage: storage, defaults: defaults, storedUser: { _ in stored })
                let api = API()
                await flush(again, api)
                #expect(api.written == sent, "stored user \(stored)")
            }
        }
    }

    @Test("c: a switch found at the start with a queue that does not read owes the forget and sends nothing of the server")
    func startUnreadOwes() async throws {
        try await withServer { defaults in
            let storage = Storage()
            let first = SyncQueue(storage: storage, defaults: defaults)
            first.holdForSwitch(server: Self.server, toUser: "b")
            first.markSwitched(server: Self.server)
            storage.unread = true
            let again = SyncQueue(storage: storage, defaults: defaults)
            await flush(again, API())
            #expect(again.owedForgets == [Self.server])
        }
    }

    @Test("c: a hold of this run is not resolved by a flush; the sign-in still runs")
    func holdOfThisRun() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let queue = SyncQueue(storage: storage, defaults: defaults)
            queue.holdForSwitch(server: Self.server, toUser: "b")
            queue.markSwitched(server: Self.server)
            let api = API()
            await flush(queue, api)
            #expect(api.written.isEmpty && storage.dict["a"] != nil)
        }
    }

    @Test("d: an entry without a server whose title belongs to the server is held and forgotten like the others")
    func entryWithoutServer() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["x": Self.entry(nil), "y": Self.entry(nil)]
            let queue = SyncQueue(storage: storage, defaults: defaults, ownerOf: { $0 == "x" ? Self.server : nil })
            let api = API()
            queue.holdForSwitch(server: Self.server, toUser: "b")
            await flush(queue, api)
            #expect(api.written == ["y"], "an entry of the server without its stamp went out")
            await queue.forgetPending(onServer: Self.server)
            #expect(storage.dict["x"] == nil, "the entry without its stamp was not forgotten")
        }
    }

    @Test("10: the same with a start that did not read and rows that come after the restart")
    func endedWithAnUnreadStart() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.unread = true
            let first = SyncQueue(storage: storage, defaults: defaults)
            first.holdForSwitch(server: Self.server, toUser: "b")
            first.markSwitched(server: Self.server)
            await first.forgetPending(onServer: Self.server)
            first.release(server: Self.server)
            let again = SyncQueue(storage: storage, defaults: defaults)
            #expect(again.owedForgets == [Self.server], "the owed forget did not survive the restart")
            storage.dict = ["a": Self.entry(Self.server), "c": Self.entry(nil)]
            storage.unread = false
            let api = API()
            await flush(again, api)
            #expect(api.written == ["c"])
            #expect(storage.dict["a"] == nil)
        }
    }

    @Test("12: the new token is stored and read back before it holds: stored is NEW, a store that kept the old one is OLD, an empty one NONE")
    func storeOutcome() {
        #expect(TokenStore.store("b", save: { _ in true }, read: { .value("b") }) == .new)
        #expect(TokenStore.store("b", save: { _ in false }, read: { .value("a") }) == .old, "the keychain refused and kept the token before")
        #expect(TokenStore.store("b", save: { _ in false }, read: { .missing }) == .none)
        #expect(TokenStore.store("b", save: { _ in false }, read: { .value("b") }) == .new, "what is read back decides")
        // Unknown is never empty: a token there but not readable now stops.
        #expect(TokenStore.store("b", save: { _ in false }, read: { .unreadable }) == .unreadable)
        #expect(TokenStore.store("b", save: { _ in false }, read: { .undecodable }) == .unreadable)
    }

    @Test("f: a new switch at the same server while a stranded hold is resolved keeps its own hold; the new sign-in forgets and releases by itself")
    func newSwitchInTheWait() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let first = SyncQueue(storage: storage, defaults: defaults)
            first.holdForSwitch(server: Self.server, toUser: "b")
            first.markSwitched(server: Self.server)
            let again = SyncQueue(storage: storage, defaults: defaults)
            // While the forget waits for its write, another user signs in at
            // the same server, and a stand of the user before that queues.
            storage.onAwait = {
                again.holdForSwitch(server: Self.server, toUser: "c")
                storage.dict["n"] = Self.entry(Self.server)
            }
            let api = API()
            await flush(again, api)
            #expect(again.heldServers == [ABSServerScope.identity(of: Self.server)], "the new hold was released by the old one")
            #expect(api.written.isEmpty, "a stand went out while the new sign-in held the server")
            // The new sign-in goes on by itself.
            again.markSwitched(server: Self.server)
            await again.forgetPending(onServer: Self.server)
            again.release(server: Self.server)
            #expect(again.heldServers.isEmpty && storage.dict["n"] == nil)
        }
    }

    @Test("g: a hold in the older form, a list of servers, counts as a marked switch: the first flush forgets and releases")
    func olderForm() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server), "c": Self.entry(nil)]
            defaults.set([Self.server], forKey: AppStorageKeys.syncQueueHeldServers)
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            await flush(queue, api)
            #expect(api.written == ["c"], "a stand of the user before went out under a hold of the older form")
            #expect(storage.dict["a"] == nil && queue.heldServers.isEmpty)
        }
    }

    @Test("g: an entry of a foreign form counts as a marked switch too: unknown is never no switch")
    func foreignEntry() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            defaults.set([ABSServerScope.identity(of: Self.server): "broken"], forKey: AppStorageKeys.syncQueueHeldServers)
            let queue = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            await flush(queue, api)
            #expect(api.written.isEmpty, "a stand of the user before went out under a hold of a foreign form")
            #expect(storage.dict["a"] == nil && queue.heldServers.isEmpty)
        }
    }

    @Test("the named rest, held as it is: marked, the token before still stored when the app ended; the start forgets the user before")
    func namedRest() async throws {
        try await withServer { defaults in
            let storage = Storage()
            storage.dict = ["a": Self.entry(Self.server)]
            let first = SyncQueue(storage: storage, defaults: defaults)
            first.holdForSwitch(server: Self.server, toUser: "b")
            first.markSwitched(server: Self.server)
            // Ended before the token was stored: the token before stands.
            let again = SyncQueue(storage: storage, defaults: defaults)
            let api = API()
            await flush(again, api)
            #expect(api.written.isEmpty && storage.dict["a"] == nil,
                    "the weighed rest: the unsent stands of the user before are lost, never sent to another account")
        }
    }
}

/// The sign-in itself, through the real `connect()` with a token, a queue
/// and settings of the case's own and a server on the loopback: whose stands
/// wait, go or stay when another user signs in.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores)
struct SyncQueueSignInTests {
    /// What stood at the moment the sign-in stores its token.
    private struct AtTheStore: Equatable {
        var held: Set<String>
        var marked: Bool?
        var clientToken: Secret?
        /// Whether the main actor let another task in since the hold.
        var turned = false
    }

    /// What tasks of the main actor saw at their next turn: they get one at
    /// the first suspension of the sign-in.
    @MainActor
    private final class Turns {
        var client: APIClient?
        var hadOneBeforeTheStore = false
        var tokensAfterTheStore: [Secret?] = []
    }

    /// Signs `newUser` in at `server` on a device where anna is signed in at
    /// `former`, with one stand of hers waiting there.
    private func signIn(at server: ABSLoopback, former: String, stored: TokenStore.Outcome)
        async -> (auth: AuthViewModel, queue: SyncQueue, storage: SyncQueueSwitchTests.Storage, moments: [AtTheStore],
                  tokenAtTheNextTurn: Secret?) {
        KeychainStore.save(former, forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-anna", forKey: KeychainKey.apiToken)
        AppStorageKeys.set(ABSServerScope.identity(of: former), for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("anna", for: AppStorageKeys.absSignedInUser)
        let storage = SyncQueueSwitchTests.Storage()
        storage.dict = ["a": SyncQueueSwitchTests.entry(former)]
        let settings = AppStorageKeys.store
        let queue = SyncQueue(storage: storage, defaults: settings)
        let turns = Turns()
        var moments: [AtTheStore] = []
        let auth = AuthViewModel(saveAddress: { address in
            if !queue.heldServers.isEmpty { Task { @MainActor in turns.hadOneBeforeTheStore = true } }
            return KeychainStore.save(address, forKey: KeychainKey.serverURL)
        }, storeToken: { _ in
            let holds = settings.dictionary(forKey: AppStorageKeys.syncQueueHeldServers) as? [String: [String: Any]]
            moments.append(AtTheStore(held: queue.heldServers, marked: holds?.values.first?["switched"] as? Bool,
                                      clientToken: turns.client?.token, turned: turns.hadOneBeforeTheStore))
            Task { @MainActor in turns.tokensAfterTheStore.append(turns.client?.token) }
            return stored
        }, syncQueue: queue)
        turns.client = auth.apiClient
        auth.serverURLString = server.address
        auth.loginMode = .token
        auth.apiToken = "token-typed"
        await auth.connect()
        await eventually("the turn after the store") { !turns.tokensAfterTheStore.isEmpty }
        return (auth, queue, storage, moments, turns.tokensAfterTheStore.first ?? nil)
    }

    @Test("another user at the same server: held and marked before the token is stored, forgotten once it holds, kept when the keychain keeps the token before",
          arguments: [TokenStore.Outcome.new, .none, .old, .unreadable])
    func anotherUserAtTheSameServer(stored: TokenStore.Outcome) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, userId: "ben")
        defer { server.stop() }
        let (auth, queue, storage, moments, tokenAtTheNextTurn) = await signIn(at: server, former: server.address, stored: stored)
        let name = ABSServerScope.identity(of: server.address)
        #expect(moments == [AtTheStore(held: [name], marked: true, clientToken: "token-of-anna")],
                "at the one time the token is stored the server is not held and marked, another task had a turn, or the client has the new token: \(server.diagnosis)")
        // The stub stores nothing, so the keychain still has anna's.
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken) == .value("token-of-anna"), "the token was stored past the read back")
        #expect(queue.heldServers.isEmpty, "the server stays held for ever")
        #expect(queue.owedForgets.isEmpty)
        if stored == .new || stored == .none {
            #expect(auth.apiClient.token == "token-typed")
            #expect(tokenAtTheNextTurn == "token-typed", "another task had a turn between the stored token and the client's")
            #expect(storage.dict.isEmpty, "a stand of the user before waits to go with the new token")
            #expect(auth.errorMessage == nil)
            #expect((auth.signInNotKept == nil) == (stored == .new), "a token that holds for this run only is not said")
            #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "ben")
        } else {
            #expect(auth.apiClient.token == "token-of-anna", "the client took a token nobody stored")
            #expect(storage.dict["a"] != nil, "the stands of the user who stays were forgotten")
            #expect(auth.errorMessage != nil, "the refused sign-in says nothing")
            #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "anna")
        }
    }

    @Test("the same user again, and another server: nothing is held and the waiting stand stays", arguments: [true, false])
    func noSwitchOfTheUserHoldsNothing(sameServer: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, userId: sameServer ? "anna" : "ben")
        defer { server.stop() }
        let former = sameServer ? server.address : "https://abs.a.example"
        let (auth, queue, storage, moments, _) = await signIn(at: server, former: former, stored: .new)
        #expect(moments == [AtTheStore(held: [], marked: nil, clientToken: "token-of-anna")], "\(server.diagnosis)")
        #expect(auth.apiClient.token == "token-typed", "the precondition: the sign-in went through")
        #expect(storage.dict["a"] != nil, "a stand of this account at its own server was forgotten")
        #expect(queue.heldServers.isEmpty && queue.owedForgets.isEmpty)
    }

    /// The music servers go through the app's one queue, which keeps its
    /// holds in the app's settings; the address is this case's alone.
    @Test("another user at the same music server holds it at once and lets it go after the forget; the same user holds nothing",
          .timeLimit(.minutes(1)), arguments: ["subsonic", "jellyfin"])
    func anotherUserAtAMusicServer(kind: String) async {
        let url = "https://\(kind)-\(UUID().uuidString.lowercased()).example"
        let name = ABSServerScope.identity(of: url)
        func signIn(_ user: String) -> Bool {
            if kind == "subsonic" { return SubsonicProvider.forgetAccessOnSwitch(to: url, user: user) }
            return JellyfinProvider.forgetAccessOnSwitch(to: url, user: user)
        }
        AppStorageKeys.set(url, for: kind == "subsonic" ? AppStorageKeys.subsonicServerURL : AppStorageKeys.jellyfinServerURL)
        AppStorageKeys.set("anna", for: kind == "subsonic" ? AppStorageKeys.subsonicUsername : AppStorageKeys.jellyfinUsername)
        #expect(!signIn("anna"))
        #expect(!SyncQueue.shared.heldServers.contains(name), "the same user holds the server")
        #expect(signIn("ben"), "the precondition: another user is a switch")
        #expect(SyncQueue.shared.heldServers.contains(name), "the server is not held before the new access is stored")
        await eventually("the server is let go after the forget", within: .seconds(30)) {
            !SyncQueue.shared.heldServers.contains(name)
        }
    }
}
}
#endif
