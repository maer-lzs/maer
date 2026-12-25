// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// A server behind a guard whose name and password were typed into the
/// address: they lie in the keychain of this device, the address stands
/// without them everywhere, and the guard still lets the requests through.
@MainActor
@Suite(.ownStores)
struct ServerGateTests {
    private nonisolated static let basic = "Basic " + Data("anna:gate".utf8).base64EncodedString()

    /// A guard in front of a music server.
    private static func guarded() async throws -> LoopbackServer {
        try await LoopbackServer.start { request in
            request.header("Authorization") == basic
                ? .answer(.json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#))
                : .answer(.status(401, headers: [("WWW-Authenticate", "Basic realm=\"gate\"")]))
        }
    }

    private func signedIn(_ url: URL) throws -> String {
        var parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        (parts.user, parts.password) = ("anna", "gate")
        return try #require(parts.url).absoluteString
    }

    private func client() throws -> SubsonicClient {
        try #require(SubsonicClient(serverURL: AppStorageKeys.subsonicServerURLValue, username: "berta", password: Secret("music")))
    }

    private var keychain: OwnKeychain { get throws { try #require(OwnStores.current).keychain } }

    @Test("a typed address is kept without its sign-in, the keychain of this device holds it, and the server answers")
    func aTypedAddress() async throws {
        let server = try await Self.guarded()
        defer { server.stop() }
        AppStorageKeys.subsonicServerURLValue = try signedIn(server.url())
        #expect(AppStorageKeys.subsonicServerURLValue == server.url().absoluteString)
        let made = try #require(KeychainStore.made(withPrefix: ServerGate.accountPrefix))
        #expect(made.values.flatMap { $0 }.map(\.synchronizable) == [false], "the sign-in is not on this device alone")
        let client = try client()
        let cover = try #require(client.mediaURL("getCoverArt", ["id": "one"]))
        #expect(!cover.absoluteString.contains("gate"), "a picture's address holds the sign-in")
        try await client.ping()
        #expect(server.requests.map { $0.header("Authorization") } == [Self.basic], "the first request already has it")
    }

    @Test("an update takes the sign-in out of the address, and the server and its account stay the same")
    func theUpdate() async throws {
        let server = try await Self.guarded()
        defer { server.stop() }
        let typed = try signedIn(server.url())
        AppStorageKeys.store.set(typed, forKey: AppStorageKeys.subsonicServerURL)
        AppStorageKeys.store.set("berta", forKey: AppStorageKeys.subsonicUsername)
        let (stamp, plays) = (AccountStamp.now(.subsonic), ScrobbleBook.account(server: typed, user: "berta"))
        ServerGate.takeFromAddress()
        let kept = AppStorageKeys.subsonicServerURLValue
        #expect(kept == server.url().absoluteString)
        #expect(stamp != nil && AccountStamp.now(.subsonic) == stamp, "the account is another one")
        #expect(ScrobbleBook.account(server: kept, user: "berta") == plays, "what waits belongs to another account")
        try await client().ping()
    }

    @Test("after the update no setting holds the sign-in, and the covers learned of the songs stay")
    func nothingKeepsIt() throws {
        AppStorageKeys.store.set("https://anna:gate@music.example.test", forKey: AppStorageKeys.subsonicServerURL)
        AppStorageKeys.store.set("berta", forKey: AppStorageKeys.subsonicUsername)
        var memo = SongCoverArtMemo(server: "https://anna:gate@music.example.test|berta")
        _ = memo.learn(songId: "tr-1", coverArt: "al-1")
        memo.save()
        ServerGate.takeFromAddress()
        let holding = AppStorageKeys.store.dictionaryRepresentation().filter { _, value in
            ((value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? String(describing: value)).contains("anna:gate")
        }.keys.sorted()
        #expect(holding.isEmpty, "\(holding) still hold the sign-in")
        #expect(SongCoverArtMemo.load(server: "https://music.example.test|berta").coverArt(of: "tr-1") == "al-1", "the covers are asked anew")
    }

    @Test("a keychain that takes nothing leaves the address, and the next start catches up")
    func theKeychainRefuses() throws {
        let typed = "https://anna:gate@music.example.test"
        AppStorageKeys.store.set(typed, forKey: AppStorageKeys.subsonicServerURL)
        try keychain.refuseWrites()
        ServerGate.takeFromAddress()
        #expect(AppStorageKeys.subsonicServerURLValue == typed, "the sign-in is gone")
        try keychain.refuseWrites(errSecSuccess)
        ServerGate.takeFromAddress()
        #expect(AppStorageKeys.subsonicServerURLValue == "https://music.example.test")
    }

    @Test("while the keychain is locked the server is not asked")
    func theKeychainIsLocked() async throws {
        let server = try await Self.guarded()
        defer { server.stop() }
        AppStorageKeys.subsonicServerURLValue = try signedIn(server.url())
        let client = try client()
        try keychain.lock()
        await #expect(throws: (any Error).self) { try await client.ping() }
        #expect(server.requests.isEmpty, "a request went out without the sign-in of the guard")
        try keychain.lock(false)
        try await client.ping()
    }

    @Test("the sign-in stays with its server: another address and a way without encryption get none, the way up keeps it",
          arguments: [("https://other.example.test", nil), ("http://music.example.test", nil), ("https://music.example.test:8443", nil),
                      ("https://music.example.test/", "https://music.example.test")] as [(String, String?)])
    func anotherAddress(next: String, holder: String?) throws {
        AppStorageKeys.subsonicServerURLValue = "https://anna:gate@music.example.test"
        AppStorageKeys.subsonicServerURLValue = next
        let held = try #require(KeychainStore.made(withPrefix: ServerGate.accountPrefix)).keys.sorted()
        #expect(held == (holder.map { [ServerGate.accountPrefix + $0] } ?? []))
        let entries = try #require(ServerHeaders.outgoing())
        for address in [next, "https://music.example.test"] {
            let sent = ServerHeaderRule.applied(URLRequest(url: try #require(URL(string: address))), entries: entries)
            #expect((sent.value(forHTTPHeaderField: "Authorization") == Self.basic) == (holder != nil), "at \(address)")
        }
    }

    @Test("the same server under https keeps the sign-in it had under http")
    func theWayUp() throws {
        AppStorageKeys.subsonicServerURLValue = "http://anna:gate@music.example.test"
        AppStorageKeys.subsonicServerURLValue = "https://music.example.test"
        #expect(try #require(KeychainStore.made(withPrefix: ServerGate.accountPrefix)).keys.sorted() == [ServerGate.accountPrefix + "https://music.example.test"])
    }

    @Test("a redirect to another host carries no sign-in")
    func aRedirect() async throws {
        let other = try await LoopbackServer.start { _ in .answer(.json("{}")) }
        defer { other.stop() }
        let target = other.url("/rest/ping.view").absoluteString.replacingOccurrences(of: "127.0.0.1", with: "localhost")
        let server = try await LoopbackServer.start { _ in .answer(.status(302, headers: [("Location", target)])) }
        defer { server.stop() }
        AppStorageKeys.subsonicServerURLValue = try signedIn(server.url())
        _ = try? await HTTP.data(for: URLRequest(url: try #require(try client().mediaURL("getCoverArt", ["id": "one"]))))
        #expect(other.requests.allSatisfy { $0.header("Authorization") == nil }, "another host got the sign-in")
    }

    @Test("an app sign-in of its own is never replaced")
    func anOwnSignIn() async throws {
        let server = try await Self.guarded()
        defer { server.stop() }
        AppStorageKeys.subsonicServerURLValue = try signedIn(server.url())
        var request = URLRequest(url: server.url("/Users/Me"))
        request.setValue("Bearer own", forHTTPHeaderField: "Authorization")
        _ = try? await HTTP.data(for: request, retry: false)
        #expect(Set(server.requests.map { $0.header("Authorization") }) == ["Bearer own"])
    }

    @Test("the headers a person entered go along with the sign-in, whichever path each stands under")
    func besideOwnHeaders() throws {
        func entry(_ base: String, _ names: String...) throws -> ServerHeaderRule.Entry {
            .init(base: try #require(URL(string: base)), headers: names.map { .init(name: $0, value: "v") })
        }
        func names(_ address: String, _ entries: [ServerHeaderRule.Entry]) throws -> [String] {
            (ServerHeaderRule.applied(URLRequest(url: try #require(URL(string: address))), entries: entries).allHTTPHeaderFields ?? [:]).keys.sorted()
        }
        for (own, gate) in [("https://h.test", "https://h.test"), ("https://h.test", "https://h.test/music"), ("https://h.test/music", "https://h.test")] {
            let all = ServerHeaderRule.gated([try entry(own, "X-Own")], gates: [try entry(gate, "Authorization")])
            #expect(try names("https://h.test/music/rest", all) == ["Authorization", "X-Own"], "\(own) and \(gate)")
            #expect(try names("https://other.test/music/rest", all).isEmpty)
        }
    }

    @Test("a cover of the music server kept by an earlier build loses the sign-in, one of the other servers stays",
          arguments: [("https://anna:gate@music.example.test/rest/getCoverArt.view?id=one&size=300",
                       "https://music.example.test/rest/getCoverArt.view?id=one&size=300"),
                      ("https://anna:gate@films.example.test/Items/one/Images/Primary",
                       "https://anna:gate@films.example.test/Items/one/Images/Primary")])
    func aKeptCover(address: String, kept: String) throws {
        let url = try #require(URL(string: address))
        #expect(DownloadManager.keptForm(["one": [url]])["one"]?.map(\.absoluteString) == [kept])
    }

    @Test("Audiobookshelf and Jellyfin keep an address with a sign-in as it is")
    func theOtherServers() {
        let typed = "https://anna:gate@films.example.test"
        AppStorageKeys.jellyfinServerURLValue = typed
        #expect(KeychainStore.save(typed, forKey: KeychainKey.serverURL))
        ServerGate.takeFromAddress()
        #expect(AppStorageKeys.jellyfinServerURLValue == typed)
        #expect(KeychainStore.read(forKey: KeychainKey.serverURL).secret?.reveal() == typed)
    }

    @Test("a server without a sign-in in its address stays as it is and gets none")
    func anOpenAddress() throws {
        AppStorageKeys.subsonicServerURLValue = "https://music.example.test/a@b"
        ServerGate.takeFromAddress()
        #expect(AppStorageKeys.subsonicServerURLValue == "https://music.example.test/a@b")
        #expect(try #require(KeychainStore.made(withPrefix: ServerGate.accountPrefix)).isEmpty)
        #expect(try #require(ServerHeaders.outgoing()).isEmpty)
    }
}
#endif
