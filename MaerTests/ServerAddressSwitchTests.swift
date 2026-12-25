// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CryptoKit
import Foundation
import Testing
@testable import Maer

/// What one music server handed out goes to no other one: a new address
/// for Jellyfin forgets the access token and the user id, and a new
/// address for either forgets the stored password or key. Through
/// the same steps the settings forms take, and through the client the app
/// builds from what is stored.
@MainActor
@Suite(.ownStores)
struct ServerAddressSwitchTests {
    @Test("a switch is another host, port or path, not the scheme, the spelling or the slash")
    func whatIsASwitch() {
        let cases: [(String, String, Bool)] = [
            ("https://jf.a.example", "https://jf.b.example", true),
            ("https://music.example:8096", "https://music.example:8920", true),
            ("https://host.example/jellyfin", "https://host.example/other", true),
            ("http://jf.a.example", "https://jf.a.example", false),
            ("https://JF.A.example/Jellyfin/", "https://jf.a.example/jellyfin", false),
            ("https://jf.a.example:443", "https://jf.a.example", false),
            ("jf.a.example", "https://jf.a.example", false),
            ("", "https://jf.b.example", false),
            ("https://jf.a.example", "", false),
            ("https://jf.a.example", "not a server", true),
        ]
        for (stored, new, expected) in cases {
            #expect(ServerAddressSwitch.isSwitch(from: stored, to: new) == expected, "\(stored) to \(new)")
            // The key is the same rule: two readable addresses switch exactly when their keys differ.
            if let before = ServerAddressSwitch.serverKey(of: stored), let after = ServerAddressSwitch.serverKey(of: new) {
                #expect((before != after) == expected, "the key of \(stored) and \(new)")
            }
        }
        #expect(ServerAddressSwitch.serverKey(of: "") == nil)
        #expect(ServerAddressSwitch.serverKey(of: "not a server") == nil, "an address that does not read has no key")
        #expect(ServerAddressSwitch.serverKey(of: "https://jf.a.example:8096/Jellyfin/") == "jf.a.example:8096/jellyfin")
    }

    /// The page of Jellyfin stores its fields; gives the password field after.
    @discardableResult
    private func saveJellyfin(_ url: String, user: String = "", field: String = "") -> String {
        JellyfinSourceView.keep(serverURL: url, username: user, password: field)
    }

    /// The page of Subsonic stores its fields, the user and the password
    /// after the step of the address.
    @discardableResult
    private func saveSubsonic(_ url: String, user: String = "", field: String = "") -> String {
        let kept = SubsonicSourceView.storeAddress(serverURL: url, username: user, password: field).password
        if !user.isEmpty { AppStorageKeys.subsonicUsernameValue = user }
        if !kept.isEmpty { AppStorageKeys.setSubsonicPassword(kept) }
        return kept
    }

    @Test("another user at the same address is another account; upper and lower case and an empty field are not")
    func whatIsAnAccountSwitch() {
        let a = "https://jf.a.example"
        #expect(ServerAddressSwitch.isAccountSwitch(fromAddress: a, fromUser: "anna", toAddress: a, toUser: "ben"))
        #expect(!ServerAddressSwitch.isAccountSwitch(fromAddress: a, fromUser: "Anna", toAddress: "HTTPS://jf.a.example/", toUser: " anna "))
        #expect(!ServerAddressSwitch.isAccountSwitch(fromAddress: a, fromUser: "anna", toAddress: a, toUser: ""), "an empty field leaves the user")
        #expect(!ServerAddressSwitch.isAccountSwitch(fromAddress: a, fromUser: "", toAddress: a, toUser: "ben"), "no stored user, nothing to forget")
        #expect(!ServerAddressSwitch.isAccountSwitch(fromAddress: "", fromUser: "anna", toAddress: a, toUser: "ben"), "no stored server, nothing to forget")
        #expect(ServerAddressSwitch.isAccountSwitch(fromAddress: a, fromUser: "anna", toAddress: "https://jf.b.example", toUser: "anna"))
        #expect(ServerAddressSwitch.password(typed: "pw-anna", stored: "pw-anna", from: a, to: a,
                                            fromUser: "anna", toUser: "ben") == ("", true),
                "the password of the stored user went to the new one")
    }

    /// Written before the rule is asked, the new name would be the stored
    /// one, and no switch would show.
    @Test("another user typed with the address field empty: each of the three pages forgets the access before, keeps the address and stores the user")
    func theFormsAskBeforeTheUserIsWritten() {
        AppStorageKeys.jellyfinServerURLValue = "https://jf.a.example"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.setJellyfinToken("token-anna")
        AppStorageKeys.setJellyfinPassword("pw-anna")
        #expect(saveJellyfin("", user: "ben", field: "pw-anna").isEmpty)
        #expect(AppStorageKeys.jellyfinStoredToken == nil && AppStorageKeys.jellyfinStoredPassword == nil, "Jellyfin keeps the access")
        #expect(AppStorageKeys.jellyfinServerURLValue == "https://jf.a.example" && AppStorageKeys.jellyfinUsernameValue == "ben")

        AppStorageKeys.subsonicServerURLValue = "https://sub.a.example"
        AppStorageKeys.subsonicUsernameValue = "anna"
        AppStorageKeys.setSubsonicPassword("pw-anna")
        let generation = MusicAccountSwitch.generation
        #expect(saveSubsonic("", user: "ben", field: "pw-anna").isEmpty)
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "Subsonic keeps the password")
        #expect(MusicAccountSwitch.generation == generation + 1, "the pages of the account before stay")
        #expect(AppStorageKeys.subsonicServerURLValue == "https://sub.a.example")

        AppStorageKeys.gpodderServerURLValue = "https://gp.a.example"
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("pw-anna")
        AppStorageKeys.set(["https://feed.example/a"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        #expect(GPodderSettingsView.keep(serverURL: "", username: "ben", password: "pw-anna").password.isEmpty)
        #expect(AppStorageKeys.gpodderStoredPassword == nil, "gpodder keeps the password")
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == nil, "gpodder keeps the rounds of the account before")
        #expect(AppStorageKeys.gpodderServerURLValue == "https://gp.a.example" && AppStorageKeys.gpodderUsernameValue == "ben")
    }

    /// A server that takes every access; the user behind each is `users`.
    private func audiobookshelf(users: [String: String]) async throws -> LoopbackServer {
        try await LoopbackServer.start { request in
            guard request.path == "/api/me" else { return .answer(.json(#"{"libraries":[]}"#)) }
            guard let id = users[request.header("Authorization") ?? ""] else { return .answer(.status(404)) }
            return .answer(.json(#"{"id":"\#(id)"}"#))
        }
    }

    @Test("Audiobookshelf: a sign-in again whose question about the user fails names nobody until it is answered; without a note the stored token is asked who it belongs to")
    func theSignInAsksWhoSignedIn() async throws {
        let queue = SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store)
        func signInAgain(at server: LoopbackServer) async -> AuthViewModel {
            KeychainStore.save(server.url().absoluteString, forKey: KeychainKey.serverURL)
            KeychainStore.save("old", forKey: KeychainKey.apiToken)
            let auth = AuthViewModel(syncQueue: queue)
            auth.loginMode = .token
            auth.apiToken = "new"
            await auth.connect()
            return auth
        }
        func asked(_ server: LoopbackServer) -> [String?] {
            server.requests.filter { $0.path == "/api/me" }.map { $0.header("Authorization") }
        }
        let silent = try await audiobookshelf(users: [:])
        defer { silent.stop() }
        AppStorageKeys.set("u-1", for: AppStorageKeys.absSignedInUser)
        let auth = await signInAgain(at: silent)
        #expect(auth.apiClient.token == "new")
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == nil, "the user before is taken for the one nobody named")
        #expect(asked(silent) == ["Bearer new"], "a noted user is not asked for again")
        await auth.learnUser()
        #expect(asked(silent).count == 2, "a pass asks more than once, or not at all")
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == nil)
        silent.reply { _ in .answer(.json(#"{"id":"u-1"}"#)) }
        await auth.learnUser()
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "u-1")
        await auth.learnUser()
        #expect(asked(silent).count == 3, "an answered question is asked again")

        let answering = try await audiobookshelf(users: ["Bearer new": "u-1", "Bearer old": "u-1"])
        defer { answering.stop() }
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInUser)
        #expect(await signInAgain(at: answering).apiClient.token == "new")
        #expect(asked(answering) == ["Bearer new", "Bearer old"], "a sign-in without a note does not ask who the stored token belongs to")
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "u-1")
    }

    @Test("Audiobookshelf: a failed question about the user says nothing; two ids decide, then two typed names; what neither tells is unknown", arguments: [
        ("u-1", "anna", .notRead, "anna", .unknown), ("", "", .notRead, "", .unknown),
        ("u-1", "", .id("u-2"), "", .another), ("u-1", "", .id("U-1"), "", .same), ("u-1", "anna", .id("u-2"), "anna", .another),
        ("", "anna", .id("u-2"), "Anna ", .same), ("", "anna", .id("u-2"), "ben", .another), ("", "", .id("u-2"), "ben", .unknown),
        ("u-1", "", .carriesNone, "anna", .another), ("u-1", "anna", .carriesNone, "anna", .same),
        ("", "anna", .carriesNone, "anna", .same), ("", "anna", .carriesNone, "ben", .another), ("", "anna", .carriesNone, "", .unknown),
    ] as [(String, String, ServerAddressSwitch.UserAnswer, String, ServerAddressSwitch.Verdict)])
    func whatASignInSaysOfTheOneBefore(id: String, name: String, answer: ServerAddressSwitch.UserAnswer, typed: String,
                                       verdict: ServerAddressSwitch.Verdict) {
        #expect(ServerAddressSwitch.verdict(former: .init(id: id, name: name), answer: answer, name: typed) == verdict)
    }

    @Test("the waiting positions of a server go when the user switches, those of other servers stay")
    func theQueuedStandsOfTheServerGo() {
        typealias Update = SyncQueue.PendingUpdate
        let pending: [String: Update] = [
            "li_a": Update(currentTime: 10, duration: 100, isFinished: false, server: "https://abs.a.example"),
            "jf:book:1": Update(currentTime: 20, duration: 100, isFinished: false, server: "https://jf.example"),
            "li_old": Update(currentTime: 30, duration: 100, isFinished: false),
        ]
        // The one place that says whose an entry is; an entry without a
        // server whose title has no owner belongs to none.
        let name = ABSServerScope.identity(of: "HTTPS://abs.a.example/")
        let kept = pending.filter { SyncQueue.entryOwner($0.key, $0.value, ownerOf: { _ in nil }) != name }
        #expect(Set(kept.keys) == ["jf:book:1", "li_old"], "the stands of the account before stayed: \(kept.keys.sorted())")
    }

    @Test("Jellyfin: another user at the same address forgets the access, user id and password of the earlier one")
    func anotherUserForgetsTheAccess() {
        let url = "https://jf-user-\(UUID().uuidString.prefix(6)).example"
        AppStorageKeys.jellyfinServerURLValue = url
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = "uid-anna"
        AppStorageKeys.setJellyfinToken("token-anna")
        AppStorageKeys.setJellyfinPassword("pw-anna")
        #expect(JellyfinProvider.passwordAfterAddress(url, user: "ben", typed: "pw-anna").isEmpty,
                "the field kept the password of the stored user")
        #expect(JellyfinProvider.forgetAccessOnSwitch(to: url, user: "ben"))
        #expect((AppStorageKeys.jellyfinStoredToken == nil), "the access token of the stored user stayed")
        #expect(AppStorageKeys.jellyfinUserIdValue.isEmpty, "the user id of the stored user stayed")
        #expect((AppStorageKeys.jellyfinStoredPassword == nil))
        AppStorageKeys.jellyfinUsernameValue = "ben"
        AppStorageKeys.setJellyfinToken("token-ben")
        #expect(!JellyfinProvider.forgetAccessOnSwitch(to: url, user: "Ben"), "the same user in other letters is no switch")
        #expect(AppStorageKeys.jellyfinStoredToken == "token-ben")
    }

    @Test("gpodder: a new address forgets the password and round state of the stored account, a typed password stays")
    func gpodderForgetsOnAnAddressSwitch() {
        let a = "https://gp-a-\(UUID().uuidString.prefix(6)).example"
        AppStorageKeys.gpodderServerURLValue = a
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("pw-anna")
        AppStorageKeys.set(["https://feed.example/a"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        #expect(GPodderSync.forgetAccessOnSwitch(to: a + "/", user: "anna", typed: "pw-anna") == "pw-anna", "the same server is no switch")
        #expect(AppStorageKeys.gpodderStoredPassword == "pw-anna")
        #expect(GPodderSync.forgetAccessOnSwitch(to: "https://gp-b.example", user: "anna", typed: "pw-anna").isEmpty,
                "the field kept the password of the stored server")
        #expect(AppStorageKeys.gpodderStoredPassword == nil, "the stored password would go to the new host")
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == nil, "the round state of the stored account stayed")
        AppStorageKeys.setGpodderPassword("pw-anna")
        #expect(GPodderSync.forgetAccessOnSwitch(to: a, user: "ben", typed: "pw-ben") == "pw-ben", "a password typed for the new account stays")
        #expect(AppStorageKeys.gpodderStoredPassword == nil, "another user kept the stored password")
    }

    @Test("gpodder: the stored password reads back as written, and the configured state follows it")
    func gpodderPasswordReadsBack() {
        AppStorageKeys.gpodderServerURLValue = "https://gp-c-\(UUID().uuidString.prefix(6)).example"
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("pw-anna")
        #expect(KeychainStore.load(forKey: KeychainKey.gpodderPassword) == Secret("pw-anna"))
        #expect(AppStorageKeys.gpodderConfigured)
        AppStorageKeys.setGpodderPassword("")
        #expect(KeychainStore.load(forKey: KeychainKey.gpodderPassword) == nil)
        #expect(!AppStorageKeys.gpodderConfigured, "configured without a password")
    }

    @Test("the password field after a new address: empty on a switch if it shows the stored one, a typed one stays")
    func thePasswordFieldAfterANewAddress() {
        let a = "https://jf.a.example", b = "https://jf.b.example"
        #expect(ServerAddressSwitch.password(typed: "pw-a", stored: "pw-a", from: a, to: b) == ("", true),
                "the prefilled password of A goes to B")
        #expect(ServerAddressSwitch.password(typed: "pw-b", stored: "pw-a", from: a, to: b) == ("pw-b", true),
                "a password typed for B is lost")
        #expect(ServerAddressSwitch.password(typed: "pw-a", stored: "pw-a", from: "http://jf.a.example", to: a) == ("pw-a", false),
                "the same server under another scheme loses its password")
        #expect(ServerAddressSwitch.password(typed: "pw-a", stored: "pw-a", from: "", to: b) == ("pw-a", false),
                "a first address has nothing to forget")
    }

    @Test("Jellyfin: a new address forgets the password of A, one typed for B stays")
    func aNewJellyfinAddressForgetsThePasswordOfA() {
        AppStorageKeys.jellyfinServerURLValue = "https://jf.a.example"
        AppStorageKeys.setJellyfinPassword("password-of-a")
        #expect(saveJellyfin("https://jf.b.example", field: "password-of-a").isEmpty, "the field writes the password of A back")
        #expect((AppStorageKeys.jellyfinStoredPassword == nil), "the password of A is still stored")

        AppStorageKeys.jellyfinServerURLValue = "https://jf.a.example"
        AppStorageKeys.setJellyfinPassword("password-of-a")
        #expect(saveJellyfin("https://jf.b.example", field: "password-of-b") == "password-of-b")
        #expect(AppStorageKeys.jellyfinStoredPassword == "password-of-b")

        AppStorageKeys.jellyfinServerURLValue = "http://jf.b.example"
        #expect(saveJellyfin("https://jf.b.example", field: "password-of-b") == "password-of-b", "only the scheme keeps the password")
        #expect(AppStorageKeys.jellyfinStoredPassword == "password-of-b")
    }

    @Test("Jellyfin: a new address, no address of the client carries the token of A")
    func aNewJellyfinAddressCarriesNoTokenOfA() throws {
        AppStorageKeys.jellyfinServerURLValue = "https://jf.a.example"
        AppStorageKeys.jellyfinUsernameValue = "hoerer"
        AppStorageKeys.setJellyfinToken("token-of-a")
        AppStorageKeys.jellyfinUserIdValue = "user-of-a"
        let clientOfA = try #require(JellyfinProvider.storedClient())
        let before = try #require(clientOfA.imageURL(itemId: "x", maxWidth: 80))
        #expect(clientOfA.imageAuthorization(for: before)?.contains("token-of-a") == true, "the precondition: the client of A carries its token")

        saveJellyfin("https://jf.b.example")
        let client = try #require(JellyfinProvider.storedClient())
        #expect(client.imageURL(itemId: "x", maxWidth: 80) == nil, "an image address of B without a sign-in at B")
        #expect(client.imageAuthorization(for: before) == nil, "the client of B signs in to a picture of A")
        #expect(client.streamURL(songId: "x") == nil, "a stream address of B with the token of A")
        #expect((AppStorageKeys.jellyfinStoredToken == nil) && AppStorageKeys.jellyfinUserIdValue.isEmpty,
                "the token and the user id of A are still stored")
    }

    @Test("Jellyfin: only the scheme differs, the token stays")
    func onlyTheSchemeKeepsTheToken() throws {
        AppStorageKeys.jellyfinServerURLValue = "http://jf.a.example"
        AppStorageKeys.jellyfinUsernameValue = "hoerer"
        AppStorageKeys.setJellyfinToken("token-of-a")
        AppStorageKeys.jellyfinUserIdValue = "user-of-a"

        saveJellyfin("https://jf.a.example")
        let client = try #require(JellyfinProvider.storedClient())
        let image = try #require(client.imageURL(itemId: "x", maxWidth: 80))
        #expect(image.host == "jf.a.example" && client.imageAuthorization(for: image)?.contains("token-of-a") == true)
        #expect(AppStorageKeys.jellyfinStoredToken == "token-of-a" && AppStorageKeys.jellyfinUserIdValue == "user-of-a")
    }

    @Test("Jellyfin: the callback of a client of A writes nothing after the switch, at the same server it does")
    func aFormerClientKeepsNothingAfterTheSwitch() throws {
        AppStorageKeys.jellyfinServerURLValue = "https://jf.a.example"
        AppStorageKeys.jellyfinUsernameValue = "hoerer"
        AppStorageKeys.setJellyfinToken("token-of-a")
        AppStorageKeys.jellyfinUserIdValue = "user-of-a"
        let former = try #require(JellyfinProvider.storedClient())

        saveJellyfin("https://jf.b.example")
        // The client of A signs in anew at A while a task still runs.
        former.onTokenRefresh?("fresh-token-of-a", "user-of-a")
        #expect((AppStorageKeys.jellyfinStoredToken == nil) && AppStorageKeys.jellyfinUserIdValue.isEmpty,
                "the fresh access of A was stored after the switch")
        #expect(try #require(JellyfinProvider.storedClient()).imageURL(itemId: "x", maxWidth: 80) == nil,
                "the next client of B carries the access of A")

        // The current server's own fresh sign-in is kept.
        let current = try #require(JellyfinProvider.storedClient())
        current.onTokenRefresh?("token-of-b", "user-of-b")
        #expect(AppStorageKeys.jellyfinStoredToken == "token-of-b" && AppStorageKeys.jellyfinUserIdValue == "user-of-b")
    }

    @Test("Jellyfin: the stored password and token read back as written, and go when emptied")
    func jellyfinSecretsReadBack() {
        AppStorageKeys.setJellyfinPassword("pw-hoerer")
        AppStorageKeys.setJellyfinToken("tok-hoerer")
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinPassword) == Secret("pw-hoerer"))
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinToken) == Secret("tok-hoerer"))
        AppStorageKeys.setJellyfinPassword("")
        AppStorageKeys.setJellyfinToken("")
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinPassword) == nil)
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinToken) == nil)
    }

    /// Through the keychain and the defaults directly, so the case reads the
    /// same before and after the getter became a secret. The value built
    /// into the app is not asked: a test host may carry one.
    @Test("PodcastIndex: the secret reads back as written, and an old value in the defaults moves into the keychain once")
    func podcastIndexSecretReadsBackAndMoves() {
        AppStorageKeys.set("pi-before", for: AppStorageKeys.podcastIndexSecret)
        AppStorageKeys.setPodcastIndexSecret("pi-written")
        #expect(KeychainStore.load(forKey: KeychainKey.podcastIndexSecret) == Secret("pi-written"))
        #expect(AppStorageKeys.string(AppStorageKeys.podcastIndexSecret) == nil, "the old value stays beside the new one")

        AppStorageKeys.setPodcastIndexSecret("")
        AppStorageKeys.set("pi-old", for: AppStorageKeys.podcastIndexSecret)
        // Read through the effective secret: `podcastIndexConfigured` asks the
        // key first and, without one on the test host, never reads the secret.
        _ = AppStorageKeys.podcastIndexEffectiveSecret
        #expect(KeychainStore.load(forKey: KeychainKey.podcastIndexSecret) == Secret("pi-old"), "the old value did not move")
        #expect(AppStorageKeys.string(AppStorageKeys.podcastIndexSecret) == nil, "the old value stayed in the settings")
    }

    @Test("Subsonic: the stored password reads back as written, and the configured state follows it")
    func subsonicPasswordReadsBack() {
        AppStorageKeys.subsonicServerURLValue = "https://sub-c-\(UUID().uuidString.prefix(6).lowercased()).example/sub"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("pw-hoerer")
        #expect(KeychainStore.load(forKey: KeychainKey.subsonicPassword) == Secret("pw-hoerer"))
        #expect(AppStorageKeys.subsonicConfigured)
        AppStorageKeys.setSubsonicPassword("")
        #expect(KeychainStore.load(forKey: KeychainKey.subsonicPassword) == nil)
        #expect(!AppStorageKeys.subsonicConfigured, "configured without a password")
    }

    /// The stored client without a password builds the request it builds
    /// today with an empty one: in token mode every value but the salt is
    /// the same and the token is md5 of the salt alone; in key mode, where
    /// there is no salt, the whole address is the same.
    @Test("Subsonic without a stored password: the request is today's with an empty password, token and key mode")
    func subsonicWithoutAPasswordAsksAsToday() throws {
        let run = UUID().uuidString.prefix(6).lowercased()
        let server = "nopw-\(run).example/sub"
        AppStorageKeys.subsonicServerURLValue = "https://\(server)"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("")
        let reference = try #require(SubsonicClient(serverURL: "https://\(server)", username: "hoerer", password: ""))
        let stored = try #require(SubsonicProvider.storedClient())

        AppStorageKeys.set(nil, for: "subsonicSignIn.\(server)")
        let today = try #require(reference.mediaURL("stream", ["id": "x"]))
        let now = try #require(stored.mediaURL("stream", ["id": "x"]))
        let names = SubsonicSignInTests.names(now)
        #expect(names == SubsonicSignInTests.names(today) && names == ["u", "t", "s", "v", "c", "f", "id"])
        for name in names where name != "s" && name != "t" {
            #expect(SubsonicSignInTests.value(name, in: now) == SubsonicSignInTests.value(name, in: today), "\(name)")
        }
        let salt = try #require(SubsonicSignInTests.value("s", in: now))
        let token = Insecure.MD5.hash(data: Data(salt.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(SubsonicSignInTests.value("t", in: now) == token, "the token is md5 of the empty password and the salt")

        AppStorageKeys.set("apiKey", for: "subsonicSignIn.\(server)")
        let keyedToday = try #require(reference.mediaURL("stream", ["id": "x"]))
        let keyedNow = try #require(stored.mediaURL("stream", ["id": "x"]))
        #expect(keyedNow.absoluteString == keyedToday.absoluteString, "the key mode asks as today, sign for sign")
        #expect(SubsonicSignInTests.value("apiKey", in: keyedNow) == "")
    }

    @Test("Subsonic with key: a new address, no request carries the key of A")
    func aNewSubsonicAddressCarriesNoKeyOfA() throws {
        let run = UUID().uuidString.prefix(6).lowercased()
        let serverA = "a-\(run).example/sub", serverB = "b-\(run).example/sub"
        AppStorageKeys.subsonicServerURLValue = "https://\(serverA)"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("key-of-a")
        SubsonicClient.persistSignIn(.apiKey, server: serverA)
        // B signed in with a key of its own before, the case where the key of
        // A would travel in clear text.
        SubsonicClient.persistSignIn(.apiKey, server: serverB)
        let before = try #require(SubsonicProvider.storedClient()?.mediaURL("stream", ["id": "x"]))
        #expect(before.absoluteString.contains("key-of-a"), "the precondition: A signs in with its key")

        // The form: the field is filled with the stored key, then saved.
        let kept = saveSubsonic("https://\(serverB)", field: "key-of-a")
        #expect(kept.isEmpty, "the field writes the key of A back")
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "the key of A is still stored")
        let url = SubsonicProvider.storedClient()?.mediaURL("stream", ["id": "x"])
        #expect(url.map { !$0.absoluteString.contains("key-of-a") } ?? true, "an address of B carries the key of A")

        // A key the person typed for B is B's own and stays.
        AppStorageKeys.subsonicServerURLValue = "https://\(serverA)"
        AppStorageKeys.setSubsonicPassword("key-of-a")
        #expect(SubsonicProvider.passwordAfterAddress("https://\(serverB)", typed: "key-of-b") == "key-of-b")
    }

    @Test("Subsonic with token: a new address forgets the password of A, one typed for B stays")
    func aTokenServerForgetsThePasswordOfA() {
        let run = UUID().uuidString.prefix(6).lowercased()
        let serverA = "a-\(run).example/sub"
        AppStorageKeys.subsonicServerURLValue = "https://\(serverA)"
        AppStorageKeys.setSubsonicPassword("password-of-a")
        AppStorageKeys.set(nil, for: "subsonicSignIn.\(serverA)")
        #expect(SubsonicProvider.passwordAfterAddress("https://b-\(run).example/sub", typed: "password-of-a").isEmpty,
                "the field writes the password of A back")
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "the password of A is still stored")
        AppStorageKeys.setSubsonicPassword("password-of-a")
        #expect(SubsonicProvider.passwordAfterAddress("https://b-\(run).example/sub", typed: "password-of-b") == "password-of-b")
        AppStorageKeys.setSubsonicPassword("password-of-a")
        #expect(SubsonicProvider.passwordAfterAddress("http://\(serverA)", typed: "password-of-a").isEmpty,
                "an address without encryption writes the password of A back")
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "the password of A would travel without encryption")
    }
}
#endif
