// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Unknown never becomes empty: before the first unlock after a restart the
/// keychain cannot be read, and a stored password read as none asked the
/// server with an empty one (Subsonic), or a client without its token
/// signed in again with what it could read (Jellyfin). An unreadable part
/// holds the client, as the audiobook server's access does; a part never
/// stored stays as today. The map shows the music area as it shows the
/// audiobooks then, and every return of the scene reads again.
struct MusicSignInUnreadTests {
    private func reads(_ table: [String: KeychainRead]) -> (String) -> KeychainRead {
        { table[$0] ?? .missing }
    }

    @Test("Subsonic: an unreadable password holds the client, one never stored does not")
    func subsonicHoldsOnlyTheUnknown() {
        #expect(SubsonicProvider.holdsSignIn(read: reads([KeychainKey.subsonicPassword: .unreadable])))
        #expect(!SubsonicProvider.holdsSignIn(read: reads([:])), "a password never stored asks as today")
        #expect(!SubsonicProvider.holdsSignIn(read: reads([KeychainKey.subsonicPassword: .value(Secret("p"))])))
    }

    @Test("Jellyfin: an unreadable token holds the client, also with a readable password")
    func jellyfinHoldsAnUnreadableToken() {
        #expect(JellyfinProvider.holdsSignIn(read: reads([KeychainKey.jellyfinToken: .unreadable,
                                                          KeychainKey.jellyfinPassword: .value(Secret("p"))])),
                "no silent sign-in with what is readable")
        #expect(JellyfinProvider.holdsSignIn(read: reads([KeychainKey.jellyfinToken: .unreadable,
                                                          KeychainKey.jellyfinPassword: .unreadable])))
    }

    /// With a readable token the requests go with the token, and the
    /// unknown password is not used at all; parts never stored hold nothing.
    @Test("Jellyfin: a readable token with an unreadable password builds the client; parts never stored do not hold")
    func jellyfinUsesAReadableToken() {
        #expect(!JellyfinProvider.holdsSignIn(read: reads([KeychainKey.jellyfinToken: .value(Secret("t")),
                                                           KeychainKey.jellyfinPassword: .unreadable])))
        #expect(!JellyfinProvider.holdsSignIn(read: reads([:])))
        #expect(!JellyfinProvider.holdsSignIn(read: reads([KeychainKey.jellyfinToken: .value(Secret("t")),
                                                           KeychainKey.jellyfinPassword: .value(Secret("p"))])))
    }

    /// The hold comes where a sign-in would be needed: the server refuses
    /// the token, and the password cannot be read. Before, the client took
    /// the unknown password for none and said the sign-in was no longer
    /// valid; it is valid, only not readable yet.
    @Test("Jellyfin: a refused token with an unknown password holds with the sentence of the unlock and signs in with nothing")
    func aRefusedTokenWithAnUnknownPasswordHolds() async throws {
        let server = try await JellyfinLoopback.start()
        defer { server.stop() }
        let client = JellyfinClient(serverURL: server.address, username: "hoerer", password: nil, deviceId: "device-unread",
                                    accessToken: "token-revoked", userId: "user-unread", passwordUnknown: true)
        #expect(await client.testConnection() == APIError.accessUnknown.errorDescription)
        #expect(!server.requests.contains { $0.path.contains("AuthenticateByName") }, "a sign-in was sent")
    }

    /// The keychain of the witness: unreadable until the unlock, then the
    /// password. Unchecked because all access goes through the NSLock below.
    nonisolated final class Keychain: @unchecked Sendable {
        private let lock = NSLock()
        private var current: KeychainRead = .unreadable
        func unlock(with password: String) { lock.withLock { current = .value(Secret(password)) } }
        func read() -> KeychainRead { lock.withLock { current } }
    }

    /// The hold must heal: the client was built while the password could not
    /// be read, and once the device is unlocked the next sign-in it needs
    /// reads the keychain again. Before, it held the unknown for its life,
    /// and every request said to unlock a device that was unlocked.
    @Test("Jellyfin: after the unlock, a refused token signs in with the password read again")
    func theHoldHealsAfterTheUnlock() async throws {
        let server = try await JellyfinLoopback.start()
        defer { server.stop() }
        let keychain = Keychain()
        let client = JellyfinClient(serverURL: server.address, username: "hoerer", password: nil, deviceId: "device-unread",
                                    accessToken: "token-revoked", userId: "user-unread", passwordUnknown: true,
                                    rereadPassword: { keychain.read() })
        #expect(await client.testConnection() == APIError.accessUnknown.errorDescription, "before the unlock it holds")
        #expect(!server.requests.contains { $0.path.contains("AuthenticateByName") })
        keychain.unlock(with: JellyfinLoopback.password)
        #expect(await client.testConnection() == nil, "after the unlock it still holds: \(server.requests.map(\.path))")
        #expect(server.requests.filter { $0.path.contains("AuthenticateByName") }.count == 1)
    }

    /// What the client told its caller. Unchecked because all access goes
    /// through the NSLock below.
    nonisolated final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var held = 0, signedIn = 0
        func hold() { lock.withLock { held += 1 } }
        func signIn() { lock.withLock { signedIn += 1 } }
        var counts: (held: Int, signedIn: Int) { lock.withLock { (held, signedIn) } }
    }

    /// The hold must reach the map: the provider learns it from the client,
    /// as it learns a fresh sign-in, and the sign-in after the unlock takes
    /// it back.
    @Test("Jellyfin: the client tells its hold once, and the sign-in after the unlock")
    func theClientTellsItsHold() async throws {
        let server = try await JellyfinLoopback.start()
        defer { server.stop() }
        let keychain = Keychain()
        let told = Told()
        let client = JellyfinClient(serverURL: server.address, username: "hoerer", password: nil, deviceId: "device-told",
                                    accessToken: "token-revoked", userId: "user-told", passwordUnknown: true,
                                    rereadPassword: { keychain.read() })
        client.onAccessUnknown = { told.hold() }
        client.onTokenRefresh = { _, _ in told.signIn() }
        // Two requests while held: the hold is told once, not per request.
        _ = await client.testConnection()
        _ = await client.testConnection()
        #expect(told.counts.held == 1, "the hold was told \(told.counts.held) times")
        keychain.unlock(with: JellyfinLoopback.password)
        #expect(await client.testConnection() == nil)
        #expect(told.counts.held == 1 && told.counts.signedIn == 1, "after the unlock: \(told.counts)")
    }

    /// Once read, the password stays with its client, so the same client
    /// never holds again; a new hold comes with a new client (a reload of
    /// the provider), and it is told again.
    @Test("Jellyfin: a new client that holds tells its hold again")
    func aNewClientTellsAgain() async throws {
        let server = try await JellyfinLoopback.start()
        defer { server.stop() }
        let told = Told()
        for device in ["device-first", "device-second"] {
            let client = JellyfinClient(serverURL: server.address, username: "hoerer", password: nil, deviceId: device,
                                        accessToken: "token-revoked", userId: "user-told", passwordUnknown: true,
                                        rereadPassword: { .unreadable })
            client.onAccessUnknown = { told.hold() }
            _ = await client.testConnection()
            _ = await client.testConnection()
        }
        #expect(told.counts.held == 2, "two clients, two holds: \(told.counts.held)")
    }

    @Test("Jellyfin: the stored client tells its provider the hold and its end", .needsTheSources)
    func theStoredClientTellsTheProvider() throws {
        let source = try text("Sources/Providers/JellyfinProvider.swift")
        let built = try body("    static func storedClient(", in: source, length: 2_400)
        #expect(built.contains("client.onAccessUnknown = "), "the client's hold reaches nobody")
        #expect(built.contains("noteAccess(unknown: true)"), "the provider does not learn the hold")
        #expect(built.contains("noteAccess(unknown: false)"), "a sign-in does not end the hold")
    }

    @Test("Jellyfin: the stored client knows whether its password could not be read, and reads it again", .needsTheSources)
    func theStoredClientKnowsTheUnknownPassword() throws {
        let source = try text("Sources/Providers/JellyfinProvider.swift")
        let built = try body("    static func storedClient(", in: source, length: 1_400)
        #expect(built.contains("passwordUnknown: KeychainStore.read(forKey: KeychainKey.jellyfinPassword) == .unreadable"))
        #expect(built.contains("rereadPassword: { KeychainStore.read(forKey: KeychainKey.jellyfinPassword) }"))
    }

    @Test("the map shows the music area as unread while a music sign-in cannot be read")
    func theMapShowsTheMusicUnread() {
        var facts = SourceMapFacts()
        facts.subsonicConfigured = true
        facts.subsonicServer = "https://music.example.com"
        facts.musicAccessUnread = true
        #expect(facts.state(of: .music) == .accessUnread)
        facts.musicAccessUnread = false
        #expect(facts.state(of: .music) == .connected(host: "music.example.com"))
    }

    private func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    private func body(_ start: String, in text: String, length: Int = 1_500) throws -> Substring {
        let at = try #require(text.range(of: start), "no \(start)")
        return text[at.lowerBound...].prefix(length)
    }

    @Test("each music provider asks the rule before it builds its client, and the rule reads the keychain", .needsTheSources)
    func theProvidersAskTheRule() throws {
        for (path, keys) in [("Sources/Providers/SubsonicProvider.swift", ["KeychainKey.subsonicPassword"]),
                             ("Sources/Providers/JellyfinProvider.swift", ["KeychainKey.jellyfinToken", "KeychainKey.jellyfinPassword"])] {
            let source = try text(path)
            let rule = try body("    static func holdsSignIn(", in: source, length: 600)
            for key in keys { #expect(rule.contains("read(\(key))"), "\(path): the rule does not read \(key)") }
            let reload = try body("    func reloadConfig() {", in: source)
            let asks = try #require(reload.range(of: "Self.holdsSignIn()"), "\(path): reloadConfig does not ask the rule")
            let builds = try #require(reload.range(of: "Self.storedClient()"))
            #expect(asks.lowerBound < builds.lowerBound, "\(path): the client is built before the rule is asked")
            #expect(source.contains("var accessUnknown: Bool"), "\(path): the provider does not tell the unknown")
        }
    }

    /// Through the door of the session: a general surface names no concrete
    /// music server (`MusicProviderDoorFenceTests`).
    @Test("the map reads the music sign-in, and every return of the scene reads it again", .needsTheSources)
    func theMapAndTheReturnRead() throws {
        let session = try text("Sources/AppSession.swift")
        #expect(session.contains("var musicAccessUnknown: Bool { subsonicProvider.accessUnknown || jellyfinProvider.accessUnknown }"))
        let reread = try body("    func rereadUnknownMusicAccess() {", in: session, length: 200)
        #expect(reread.contains("subsonicProvider.rereadIfUnknown()") && reread.contains("jellyfinProvider.rereadIfUnknown()"))
        let card = try text("Sources/Views/SourceMapCard.swift")
        #expect(card.contains("facts.musicAccessUnread = session.musicAccessUnknown"))
        let housekeeping = try text("Sources/ViewModels/AppHousekeeping.swift")
        #expect(housekeeping.contains("session.rereadUnknownMusicAccess()"))
    }
}
#endif
