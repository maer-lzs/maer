// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import OSLog
import Security
import Synchronization
import Testing
@testable import Maer

/// Signing in, signing out and what an account leaves behind: where a
/// password may travel, what a round of the account before may still write,
/// and what is said when something could not be read.
@MainActor
@Suite(.ownStores)
struct AccountFaultTests {
    // MARK: - Audiobookshelf

    @Test("the password of a sign-in follows a redirect on its own host and to no other")
    func thePasswordStaysOnItsHost() async throws {
        let taken = #"{"user":{"id":"u","token":"t"}}"#
        let target = try await LoopbackServer.start { _ in .answer(.json(taken)) }
        defer { target.stop() }
        let port = target.port
        let server = try await LoopbackServer.start { _ in .answer(.redirect(to: "http://localhost:\(port)/login", status: 307)) }
        defer { server.stop() }
        let client = APIClient(baseURL: server.url(), token: nil)
        await #expect(throws: (any Error).self) { _ = try await client.login(username: "listener", password: "word-7") }
        #expect(target.requests.isEmpty, "the password reached another host")
        server.reply { _ in .answer(.redirect(to: "http://127.0.0.1:\(port)/login", status: 307)) }
        #expect(try await client.login(username: "listener", password: "word-7").access == "t",
                "a redirect on the server's own host no longer signs in")
    }

    @Test("an upload over an expired access renews it and sends the file again")
    func anUploadRenewsTheAccess() async throws {
        let server = try await LoopbackServer.start { request in
            if request.path == "/auth/refresh" {
                return .answer(.json(#"{"user":{"id":"u","accessToken":"new","refreshToken":"r2"}}"#))
            }
            return .answer(.status(request.header("Authorization") == "Bearer new" ? 200 : 401))
        }
        defer { server.stop() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let file = try folder.write(Data("sound".utf8), to: "one.mp3")
        let client = APIClient(baseURL: server.url(), token: "old")
        client.renewalDoor = SignOutSuites.TokenRenewalTests.MemoryDoor(renewal: "r1").door
        client.updateRenewal("r1")
        try await client.uploadAudiobook(libraryId: "l", folderId: "f", title: "Book", author: nil, description: nil,
                                         files: [(filename: "one.mp3", url: file)])
        let uploads = server.requests.filter { $0.path == "/api/upload" }
        #expect(uploads.count == 2 && uploads.last?.body == uploads.first?.body, "the second try sent another body")
    }

    @Test("signing out takes the sentence about the session along")
    func signingOutClearsTheSentence() {
        let auth = AuthViewModel()
        auth.errorMessage = "Session expired."
        auth.logout()
        #expect(auth.errorMessage == nil, "the sign-in form opens with the sentence of the session before")
    }

    @Test("the ways of signing in are asked once, however many sections of the form ask")
    func theWaysAreAskedOnce() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(#"{"app":"audiobookshelf","authMethods":["local"]}"#)) }
        defer { server.stop() }
        let auth = AuthViewModel()
        auth.serverURLString = server.url().absoluteString
        async let first: Void = auth.checkSignInMethods()
        async let second: Void = auth.checkSignInMethods()
        _ = await (first, second)
        #expect(auth.signInMethods != nil)
        #expect(server.requests.count == 1, "one address was asked \(server.requests.count) times at once")
    }

    // MARK: - What a person is told

    @Test("a server that does not answer is not called a missing network",
          arguments: [URLError.Code.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost])
    func aSilentServerIsNoMissingNetwork(code: URLError.Code) {
        #expect(ErrorSentence.of(URLError(code)) == String(localized: "Cannot reach the server.") + " (\(code.rawValue))")
    }

    @Test("a guard is not asked for at a public plain address without the consent")
    func theGuardIsNotAskedWithoutConsent() async {
        var asked = 0
        let said = await AccessGuard.sentence(after: "Refused.", address: "http://books-\(UUID().uuidString).example.com",
                                              ask: { _ in asked += 1; return .guardAhead })
        #expect(asked == 0 && said == "Refused.", "the headers of the server went to a plain address")
    }

    @Test("a public name that begins like a private address is public")
    func aPublicNameIsPublic() {
        #expect(!LocalNetworkAccess.isLocal(host: "10.0.0.1.example.com"))
        #expect(CleartextAddress.reach(of: "http://192.168.1.5.example.com") == .public)
        #expect(LocalNetworkAccess.isLocal(host: "10.0.0.1"))
    }

    @Test("only a host makes a feed paid, not a word in its path")
    func theHostMakesAFeedPaid() {
        func paid(_ feed: String) -> Bool { FeedLockIndex().isPremium(feedURL: feed) }
        #expect(!paid("https://free.example/feeds/memberful-stories.xml"))
        #expect(!paid("https://free.example/patreon.com/feed.xml"))
        #expect(paid("https://show.supercast.com/f") && paid("https://www.patreon.com/rss/x") && paid("https://a.memberful.com/rss"))
        #expect(paid("https://acast.com/access/show") && !paid("https://acast.com/show"))
    }

    @Test("two episodes of one title without a date are not taken for the same")
    func noDateIsNoMatch() {
        func episode(_ guid: String, date: Double) -> PodcastEpisode {
            PodcastEpisode(guid: guid, title: "Trailer", audioURL: "https://\(guid).example/\(guid).mp3", pubDate: date,
                           duration: 60, description: nil, imageURL: nil, chaptersURL: nil)
        }
        #expect(PodcastPremiumMatch.episodeMatches(free: [episode("free", date: 0)], premium: [episode("paid", date: 0)]).isEmpty)
        #expect(PodcastPremiumMatch.episodeMatches(free: [episode("free", date: 1_000)],
                                                   premium: [episode("paid", date: 2_000)]) == ["free": "paid"])
    }

    // MARK: - The keychain

    @Test("a new value whose old twin stays in the other world is not called stored")
    func aTwinThatStaysIsSaid() throws {
        let key = "test.twin"
        try #require(KeychainStore.save("before", forKey: key))
        var calls = KeychainCalls.current
        calls.delete = { _ in errSecInteractionNotAllowed }
        KeychainCalls.$own.withValue(calls) {
            let stored = KeychainStore.save("after", forKey: key, synchronizable: true)
            #expect(stored == (KeychainStore.load(forKey: key) == "after"), "the old value is read and the save said it held")
        }
    }

    @Test("a sign-in the locked keychain did not delete is not called deleted")
    func aRefusedDeleteIsSaid() throws {
        let keychain = try #require(OwnStores.current).keychain
        try #require(AppStorageKeys.setJellyfinToken("t") && AppStorageKeys.setSubsonicApiKey("k"))
        keychain.lock()
        #expect(!AppStorageKeys.setJellyfinToken("") && !AppStorageKeys.setSubsonicApiKey(""))
        keychain.lock(false)
        #expect(AppStorageKeys.setJellyfinToken("") && AppStorageKeys.setSubsonicApiKey(""))
    }

    @Test("a sign-out whose access the keychain keeps says so")
    func aKeptAccessIsSaid() throws {
        let keychain = try #require(OwnStores.current).keychain
        try #require(KeychainStore.save("t", forKey: KeychainKey.apiToken))
        let auth = AuthViewModel()
        keychain.lock()
        auth.logout()
        #expect(auth.errorMessage == ErrorSentence.notRemoved(status: errSecInteractionNotAllowed))
        keychain.lock(false)
        auth.logout()
        #expect(auth.errorMessage == nil && KeychainStore.read(forKey: KeychainKey.apiToken) == .missing)
    }

    @Test("a sign-out whose renewal token alone stays in the keychain says so too")
    func aKeptRenewalIsSaid() throws {
        try #require(KeychainStore.save("t", forKey: KeychainKey.apiToken) && KeychainStore.save("r", forKey: KeychainKey.apiRefreshToken))
        let auth = AuthViewModel()
        let before = KeychainCalls.current
        var calls = before
        calls.delete = { query in
            (query as NSDictionary)[kSecAttrAccount as String] as? String == KeychainKey.apiRefreshToken
                ? errSecInteractionNotAllowed : before.delete(query)
        }
        KeychainCalls.$own.withValue(calls) { auth.logout() }
        #expect(auth.errorMessage == ErrorSentence.notRemoved(status: errSecInteractionNotAllowed))
    }

    @Test("a sign-in that ends signed out says so where the keychain keeps the access, instead of calling it signed out")
    func aKeptAccessOfAFailedSignInIsSaid() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        try #require(KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL) && KeychainStore.save("t", forKey: KeychainKey.apiToken))
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saves = 0
        // The new address holds, the one before does not go back.
        let auth = AuthViewModel(saveAddress: { address in
            saves += 1
            return saves == 1 && KeychainStore.save(address, forKey: KeychainKey.serverURL)
        }, storeToken: { _ in .old })
        auth.serverURLString = server.address
        auth.username = "listener"
        auth.password = "word-7"
        let before = KeychainCalls.current
        var calls = before
        calls.delete = { query in
            (query as NSDictionary)[kSecAttrAccount as String] as? String == KeychainKey.apiToken
                ? errSecInteractionNotAllowed : before.delete(query)
        }
        await KeychainCalls.$own.withValue(calls) { await auth.connect() }
        try #require(saves == 2 && !auth.isLoggedIn, "the precondition: the sign-in ends signed out \(server.diagnosis)")
        #expect(auth.errorMessage == ErrorSentence.notRemoved(status: errSecInteractionNotAllowed), "\(auth.errorMessage ?? "-")")
    }

    @Test("a form stores no other account while the keychain keeps the access of the one before, and says it",
          arguments: ["gpodder", "Jellyfin", "Subsonic"])
    func aKeptAccessKeepsItsAccount(source: String) throws {
        let keychain = try #require(OwnStores.current).keychain
        let (old, new) = ("https://old.example", "https://new.example")
        func stored() -> [String] {
            switch source {
            case "gpodder": [AppStorageKeys.gpodderServerURLValue, AppStorageKeys.gpodderUsernameValue]
            case "Jellyfin": [AppStorageKeys.jellyfinServerURLValue, AppStorageKeys.jellyfinUsernameValue]
            default: [AppStorageKeys.subsonicServerURLValue, AppStorageKeys.subsonicUsernameValue]
            }
        }
        func enter(_ address: String, _ user: String, _ password: String) {
            switch source {
            case "gpodder": _ = GPodderSettingsView.keep(serverURL: address, username: user, password: password)
            case "Jellyfin": JellyfinSourceView.keep(serverURL: address, username: user, password: password)
            default: _ = SubsonicSourceView.storeAddress(serverURL: address, username: user, password: password)
            }
        }
        let (secret, key): (FormSecret, String) = switch source {
        case "gpodder": (.gpodder, KeychainKey.gpodderPassword)
        case "Jellyfin": (.jellyfin, KeychainKey.jellyfinPassword)
        default: (.subsonic, KeychainKey.subsonicPassword)
        }
        enter(old, "anna", "word-1")
        if source == "Subsonic" { AppStorageKeys.subsonicUsernameValue = "anna" }
        try #require(KeychainStore.save("word-1", forKey: key))
        try #require(stored() == [old, "anna"], "the precondition")
        keychain.lock()
        enter(new, "ben", "word-2")
        #expect(stored() == [old, "anna"], "the access of the old account goes to the new server")
        #expect(secret.notStoredSentence != nil, "nothing is said")
        keychain.lock(false)
        #expect(KeychainStore.load(forKey: key) == "word-1")
        enter(new, "ben", "word-2")
        #expect(stored().first == new, "the change does not go through once the keychain is open")
    }

    @Test("a disconnect the keychain refuses changes nothing")
    func aRefusedDisconnectChangesNothing() throws {
        let keychain = try #require(OwnStores.current).keychain
        AppStorageKeys.gpodderServerURLValue = "https://pods.example"
        try #require(AppStorageKeys.setGpodderPassword("word-1"))
        keychain.lock()
        let refused = GPodderSync().disconnect(shelf: nil)
        #expect(!refused && AppStorageKeys.gpodderServerURLValue == "https://pods.example")
        keychain.lock(false)
        let done = GPodderSync().disconnect(shelf: nil)
        #expect(done && AppStorageKeys.gpodderServerURLValue.isEmpty)
    }

    @Test("an API key that cannot be read holds the music server like a password")
    func anUnreadKeyHolds() {
        #expect(SubsonicProvider.holdsSignIn { $0 == KeychainKey.subsonicApiKey ? .unreadable : .missing })
        #expect(!SubsonicProvider.holdsSignIn { _ in .missing })
    }

    // MARK: - Addresses

    @Test("a login written into an address stays out of what is remembered",
          arguments: ["name:secret@host.example:4533/sub", "https://name:secret@host.example:4533/sub/", "name@host.example:4533/sub"])
    func theAddressCarriesNoLogin(typed: String) {
        let kept = KnownServers.normalized(typed)
        #expect(!kept.contains("secret") && !kept.contains("name") && kept.hasSuffix("host.example:4533/sub"), "\(kept)")
    }

    @Test("a login written into the address of the mirror goes to the keychain, not to the settings")
    func theMirrorsLoginGoesToTheKeychain() throws {
        PinchflatClient.setServer(url: try #require(URL(string: "https://name:secret@tube.example:8945")),
                                  routeToken: nil, user: "", password: "")
        #expect(PinchflatClient.serverURL?.absoluteString == "https://tube.example:8945")
        let login = PinchflatClient.credentials(host: "tube.example")
        #expect(login?.user == "name" && login?.password == "secret", "the login of the address is lost")
        AppStorageKeys.gpodderServerURLValue = "https://name:secret@pods.example"
        #expect(AppStorageKeys.gpodderServerURLValue == "https://pods.example")
    }

    @Test("a login in an address goes whole, also without a name or with a sign in the password that ends the host",
          arguments: ["https://:secret@host.example/sub", "https://name:sec#ret@host.example/sub", "https://name:12?ret@host.example/sub",
                      "https://name:sec/ret@host.example/sub", "https://name:a@b@host.example/sub"])
    func everyLoginGoes(typed: String) {
        #expect(KnownServers.withoutSignIn(typed) == "https://host.example/sub")
        #expect(KnownServers.withoutSignIn("https://host.example/@name") == "https://host.example/@name")
    }

    @Test("the name of a host ends at its query and its fragment too, so a sign behind them is no login",
          arguments: ["https://host.example?mail=a@b.example", "https://host.example#a@b.example", "https://host.example:8443/sub?x=a@b.example",
                      "host.example?mail=a@b.example"])
    func aSignInTheQueryIsNoLogin(typed: String) {
        #expect(KnownServers.withoutSignIn(typed) == typed)
    }

    @Test("a login with a sign in its name that ends the host goes with its password")
    func aSignInTheNameHidesNoPassword() {
        #expect(KnownServers.withoutSignIn("https://na?me:secret@host.example/sub") == "https://host.example/sub")
        #expect(KnownServers.withoutSignIn("https://na#me:secret@host.example/sub") == "https://host.example/sub")
    }

    @Test("a password without a name in the address of the mirror goes to the keychain")
    func aPasswordAloneIsSplitOff() throws {
        let (address, login) = PinchflatClient.split(try #require(URL(string: "https://:secret@tube.example")))
        #expect(address.absoluteString == "https://tube.example" && login?.password == "secret")
    }

    @Test("a login stored inside an address moves to the keychain at the start; a locked keychain keeps it where it is")
    func aStoredLoginMoves() throws {
        let keychain = try #require(OwnStores.current).keychain
        let (mirror, pods) = ("https://name:secret@tube.example:8945", "https://name:secret@pods.example")
        let own = AppStorageKeys.store
        own.set(mirror, forKey: AppStorageKeys.pinchflatServerURL)
        own.set(pods, forKey: AppStorageKeys.gpodderServerURL)
        func start() {
            PinchflatClient.takeLoginFromAddress()
            GPodderSync.takeLoginFromAddress()
        }
        func addresses() -> [String?] {
            [own.string(forKey: AppStorageKeys.pinchflatServerURL), own.string(forKey: AppStorageKeys.gpodderServerURL)]
        }
        keychain.lock()
        start()
        #expect(addresses() == [mirror, pods], "a login left its address without a place in the keychain")
        keychain.lock(false)
        keychain.refuseWrites()
        start()
        #expect(addresses() == [mirror, pods], "a login the keychain did not take is lost")
        keychain.refuseWrites(errSecSuccess)
        start()
        #expect(addresses() == ["https://tube.example:8945", "https://pods.example"])
        let login = PinchflatClient.credentials(host: "tube.example")
        #expect(login?.user == "name" && login?.password == "secret")
        #expect(AppStorageKeys.gpodderUsernameValue == "name" && AppStorageKeys.gpodderStoredPassword == "secret")
    }

    @Test("a sign-in that stands is not replaced by the login of an old address")
    func aStandingSignInStays() throws {
        let host = "tube.example"
        let kept = PinchflatClient.setServer(url: try #require(URL(string: "https://\(host)")), routeToken: nil, user: "anna", password: "word-1")
        AppStorageKeys.gpodderUsernameValue = "anna"
        try #require(kept && AppStorageKeys.setGpodderPassword("word-1"))
        AppStorageKeys.store.set("https://name:secret@\(host)", forKey: AppStorageKeys.pinchflatServerURL)
        AppStorageKeys.store.set("https://name:secret@pods.example", forKey: AppStorageKeys.gpodderServerURL)
        PinchflatClient.takeLoginFromAddress()
        GPodderSync.takeLoginFromAddress()
        #expect(PinchflatClient.serverURL?.absoluteString == "https://\(host)" && PinchflatClient.credentials(host: host)?.user == "anna")
        #expect(AppStorageKeys.gpodderServerURLValue == "https://pods.example")
        #expect(AppStorageKeys.gpodderUsernameValue == "anna" && AppStorageKeys.gpodderStoredPassword == "word-1")
    }

    @Test("an address remembered with a login stands without it, and no removal names the login")
    func theRegisterLosesItsLogins() throws {
        let host = "pods-\(UUID().uuidString.lowercased()).example"
        let own = AppStorageKeys.store
        own.set(try JSONEncoder().encode([KnownServer(url: "https://name:secret@\(host)", service: .gpodder, lastSuccessAt: 5)]),
                forKey: KnownServers.storeKey)
        let removed = Mutex<[String]>([])
        let watch = NotificationCenter.default.addObserver(forName: KnownServers.didChange, object: nil, queue: nil) { note in
            guard let id = note.userInfo?["removed"] as? String, id.hasSuffix(host) else { return }
            removed.withLock { $0.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        KnownServers.backfill([], defaults: own)
        #expect(KnownServers.all(defaults: own) == [KnownServer(url: "https://\(host)", service: .gpodder, lastSuccessAt: 5)])
        #expect(removed.withLock { $0 }.isEmpty, "the login travels as a removal")
    }

    private static func document(_ cloud: UserChoiceFakeCloud) -> [String: Any] {
        cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
    }

    /// The document holds what an earlier build wrote, or the removal of it,
    /// and the stamps of this device name it too.
    @Test("a known server whose key holds a login leaves the cloud document, as a value and as a removal; its headers stay and the bare address travels",
          arguments: [true, false])
    func aLoginLeavesTheDocument(asAValue: Bool) throws {
        typealias Moments = ServerHeaderMomentsTests
        let own = AppStorageKeys.store
        let login = Moments.base.absoluteString.replacingOccurrences(of: "://", with: "://name:secret@")
        let key = UserChoiceCatalog.knownServerPrefix + "subsonic|" + login
        own.set(try JSONEncoder().encode([KnownServer(url: login, service: .subsonic, lastSuccessAt: 5)]), forKey: KnownServers.storeKey)
        let rows = ChoiceStampRows.matching(own)
        rows.set("", [key: 1_000])
        let cloud = UserChoiceFakeCloud()
        let entry = UserChoiceEntry(value: asAValue ? .double(5) : nil, t: 5_000).plist
        cloud.storage[UserChoiceCloudSync.blobKey] = [key: entry]
        let sync = UserChoiceCloudSync(defaults: own, cloud: cloud, syncEnabled: { true }, now: { 9_000 },
                                       stamps: rows, idFormSettled: { true })
        let phone = Moments.Device()
        phone.run {
            _ = ServerHeaders.set([Moments.gate], for: Moments.base)
            KnownServers.backfill([], defaults: own)
            sync.noteKnownServers(removed: "subsonic|" + login)
            sync.reconcile()
        }
        let known = Self.document(cloud).keys.filter { $0.hasPrefix(UserChoiceCatalog.knownServerPrefix) }
        #expect(known == [UserChoiceCatalog.knownServerPrefix + "subsonic|" + Moments.base.absoluteString])
        #expect(sync.localStamps()?.keys.contains { $0.contains("secret") } == false, "the stamps would write the removal again")
        #expect(phone.run { ServerHeaders.travelling(owner: "anna") }?[Moments.entryKey]?.headers == [Moments.gate])
        // A device on an earlier build puts its own entry back: this run
        // takes nothing over and does not answer it each time.
        var written = Self.document(cloud)
        written[key] = entry
        cloud.storage[UserChoiceCloudSync.blobKey] = written
        phone.run { sync.reconcile() }
        #expect(Self.document(cloud)[key] != nil, "two devices would answer each other without end")
        #expect(KnownServers.all(defaults: own).map(\.url) == [Moments.base.absoluteString])
        // The next start takes it out again.
        let next = UserChoiceCloudSync(defaults: own, cloud: cloud, syncEnabled: { true }, now: { 9_500 },
                                       stamps: rows, idFormSettled: { true })
        phone.run { next.reconcile() }
        #expect(Self.document(cloud)[key] == nil)
    }

    /// Beside CloudKit the blob is folded and no round is shown what lies in
    /// it since before.
    @Test("the key-value blob loses a login at the start of its carrier, and keeps every other statement")
    func theFoldedBlobLosesItsLogins() {
        let cloud = UserChoiceFakeCloud()
        let kept = "knownServer.subsonic|https://music.example"
        let entry = UserChoiceEntry(value: .double(5), t: 5_000).plist
        cloud.storage[UserChoiceCloudSync.blobKey] = ["knownServer.subsonic|https://name:secret@music.example": entry, kept: entry]
        let carrier = KeyValueChoiceCarrier(store: cloud)
        carrier.start(onChange: {})
        defer { carrier.stop() }
        #expect(Array(Self.document(cloud).keys) == [kept])
    }

    @Test("a source that moves to another server forgets the consent of the one it left; another user there keeps it")
    func aSwitchForgetsTheConsent() {
        let (from, to) = ("http://pods-a.example.com", "http://pods-b.example.com")
        AppStorageKeys.gpodderServerURLValue = from
        AppStorageKeys.gpodderUsernameValue = "anna"
        for address in [from, to] { CleartextConsent.give(address) }
        _ = GPodderSync.forgetAccessOnSwitch(to: from, user: "ben", typed: "p")
        #expect(CleartextConsent.isGiven(from), "the question just answered was taken back")
        _ = GPodderSync.forgetAccessOnSwitch(to: to, user: "ben", typed: "p")
        #expect(!CleartextConsent.isGiven(from), "the consent outlived the server")
        #expect(CleartextConsent.isGiven(to))
    }

    @Test("the mirror knows a feed again whose address it holds as https")
    func theMirrorKnowsTheLiftedAddress() {
        let diff = PinchflatMirror.diff(serverFeeds: ["http://tube.example/a.xml", "http://tube.example/b.xml", "http://tube.example/c.xml"],
                                        mirrored: ["https://tube.example/a.xml", "https://tube.example/gone.xml"],
                                        own: [], hidden: ["https://tube.example/b.xml"])
        #expect(diff == PinchflatMirror.Diff(toSubscribe: ["http://tube.example/c.xml"],
                                             toUnsubscribe: ["https://tube.example/gone.xml"]))
    }

    @Test("a key sign-in the person forgot does not come back at the next start")
    func aForgottenChoiceStaysForgotten() {
        let own = AppStorageKeys.store
        own.set("apiKey", forKey: "subsonicSignIn.h.example")
        SubsonicKeyMove.run(address: "http://h.example:4533", defaults: own)
        #expect(own.string(forKey: "subsonicSignIn.h.example:4533") == "apiKey", "the precondition: the value moved")
        own.removeObject(forKey: "subsonicSignIn.h.example:4533")
        SubsonicKeyMove.run(address: "http://h.example:4533", defaults: own)
        #expect(own.object(forKey: "subsonicSignIn.h.example:4533") == nil)
    }

    @Test("a device whose key field moved has moved its keys: a forgotten choice does not come back with the update")
    func theLaterMoveProvesTheEarlier() {
        let own = AppStorageKeys.store
        own.set("apiKey", forKey: "subsonicSignIn.h.example")
        own.set(true, forKey: AppStorageKeys.subsonicKeyFieldMoved)
        SubsonicKeyMove.run(address: "http://h.example:4533", defaults: own)
        #expect(own.object(forKey: "subsonicSignIn.h.example:4533") == nil)
    }

    // MARK: - The host's rest

    @Test("a later answer never shortens the rest the host asked for")
    func aRestIsNotShortened() async throws {
        let clock = HostCourtesyTests.HandInstant()
        let courtesy = clock.courtesy()
        let url = try #require(URL(string: "https://busy.example/x"))
        let passes = [try await courtesy.enter(url), try await courtesy.enter(url), try await courtesy.enter(url)]
        await courtesy.leave(passes[0], status: 429, retryAfter: "3600")
        await courtesy.leave(passes[1], status: 429, retryAfter: "5")
        await courtesy.leave(passes[2], status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.restRemaining(group: "busy.example") == .seconds(3600))
    }

    // MARK: - gpodder

    /// A gpodder server in memory that lists one feed twice, and lets a
    /// case act while the round waits for its list.
    private final class Server: GPodderSubscriptionTransport {
        var feeds: [String]
        var removed: [String] = []
        var whileAsked: () -> Void = {}
        init(_ feeds: [String]) { self.feeds = feeds }
        func subscriptions() async throws -> [String] { whileAsked(); return feeds }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
            removed += remove
            feeds = feeds.filter { !remove.contains($0) } + add
        }
    }

    private static let round = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("a feed unsubscribed before a round knew it goes from the server, in every spelling, and does not come back")
    func anUnsubscribeBeforeTheRoundHolds() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            let held = "https://keep.example/feed.xml"
            let twice = ["http://gone.example/feed.xml", "https://www.gone.example/feed.xml"]
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            _ = await subs.subscribeUnlessOnServer(urlString: held, notesCloud: false, isSingleUserAct: false)
            AppStorageKeys.set([PodcastIdentity.normalizeFeedURL(held)], for: AppStorageKeys.gpodderLastSyncedFeeds)
            PodcastSubscriptions.recordUserRemovedFeed(PodcastIdentity.normalizeFeedURL(twice[0]))
            let server = Server([held] + twice)
            _ = try await GPodderSync().syncSubscriptions(server)
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(subs.shows.map(\.feedURL) == [held], "the unsubscribed feed came back")
            #expect(server.feeds == [held], "a spelling of the feed stayed on the server")
            #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty, "a spent unsubscribe waits for a later subscription")
        }
    }

    @Test("a first round with a server takes its feeds, whatever was unsubscribed before")
    func aFirstRoundStaysAUnion() {
        let merge = GPodderSubscriptionMerge.compute(local: ["a"], server: ["b"], prev: [], userRemovedLocally: ["b"])
        #expect(merge.addLocally == ["b"] && merge.removeFromServer.isEmpty)
    }

    /// `keep` is subscribed on both sides, so the state after the first
    /// round is not empty.
    private static let keep = "https://keep.example/feed.xml", wanted = "https://wanted.example/feed.xml"

    @Test("an unsubscribe from before the account takes nothing from its server, also when the feed's host does not answer the first round")
    func anOldUnsubscribeTakesNothing() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            _ = await subs.subscribeUnlessOnServer(urlString: Self.keep, notesCloud: false, isSingleUserAct: false)
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            PodcastSubscriptions.recordUserRemovedFeed(PodcastIdentity.normalizeFeedURL(Self.wanted))
            subs._testFeedFetcher = { _ in .failed(.timeout) }
            let server = Server([Self.keep, Self.wanted])
            for _ in 0..<3 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.removed.isEmpty, "the server lost a feed: \(server.removed)")
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.keep, Self.wanted], "the feed does not come once its host answers")
        }
    }

    /// A device that has synced before, with what an earlier build left in
    /// the list: it spent only the unsubscribes it had sent.
    @Test("the first round after the update takes no feed an old unsubscribe names, also one followed elsewhere since and one the state names, whose kind of address it does not say",
          arguments: [(false, true), (false, false), (true, true)])
    func theFirstRoundAfterTheUpdate(sinceTheLastRound: Bool, answers: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            _ = await subs.subscribeUnlessOnServer(urlString: Self.keep, notesCloud: false, isSingleUserAct: false)
            let norm = PodcastIdentity.normalizeFeedURL(Self.wanted), keep = PodcastIdentity.normalizeFeedURL(Self.keep)
            AppStorageKeys.set([keep] + (sinceTheLastRound ? [norm] : []), for: AppStorageKeys.gpodderLastSyncedFeeds)
            PodcastSubscriptions.recordUserRemovedFeed(norm)
            if !answers { subs._testFeedFetcher = { _ in .failed(.timeout) } }
            let server = Server([Self.keep, Self.wanted])
            for _ in 0..<3 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.removed.isEmpty, "\(server.removed)")
            let isHere = subs.shows.contains { $0.feedURL == Self.wanted }
            #expect(isHere == answers)
        }
    }

    @Test("a feed dropped from the server in the conflict page and subscribed elsewhere again stays there")
    func aDropInThePageIsSpent() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            let norm = PodcastIdentity.normalizeFeedURL(Self.wanted), keep = PodcastIdentity.normalizeFeedURL(Self.keep)
            _ = await subs.subscribeUnlessOnServer(urlString: Self.keep, notesCloud: false, isSingleUserAct: false)
            PodcastSubscriptions.recordUserRemovedFeed(norm)
            let choices = GPodderConflictResolution.choices(keep: [norm: false], local: [keep], server: [keep, norm])
            let actions = GPodderConflictResolution.resolve(local: [keep], server: [keep, norm], choices: choices)
            let snapshot = GPodderSync.ConflictSnapshot(localNorms: [keep], serverNorms: [keep, norm], localRaw: [keep: Self.keep],
                                                        serverRaw: [keep: Self.keep, norm: Self.wanted])
            let sync = GPodderSync()
            var sent: [String] = []
            let said = await sync.applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, remove in sent = remove }
            #expect(said == nil && sent == [Self.wanted], "the precondition: the drop went to the server")
            let server = Server([Self.keep, Self.wanted])
            _ = try await sync.syncSubscriptions(server)
            #expect(server.removed.isEmpty, "the server lost a feed: \(server.removed)")
        }
    }

    @Test("a feed dropped on another client and subscribed there again stays on the server and comes back here")
    func aDropElsewhereIsNoUnsubscribeHere() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            let server = Server([Self.keep, Self.wanted])
            _ = try await GPodderSync().syncSubscriptions(server)
            server.feeds = [Self.keep]
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(subs.shows.map(\.feedURL) == [Self.keep], "the precondition: the drop arrived here")
            server.feeds = [Self.keep, Self.wanted]
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed.isEmpty, "the server lost a feed: \(server.removed)")
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.keep, Self.wanted])
        }
    }

    @Test("a feed decided in the conflict page stays on the server later: taken but not to be had here, or dropped here and subscribed elsewhere again",
          arguments: [true, false])
    func aDecidedFeedStays(takenFromTheServer: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            let norm = PodcastIdentity.normalizeFeedURL(Self.wanted), keep = PodcastIdentity.normalizeFeedURL(Self.keep)
            _ = await subs.subscribeUnlessOnServer(urlString: Self.keep, notesCloud: false, isSingleUserAct: false)
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            let actions: GPodderConflictResolution.Actions, snapshot: GPodderSync.ConflictSnapshot
            if takenFromTheServer {
                PodcastSubscriptions.recordUserRemovedFeed(norm)
                subs._testFeedFetcher = { _ in .failed(.timeout) }
                actions = GPodderConflictResolution.resolve(local: [keep], server: [keep, norm], choices: [:])
                snapshot = .init(localNorms: [keep], serverNorms: [keep, norm], localRaw: [keep: Self.keep],
                                 serverRaw: [keep: Self.keep, norm: Self.wanted])
            } else {
                _ = await subs.subscribeUnlessOnServer(urlString: Self.wanted, notesCloud: false, isSingleUserAct: false)
                let choices = GPodderConflictResolution.choices(keep: [norm: false], local: [keep, norm], server: [keep])
                actions = GPodderConflictResolution.resolve(local: [keep, norm], server: [keep], choices: choices)
                snapshot = .init(localNorms: [keep, norm], serverNorms: [keep], localRaw: [keep: Self.keep, norm: Self.wanted],
                                 serverRaw: [keep: Self.keep])
            }
            let sync = GPodderSync()
            _ = await sync.applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, _ in }
            #expect(subs.shows.map(\.feedURL) == [Self.keep], "the precondition: the feed is not here")
            let server = Server([Self.keep, Self.wanted])
            for _ in 0..<3 { _ = try await sync.syncSubscriptions(server) }
            #expect(server.removed.isEmpty, "the server lost a feed: \(server.removed)")
        }
    }

    struct Unsubscribe: Sendable {
        var what: String
        var local: Set<String> = [], server: Set<String> = [], prev: Set<String> = ["p"], unseen: Set<String> = []
        var trusted = true
        var isSpent: Bool
    }

    @Test("which unsubscribes a round leaves behind", arguments: [
        Unsubscribe(what: "subscribed here again, on an answer not to trust", local: ["f"], trusted: false, isSpent: true),
        Unsubscribe(what: "a first round", server: ["f"], prev: [], isSpent: true),
        Unsubscribe(what: "the server lacks it", isSpent: true),
        Unsubscribe(what: "the server lacks it, on an answer not to trust", trusted: false, isSpent: false),
        Unsubscribe(what: "still to send", server: ["f"], isSpent: false),
        Unsubscribe(what: "synced and out of the comparison", unseen: ["f"], isSpent: false),
    ])
    func whichUnsubscribesAreSpent(_ row: Unsubscribe) {
        let spent = GPodderSubscriptionMerge.spentUnsubscribes(["f"], local: row.local, server: row.server, prev: row.prev,
                                                               unseenPrev: row.unseen, serverIsTrusted: row.trusted)
        #expect(spent == (row.isSpent ? ["f"] : []), "\(row.what)")
    }

    @Test("going on with another account leaves the unsubscribes of the one before behind")
    func anotherAccountsUnsubscribesGo() {
        PodcastSubscriptions.recordUserRemovedFeed(PodcastIdentity.normalizeFeedURL(Self.wanted))
        #expect(GPodderSync().continueWithThisAccount(serverURLs: [Self.wanted], shelf: nil) == nil)
        #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty)
    }

    @Test("a conflict page whose account was left asks for no further feed")
    func aLeftAccountsResolutionEnds() async throws {
        try await OwnPodcastStore.run { subs in
            let sync = GPodderSync()
            var asked = 0
            subs._testFeedFetcher = { url in
                asked += 1
                sync.disconnect(shelf: nil)
                return .show(OwnPodcastStore.show(url.absoluteString))
            }
            let raw = Dictionary(uniqueKeysWithValues: [Self.keep, Self.wanted].map { (PodcastIdentity.normalizeFeedURL($0), $0) })
            let actions = GPodderConflictResolution.resolve(local: [], server: Set(raw.keys), choices: [:])
            let snapshot = GPodderSync.ConflictSnapshot(localNorms: [], serverNorms: Set(raw.keys), localRaw: [:], serverRaw: raw)
            let said = await sync.applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, _ in }
            #expect(said != nil && asked == 1, "feeds of the account that was left were asked for: \(asked)")
        }
    }

    @Test("a round whose account was left while it waited writes nothing")
    func aLeftAccountsRoundWritesNothing() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            let sync = GPodderSync()
            let server = Server(["https://left.example/feed.xml"])
            server.whileAsked = { sync.disconnect(shelf: nil) }
            _ = try? await sync.syncSubscriptions(server)
            #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == nil, "the state of the account before came back")
            #expect(subs.shows.isEmpty, "a feed of the account before was subscribed")
        }
    }

    @Test("disconnecting takes the last report and the server's cookie along")
    func disconnectLeavesNothingOfTheAccount() throws {
        let host = "pods-\(UUID().uuidString.lowercased()).example"
        let store = try #require(HTTP.cookieStore(.cookies))
        for domain in [host, "other-\(host)"] {
            store.setCookie(try #require(HTTPCookie(properties: [.name: "sessionid", .value: "x", .domain: domain, .path: "/"])))
        }
        defer { for cookie in store.cookies ?? [] where cookie.domain.hasSuffix(host) { store.deleteCookie(cookie) } }
        AppStorageKeys.gpodderServerURLValue = "https://\(host)"
        let report = GPodderSync.StoredReport(date: Self.round, report: .init(), warning: "blocked", warningDate: Self.round)
        AppStorageKeys.set(try JSONEncoder().encode(report), for: "gpodderLastReport")
        let sync = GPodderSync()
        try #require(sync.storedReport != nil, "the precondition: a report stands")
        sync.disconnect(shelf: nil)
        #expect(sync.storedReport == nil && GPodderSync.StoredReport.load() == nil, "the report outlived its account")
        #expect((store.cookies ?? []).map(\.domain).filter { $0.hasSuffix(host) } == ["other-\(host)"])
    }

    @Test("a cookie that names its domain goes with the account; one of a neighbouring host stays")
    func aDomainCookieGoes() throws {
        let host = "pods-\(UUID().uuidString.lowercased()).example"
        let store = try #require(HTTP.cookieStore(.cookies))
        for domain in [".\(host)", ".other-\(host)"] {
            store.setCookie(try #require(HTTPCookie(properties: [.name: "sessionid", .value: "x", .domain: domain, .path: "/"])))
        }
        defer { for cookie in store.cookies ?? [] where cookie.domain.hasSuffix(host) { store.deleteCookie(cookie) } }
        try #require((store.cookies ?? []).contains { $0.domain == ".\(host)" }, "the precondition: the domain keeps its dot")
        GPodderClient.forgetCookies(of: try #require(URL(string: "https://\(host)")), store: store)
        #expect((store.cookies ?? []).map(\.domain).filter { $0.hasSuffix(host) } == [".other-\(host)"])
    }

    /// The server answers the sign-in of a round only after the person
    /// disconnected, and its answer sets the cookie.
    @Test("a sign-in that comes back after the disconnect leaves no cookie of the account")
    func aLateSignInLeavesNoCookie() async throws {
        let name = "gp-\(UUID().uuidString)"
        // Closed until the person has disconnected, open for every ask after.
        let gate = DispatchSemaphore(value: 0)
        let server = try await LoopbackServer.start { _ in
            gate.wait()
            gate.signal()
            return .answer(.status(200, headers: [(name: "Set-Cookie", value: "\(name)=x; Path=/")]))
        }
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { _ in
            let sync = GPodderSync()
            async let round = sync.reconcile()
            await eventually("the round asks for its sign-in") { !server.requests.isEmpty }
            sync.disconnect(shelf: nil)
            gate.signal()
            _ = await round
        }
        let left = (HTTP.cookieStore(.cookies)?.cookies ?? []).filter { $0.name == name }
        #expect(left.isEmpty, "the cookie of the account that was left stands")
    }

    @Test("only a refusal that may mean an unknown device registers it again")
    func whatMayMeanAnUnknownDevice() {
        #expect(GPodderSync.mayBeUnknownDevice(GPodderError.status(404)) && GPodderSync.mayBeUnknownDevice(GPodderError.status(400)))
        let others: [any Error] = [GPodderError.network, GPodderError.signIn(401), GPodderError.status(503), GPodderError.status(429),
                                   GPodderError.badPayload, URLError(.notConnectedToInternet)]
        #expect(!others.contains(where: GPodderSync.mayBeUnknownDevice))
    }

    @Test("parked actions that do not read are kept aside before a round writes over them")
    func unreadParkedActionsAreKept() {
        AppStorageKeys.set(Data("later form".utf8), for: AppStorageKeys.gpodderParkedActions)
        GPodderParking.save([])
        #expect(AppStorageKeys.store.data(forKey: CorruptStore.asideKey(AppStorageKeys.gpodderParkedActions)) == Data("later form".utf8))
    }

    @Test("a body that does not read leaves no word of it in the log")
    func anUnreadBodyIsNotLogged() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(#"{"feeds":["https://feeds.example/word-8f2c"]}"#)) }
        defer { server.stop() }
        let since = Date()
        let client = GPodderClient(config: GPodderConfig(baseURL: server.url(), username: "anna", password: "p", deviceId: "d"))
        await #expect(throws: GPodderError.self) { _ = try await client.subscriptions() }
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ours = NSPredicate(format: "subsystem == %@ AND category == %@", AppLogSubsystem.value, "gpodder")
        let lines = try store.getEntries(at: store.position(date: since), matching: ours).map(\.composedMessage)
            .filter { $0.contains("unreadable 2xx body") }
        #expect(!lines.isEmpty, "the precondition: the line stands")
        #expect(!lines.contains { $0.contains("word-8f2c") }, "the log holds what the server answered")
    }

    // MARK: - The other sign-ins

    @Test("a cancel that tears off a look at the code says nothing")
    func aCancelDuringALookIsSilent() async {
        let outcome = await Task {
            await JellyfinQuickConnect.run(look: {
                withUnsafeCurrentTask { $0?.cancel() }
                return .failed(status: nil)
            }, finish: { nil }, wait: {})
        }.value
        #expect(outcome == .cancelled)
    }

    @Test("an import names the shows whose states did not come, and a cancel stays a cancel")
    func theImportSaysWhatIsMissing() async throws {
        func wire(_ request: URLRequest) throws -> (Data, Int) {
            switch request.url?.lastPathComponent {
            case "list": return (Data(#"{"podcasts":[{"uuid":"a","title":"A"},{"uuid":"b","title":"B"}]}"#.utf8), 200)
            case "export_feed_urls": return (Data(#"{"result":{"a":"https://a.example/f","b":"https://b.example/f"}}"#.utf8), 200)
            default:
                let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
                return body.contains("\"a\"") ? (Data(), 429) : (Data(#"{"episodes":[]}"#.utf8), 200)
            }
        }
        let library = try await PocketCastsClient.readLibrary(token: "t", wire: { try wire($0) })
        #expect(library.feedURLs.count == 2 && library.showsWithoutStates == 1)
        await #expect(throws: URLError.self) {
            _ = try await PocketCastsClient.readLibrary(email: "a@example.org", password: "p", sending: { _, _ in throw URLError(.cancelled) })
        }
    }

    // MARK: - What waits and what travels

    @Test("a stand judged for one server does not go out when another took its place during the flush")
    func aFlushAsksAgainBeforeItSends() async throws {
        let own = AppStorageKeys.store
        own.set(SyncQueueSwitchTests.server, forKey: AppStorageKeys.absSignedInServer)
        let storage = SyncQueueSwitchTests.Storage()
        storage.dict = ["a": SyncQueueSwitchTests.entry(SyncQueueSwitchTests.server)]
        let api = SyncQueueSwitchTests.API()
        api.onFetch = { AppStorageKeys.store.set("https://other.example.com", forKey: AppStorageKeys.absSignedInServer) }
        await SyncQueue(storage: storage, defaults: own).flush { _ in ProgressTarget(key: "main", client: api) }
        #expect(api.written.isEmpty, "the stand went to the server signed in meanwhile")
        #expect(storage.dict["a"] != nil, "the stand does not wait for its server")
    }

    /// The progress of a server, further on than the stand that waits.
    private final class FurtherAPI: ProgressSyncAPI {
        var onFetch: () -> Void = {}
        func fetchAllProgress() async throws -> [String: BookProgress] {
            onFetch()
            return ["a": BookProgress(fraction: 0.9, isFinished: false, lastUpdate: 1_000, currentTime: 90)]
        }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    }

    @Test("a stand is not dropped for the progress of a server that is no longer its own", arguments: [true, false])
    func aStandIsNotDroppedForAnotherServer(changes: Bool) async throws {
        let own = AppStorageKeys.store
        own.set(SyncQueueSwitchTests.server, forKey: AppStorageKeys.absSignedInServer)
        let storage = SyncQueueSwitchTests.Storage()
        storage.dict = ["a": SyncQueueSwitchTests.entry(SyncQueueSwitchTests.server)]
        let api = FurtherAPI()
        if changes {
            api.onFetch = { AppStorageKeys.store.set("https://other.example.com", forKey: AppStorageKeys.absSignedInServer) }
        }
        await SyncQueue(storage: storage, defaults: own).flush { _ in ProgressTarget(key: "main", client: api) }
        #expect((storage.dict["a"] != nil) == changes, "a stand behind its own server goes, one compared with another's stays")
    }

    @Test("the books leave the search before the forgetting of a server waits for anything", .ownWidgetFiles)
    @available(iOS 27, *)
    func theSearchIsAskedFirst() async {
        let recorder = SpotlightRecorder()
        let later = SpotlightIndex.Index<AudiobookEntity>(removeAll: { recorder.calls.append("later") }, add: { _ in })
        let player = CoordinatorRig.make(provider: MockProvider())
        let id = "li_former"
        player._seedActivePlayerForUITest(item: LibraryItem(id: id, media: nil, addedAt: nil),
                                          detail: LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                                                    userMediaProgress: nil),
                                          chapters: [], currentChapterIndex: 0, isFallback: false)
        // The end of the player is the first step of the forgetting, before
        // its first wait: what is asked there stands behind the removal.
        let watch = player.objectWillChange.first().sink { _ in
            SpotlightIndex.$taskIndex.withValue(later) { SpotlightIndex.forgetInLine() }
        }
        defer { watch.cancel() }
        await SpotlightIndex.$taskIndex.withValue(recorder.index()) { await AuthViewModel.forgetFormerServer(player: player) }
        await SpotlightIndex.settled()
        #expect(recorder.calls == ["remove", "later"], "\(recorder.calls)")
    }

    /// The rows of the widget are the first thing a leaving server waits for.
    @Test("the sets the next account would send or compare with go before the widget's rows are written", .ownWidgetFiles)
    func theSetsGoBeforeTheFirstWait() async throws {
        let row = WidgetSourceRow(source: .audiobooks, itemId: "li_former", title: "Title", subtitle: nil, fraction: 0.5,
                                  remainingText: nil, isLive: false, kindSymbol: "book", cover: nil, playedAt: 1)
        try #require(ContinueRows(rows: [row], passAtMs: 1).save())
        var rowsStood: [Bool] = []
        let watch = ABSPodcastProvider.shared.objectWillChange.sink { _ in rowsStood.append(ContinueRows.load()?.rows.isEmpty == false) }
        defer { watch.cancel() }
        await AuthViewModel.forgetFormerServer(player: CoordinatorRig.make(provider: MockProvider()))
        #expect(rowsStood.first == true, "a read of the next account's shows can begin while the sets of the one before stand")
        #expect(ContinueRows.load()?.rows.isEmpty == true, "the precondition: the rows were written")
    }

    @Test("a held download of the server that leaves has ended when its player ends, before the first wait", .ownWidgetFiles)
    func theHeldDownloadsEndFirst() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let downloads = DownloadManager(documents: folder.url, database: folder.database())
        await downloads.ensureScanned()
        let source = MockProvider()
        let id = "li_held-\(UUID().uuidString)"
        downloads._testHoldAsPaused(TrackFileSizeTests.book(id, path: "a.mp3", size: 10), provider: source)
        let player = CoordinatorRig.make(provider: source)
        player._seedActivePlayerForUITest(item: LibraryItem(id: id, media: nil, addedAt: nil),
                                          detail: LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                                                    userMediaProgress: nil),
                                          chapters: [], currentChapterIndex: 0, isFallback: false)
        var stood: [Bool] = []
        let watch = player.objectWillChange.sink { _ in stood.append(downloads.phase[id] != nil) }
        defer { watch.cancel() }
        await Artwork.$testTiers.withValue(ImageCache(root: folder.url.appendingPathComponent("covers"))) {
            await ServerLeaving.forget({ $0 == id }, covers: .audiobookshelf, player: player, downloads: downloads)
        }
        #expect(stood.first == false, "it can be resumed with the next account's access: \(stood)")
    }

    @Test("a hand-over of the feed sign-ins that the keychain refuses is not asked again by its own change, only by the next occasion")
    func aHeldHandOverWaits() async throws {
        typealias Owner = FeedAuthOwnerTests
        let name = "feed-held-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let box = Owner.Box()
        box.access = Owner.access
        box.identity = Owner.identityA
        let session = MaerSyncSession(transport: Owner.FakeTransport(), announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { box.access }, identity: { box.identity }, deviceId: { "dev-a" }, defaults: defaults)
        let keychain = Owner.Keychain(defaults: defaults, feed: FeedKeySealingTests.feedK, code: nil)
        keychain.signIn("a", user: "anna", at: 1000)
        let center = NotificationCenter()
        var refuses = false
        var asked = 0
        var keys = keychain.keys
        let replace = keys.replace
        keys.changed = PodcastFeedAuth.changedNotification
        keys.replace = { incoming, leaving in
            asked += 1
            center.post(name: PodcastFeedAuth.changedNotification, object: nil)
            return !refuses && replace(incoming, leaving)
        }
        let runner = FeedAuthSync(syncEnabled: { true }, keys: keys, identity: { box.identity?.scope },
                                  shelf: RestingShelf(directory: folder.file("rest")))
        runner.center = center
        runner.start(session: session, by: "witness")
        await session.refresh(by: "witness")
        await runner.settled()
        refuses = true
        box.identity = Owner.identityB
        _ = await runner.noteLocalChange(by: "witness")
        let first = asked
        try #require(first > 0, "the precondition: a hand-over was tried")
        for _ in 0..<200 { await Task.yield(); await runner.settled() }
        #expect(asked == first, "the keychain was asked \(asked - first) times more")
        try #require(keychain.live["a"] != nil, "the precondition: the credential of the account before still stands")
        refuses = false
        _ = await runner.noteLocalChange(by: "witness")
        #expect(asked == first + 1 && keychain.live["a"] == nil, "the next occasion does not try again")
    }

    @Test("headers that do not decode travel as nothing, never as a removal")
    func undecodedHeadersAreNoTombstone() {
        typealias Moments = ServerHeaderMomentsTests
        let phone = Moments.Device()
        phone.run { _ = ServerHeaders.set([Moments.gate], for: Moments.base) }
        #expect(phone.run { ServerHeaders.travelling(owner: "anna") }?[Moments.entryKey]?.headers == [Moments.gate],
                "the precondition: the headers travel")
        phone.keychain.state.withLock { $0.items[ServerHeaders.account(for: Moments.base)] = "another form" }
        #expect(phone.run { ServerHeaders.travelling(owner: "anna") }?.isEmpty == true, "the other devices drop their headers")
    }

    @Test("a sign-in set on this device goes up without anyone asking for it")
    func aNewFeedSignInGoesUp() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let keychain = FeedKeySealingTests.Keychain(code: nil, feed: FeedKeySealingTests.feedK, mine: [:])
        let name = "feed-change-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { FeedKeySealingTests.access }, deviceId: { "dev-a" }, defaults: defaults)
        var keys = keychain.keys
        keys.changed = PodcastFeedAuth.changedNotification
        let runner = FeedAuthSync(syncEnabled: { true }, keys: keys)
        runner.center = NotificationCenter()
        runner.start(session: session, by: "witness")
        await session.refresh(by: "witness")
        await runner.settled()
        let before = runner.rounds
        keychain.mine = ["a": FeedKeySealingTests.entry("anna", at: 1000)]
        for _ in 0..<5 { runner.center.post(name: PodcastFeedAuth.changedNotification, object: nil) }
        await eventually("the sign-in stands in a block of this device") {
            guard let stored = transport.documents[MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-a")],
                  case .plaintext(let plain) = FeedAuthCrypto.open(stored.body, code: nil, feed: FeedKeySealingTests.feedK),
                  case .entries(let entries) = FeedAuthBlock.decode(plain) else { return false }
            return entries["a"] != nil
        }
        #expect(runner.rounds > before)
    }
}
#endif
