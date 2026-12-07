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
@MainActor
@Suite(.serialized)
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

    /// The stored Jellyfin values, put back after the witness.
    private struct JellyfinStand {
        let url = AppStorageKeys.jellyfinServerURLValue
        let user = AppStorageKeys.jellyfinUsernameValue
        let userId = AppStorageKeys.jellyfinUserIdValue
        let token = AppStorageKeys.jellyfinStoredToken?.reveal() ?? ""
        let password = AppStorageKeys.jellyfinStoredPassword?.reveal() ?? ""
        func restore() {
            AppStorageKeys.jellyfinServerURLValue = url
            AppStorageKeys.jellyfinUsernameValue = user
            AppStorageKeys.jellyfinUserIdValue = userId
            AppStorageKeys.setJellyfinToken(token)
            AppStorageKeys.setJellyfinPassword(password)
        }
    }

    private struct SubsonicStand {
        let url = AppStorageKeys.subsonicServerURLValue
        let user = AppStorageKeys.subsonicUsernameValue
        let password = AppStorageKeys.subsonicStoredPassword?.reveal() ?? ""
        func restore() {
            AppStorageKeys.subsonicServerURLValue = url
            AppStorageKeys.subsonicUsernameValue = user
            AppStorageKeys.setSubsonicPassword(password)
        }
    }

    private struct GPodderStand {
        let url = AppStorageKeys.gpodderServerURLValue
        let user = AppStorageKeys.gpodderUsernameValue
        let password = AppStorageKeys.gpodderStoredPassword?.reveal() ?? ""
        let synced = AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds)
        func restore() {
            AppStorageKeys.gpodderServerURLValue = url
            AppStorageKeys.gpodderUsernameValue = user
            AppStorageKeys.setGpodderPassword(password)
            AppStorageKeys.set(synced, for: AppStorageKeys.gpodderLastSyncedFeeds)
        }
    }

    private static func run() -> String { String(UUID().uuidString.prefix(6)).lowercased() }

    /// The steps of the Jellyfin form: ask, then store; the field after it.
    @discardableResult
    private func saveJellyfin(_ url: String, field: String) -> String {
        JellyfinProvider.forgetAccessOnDrop(to: url)
        let kept = JellyfinProvider.passwordAfterAddress(url, typed: field)
        JellyfinProvider.forgetAccessOnSwitch(to: url)
        AppStorageKeys.jellyfinServerURLValue = url
        if !kept.isEmpty { AppStorageKeys.setJellyfinPassword(kept) }
        return kept
    }

    @discardableResult
    private func saveSubsonic(_ url: String, field: String) -> String {
        let kept = SubsonicProvider.passwordAfterAddress(url, typed: field)
        SubsonicProvider.forgetAccessOnSwitch(to: url)
        AppStorageKeys.subsonicServerURLValue = url
        if !kept.isEmpty { AppStorageKeys.setSubsonicPassword(kept) }
        return kept
    }

    @discardableResult
    private func saveGPodder(_ url: String, field: String) -> String {
        let kept = GPodderSync.forgetAccessOnSwitch(to: url, user: AppStorageKeys.gpodderUsernameValue, typed: field)
        AppStorageKeys.gpodderServerURLValue = url
        if !kept.isEmpty { AppStorageKeys.setGpodderPassword(kept) }
        return kept
    }

    @Test("Jellyfin: http at the same server forgets the token, the user id and the password; the rows stay")
    func jellyfinForgetsTheTokenOnHttp() {
        let stand = JellyfinStand()
        defer { stand.restore() }
        let host = "jf-drop-\(Self.run()).example"
        AppStorageKeys.jellyfinServerURLValue = "https://\(host)"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = "uid-anna"
        AppStorageKeys.setJellyfinToken("token-anna")
        AppStorageKeys.setJellyfinPassword("pw-anna")
        let generation = MusicAccountSwitch.generation
        #expect(saveJellyfin("http://\(host)", field: "pw-anna").isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "the token would travel in clear text")
        #expect(AppStorageKeys.jellyfinUserIdValue.isEmpty)
        #expect(AppStorageKeys.jellyfinStoredPassword == nil, "the password would travel in clear text")
        #expect(MusicAccountSwitch.generation == generation, "the same server is no other account: its pages stay")
    }

    @Test("Jellyfin: a password typed for the plain address stays")
    func jellyfinKeepsATypedPassword() {
        let stand = JellyfinStand()
        defer { stand.restore() }
        let host = "jf-typed-\(Self.run()).example"
        AppStorageKeys.jellyfinServerURLValue = "https://\(host)"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.setJellyfinToken("token-anna")
        AppStorageKeys.setJellyfinPassword("pw-anna")
        #expect(saveJellyfin("http://\(host)", field: "pw-typed") == "pw-typed")
        #expect(AppStorageKeys.jellyfinStoredPassword == "pw-typed")
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "the token of the encrypted address stayed")
    }

    @Test("Subsonic: http at the same server forgets the password; the rows stay")
    func subsonicForgetsThePasswordOnHttp() {
        let stand = SubsonicStand()
        defer { stand.restore() }
        let host = "sub-drop-\(Self.run()).example/sub"
        AppStorageKeys.subsonicServerURLValue = "https://\(host)"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("pw-sub")
        let generation = MusicAccountSwitch.generation
        #expect(saveSubsonic("http://\(host)", field: "pw-sub").isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.subsonicStoredPassword == nil, "its hash would travel without encryption")
        #expect(MusicAccountSwitch.generation == generation, "the same server is no other account: its pages stay")
    }

    @Test("gpodder: http at the same server forgets the password; subscriptions and round state stay")
    func gpodderForgetsThePasswordOnHttp() {
        let stand = GPodderStand()
        defer { stand.restore() }
        let host = "gp-drop-\(Self.run()).example"
        AppStorageKeys.gpodderServerURLValue = "https://\(host)"
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("pw-gp")
        AppStorageKeys.set(["https://feed.example/a"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        #expect(saveGPodder("http://\(host)", field: "pw-gp").isEmpty, "the field writes the stored password back")
        #expect(AppStorageKeys.gpodderStoredPassword == nil, "the password would travel in clear text")
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == ["https://feed.example/a"],
                "the round state of the same account went")
    }

    @Test("the way up keeps everything, at all three")
    func theWayUpKeepsEverything() {
        let jellyfin = JellyfinStand(), subsonic = SubsonicStand(), gpodder = GPodderStand()
        defer { jellyfin.restore(); subsonic.restore(); gpodder.restore() }
        let run = Self.run()
        AppStorageKeys.jellyfinServerURLValue = "http://jf-up-\(run).example"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.setJellyfinToken("token-anna")
        AppStorageKeys.setJellyfinPassword("pw-anna")
        #expect(saveJellyfin("https://jf-up-\(run).example", field: "pw-anna") == "pw-anna")
        #expect(AppStorageKeys.jellyfinStoredToken == "token-anna")
        AppStorageKeys.subsonicServerURLValue = "http://sub-up-\(run).example"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("pw-sub")
        #expect(saveSubsonic("https://sub-up-\(run).example", field: "pw-sub") == "pw-sub")
        #expect(AppStorageKeys.subsonicStoredPassword == "pw-sub")
        AppStorageKeys.gpodderServerURLValue = "http://gp-up-\(run).example"
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("pw-gp")
        #expect(saveGPodder("https://gp-up-\(run).example", field: "pw-gp") == "pw-gp")
        #expect(AppStorageKeys.gpodderStoredPassword == "pw-gp")
    }

    // MARK: - The counting line

    @Test("after the forget no request carries the old access: not the page, not the sign-in check, not a round")
    func noRequestCarriesTheOldAccess() async throws {
        let line = try HeaderRedirectMeasureTests.RecordingHost(body: Data("{}".utf8), contentType: "application/json")
        try await line.start()
        defer { line.stop() }
        let secure = "https://127.0.0.1:\(line.port)", plain = "http://127.0.0.1:\(line.port)"
        let run = Self.run()
        let jellyfin = JellyfinStand(), subsonic = SubsonicStand(), gpodder = GPodderStand()
        defer { jellyfin.restore(); subsonic.restore(); gpodder.restore() }

        // Jellyfin: the page reload asks the client the app builds after the save.
        AppStorageKeys.jellyfinServerURLValue = secure
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = "uid-\(run)"
        AppStorageKeys.setJellyfinToken("jftoken-\(run)")
        AppStorageKeys.setJellyfinPassword("jfpw-\(run)")
        saveJellyfin(plain, field: "jfpw-\(run)")
        _ = try? await JellyfinProvider.storedClient()?.views()

        // Subsonic: the token is md5(password + salt); none may be the stored password's.
        AppStorageKeys.subsonicServerURLValue = secure
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("subpw-\(run)")
        saveSubsonic(plain, field: "subpw-\(run)")
        try? await SubsonicProvider.storedClient()?.ping()

        // gpodder: every round and the check build from the stored config.
        AppStorageKeys.gpodderServerURLValue = secure
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("gppw-\(run)")
        saveGPodder(plain, field: "gppw-\(run)")
        _ = await GPodderSync.shared.testConnection()

        let heads = line.recorded
        #expect(!heads.contains { $0.contains("jftoken-\(run)") }, "a request carried the Jellyfin token")
        #expect(!heads.contains { $0.contains("jfpw-\(run)") }, "a request carried the Jellyfin password")
        let basic = Data("anna:gppw-\(run)".utf8).base64EncodedString().lowercased()
        #expect(!heads.contains { $0.contains(basic) }, "a request carried the gpodder password")
        for head in heads {
            guard let query = head.split(separator: " ").dropFirst().first,
                  let parts = URLComponents(string: String(query))?.queryItems,
                  let salt = parts.first(where: { $0.name == "s" })?.value,
                  let token = parts.first(where: { $0.name == "t" })?.value else { continue }
            let old = Insecure.MD5.hash(data: Data("subpw-\(run)\(salt)".utf8)).map { String(format: "%02x", $0) }.joined()
            #expect(token != old, "a request carried the hash of the Subsonic password")
        }
    }

    // MARK: - Fences

    @Test("each of the three forms asks the rule before it writes an address and says the sentence", .needsTheSources)
    func noSourceStoresWithoutTheDropCheck() throws {
        for (file, family) in [("Sources/Views/JellyfinSourceView.swift", "jellyfin"),
                               ("Sources/Views/SubsonicSourceView.swift", "subsonic"),
                               ("Sources/Views/GPodderSettingsView.swift", "gpodder")] {
            let form = try FetchAnswerTests.squeezedSource(file)
            let asked = try #require(form.range(of: "let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.\(family)ServerURLValue, to: serverURL.trimmingCharacters(in: .whitespaces))"),
                                     "\(file) does not ask the rule")
            let written = try #require(form.range(of: "AppStorageKeys.\(family)ServerURLValue = trimmedURL"), "\(file) writes no address")
            #expect(asked.lowerBound < written.lowerBound, "\(file) writes the address before the rule is asked")
            #expect(form.contains("if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }"),
                    "\(file) does not say the sentence")
        }
        // The suite runs in the device's language: the sentence is the
        // catalog's entry for the agreed words, not an empty one.
        let words = "This address is not encrypted, so the stored sign-in was removed. Enter the password again to sign in over it."
        #expect(ErrorSentence.encryptionDropped == String(localized: String.LocalizationValue(words)))
        #expect(!ErrorSentence.encryptionDropped.isEmpty)
        let jellyfin = try FetchAnswerTests.squeezedSource("Sources/Views/JellyfinSourceView.swift")
        #expect(jellyfin.contains("var password = password JellyfinProvider.forgetAccessOnDrop(to: address) password = JellyfinProvider.passwordAfterAddress("),
                "the Jellyfin form does not forget the token of a dropped encryption before it stores")
    }

    @Test("a token from the encrypted address is not kept for the plain one; forgetting keeps the rows", .needsTheSources)
    func theJellyfinTokenStaysBehind() throws {
        let provider = try FetchAnswerTests.squeezedSource("Sources/Providers/JellyfinProvider.swift")
        #expect(provider.contains("toUser: AppStorageKeys.jellyfinUsernameValue), !ServerAddressSwitch.dropsEncryption(from: builtFor, to: AppStorageKeys.jellyfinServerURLValue) else {"),
                "a token refreshed under https is stored for the plain address")
        let start = try #require(provider.range(of: "static func forgetAccessOnDrop("), "no forget for a dropped encryption")
        let rest = provider[start.upperBound...]
        let end = rest.range(of: "static func ")?.lowerBound ?? rest.endIndex
        #expect(!rest[..<end].contains("ServerLeaving"), "the same server leaves the device")
    }

    @Test("the log line of the forget carries no address and no access", .needsTheSources)
    func theLogLineCarriesNoValue() throws {
        for file in ["Sources/Providers/JellyfinProvider.swift", "Sources/Networking/GPodderSync.swift"] {
            let text = try FetchAnswerTests.squeezedSource(file)
            let line = try #require(text.range(of: "address drops encryption: the stored "), "\(file) logs no forget")
            let tail = text[line.lowerBound...].prefix(120)
            let close = tail.firstIndex(of: "\"") ?? tail.endIndex
            #expect(!tail[..<close].contains("\\("), "\(file) puts a value into the line")
        }
    }
}
#endif
