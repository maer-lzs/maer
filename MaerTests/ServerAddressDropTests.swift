// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CryptoKit
import Foundation
import Testing
@testable import Maer

/// The same server at an address that is no longer encrypted: what it
/// handed out under https is forgotten before it could travel in clear
/// text, its rows stay. And a port is a default only for its own scheme.
/// Each address is stored the way the source's page stores it.
@MainActor
@Suite(.ownStores)
struct ServerAddressDropTests {
    @Test("a default port belongs to its scheme: 80 for http, 443 for https")
    func aDefaultPortBelongsToItsScheme() {
        let cases: [(String, String, Bool)] = [
            ("https://h.example:80", "https://h.example", true),
            ("http://h.example:443", "http://h.example", true),
            ("http://h.example:80", "https://h.example", false),
            ("https://h.example:443", "http://h.example:80", false),
            ("h.example:443", "https://h.example", false),
            ("h.example:80", "https://h.example", true),
        ]
        for (stored, new, expected) in cases {
            #expect(ServerAddressSwitch.isSwitch(from: stored, to: new) == expected, "\(stored) to \(new)")
        }
    }

    @Test("the key of an address keeps a port that is not its scheme's own")
    func theServerKeyKeepsAForeignDefault() {
        #expect(ServerAddressSwitch.serverKey(of: "https://h.example:80") == "h.example:80")
        #expect(ServerAddressSwitch.serverKey(of: "http://h.example:443/x") == "h.example:443/x")
        #expect(ServerAddressSwitch.serverKey(of: "http://h.example:80") == "h.example")
        #expect(ServerAddressSwitch.serverKey(of: "h.example:443") == "h.example")
    }

    @Test("dropping encryption is https to http at the same server, nothing else")
    func droppingEncryptionIsNamed() {
        typealias Rule = ServerAddressSwitch
        #expect(Rule.dropsEncryption(from: "https://h.example", to: "http://h.example"))
        #expect(Rule.dropsEncryption(from: "HTTPS://h.example/Jellyfin/", to: "http://H.example/jellyfin"))
        #expect(Rule.dropsEncryption(from: "https://h.example:8443", to: "http://h.example:8443"))
        #expect(Rule.dropsEncryption(from: "h.example", to: "http://h.example"), "no scheme reads as https")
        #expect(!Rule.dropsEncryption(from: "http://h.example", to: "https://h.example"), "the way up")
        #expect(!Rule.dropsEncryption(from: "http://h.example", to: "http://h.example"))
        #expect(!Rule.dropsEncryption(from: "https://a.example", to: "http://b.example"), "another server is a switch")
        #expect(!Rule.dropsEncryption(from: "", to: "http://h.example"))
        #expect(!Rule.dropsEncryption(from: "https://h.example", to: ""))
    }

    // MARK: - The stored access of each source

    private func storeJellyfin(_ url: String, token: String = "token-anna", password: String = "pw-anna") {
        AppStorageKeys.jellyfinServerURLValue = url
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = "uid-anna"
        AppStorageKeys.setJellyfinToken(token)
        AppStorageKeys.setJellyfinPassword(password)
    }

    private func storeSubsonic(_ url: String, password: String = "pw-sub") {
        AppStorageKeys.subsonicServerURLValue = url
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword(password)
    }

    private func storeGPodder(_ url: String, password: String = "pw-gp") {
        AppStorageKeys.gpodderServerURLValue = url
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword(password)
    }

    /// The page of Jellyfin stores its fields; answers the password field after.
    @discardableResult
    private func saveJellyfin(_ url: String, field: String) -> String {
        JellyfinSourceView.keep(serverURL: url, username: "anna", password: field)
    }

    @discardableResult
    private func saveSubsonic(_ url: String, field: String) -> (password: String, dropped: Bool) {
        let kept = SubsonicSourceView.storeAddress(serverURL: url, username: "hoerer", password: field)
        if !kept.password.isEmpty { AppStorageKeys.setSubsonicPassword(kept.password) }
        return (kept.password, kept.dropped)
    }

    @discardableResult
    private func saveGPodder(_ url: String, field: String) -> (password: String, dropped: Bool) {
        let kept = GPodderSettingsView.keep(serverURL: url, username: "anna", password: field)
        return (kept.password, kept.dropped)
    }

    // MARK: - What goes

    @Test("Jellyfin: http at the same server forgets the token, the user id and the password; the rows stay")
    func jellyfinForgetsTheTokenOnHttp() {
        storeJellyfin("https://jf.example")
        let generation = MusicAccountSwitch.generation
        #expect(saveJellyfin("http://jf.example", field: "pw-anna").isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.jellyfinServerURLValue == "http://jf.example")
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "the token would travel in clear text")
        #expect(AppStorageKeys.jellyfinUserIdValue.isEmpty)
        #expect(AppStorageKeys.jellyfinStoredPassword == nil, "the password would travel in clear text")
        #expect(MusicAccountSwitch.generation == generation, "the same server is no other account: its pages stay")
    }

    @Test("Jellyfin: a password typed for the plain address stays")
    func jellyfinKeepsATypedPassword() {
        storeJellyfin("https://jf.example")
        #expect(saveJellyfin("http://jf.example", field: "pw-typed") == "pw-typed")
        #expect(AppStorageKeys.jellyfinStoredPassword == "pw-typed")
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "the token of the encrypted address stayed")
    }

    @Test("Jellyfin: a token a client still renews at the encrypted address is not kept for the plain one")
    func theJellyfinTokenStaysBehind() throws {
        storeJellyfin("https://jf.example")
        let former = try #require(JellyfinProvider.storedClient())
        former.onTokenRefresh?("token-renewed", "uid-anna")
        try #require(AppStorageKeys.jellyfinStoredToken == "token-renewed", "the precondition: at its own address the token is kept")
        saveJellyfin("http://jf.example", field: "pw-anna")
        former.onTokenRefresh?("token-late", "uid-anna")
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "a token renewed under https is stored for the plain address")
        #expect(AppStorageKeys.jellyfinUserIdValue.isEmpty)
    }

    @Test("Subsonic: http at the same server forgets the password; the rows stay")
    func subsonicForgetsThePasswordOnHttp() {
        storeSubsonic("https://sub.example/sub")
        let generation = MusicAccountSwitch.generation
        #expect(saveSubsonic("http://sub.example/sub", field: "pw-sub").password.isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.subsonicServerURLValue == "http://sub.example/sub")
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "its hash would travel without encryption")
        #expect(MusicAccountSwitch.generation == generation, "the same server is no other account: its pages stay")
    }

    @Test("gpodder: http at the same server forgets the password; subscriptions and round state stay")
    func gpodderForgetsThePasswordOnHttp() {
        storeGPodder("https://gp.example")
        AppStorageKeys.set(["https://feed.example/a"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        #expect(saveGPodder("http://gp.example", field: "pw-gp").password.isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.gpodderServerURLValue == "http://gp.example")
        #expect(AppStorageKeys.gpodderStoredPassword == nil, "the password would travel in clear text")
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == ["https://feed.example/a"],
                "the round state of the same account went")
    }

    @Test("the way up keeps everything, at all three")
    func theWayUpKeepsEverything() {
        storeJellyfin("http://jf.example")
        #expect(saveJellyfin("https://jf.example", field: "pw-anna") == "pw-anna")
        #expect(AppStorageKeys.jellyfinStoredToken == "token-anna")
        #expect(AppStorageKeys.jellyfinUserIdValue == "uid-anna")
        storeSubsonic("http://sub.example")
        #expect(saveSubsonic("https://sub.example", field: "pw-sub") == ("pw-sub", false))
        #expect(AppStorageKeys.subsonicStoredPassword == "pw-sub")
        storeGPodder("http://gp.example")
        #expect(saveGPodder("https://gp.example", field: "pw-gp") == ("pw-gp", false))
        #expect(AppStorageKeys.gpodderStoredPassword == "pw-gp")
    }

    // MARK: - What travels

    /// The stored access a request carries: the token and the password of
    /// Jellyfin, the hash of the Subsonic password, the login of gpodder.
    nonisolated private static func access(in request: LoopbackServer.Request) -> Set<String> {
        var found: Set<String> = []
        let head = request.target + request.headers.map { "\($0.name): \($0.value)\n" }.joined()
        if head.contains("jf-token") { found.insert("the token of Jellyfin") }
        if String(decoding: request.body, as: UTF8.self).contains("jf-password") { found.insert("the password of Jellyfin") }
        if head.contains(Data("anna:gp-password".utf8).base64EncodedString()) { found.insert("the login of gpodder") }
        if let salt = request.query("s"), let token = request.query("t") {
            let hash = Insecure.MD5.hash(data: Data("sub-password\(salt)".utf8)).map { String(format: "%02x", $0) }.joined()
            if token == hash { found.insert("the password of Subsonic") }
        }
        return found
    }

    @Test("after the forget no request carries the old access: not the page, not the sign-in check, not a round; before it, the token of Jellyfin, the password of Subsonic and the login of gpodder did")
    func noRequestCarriesTheOldAccess() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json("{}")) }
        defer { server.stop() }
        let plain = server.url().absoluteString
        let secure = plain.replacingOccurrences(of: "http://", with: "https://")

        /// Every way that builds its client from the stored settings.
        func askEveryServer() async -> Set<String> {
            let before = server.requests.count
            _ = try? await JellyfinProvider.storedClient()?.views()
            try? await SubsonicProvider.storedClient()?.ping()
            _ = await GPodderSync.shared.testConnection()
            return server.requests.dropFirst(before).reduce(into: []) { $0.formUnion(Self.access(in: $1)) }
        }
        func store(_ address: String) {
            storeJellyfin(address, token: "jf-token", password: "jf-password")
            storeSubsonic(address, password: "sub-password")
            storeGPodder(address, password: "gp-password")
        }

        store(plain)
        let standing = await askEveryServer()
        try #require(standing == ["the token of Jellyfin", "the password of Subsonic", "the login of gpodder"],
                     "the precondition: an access that stands travels")

        store(secure)
        saveJellyfin(plain, field: "jf-password")
        saveSubsonic(plain, field: "sub-password")
        saveGPodder(plain, field: "gp-password")
        let after = await askEveryServer()
        #expect(after.isEmpty, "a request carried an access of the encrypted address")
    }

    // MARK: - What the person is told

    @Test("a page that stores an address says when the encryption was dropped, and the sentence is the agreed one")
    func noSourceStoresWithoutTheDropCheck() {
        storeSubsonic("https://sub.example")
        #expect(saveSubsonic("http://sub.example", field: "pw-sub").dropped)
        #expect(!saveSubsonic("http://sub.example", field: "").dropped, "the plain address stored again drops nothing")
        #expect(!saveSubsonic("", field: "").dropped, "an empty field drops nothing")
        storeGPodder("https://gp.example")
        #expect(saveGPodder("http://gp.example", field: "pw-gp").dropped)
        #expect(!saveGPodder("http://gp.example", field: "").dropped, "the plain address stored again drops nothing")
        #expect(!saveGPodder("", field: "").dropped, "an empty field drops nothing")
        // The suite runs in the device's language: the sentence is the
        // catalog's entry for the agreed words.
        let words = "This address is not encrypted, so the stored sign-in was removed. Enter the password again to sign in over it."
        #expect(ErrorSentence.encryptionDropped == String(localized: String.LocalizationValue(words)))
    }
}
#endif
