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
        /// A row that never decodes: every start names it.
        var startIncomplete = false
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

    @Test("a forget that comes to be owed while the owed ones are made stays owed")
    func owedMeanwhile() async throws {
        try await withServer { defaults in
            let (storage, other) = (Storage(), "https://other.example.com")
            storage.unread = true
            let queue = SyncQueue(storage: storage, defaults: defaults)
            await queue.forgetPending(onServer: Self.server)
            storage.dict = ["a": Self.entry(Self.server)]
            storage.unread = false
            storage.onAwait = {
                defaults.set([Self.server, other], forKey: AppStorageKeys.syncQueueOwedForgets)
            }
            await flush(queue, API())
            #expect(storage.dict["a"] == nil, "the precondition: the first one was made")
            #expect(queue.owedForgets == [other], "a server's forget is lost, its stands go out with the next access")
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

    // MARK: Who signed in is not known, or never will be

    /// A server that takes every sign-in and names `user` for it: nil
    /// answers without one, an empty one refuses the question.
    nonisolated static func answers(_ user: String?) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        { request in
            switch request.path {
            case "/login": .answer(.json(#"{"user":{"id":"u","token":"token-new"}}"#))
            case "/api/me": user == "" ? .answer(.status(404))
                : .answer(.json(user.map { #"{"id":"\#($0)","mediaProgress":[]}"# } ?? #"{"mediaProgress":[]}"#))
            case "/api/libraries/l/items": .answer(.json(#"{"results":[{"id":"show"}]}"#))
            case "/api/items/show": .answer(.json(show))
            default: .answer(.json(#"{"libraries":[{"id":"l","name":"L","mediaType":"podcast"}]}"#))
            }
        }
    }

    /// The one show of that server, with the episodes the cases mark.
    nonisolated private static let show = #"{"id":"show","media":{"metadata":{"title":"Show","feedUrl":"https://feeds.example/show.xml"},"episodes":["#
        + ["before", "since", "then", "one", "two"].map { #"{"id":"\#($0)","title":"\#($0)","duration":600,"guid":"\#($0)"}"# }.joined(separator: ",")
        + "]}}"

    /// The same, but the access from before has ended.
    nonisolated static func answersTheNewAccess(_ user: String) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        let taken = answers(user)
        return { request in
            request.header("Authorization") == "Bearer token-of-before" || request.header("Authorization")?.contains(".") == true
                ? .answer(.status(401)) : taken(request)
        }
    }

    /// An access as the server signs one for a user.
    nonisolated static func access(of id: String, name: String) -> String {
        "head.\(PKCE.base64URL(Data(#"{"userId":"\#(id)","username":"\#(name)","type":"access"}"#.utf8))).sign"
    }
    nonisolated static let anna = "11111111-1111-4111-8111-111111111111"
    nonisolated static let ben = "22222222-2222-4222-8222-222222222222"

    /// The marks that went to `server`, in the order of their ids.
    private func marksSent(to server: LoopbackServer) -> [String] {
        server.requests.filter { $0.method == "PATCH" }.map(\.path).sorted()
    }

    /// The refresh of the shows, which sends the marks that wait.
    private func pass(of server: LoopbackServer) async {
        AppStorageKeys.absPodcastsEnabledValue = true
        await ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "token-new")).refresh()
    }

    private func queueMarks(_ ids: String...) {
        AppStorageKeys.set(Dictionary(uniqueKeysWithValues: ids.map { ("abspod:show:\($0)", true) }), for: AppStorageKeys.absPendingPlayedWrites)
    }

    /// A device where somebody is signed in at `server`, with one stand
    /// waiting there.
    struct Device {
        let storage = SyncQueueSwitchTests.Storage()
        let queue: SyncQueue
        let auth: AuthViewModel
        let api = SyncQueueSwitchTests.API()

        init(at server: LoopbackServer, user: String?, name: String? = nil, access: String = "token-of-before", heldHistory: HeldHistory? = nil,
             saveAddress: @escaping (String) -> Bool = { KeychainStore.save($0, forKey: KeychainKey.serverURL) }) {
            let address = server.url().absoluteString
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            KeychainStore.save(access, forKey: KeychainKey.apiToken)
            AppStorageKeys.set(ABSServerScope.identity(of: address), for: AppStorageKeys.absSignedInServer)
            AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
            AppStorageKeys.set(name, for: AppStorageKeys.absSignedInName)
            storage.dict = ["a": SyncQueueSwitchTests.entry(address)]
            queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
            auth = AuthViewModel(saveAddress: saveAddress, syncQueue: queue, heldHistory: heldHistory)
        }

        /// With a password for `name`, or with a token.
        func signIn(at server: LoopbackServer, name: String? = nil) async throws {
            auth.serverURLString = server.url().absoluteString
            auth.loginMode = name == nil ? .token : .password
            auth.username = name ?? ""
            auth.password = "word"
            auth.apiToken = "token-new"
            await auth.connect()
            try #require(auth.apiClient.token == "token-new", "the precondition: \(auth.errorMessage ?? "-")")
        }

        /// What goes out in a pass now.
        func sent() async -> [String] {
            api.written = []
            let client = api
            await queue.flush { _ in ProgressTarget(key: "main", client: client) }
            return api.written
        }
    }

    @Test("while nobody knows who signed in nothing that waits goes out; the same user sends it, for another one it goes as at a switch",
          .ownWidgetFiles, arguments: [("anna", true), ("ben", false)])
    func anOpenQuestionHoldsWhatWaits(answered: String, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: "anna")
        let marks = BookmarkQueue(store: AppStorageKeys.store)
        marks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of anna"))
        WidgetSnapshot(itemId: "li_former", title: "Title", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
        let playing = MusicAccountSwitch.stored(for: "li_playing")

        try await device.signIn(at: server, name: "anna")
        let openedSince = MusicAccountSwitch.stored(for: "li_since")
        #expect(MusicAccountSwitch.isLeft(playing, now: openedSince), "what plays writes with an access nobody knows")
        #expect(await device.sent().isEmpty, "a stand went out before anybody knew whose access it is")
        #expect(device.storage.dict["a"] != nil && device.queue.sendableCount { _ in true } == 1, "a stand waits unseen")
        #expect(WidgetSnapshot.load() != nil, "a question without an answer counted as a switch")
        let source = BookmarkQueueTests.HookProvider()
        await marks.flush(provider: source)
        #expect(source.created.isEmpty, "a bookmark went out before anybody knew whose access it is")
        // Queued since the sign-in: of whoever signed in.
        await device.queue.enqueue(itemId: "li_new", currentTime: 5, duration: 100, isFinished: false)
        #expect(await device.sent() == ["li_new"], "a stand of the one signed in now waits, or one from before went")

        server.reply(Self.answers(answered))
        let other = OwnDefaults(), otherMarks = OwnBookmarkQueue()
        defer { other.remove(); otherMarks.remove() }
        await AppHousekeeping.flushQueues(provider: source, sync: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: other.defaults),
                                          bookmarks: otherMarks.queue, auth: device.auth)
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == answered, "the pass does not ask who signed in")
        #expect(await device.sent() == (same ? ["a"] : []))
        #expect(device.storage.dict["a"] == nil, "a stand of another user is kept at a switch")
        #expect((WidgetSnapshot.load() != nil) == same, "the late answer is no switch as the one at the sign-in")
        let now = MusicAccountSwitch.stored(for: "li_playing")
        #expect(MusicAccountSwitch.isLeft(playing, now: now) == !same, "the title that was playing does not report again, or reports to another user")
        #expect(!MusicAccountSwitch.isLeft(openedSince, now: now), "a title opened since the sign-in reports no more")
        await marks.flush(provider: source)
        #expect(source.created == (same ? [30] : []))
    }

    @Test("a server that names no user: the typed name tells the two sign-ins apart; without one the stand stays here and goes to nobody",
          arguments: [("anna", ["a"], false), ("ben", [], false), (nil, [], true)] as [(String?, [String], Bool)])
    func aServerThatNamesNobody(name: String?, sent: [String], stays: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(nil))
        defer { server.stop() }
        let device = Device(at: server, user: nil, name: "anna")
        try await device.signIn(at: server, name: name)
        #expect(await device.sent() == sent)
        #expect((device.storage.dict["a"] != nil) == stays)
        #expect(device.queue.sendableCount { _ in true } == (stays ? 1 : 0), "what nobody can place waits unseen")
        let before = server.requests.count
        await device.auth.learnUser()
        #expect(server.requests.count == before, "a server that names nobody is asked again")
        await device.queue.enqueue(itemId: "li_new", currentTime: 5, duration: 100, isFinished: false)
        #expect(await device.sent() == ["li_new"], "the one signed in now sends nothing any more")
    }

    @Test("back at a server after another one: its waiting stands go to the user who queued them only", arguments: [("anna", true), ("carl", false)])
    func theWayBackIsNoWayAround(back: String, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(back))
        let second = try await LoopbackServer.start(Self.answers("ben"))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: "anna")
        try await device.signIn(at: second)
        #expect(await device.sent().isEmpty && device.storage.dict["a"] != nil, "the precondition: it waits for its server")
        try await device.signIn(at: first)
        #expect(await device.sent() == (same ? ["a"] : []), "a stand of anna went to another user")
        #expect(device.storage.dict["a"] == nil)
    }

    @Test("a start with a held access asks nobody and sends as before, and a sign-in the keychain refuses leaves nothing behind")
    func aHeldAccessNeedsNoAnswer() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: "anna")
        queueMarks("before")
        let refused = AuthViewModel(storeToken: { _ in .old }, syncQueue: device.queue)
        refused.loginMode = .token
        refused.apiToken = "token-new"
        await refused.connect()
        try #require(refused.errorMessage != nil, "the precondition: the keychain kept the access before")
        #expect(device.queue.leftAccounts.isEmpty && AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites)?.count == 1,
                "a refused sign-in leaves its note behind, or takes the marks with it")
        let before = server.requests.count
        await device.auth.learnUser()
        #expect(server.requests.count == before, "a start asks who is signed in")
        #expect(await device.sent() == ["a"], "a stand waits although nobody else signed in")
    }

    @Test("played marks from before a sign-in wait until it is known who signed in, those made since go out at once",
          .ownWidgetFiles, arguments: [("anna", true), ("ben", false)])
    func onlyTheMarksFromBeforeWait(answered: String, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: "anna")
        queueMarks("before")
        try await device.signIn(at: server)
        let path = "/api/me/progress/show/"
        await pass(of: server)
        #expect(marksSent(to: server).isEmpty, "a mark went out before anybody knew whose access it is")
        #expect(device.queue.leftAccounts.waitingMarks() == 1, "the mark waits unseen, or it is gone")
        // The server is back, but nobody has asked it again yet.
        server.reply(Self.answers(nil))
        queueMarks("since")
        await pass(of: server)
        #expect(marksSent(to: server) == [path + "since"], "a mark made after the sign-in waits")

        queueMarks("then")
        server.reply(Self.answers(answered))
        await device.auth.learnUser()
        await pass(of: server)
        #expect(marksSent(to: server) == (same ? ["before", "since", "then"] : ["since", "then"]).map { path + $0 },
                "a mark is lost or went to another user")
        #expect(device.queue.leftAccounts.waitingMarks() == 0)
    }

    @Test("nobody noted and the access from before ended: it still names its user, and only the same one takes over what waits",
          arguments: [(Self.anna, "", nil, true, 0), (Self.ben, "", nil, false, 0), ("usr_1", "anna", "anna", true, 0), ("usr_1", "ben", "anna", false, 1)]
              as [(String, String, String?, Bool, Int)])
    func anEndedAccessNamesItsUser(id: String, name: String, typed: String?, sent: Bool, waiting: Int) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answersTheNewAccess(Self.anna))
        defer { server.stop() }
        let device = Device(at: server, user: nil, access: Self.access(of: id, name: name))
        try await device.signIn(at: server, name: typed)
        #expect(await device.sent() == (sent ? ["a"] : []), "the user's own stand waits, or another one's went")
        #expect(device.queue.sendableCount { _ in true } == waiting)
    }

    /// Names one user for the access from before and another for every other.
    nonisolated private static func answers(before: String, now user: String) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        let (former, taken) = (answers(before), answers(user))
        return { request in request.header("Authorization") == "Bearer token-of-before" ? former(request) : taken(request) }
    }

    @Test("nobody noted and the stored access cannot be read at the sign-in: it is still somebody's, so its user is asked for; what waits goes to them and to nobody else",
          .ownWidgetFiles, arguments: [false, true], [true, false])
    func anUnreadableAccessIsSomebodys(damaged: Bool, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(before: Self.anna, now: same ? Self.anna : Self.ben))
        defer { server.stop() }
        let keychain = try #require(OwnStores.current).keychain
        // It reads at the start of the app, not when the next one signs in,
        // and again once the sign-in stores its address.
        let unread = Mutex(false)
        let device = Device(at: server, user: nil, saveAddress: { address in
            unread.withLock { $0 = false }
            return KeychainStore.save(address, forKey: KeychainKey.serverURL)
        })
        var calls = keychain.calls
        let copy = calls.copy
        calls.copy = { query in
            let refuses = unread.withLock { $0 }
            if refuses, (query as NSDictionary)[kSecAttrAccount as String] as? String == KeychainKey.apiToken {
                return (errSecInteractionNotAllowed, nil)
            }
            return copy(query)
        }
        if damaged { keychain.spoil(KeychainKey.apiToken) } else { unread.withLock { $0 = true } }
        let found: KeychainRead = damaged ? .undecodable : .unreadable
        try await KeychainCalls.$own.withValue(calls) {
            try #require(KeychainStore.read(forKey: KeychainKey.apiToken) == found, "the precondition: the access cannot be read")
            try await device.signIn(at: server)
        }
        #expect(await device.sent() == (same ? ["a"] : []), "an access that cannot be read counts as none: the user's own stand waits for good, or another one's went")

        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(await device.sent() == (same ? [] : ["a"]), "nobody knows any more whose the stand is")
    }

    @Test("a sign-in that noted nobody is noted while its access is held, asked once per run; an access that has ended is read for it",
          arguments: [false, true])
    func theUserIsNotedWhileTheAccessHolds(ended: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(ended ? Self.answers("") : Self.answers(Self.anna))
        defer { server.stop() }
        let device = Device(at: server, user: nil, access: ended ? Self.access(of: Self.anna, name: "anna") : "token-of-before")
        await device.auth.learnUser()
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == Self.anna)
        #expect(await device.sent() == ["a"], "the note alone holds what waits")
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInUser)
        let before = server.requests.count
        await device.auth.learnUser()
        #expect(server.requests.count == before, "a run asks more than once")
    }

    @Test("nobody was ever noted and the access from before ended: the places are usable for the one who signs in, unless another person is noted there; nothing that waits goes out by itself, it stays and is counted",
          .ownWidgetFiles, arguments: [false, true])
    func whatNobodyNamedIsUsableAndNotSent(anotherIsNoted: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answersTheNewAccess(Self.anna))
        defer { server.stop() }
        let device = Device(at: server, user: nil)
        if anotherIsNoted {
            let address = server.url().absoluteString
            device.queue.leftAccounts.note(.init(id: Self.ben), server: address, change: AppStorageKeys.absAccountChanges(at: address),
                                           takesMarks: false, answered: true)
            AppStorageKeys.noteABSAccountChange(at: address)
            device.storage.dict["a"]?.queuedAt = Date().timeIntervalSince1970 * 1000 + 1
        }
        let bookmarks = BookmarkQueue(store: AppStorageKeys.store)
        bookmarks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of nobody known"))
        queueMarks("before")
        let book = keepABook()
        AppStorageKeys.heardLastItemIdValue = book
        WidgetSnapshot(itemId: "li_former", title: "Title", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()

        try await device.signIn(at: server)
        #expect(await device.sent().isEmpty, "a row nobody can tell whose it is went out")
        #expect(device.storage.dict["a"] != nil, "a row nobody can tell whose it is is gone")
        #expect(ListeningStore.position(book) == (anotherIsNoted ? nil : 31), "a place nobody can tell whose it is")
        #expect((AppStorageKeys.heardLastItemIdValue == book) == !anotherIsNoted)
        #expect(WidgetSnapshot.load() != nil, "a sign-in nobody can place counted as another user's")
        queueMarks("since")
        await pass(of: server)
        #expect(marksSent(to: server) == ["/api/me/progress/show/since"], "a mark nobody can tell whose it is went out")
        let source = BookmarkQueueTests.HookProvider()
        bookmarks.rejoin(changes: device.queue.leftAccounts.changes(.same))
        await bookmarks.flush(provider: source)
        #expect(source.created.isEmpty, "a bookmark nobody can tell whose it is went out")
        let left = device.queue.leftAccounts
        #expect(device.queue.sendableCount { _ in true } == 1 && left.waitingMarks() == 1, "something waits unseen")
        #expect(bookmarks.unplacedCount(changes: left.changes(.unknown), open: false) == 1, "a bookmark waits unseen")
        // Heard on by the one signed in now.
        await device.queue.enqueue(itemId: "a", currentTime: 70, duration: 100, isFinished: false, account: AccountStamp.now(.audiobookshelf))
        #expect(await device.sent() == ["a"], "what was heard since is held back")
    }

    @Test("a bookmark made while nobody was noted goes out once the late answer names the same person")
    func aBookmarkOfTheSamePersonGoesOut() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: nil, name: "anna")
        device.storage.dict = [:]
        let bookmarks = BookmarkQueue(store: AppStorageKeys.store)
        bookmarks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of anna"))
        try await device.signIn(at: server, name: "anna")
        let source = BookmarkQueueTests.HookProvider()
        await AppHousekeeping.flushQueues(provider: source, sync: device.queue, bookmarks: bookmarks, auth: device.auth)
        #expect(source.created.isEmpty, "a bookmark went out before anybody knew whose access it is")
        #expect(bookmarks.unplacedCount(changes: [], open: true) == 1, "the bookmark waits unseen")
        server.reply(Self.answers(Self.anna))
        await AppHousekeeping.flushQueues(provider: source, sync: device.queue, bookmarks: bookmarks, auth: device.auth)
        #expect(source.created == [30])
    }

    @Test("over another server and back: what a person nobody ever named left goes into no account by itself, it waits and is counted; a person known by name or id sends theirs",
          arguments: [("", "", Self.ben, nil, false), ("", "", nil, nil, false), ("anna", "", nil, "anna", true), ("", Self.anna, Self.anna, nil, true)]
              as [(String, String, String?, String?, Bool)])
    func aDetourHandsNothingOn(noted: String, given: String, back: String?, typed: String?, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(back))
        let second = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: nil, name: noted.isEmpty ? nil : noted,
                            access: given.isEmpty ? "token-of-before" : Self.access(of: given, name: ""))
        let bookmarks = BookmarkQueue(store: AppStorageKeys.store)
        bookmarks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of the first person"))
        try await device.signIn(at: second)
        try await device.signIn(at: first, name: typed)

        #expect(await device.sent() == (same ? ["a"] : []), "a stand went to another person, or the own one waits for good")
        let source = BookmarkQueueTests.HookProvider()
        await AppHousekeeping.flushQueues(provider: source, sync: device.queue, bookmarks: bookmarks, auth: device.auth)
        #expect(source.created == (same ? [30] : []), "a bookmark went to another person, or the own one waits for good")
        #expect(device.queue.sendableCount { _ in true } == (same ? 0 : 1), "a stand waits unseen")
        #expect(bookmarks.unplacedCount(changes: device.queue.leftAccounts.changes(.unknown), open: false) == (same ? 0 : 1), "a bookmark waits unseen")
    }

    /// A server whose clock runs ahead dates the stands of this device ahead
    /// of the device's own clock.
    @Test("a stand dated ahead of this device's clock is still of the user who queued it, also one stored before stands named their account",
          arguments: [(true, true), (true, false), (false, true), (false, false)] as [(Bool, Bool)])
    func aStandDatedAheadIsOfItsUser(namesItsAccount: Bool, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(same ? Self.anna : Self.ben))
        let second = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: Self.anna)
        let ahead = Date().timeIntervalSince1970 * 1000 + 600_000
        if namesItsAccount {
            device.storage.dict = [:]
            await device.queue.enqueue(itemId: "li_ahead", currentTime: 20, duration: 100, isFinished: false, atMs: ahead)
        } else {
            device.storage.dict = ["li_ahead": .init(currentTime: 20, duration: 100, isFinished: false, queuedAt: ahead,
                                                     server: ABSServerScope.identity(of: first.url().absoluteString))]
        }
        try await device.signIn(at: second)
        try await device.signIn(at: first)
        #expect(await device.sent() == (same ? ["li_ahead"] : []), "a stand went to another user, or the own one waits for good")
        #expect(device.storage.dict["li_ahead"] == nil)
    }

    // MARK: The positions kept on the device

    /// A book kept at 31 and sent at 30 on this device, ten minutes ago.
    private func keepABook() -> String {
        let id = "li_\(UUID().uuidString)"
        ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        ListeningStore.noteFlushed(id, position: 30, atMs: RestoreAsksFirstTests.ago(11), epoch: nil)
        return id
    }

    @Test("another user at the same server begins a book at their own place and nothing of the kept one is written; the first user finds it again",
          .needsAudio, .ownWidgetFiles)
    func aKeptPositionIsOfItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let device = Device(at: server, user: Self.anna)
        let id = keepABook()
        try await device.signIn(at: server)

        let books = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 45, minutesAgo: 600)
        let model = PlayerViewModel(provider: books, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await books.fetchItemDetail(itemId: id))
        #expect(model.currentTime == 45, "the book begins where the user before stopped")
        await model.reconcileWithServer()
        #expect(books.writes.isEmpty, "the place of the user before was written for the next one: \(books.writes)")
        model.stop()
        await model.stopRound?.value // may be nil: a silent player's stop asks nothing here
        #expect(ListeningStore.position(id) == nil && ListeningStore.flushed(id) == nil, "a place of the user before is shown")

        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == 31, "the place of the first user is lost")
        #expect(ListeningStore.flushed(id)?.first == 30)
    }

    /// The first start found nobody signed in and nobody noted; then somebody
    /// signs in.
    private func signInAfterNobody(at server: LoopbackServer) async throws -> Device {
        let device = Device(at: server, user: nil)
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        device.storage.dict = [:]
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        try await device.signIn(at: server)
        return device
    }

    /// Nothing plays: the title is really loaded, its engine is not needed.
    @Test("a place nobody named begins the book for the one signed in now, and opening it writes nothing to the server or into the queue; what is heard on goes out",
          .heldTrack, .ownWidgetFiles, arguments: [true, false])
    func aPlaceOfNobodyIsNotSentByOpening(answered: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.anna))
        defer { server.stop() }
        let id = keepABook()
        let device = try await signInAfterNobody(at: server)
        try #require(ListeningStore.position(id) == 31, "the precondition: the place is usable")

        let books = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: id, position: 12, minutesAgo: 600)
        let model = PlayerViewModel(provider: books, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { if !model.isStopped { model.stop() } }
        model.syncQueue = device.queue
        if answered {
            await model.load(item: try await books.fetchItemDetail(itemId: id))
        } else {
            books.offline = true
            await model.load(item: books.kept, isOfflineFallback: true, detailIsKept: true)
        }
        model.player = nil
        #expect(model.currentTime == 31, "the place is not usable")
        // The timer runs on while nothing plays.
        await model.syncProgress(.tick)
        #expect(device.queue.pendingUpdate(itemId: id) == nil, "opening the book put the place of nobody known into the queue")
        books.offline = false
        await model.reconcileWithServer()
        await model.syncProgress(.tick)
        #expect(books.writes.isEmpty, "opening the book sent the place of nobody known: \(books.writes)")
        #expect(device.queue.pendingUpdate(itemId: id) == nil)
        #expect(model.currentTime == 31 && ListeningStore.position(id) == 31, "the place is gone from the device")

        // Heard on.
        model.eventSinceLoad = true
        model.isPlaying = true
        model.currentTime = 37
        await model.syncProgress(.tick)
        #expect(books.writes == [37], "what was heard since is held back: \(books.writes)")
        model.stop()
        await model.stopRound?.value // may be nil: the stop above set it
        // Opened again: from here on it is the listener's own place.
        #expect((ListeningStore.position(id) ?? 0) >= 37)
    }

    @Test("the silent restore at a start opens the last title at the place of nobody known and sends nothing", .ownWidgetFiles)
    func theRestoreSendsNoPlaceOfNobody() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.anna))
        defer { server.stop() }
        let host = try TitleHost()
        defer { host.remove() }
        let id = keepABook()
        AppStorageKeys.lastPlayedItemIdValue = id
        _ = try await signInAfterNobody(at: server)
        try #require(AppStorageKeys.lastPlayedItemIdValue == id, "the precondition: the last title is usable")
        let coordinator = host.coordinator()
        coordinator._testStandbyAnswer = { TitleHost.item($0) }
        await Reachability.$assumed.withValue(true) { await coordinator.restoreLastSession(from: []) }
        let model = try #require(coordinator.viewModel, "the restore opened nothing")
        #expect(model.currentTime == 31, "the last title begins elsewhere")
        await model.syncProgress(.tick)
        #expect(host.written.isEmpty, "the restore sent the place of nobody known: \(host.written)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: id) == nil)
        model.stop()
        await model.stopRound?.value // may be nil: a silent player's stop asks nothing here
    }

    /// The access names the id, `api/me` does not answer.
    @Test("an id only the access named at the first sign-in ever is not taken for the server's at the next start, and the server is asked", .ownWidgetFiles)
    func aFirstSignInNamedByTheAccess() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let queue = Device(at: server, user: nil).queue
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        KeychainStore.delete(forKey: KeychainKey.serverURL)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        let auth = AuthViewModel(syncQueue: queue)
        auth.serverURLString = server.url().absoluteString
        auth.loginMode = .token
        auth.apiToken = Self.access(of: Self.anna, name: "anna")
        await auth.connect()
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == Self.anna,
                     "the precondition: the access names the id: \(auth.errorMessage ?? "-")")
        // The next start.
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: queue)
        #expect(AppStorageKeys.string(AppStorageKeys.absUserByServer) != Self.anna, "an id read out of the access counts as named by the server")
        server.reply(Self.answers(Self.anna))
        await AuthViewModel(syncQueue: queue).learnUser()
        #expect(AppStorageKeys.string(AppStorageKeys.absUserByServer) == Self.anna, "the server is not asked for the id")
    }

    @Test("while nobody knows who signed in no kept position begins a book; it returns for the same user and waits for them past another",
          .ownWidgetFiles, arguments: [true, false])
    func anOpenQuestionHoldsTheKeptPositions(same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let id = keepABook()
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == nil, "a kept position begins a book of nobody known")
        // Heard since by whoever signed in.
        let since = "li_\(UUID().uuidString)"
        ListeningStore.record(since, position: 7, duration: 60, atMs: RestoreAsksFirstTests.ago(0))

        server.reply(Self.answers(same ? Self.anna : Self.ben))
        await device.auth.learnUser()
        #expect(ListeningStore.position(id) == (same ? 31 : nil))
        #expect(ListeningStore.position(since) == 7, "what was heard since the sign-in is gone")
        guard !same else { return }
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == 31, "the place of the first user is lost")
        #expect(ListeningStore.position(since) == nil, "the place of the second user is shown to the first")
    }

    @Test("a title that plays on while nobody knows who signed in stays the first user's, also what they heard since", .needsAudio, .ownWidgetFiles)
    func aTitleThatPlaysOnIsOfItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let device = Device(at: server, user: Self.anna)
        let id = keepABook()
        let books = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 5, minutesAgo: 600)
        let model = PlayerViewModel(provider: books, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await books.fetchItemDetail(itemId: id))
        AppSession.shared.playerCoordinator._testAdopt(model)
        defer { AppSession.shared.playerCoordinator.endPlayback(ownedBy: { $0 == id }, replaced: true) }

        try await device.signIn(at: server)
        // The clock of the player goes on writing.
        ListeningStore.record(id, position: 40, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        server.reply(Self.answers(Self.ben))
        await device.auth.learnUser()
        #expect(ListeningStore.position(id) == nil, "the place of the first user is shown to the second")
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == 40, "what the first user heard since is lost")
    }

    /// The second address may be the same server under another name: its
    /// books then carry the same ids.
    @Test("a person at another address begins no book at the place of the one before and is told none of their titles, also while nobody knows who that is; back at the first only their user finds them",
          .ownWidgetFiles, arguments: [true, false], [Self.ben, ""])
    func aDetourHoldsTheKeptPositions(same: Bool, there user: String) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(same ? Self.anna : Self.ben))
        let second = try await LoopbackServer.start(Self.answers(user))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: Self.anna)
        let id = keepABook()
        AppStorageKeys.heardLastItemIdValue = id
        try await device.signIn(at: second)
        #expect(ListeningStore.position(id) == nil && ListeningStore.flushed(id) == nil,
                "the book of the next person begins where the one before stopped")
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "the next person is told what the one before heard last")
        // Heard there, one of them the same book.
        let there = "li_\(UUID().uuidString)"
        for heard in [id, there] { ListeningStore.record(heard, position: 9, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 1) }
        try await device.signIn(at: first)
        // Known by name at both addresses, the second user took their own along.
        let own: Double? = !same && user == Self.ben ? 9 : nil
        #expect(ListeningStore.position(id) == (same ? 31 : own), "the place of the first user is lost, or shown to the second")
        #expect(ListeningStore.position(there) == own, "a place of somebody at the other address is shown at the first one")
        guard !same else { return }
        first.reply(Self.answers(Self.anna))
        try await device.signIn(at: first)
        #expect(ListeningStore.position(id) == 31, "the place of the first user is lost")
    }

    @Test("titles without this server keep their positions at a change of its user", .ownWidgetFiles)
    func otherSourcesKeepTheirPositions() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let others = ["rss:episode", "local:book", "sub:album:7", "jf:book:7"]
        for id in others { ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(10)) }
        try await device.signIn(at: server)
        #expect(others.filter { ListeningStore.backup($0) == nil }.isEmpty)
    }

    @Test("an episode of the server is of its user like a book: the next one does not begin at its place, the first finds it again", .ownWidgetFiles)
    func anEpisodeOfTheServerIsOfItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let id = "abspod:show-\(UUID().uuidString):one"
        ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == nil, "the episode begins where the user before stopped")
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(ListeningStore.position(id) == 12, "the place of the first user is lost")
    }

    @Test("the pot of the devices does not bring back the place of an episode held for another user, nor lose it; a later one comes in",
          arguments: [true, false])
    func thePotBringsNoHeldPlace(whole: Bool) {
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let id = "abspod:show-\(UUID().uuidString):one"
        ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        let pot = StandCarrierTests.RecordingCarrier()
        pot.held = [id: ListeningStore.backup(id) ?? []]
        HeldStands(defaults: AppStorageKeys.store)
            .take(from: .init(service: .audiobookshelf, server: "https://abs.example", user: Self.anna, change: 0), playing: nil)
        AppStorageKeys.set(Self.ben, for: AppStorageKeys.absSignedInUser)
        let sync = PodcastCloudSync(carrier: pot, defaults: AppStorageKeys.store, standsMarked: { _ in false })
        func pass() { if whole { sync.reconcile() } else { sync.reconcile(changedId: id) } }
        pass()
        #expect(ListeningStore.position(id) == nil, "the pot brought the place of the user before back")
        #expect(pot.held[id]?.first == 12, "the place left the pot, and every other device with it")
        ListeningStore.record(id, position: 3, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        pot.held[id] = [40, RestoreAsksFirstTests.ago(1), 60]
        pass()
        #expect(ListeningStore.position(id) == 40, "a place made since on another device does not come in")
    }

    /// Another person at `server` as an update can find them noted: their
    /// sign-in was marked, and the app ended before it was through.
    static func noteAChange(at server: String) {
        AppStorageKeys.store.set([ABSServerScope.identity(of: server): ["switched": true]], forKey: AppStorageKeys.syncQueueHeldServers)
    }

    @Test("after a change of person a row of the queue that never reads does not put the look at the old places off; what is heard since the first start is not old")
    func anUnreadRowDoesNotPutTheReviewOff() async {
        let server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        Self.noteAChange(at: server)
        let (id, late, since) = (keepABook(), "li_\(UUID().uuidString)", "li_\(UUID().uuidString)")
        let storage = SyncQueueSwitchTests.Storage()
        storage.startIncomplete = true
        let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        let held = HeldStands(defaults: AppStorageKeys.store)
        held.reviewOld(waiting: queue)
        ListeningStore.record(since, position: 5, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 1000)
        // The row reads at a later start.
        storage.startIncomplete = false
        storage.dict[late] = .init(currentTime: 31, duration: 60, isFinished: false, queuedAt: RestoreAsksFirstTests.ago(10), server: server)
        held.reviewOld(waiting: queue)
        held.judgeOld(where: { _ in true }) { _ in nil }
        #expect(ListeningStore.position(id) == nil, "the old place was never looked at")
        #expect(!queue.hasPendingUpdate(itemId: late), "a row read late goes out without a proof")
        #expect(ListeningStore.position(since) == 5, "what was heard since the first start counts as old")
        held.reviewOld(waiting: queue)
        #expect(!queue.hasPendingUpdate(itemId: late), "the next start takes the verdict back")
    }

    /// A table that reads once it is told to.
    final class LateTable: Sendable { let reads = Mutex(false) }

    @Test("positions that did not read at the sign-in leave with their user once they read, what was heard since stays; is that user back by then, they stay",
          arguments: [false, true])
    func aTableThatReadsLate(isBack: Bool) {
        let (defaults, table) = (AppStorageKeys.store, LateTable())
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.ben, for: AppStorageKeys.absSignedInUser)
        defaults.set(true, forKey: ListeningStore.movedKey)
        let (id, since) = ("li_\(UUID().uuidString)", "li_\(UUID().uuidString)")
        let row: [Double] = [31, RestoreAsksFirstTests.ago(10), 60]
        ListeningStore.installTable(for: defaults) {
            guard table.reads.withLock({ $0 }) else { throw URLError(.cannotOpenFile) }
            return ListeningStore.Stock(backups: [id: row])
        }
        HeldStands(defaults: defaults).take(from: .init(service: .audiobookshelf, server: "https://abs.example", user: Self.anna, change: 0), playing: nil)
        ListeningStore.record(since, position: 5, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 1000)
        if isBack {
            AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
            HeldStands(defaults: defaults).settle()
        }
        table.reads.withLock { $0 = true }
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.position(id) == (isBack ? 31 : nil), "a place is there for the next user, or gone for its own")
        #expect(ListeningStore.position(since) == 5)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        HeldStands(defaults: defaults).settle()
        #expect(ListeningStore.position(id) == 31, "the place of the first user is lost")
    }

    @Test("a title that plays on through a sign-in nobody can place stays its user's, also when the table reads only later")
    func aTitlePlaysOnWhileTheTableDoesNotRead() {
        let (defaults, table, server) = (AppStorageKeys.store, LateTable(), "https://abs.example")
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        defaults.set(true, forKey: ListeningStore.movedKey)
        let id = "li_\(UUID().uuidString)"
        let row: [Double] = [31, RestoreAsksFirstTests.ago(10), 60]
        ListeningStore.installTable(for: defaults) {
            guard table.reads.withLock({ $0 }) else { throw URLError(.cannotOpenFile) }
            return ListeningStore.Stock(backups: [id: row])
        }
        AppStorageKeys.set(id, for: AppStorageKeys.lastPlayedItemId)
        let held = HeldStands(defaults: defaults)
        held.take(from: .init(service: .audiobookshelf, server: server, user: Self.anna, change: 0), playing: id)
        AppStorageKeys.noteABSAccountChange(at: server)
        AppStorageKeys.set(true, for: AppStorageKeys.absUserUnanswered)
        table.reads.withLock { $0 = true }
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        // The player goes on, then the server names another user.
        ListeningStore.record(id, position: 44, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 1000)
        AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered)
        AppStorageKeys.set(Self.ben, for: AppStorageKeys.absSignedInUser)
        held.settleLastTitles()
        held.settle()
        #expect(ListeningStore.position(id) == nil, "what the first user heard since is the next one's")
        #expect(AppStorageKeys.string(AppStorageKeys.lastPlayedItemId) == nil, "their title waits for the next one")
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        held.settleLastTitles()
        held.settle()
        #expect(ListeningStore.position(id) == 44 && AppStorageKeys.string(AppStorageKeys.lastPlayedItemId) == id, "they are lost for their user")
    }

    @Test("a write of the queue that lands after the account was replaced notes no sent position; one that lands for its own account does",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func aLateWriteOfTheQueueNotesNothing(isReplaced: Bool) async {
        AbsSignIn.hold()
        let storage = SyncQueueSwitchTests.Storage()
        let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        let id = "li_\(UUID().uuidString)"
        await queue.enqueue(itemId: id, currentTime: 20, duration: 60, isFinished: false)
        let books = HaltStandTests.Server(file: "", position: 5)
        books.holdsNextWrite = true
        let pass = Task { await queue.flush { _ in ProgressTarget(key: "main", client: books) } }
        await books.untilHolding()
        if isReplaced { AbsSignIn.replace() }
        books.release()
        await pass.value
        #expect(books.position == 20, "the precondition: the write landed")
        #expect(ListeningStore.flushed(id)?.first == (isReplaced ? nil : 20), "the sent place of the user before begins the next one's book, or the own one is not noted")
    }

    // MARK: Nothing is deleted at a change

    @Test("what waits of a user who left waits for them: another user neither sends nor sees it, a stand and a mark go out once they are back",
          .ownWidgetFiles)
    func whatWaitsWaitsForItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        queueMarks("before")
        try await device.signIn(at: server)
        #expect(await device.sent().isEmpty)
        await pass(of: server)
        #expect(marksSent(to: server).isEmpty)
        #expect(device.queue.allPending().isEmpty && device.queue.pendingUpdate(itemId: "a") == nil, "the next user sees it")

        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(await device.sent() == ["a"], "a stand was deleted at the change")
        await pass(of: server)
        #expect(marksSent(to: server) == ["/api/me/progress/show/before"], "a mark was deleted at the change")
    }

    @Test("two users with a stand of the same book: neither takes the place of the other's", .ownWidgetFiles)
    func twoStandsOfOneBook() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        try await device.signIn(at: server)
        #expect(device.queue.pendingUpdate(itemId: "a") == nil, "the place of the one before begins the book of nobody known")
        await device.queue.enqueue(itemId: "a", currentTime: 70, duration: 100, isFinished: false)
        #expect(device.queue.pendingUpdate(itemId: "a")?.currentTime == 70)
        server.reply(Self.answers(Self.ben))
        await device.auth.learnUser()
        #expect(await device.sent() == ["a"], "the stand of the second user does not go out")
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(await device.sent() == ["a"], "the stand of the first user is lost")
    }

    /// A server that knows one book at one place.
    final class Knowing: ProgressSyncAPI {
        let answer: [String: BookProgress]
        var written: [String] = []
        init(_ id: String, at place: Double?) {
            answer = place.map { [id: BookProgress(fraction: 0, isFinished: false, lastUpdate: RestoreAsksFirstTests.ago(11), currentTime: $0)] } ?? [:]
        }
        /// Every one of `ids` at `place`, as old as the one above.
        init(_ ids: [String], at place: Double) {
            answer = Dictionary(uniqueKeysWithValues: ids.map {
                ($0, BookProgress(fraction: 0, isFinished: false, lastUpdate: RestoreAsksFirstTests.ago(11), currentTime: place))
            })
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { answer }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws { written.append(itemId) }
    }

    // MARK: The same user under a new address

    @Test("only the ids Audiobookshelf makes by chance tell one user from every other; everything else says nothing",
          arguments: [(Self.anna, true), ("9F1C2D3E-4B5A-4C6D-8E7F-0123456789AB", true), ("usr_a1b2c3d4e5f6g7h8i9", true),
                      ("root", false), ("", false), ("anna", false), ("1", false), ("usr_", false), ("usr_anna", false), ("usr_a1b2c3d4-5f6g7h8i9", false),
                      ("00000000-0000-0000-0000-000000000000", false), ("11111111-1111-1111-8111-111111111111", false),
                      ("11111111-1111-4111-7111-111111111111", false), ("11111111-1111-4111-8111-11111111111g", false),
                      (Self.anna + "\n", false)] as [(String, Bool)])
    func theIdsMadeByChance(id: String, random: Bool) {
        #expect(ServerAddressSwitch.isRandomId(id) == random)
    }

    /// `updated`: a build before noted the id, which it only took from the
    /// server's answer, and the old address never answers again.
    /// `onlyByTheAccess`: this build read the id out of the access.
    /// `staleNote`: the note of a build before names another one than the
    /// access that is stored.
    enum NewAddress: CaseIterable { case sameUser, anotherUser, root, updated, onlyByTheAccess, staleNote, unanswered }

    @Test("under a new address what waits goes on with the user whom both servers name by one id made by chance, and with nobody else",
          .ownWidgetFiles, arguments: NewAddress.allCases)
    func aNewAddressOfTheSameUser(_ way: NewAddress) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let user = way == .root ? "root" : Self.anna
        let first = try await LoopbackServer.start(Self.answers(user))
        let second = try await LoopbackServer.start(Self.answers(way == .anotherUser ? Self.ben : way == .unanswered ? "" : user))
        defer { first.stop(); second.stop() }
        let access: String = switch way {
        case .staleNote: Self.access(of: Self.ben, name: "ben")
        case .onlyByTheAccess: Self.access(of: user, name: "anna")
        default: "token-of-before"
        }
        let device = Device(at: first, user: way == .onlyByTheAccess ? nil : user, access: access)
        switch way {
        case .updated, .staleNote: HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        case .onlyByTheAccess:
            first.reply(Self.answersTheNewAccess(user))
            await device.auth.learnUser()
            try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == user, "the precondition: the access names the id")
            // The next start is no first one.
            HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        default: try await device.signIn(at: first)
        }
        let former = try #require(AccountStamp.now(.audiobookshelf))
        let marks = BookmarkQueue(store: AppStorageKeys.store)
        marks.enqueue(.create(itemId: "li_waiting", time: 30, title: "waits"))
        queueMarks("one")
        #expect(HeldStands(defaults: AppStorageKeys.store).lay(.init(backups: ["li_held": [7, RestoreAsksFirstTests.ago(10), 60]]), for: former))
        HeldStands(defaults: AppStorageKeys.store).keepLastTitles(waiting: "li_held", heardLast: nil, for: former)

        try await device.signIn(at: second)
        // A write of the address before that ends only now.
        await device.queue.enqueue(itemId: "li_late", currentTime: 5, duration: 100, isFinished: false, account: former)
        let goesOn = way == .sameUser || way == .updated
        #expect(await device.sent().sorted() == (goesOn ? ["a", "li_late"] : []))
        #expect(goesOn || device.storage.dict["a"] != nil, "what waits for the address before is gone")
        let source = BookmarkQueueTests.HookProvider()
        await marks.flush(provider: source)
        #expect(source.created == (goesOn ? [30] : []))
        await pass(of: second)
        #expect(marksSent(to: second) == (goesOn ? ["/api/me/progress/show/one"] : []))
        #expect(ListeningStore.position("li_held") == (goesOn ? 7 : nil))
        #expect((AppStorageKeys.string(AppStorageKeys.lastPlayedItemId) == "li_held") == goesOn, "the title that waited does not go along with its places")
        #expect(!second.requests.contains { $0.header("Authorization") == "Bearer token-of-before" }, "the access went along")
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken) == .value("token-new"))
    }

    /// What a pass sent leaves only the place noted as sent.
    @Test("the same user under a new address opens a book without a network where they stopped, also where the last place was sent; it does not count as sent there",
          .ownWidgetFiles, arguments: [false, true])
    func aSentPlaceGoesAlong(isKeptToo: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(Self.anna))
        let second = try await LoopbackServer.start(Self.answers(Self.anna))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: Self.anna)
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)
        let (id, sentAt) = ("li_\(UUID().uuidString)", RestoreAsksFirstTests.ago(10))
        ListeningStore.noteFlushed(id, position: 40, atMs: sentAt, epoch: nil)
        if isKeptToo { ListeningStore.record(id, position: 45, duration: 60, atMs: RestoreAsksFirstTests.ago(5)) }
        try await device.signIn(at: second)
        second.stop()
        #expect(ListeningStore.position(id) == (isKeptToo ? 45 : 40), "a downloaded book begins elsewhere")
        #expect(ListeningStore.flushed(id) == nil, "what the first address took counts as sent at the second")
        #expect(isKeptToo || ListeningStore.backup(id)?.dropFirst().first == sentAt, "the place looks younger than it is")
    }

    /// `comesBack`: the first user is the one who signs in last, not a third.
    @Test("the first user at one address, a second one at another, then the first there too: what waits of the first goes on with them, nothing of the second, and a third gets neither",
          .ownWidgetFiles, arguments: [true, false])
    func twoUsersAndTwoAddresses(comesBack: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let first = try await LoopbackServer.start(Self.answers(Self.anna))
        let second = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: Self.anna)
        try await device.signIn(at: first)
        let former = try #require(AccountStamp.now(.audiobookshelf))
        let marks = BookmarkQueue(store: AppStorageKeys.store)
        marks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of the first"))
        queueMarks("one")
        let held = HeldStands(defaults: AppStorageKeys.store)
        #expect(held.lay(.init(backups: ["li_held": [7, RestoreAsksFirstTests.ago(10), 60]]), for: former))
        held.keepLastTitles(waiting: "li_held", heardLast: nil, for: former)

        try await device.signIn(at: second)
        #expect(await device.sent().isEmpty, "a stand of the first user went out for the second")
        await device.queue.enqueue(itemId: "li_second", currentTime: 5, duration: 100, isFinished: false)
        queueMarks("two")

        second.reply(Self.answers(comesBack ? Self.anna : "33333333-3333-4333-8333-333333333333"))
        try await device.signIn(at: second)
        #expect(await device.sent() == (comesBack ? ["a"] : []))
        #expect(comesBack || device.storage.dict["a"] != nil, "what waits for the first user is gone")
        let source = BookmarkQueueTests.HookProvider()
        await marks.flush(provider: source)
        #expect(source.created == (comesBack ? [30] : []))
        await pass(of: second)
        #expect(marksSent(to: second) == (comesBack ? ["/api/me/progress/show/one"] : []))
        #expect(ListeningStore.position("li_held") == (comesBack ? 7 : nil))
        #expect((AppStorageKeys.string(AppStorageKeys.lastPlayedItemId) == "li_held") == comesBack)
    }

    @Test("a second server from a backup of the first: nothing older goes over something younger there, what is younger here goes",
          .ownWidgetFiles)
    func aSecondServerFromABackup() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        func progress(_ episode: String, _ minutes: Double) -> String {
            #"{"libraryItemId":"show","episodeId":"\#(episode)","currentTime":5,"progress":0.1,"isFinished":false,"lastUpdate":\#(Int(RestoreAsksFirstTests.ago(minutes)))}"#
        }
        let places = [progress("one", 1), progress("two", 20), progress("then", 20)].joined(separator: ",")
        let known = #"{"id":"\#(Self.anna)","mediaProgress":[\#(places)]}"#
        let answer = Self.answers(Self.anna)
        let first = try await LoopbackServer.start(answer)
        let second = try await LoopbackServer.start { request in
            request.path == "/api/me" ? .answer(.json(known)) : answer(request)
        }
        defer { first.stop(); second.stop() }
        let device = Device(at: first, user: Self.anna)
        try await device.signIn(at: first)
        let former = ABSServerScope.identity(of: first.url().absoluteString)
        func waiting(_ minutes: Double, finished: Bool = false) -> SyncQueue.PendingUpdate {
            .init(currentTime: 50, duration: 60, isFinished: finished, queuedAt: RestoreAsksFirstTests.ago(minutes), server: former)
        }
        device.storage.dict = ["old": waiting(30), "old-finished": waiting(30, finished: true), "young": waiting(5)]
        let book = keepABook()
        // Marked ten minutes ago: between the two places the second server holds.
        for episode in ["one", "two"] {
            ListeningStore.record("abspod:show:\(episode)", position: 600, duration: 600, atMs: RestoreAsksFirstTests.ago(10))
        }
        queueMarks("one", "two")

        try await device.signIn(at: second)
        #expect(ListeningStore.position(book) == 31)
        #expect(ListeningStore.flushed(book) == nil, "what the first server took counts as this device's own at the second")
        let api = Knowing(["old", "old-finished", "young"], at: 12)
        await device.queue.flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written == ["young"], "an older stand goes over a younger one")
        #expect(device.storage.dict.isEmpty, "the younger place there does not win")
        await pass(of: second)
        #expect(marksSent(to: second) == ["/api/me/progress/show/two"], "an older mark goes over a younger place")
        #expect(AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites)?.isEmpty != false)
        // Made after the move: no place is kept under the server's id, as for an episode of a feed.
        queueMarks("then")
        await pass(of: second)
        #expect(marksSent(to: second) == ["then", "two"].map { "/api/me/progress/show/\($0)" }, "a mark made since gives way to an older place")
    }

    @Test("after a change of person an old unsent place is of nobody once somebody else signs in: the one before does not get it back unproven")
    func anOldUnsentPlaceEndsWithTheSignIn() {
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        Self.noteAChange(at: "https://abs.example")
        let id = keepABook()
        let held = HeldStands(defaults: AppStorageKeys.store)
        held.reviewOld(waiting: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        held.take(from: .init(service: .audiobookshelf, server: "https://abs.example", user: Self.anna, change: 0), playing: nil)
        #expect(ListeningStore.position(id) == nil)
        held.settle()
        #expect(ListeningStore.position(id) == nil, "a place without a proof came back as this person's")
    }

    @Test("after a change of person a book that began at an old place without a network goes to the server's place once it answers, and the old one is not written",
          .needsAudio)
    func anOfflineStartAtAnOldPlace() async throws {
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        Self.noteAChange(at: "https://abs.example")
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = keepABook()
        HeldStands(defaults: AppStorageKeys.store)
            .reviewOld(waiting: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        let books = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 12, minutesAgo: 600)
        books.offline = true
        let model = PlayerViewModel(provider: books, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: books.kept, isOfflineFallback: true, detailIsKept: true)
        #expect(model.currentTime == 31, "without a network the old place is not usable")
        books.offline = false
        await model.reconcileWithServer()
        #expect(model.currentTime == 12, "an old place without a proof goes over the server's")
        #expect(!books.writes.contains { $0 > 20 }, "the old place was written: \(books.writes)")
        model.stop()
        await model.stopRound?.value // may be nil: a silent player's stop asks nothing here
    }

    @Test("Fence: the first start names what an older build left, bookmarks too, and every answer of the server judges the old places", .needsTheSources)
    func theOldPlacesAreAsked() throws {
        #expect(try FetchAnswerTests.squeezedSource("Sources/MaerApp.swift")
            .contains("reviewOld(waiting: SyncQueue.shared) BookmarkQueue.shared.nameOwn()"))
        for file in ["Networking/SyncQueue", "ViewModels/PlayerCoordinator", "ViewModels/PlayerViewModel+Sync", "ViewModels/LibraryViewModel"] {
            #expect(try FetchAnswerTests.squeezedSource("Sources/\(file).swift").contains(".judgeOld("), "\(file)")
        }
    }

    // MARK: The title heard last

    @Test("the title heard last at a server is of its user: the next one is told their own or none, the first finds it again", .ownWidgetFiles)
    func theTitleHeardLastIsOfItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let (ofAnna, ofBen) = (keepABook(), "li_\(UUID().uuidString)")
        AppStorageKeys.heardLastItemIdValue = ofAnna
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "the next user is told what the one before heard last")

        AppStorageKeys.heardLastItemIdValue = ofBen
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == ofAnna, "the title of the first user is lost")
        server.reply(Self.answers(Self.ben))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == ofBen, "the title of the second user is lost")

        // What belongs to no server is the device's, and the later one stays.
        let feed = "rss:\(UUID().uuidString)"
        AppStorageKeys.heardLastItemIdValue = feed
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == feed, "an episode of a feed left with a user of the server")
    }

    @Test("while nobody knows who signed in the title heard last is not named; it returns for the same user and waits for them past another",
          .ownWidgetFiles, arguments: [true, false])
    func anOpenQuestionHoldsTheTitleHeardLast(same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let id = keepABook()
        AppStorageKeys.heardLastItemIdValue = id
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "a title is named to nobody known")
        server.reply(Self.answers(same ? Self.anna : Self.ben))
        await device.auth.learnUser()
        #expect(AppStorageKeys.heardLastItemIdValue == (same ? id : nil))
        guard !same else { return }
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.heardLastItemIdValue == id, "the title of the first user is lost")
    }

    @Test("a title that played on past the sign-in and was heard to its end is the first user's", .ownWidgetFiles)
    func aTitleHeardToItsEndPastTheSignIn() async {
        let server = "https://abs-\(UUID().uuidString.lowercased()).example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let id = keepABook()
        HeldStands(defaults: AppStorageKeys.store).take(from: .init(service: .audiobookshelf, server: server, user: Self.anna, change: 0), playing: id)
        AppStorageKeys.set(Self.ben, for: AppStorageKeys.absSignedInUser)
        AppStorageKeys.heardLastItemIdValue = id
        AppSession.shared.notifySourcesChanged()
        await eventually("the title leaves the next user") { AppStorageKeys.heardLastItemIdValue == nil }
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        AppSession.shared.notifySourcesChanged()
        await eventually("the first user finds the title again") { AppStorageKeys.heardLastItemIdValue == id }
    }

    /// What the server knows of the one signed in now, as it answers the
    /// list of all places; `leaves`: somebody else signs in before it did.
    enum OldTitle: CaseIterable { case proven, unproven, leaves, heardSince }

    @Test("after a change of person the title that waits and the one heard last from before it stay in view until the server answered; unproven they are nobody's, and what was heard since stays",
          arguments: OldTitle.allCases, [false, true])
    func anOldLastTitle(_ way: OldTitle, wasSent: Bool) {
        let server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let (waits, heard) = ("li_\(UUID().uuidString)", "li_\(UUID().uuidString)")
        for id in [waits, heard] {
            if wasSent {
                ListeningStore.noteFlushed(id, position: 31, atMs: RestoreAsksFirstTests.ago(10), epoch: nil)
            } else {
                ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
            }
        }
        AppStorageKeys.lastPlayedItemIdValue = waits
        AppStorageKeys.heardLastItemIdValue = heard
        func inView() -> [String?] { [AppStorageKeys.lastPlayedItemIdValue, AppStorageKeys.heardLastItemIdValue] }
        // Between the old places and what is heard from now on.
        Self.noteAChange(at: server)
        let held = HeldStands(defaults: AppStorageKeys.store)
        held.reviewOld(waiting: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        #expect(inView() == [waits, heard], "gone before the server was asked")
        if way == .heardSince {
            for id in [waits, heard] { ListeningStore.record(id, position: 40, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 1000) }
        }
        if way == .leaves {
            let leaving = AccountStamp(service: .audiobookshelf, server: server, user: Self.anna, change: 0)
            held.takeLastTitles(from: leaving, playing: nil)
            held.take(from: leaving, playing: nil)
            // The same person again.
            held.settleLastTitles()
            held.settle()
        } else {
            let there = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: RestoreAsksFirstTests.ago(5), currentTime: 31)
            held.judgeOld(answer: way == .proven ? [waits: there, heard: there] : [:])
        }
        #expect(inView() == (way == .proven || way == .heardSince ? [waits, heard] : [nil, nil]))
        let kept = held.entries.filter { $0.account.user == nil }
        #expect(kept.compactMap(\.waitingTitle) + kept.compactMap(\.heardLast) == (way == .proven || way == .heardSince ? [] : [waits, heard]),
                "a title of nobody known is lost")
    }

    @Test("an old title the start put into the player leaves it with its pointer, not at the pause after the next play")
    func anOldTitleLeavesThePlayerAtOnce() async throws {
        let server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let id = keepABook()
        AppStorageKeys.lastPlayedItemIdValue = id
        Self.noteAChange(at: server)
        let held = HeldStands(defaults: AppStorageKeys.store)
        held.reviewOld(waiting: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        held.judgeOld(where: { $0 == id }) { _ in nil }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator.choiceStamps = { [AppStorageKeys.lastPlayedItemId: 5_000] }
        let media = LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil)
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: id, media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        var told: [Task<Void, Never>] = []
        for _ in 1...2 {
            library.noteServerAnswer([:], ownTitle: { coordinator.ownTitle },
                                     titleLeft: { told.append(Task { await coordinator.refreshStandbyFromTruth() }) })
        }
        try #require(AppStorageKeys.lastPlayedItemIdValue == nil, "the precondition: its pointer went")
        for task in told { await task.value }
        #expect(coordinator.activeItem == nil && coordinator.viewModel == nil, "the title stands in the player without its pointer")
        #expect(told.count == 1, "an answer that moved nothing asks the player")
    }

    enum InThePlayer: CaseIterable { case opened, restoredAndPlaying, restored }

    @Test("an old title nobody proved that the person opens or plays now keeps its place in the mini player when the list of all places comes before anything new was written; one the start only put there leaves",
          arguments: InThePlayer.allCases)
    func anOldTitleChosenNowStays(_ way: InThePlayer) {
        let server = "https://abs.example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let id = keepABook()
        AppStorageKeys.lastPlayedItemIdValue = id
        Self.noteAChange(at: server)
        let held = HeldStands(defaults: AppStorageKeys.store)
        held.reviewOld(waiting: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let media = LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil)
        let item = LibraryItem(id: id, media: media, addedAt: nil)
        if way == .opened {
            coordinator.beginOwnSession(item, origin: .gesture)
        } else {
            coordinator._seedActivePlayerForUITest(item: item, detail: LibraryItemDetail(id: id, media: media, userMediaProgress: nil),
                                                   chapters: [], currentChapterIndex: 0, isFallback: false)
            coordinator.viewModel?.isPlaying = way == .restoredAndPlaying
        }
        // The start asked about this title alone, and the server knew no place.
        held.judgeOld(where: { $0 == id }) { _ in nil }
        #expect(ListeningStore.position(id) == nil, "the precondition: the old place is nobody's")
        LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
            .noteServerAnswer([:], ownTitle: { coordinator.ownTitle })
        #expect(AppStorageKeys.lastPlayedItemIdValue == (way == .restored ? nil : id), "the next pause closes the player")
    }

    @Test("the title heard last at a music server is of its user: the next one is not told it, the first finds it again",
          .ownWidgetFiles, .timeLimit(.minutes(1)), arguments: ["subsonic", "jellyfin"])
    func theTitleHeardLastAtAMusicServer(kind: String) async {
        let url = "https://\(kind)-\(UUID().uuidString.lowercased()).example"
        let id = (kind == "subsonic" ? "sub:album:" : "jf:book:") + UUID().uuidString
        func signIn(_ user: String) {
            if kind == "subsonic" {
                SubsonicProvider.forgetAccessOnSwitch(to: url, user: user)
                AppStorageKeys.set(url, for: AppStorageKeys.subsonicServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.subsonicUsername)
            } else {
                JellyfinProvider.forgetAccessOnSwitch(to: url, user: user)
                AppStorageKeys.set(url, for: AppStorageKeys.jellyfinServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.jellyfinUsername)
            }
            AppSession.shared.notifySourcesChanged()
        }
        signIn("anna")
        AppStorageKeys.heardLastItemIdValue = id
        signIn("ben")
        #expect(AppStorageKeys.heardLastItemIdValue == nil, "the next user is told what the one before heard last")
        signIn("anna")
        await eventually("the first user finds the title again") { AppStorageKeys.heardLastItemIdValue == id }
    }

    // MARK: The title that waits

    @Test("the title that waits at a server is of its user: the next one is offered their own or none, the first finds it again", .ownWidgetFiles)
    func theWaitingTitleIsOfItsUser() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(Self.ben))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let (ofAnna, ofBen) = (keepABook(), "li_\(UUID().uuidString)")
        AppStorageKeys.lastPlayedItemIdValue = ofAnna
        try await device.signIn(at: server)
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "the next user is offered the title of the one before")
        AppStorageKeys.lastPlayedItemIdValue = ofBen
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.lastPlayedItemIdValue == ofAnna, "the title of the first user is lost")
        server.reply(Self.answers(Self.ben))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.lastPlayedItemIdValue == ofBen, "the title of the second user is lost")
        let feed = "rss:\(UUID().uuidString)"
        AppStorageKeys.lastPlayedItemIdValue = feed
        server.reply(Self.answers(Self.anna))
        try await device.signIn(at: server)
        #expect(AppStorageKeys.lastPlayedItemIdValue == feed, "an episode of a feed left with a user of the server")
    }

    @Test("while nobody knows who signed in the waiting title is not offered; it returns for the same user and waits for them past another",
          .ownWidgetFiles, arguments: [true, false])
    func anOpenQuestionHoldsTheWaitingTitle(same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        let id = keepABook()
        AppStorageKeys.lastPlayedItemIdValue = id
        try await device.signIn(at: server)
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil, "a title is offered to nobody known")
        server.reply(Self.answers(same ? Self.anna : Self.ben))
        await device.auth.learnUser()
        #expect(AppStorageKeys.lastPlayedItemIdValue == (same ? id : nil))
    }

    /// A title in the player keeps its pointer while the question is open:
    /// taken from under it, the player would end.
    @Test("the title that plays on past the sign-in leaves the next user once it is known who they are", .ownWidgetFiles)
    func aWaitingTitleThatPlayedOnPastTheSignIn() async {
        let server = "https://abs-\(UUID().uuidString.lowercased()).example"
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        let id = keepABook()
        AppStorageKeys.lastPlayedItemIdValue = id
        HeldStands(defaults: AppStorageKeys.store).take(from: .init(service: .audiobookshelf, server: server, user: Self.anna, change: 0), playing: id)
        AppStorageKeys.set(Self.ben, for: AppStorageKeys.absSignedInUser)
        AppSession.shared.notifySourcesChanged()
        await eventually("the title leaves the next user") { AppStorageKeys.lastPlayedItemIdValue == nil }
        AppStorageKeys.set(Self.anna, for: AppStorageKeys.absSignedInUser)
        AppSession.shared.notifySourcesChanged()
        await eventually("the first user finds the title again") { AppStorageKeys.lastPlayedItemIdValue == id }
    }

    @Test("another user at the same music server begins at their own place, the first user finds theirs again",
          .ownWidgetFiles, .timeLimit(.minutes(1)), arguments: ["subsonic", "jellyfin"])
    func aKeptPositionAtAMusicServer(kind: String) async {
        let url = "https://\(kind)-\(UUID().uuidString.lowercased()).example"
        let id = (kind == "subsonic" ? "sub:album:" : "jf:book:") + UUID().uuidString
        func signIn(_ user: String) {
            if kind == "subsonic" {
                SubsonicProvider.forgetAccessOnSwitch(to: url, user: user)
                AppStorageKeys.set(url, for: AppStorageKeys.subsonicServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.subsonicUsername)
            } else {
                JellyfinProvider.forgetAccessOnSwitch(to: url, user: user)
                AppStorageKeys.set(url, for: AppStorageKeys.jellyfinServerURL)
                AppStorageKeys.set(user, for: AppStorageKeys.jellyfinUsername)
            }
            AppSession.shared.notifySourcesChanged()
        }
        signIn("anna")
        ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
        signIn("ben")
        #expect(ListeningStore.position(id) == nil, "the title begins where the user before stopped")
        signIn("anna")
        await eventually("the first user finds the place again") { ListeningStore.position(id) == 31 }
    }

    @Test("Fence: a sign-in clears the places kept with the downloads", .needsTheSources)
    func aSignInClearsThePlacesOfTheDownloads() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/ViewModels/AuthViewModel.swift")
        #expect(sheet.contains("await DownloadManager.shared.forgetPlaces(of:"), "an offline start begins at the place of the user before")
        #expect(sheet.contains("BookmarkQueue.shared.forgetLists(of:"), "the bookmarks of the user before are shown to the next one")
    }

    @Test("Fence: an answer that lands after the account was replaced is not kept: a list of bookmarks, the place of a download", .needsTheSources)
    func aLateAnswerIsNotKept() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/Views/BookmarksSheet.swift")
        #expect(sheet.contains("guard !viewModel.isOfAnotherAccount else { throw SignInLeft() } BookmarkQueue.shared.cache(fresh, forItemId: itemId)"),
                "the list of the user before is kept for the next one")
        let opener = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerCoordinator.swift")
        #expect(opener.contains("detailIsKept = false if account?.isCurrent() ?? true { await downloads.updateCachedProgress("),
                "the place of the user before is kept with the download again")
    }

    @Test("the accounts of a server are counted once for http and https; another server counts for itself")
    func oneCountForBothSchemes() {
        let (plain, secure, other) = ("http://abs.example", "https://abs.example", "https://other.example")
        AppStorageKeys.noteABSAccountChange(at: plain)
        AppStorageKeys.noteABSAccountChange(at: plain)
        #expect(AppStorageKeys.absAccountChanges(at: secure) == 2, "after the move an older account reads as the present one")
        AppStorageKeys.noteABSAccountChange(at: secure)
        #expect(AppStorageKeys.absAccountChanges(at: plain) == 3 && AppStorageKeys.absAccountChanges(at: secure) == 3)
        #expect(AppStorageKeys.absAccountChanges(at: other) == 0)
    }

    @Test("a pass of the player before the bookmarks are sent leaves the same person's bookmark its way out")
    func aPassOfThePlayerKeepsTheBookmark() async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: nil, name: "anna")
        device.storage.dict = [:]
        let bookmarks = BookmarkQueue(store: AppStorageKeys.store)
        bookmarks.enqueue(.create(itemId: "li_waiting", time: 30, title: "of anna"))
        try await device.signIn(at: server, name: "anna")
        server.reply(Self.answers(Self.anna))
        await device.auth.learnUser()
        #expect(await device.sent().isEmpty)
        let source = BookmarkQueueTests.HookProvider()
        await AppHousekeeping.flushQueues(provider: source, sync: device.queue, bookmarks: bookmarks, auth: device.auth)
        #expect(source.created == [30], "the bookmark waits for good")
        #expect(device.queue.leftAccounts.isEmpty, "a note nothing needs stays")
    }

    @Test("a sign-out keeps the played marks that wait for the one who leaves: the same user sends them, another one never",
          .ownWidgetFiles, arguments: [(Self.anna, true), (Self.ben, false)])
    func aSignOutKeepsTheMarks(back: String, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(back))
        defer { server.stop() }
        let device = Device(at: server, user: Self.anna)
        queueMarks("before")
        device.auth.logout()
        #expect(device.queue.leftAccounts.waitingMarks() == 1, "the sign-out loses the mark")
        await ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: nil)).flushPendingPlayedWrites()
        #expect(marksSent(to: server).isEmpty && AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites)?.isEmpty != false,
                "signed out the mark is up for the next one")
        try await device.signIn(at: server)
        await pass(of: server)
        #expect(marksSent(to: server) == (same ? ["/api/me/progress/show/before"] : []))
        #expect(device.queue.leftAccounts.waitingMarks() == 0)
    }

    @Test("marked, signed out, signed in, unmarked, then it is the same user: the episode stays unmarked at the server, also when the server did not take it at once",
          .ownWidgetFiles, arguments: [false, true])
    func aNotedMarkNeverOverwritesANewerOne(refusedAtFirst: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start(Self.answers(""))
        defer { server.stop() }
        let device = Device(at: server, user: "anna")
        queueMarks("before", "then")
        device.auth.logout()
        try await device.signIn(at: server)
        let answer = Self.answers(nil)
        server.reply { request in refusedAtFirst && request.method == "PATCH" ? .answer(.status(403)) : answer(request) }
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "token-new"))
        await provider.setPlayed(LibraryItem(id: "abspod:show:before", media: nil, addedAt: nil), false)

        server.reply(Self.answers("anna"))
        await device.auth.learnUser()
        await pass(of: server)
        func sent(_ episode: String) -> [Bool] {
            server.requests.filter { $0.method == "PATCH" && $0.path == "/api/me/progress/show/\(episode)" }.compactMap {
                ((try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any])?["isFinished"] as? Bool
            }
        }
        #expect(!sent("before").contains(true), "the older mark went out after the newer one")
        #expect(sent("before").count >= (refusedAtFirst ? 2 : 1), "the newer mark never went out")
        #expect(sent("then") == [true], "a mark nobody touched since is lost")
        #expect(device.queue.leftAccounts.waitingMarks() == 0)
    }

    @Test("a sign-in nobody can place while a mark is under way: the marks behind it are not sent with its access")
    func theMarksBehindOneUnderWayStop() async throws {
        let gate = DispatchSemaphore(value: 0)
        let answer = Self.answers(nil)
        let server = try await LoopbackServer.start { request in
            if request.method == "PATCH" {
                gate.wait()
                gate.signal()
            }
            return answer(request)
        }
        defer { server.stop() }
        queueMarks("one", "two")
        let round = Task { await pass(of: server) }
        await eventually("the first mark is under way") { !marksSent(to: server).isEmpty }
        MusicAccountSwitch.noteAudiobookshelfSwitch()
        gate.signal()
        await round.value
        #expect(marksSent(to: server).count == 1, "a mark of the account before went out with the next access")
    }

    @Test("single sign-on brings no typed name: the one in its access confirms the same user where the older id does not, and denies nobody",
          arguments: [("anna", true), ("ben", false)])
    func theNameInTheNewAccessConfirms(before: String, same: Bool) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let (ended, fresh) = (Self.access(of: "usr_1", name: before), Self.access(of: Self.anna, name: "anna"))
        let taken = Self.answers(Self.anna)
        let server = try await LoopbackServer.start { request in
            request.header("Authorization") == "Bearer \(ended)" ? .answer(.status(401)) : taken(request)
        }
        defer { server.stop() }
        let device = Device(at: server, user: nil, access: ended)
        device.auth.serverURLString = server.url().absoluteString
        device.auth.loginMode = .token
        device.auth.apiToken = fresh
        await device.auth.connect()
        try #require(device.auth.apiClient.token == Secret(fresh), "the precondition: \(device.auth.errorMessage ?? "-")")
        #expect(await device.sent() == (same ? ["a"] : []))
        #expect(device.queue.sendableCount { _ in true } == (same ? 0 : 1), "a name nobody can check forgot a stand")
    }

    @Test("the same server under its other scheme takes the stands queued before, of the same user only; another server's wait",
          arguments: [("http", "https", "anna"), ("https", "http", "anna"), ("http", "https", "ben")])
    func theOtherSchemeIsTheSameServer(before: String, now: String, user: String) async {
        let store = AppStorageKeys.store
        let (old, new) = (ABSServerScope.identity(of: "\(before)://abs.example"), ABSServerScope.identity(of: "\(now)://abs.example"))
        let storage = SyncQueueSwitchTests.Storage()
        storage.dict = ["a": SyncQueueSwitchTests.entry(old), "b": SyncQueueSwitchTests.entry("https://other.example")]
        let queue = SyncQueue(storage: storage, defaults: store)
        store.set(old, forKey: AppStorageKeys.absSignedInServer)
        queue.leftAccounts.note(.init(id: "anna"), server: old, change: nil, takesMarks: false)
        store.set(new, forKey: AppStorageKeys.absSignedInServer)
        store.set(user, forKey: AppStorageKeys.absSignedInUser)
        let api = SyncQueueSwitchTests.API()
        await queue.flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written == (user == "anna" ? ["a"] : []), "a stand waits for a server that never comes back, or went to another user")
        #expect(storage.dict.keys.sorted() == ["b"])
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
