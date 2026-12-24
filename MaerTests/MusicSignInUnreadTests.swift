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

    /// The client built from the stored settings while the keychain is
    /// locked: it holds instead of signing in without a password, the
    /// provider and the session learn it, and after the unlock the password
    /// read again signs in.
    @Test("Jellyfin: the stored client built before the unlock holds, tells it, and signs in with the stored password after it", .ownStores)
    @MainActor func theStoredClientHoldsUntilTheUnlock() async throws {
        let server = try await JellyfinLoopback.start()
        defer { server.stop() }
        defer { Self.sourcesReadTheAppAgain() }
        let own = try #require(OwnStores.current)
        AppStorageKeys.jellyfinServerURLValue = server.address
        AppStorageKeys.jellyfinUsernameValue = "hoerer"
        AppStorageKeys.setJellyfinPassword(JellyfinLoopback.password)
        #expect(AppStorageKeys.jellyfinDeviceIdValue != nil, "the precondition: the device has its name")
        own.keychain.lock()
        let client = try #require(JellyfinProvider.storedClient())
        #expect(await client.testConnection() == APIError.accessUnknown.errorDescription)
        #expect(!server.requests.contains { $0.path.contains("AuthenticateByName") }, "a sign-in was sent without the password")
        #expect(JellyfinProvider.shared.accessUnknown && AppSession.shared.musicAccessUnknown, "the client's hold reaches nobody")
        own.keychain.lock(false)
        #expect(await client.testConnection() == nil, "the stored password is not read again: \(server.requests.map(\.path))")
        #expect(!JellyfinProvider.shared.accessUnknown, "a sign-in does not end the hold")
        #expect(AppStorageKeys.jellyfinStoredToken == Secret(JellyfinLoopback.token))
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

    /// One music server set up in the case's settings, at an address where
    /// nothing answers.
    @MainActor private func setUp(_ server: MusicSourceRule.Server, enabled: Bool = true) {
        let nobody = "http://127.0.0.1:9"
        switch server {
        case .subsonic:
            AppStorageKeys.subsonicServerURLValue = nobody
            AppStorageKeys.subsonicUsernameValue = "hoerer"
            AppStorageKeys.setSubsonicPassword("geheim-42")
            AppStorageKeys.subsonicEnabledValue = enabled
        case .jellyfin:
            AppStorageKeys.jellyfinServerURLValue = nobody
            AppStorageKeys.jellyfinUsernameValue = "hoerer"
            AppStorageKeys.setJellyfinPassword("geheim-42")
            AppStorageKeys.jellyfinEnabledValue = enabled
            _ = AppStorageKeys.jellyfinDeviceIdValue
        }
    }

    @MainActor private func shared(_ server: MusicSourceRule.Server) -> (reload: () -> Void, unknown: () -> Bool, available: () -> Bool) {
        switch server {
        case .subsonic:
            let provider = SubsonicProvider.shared
            return ({ provider.reloadConfig() }, { provider.accessUnknown }, { provider.isAvailable })
        case .jellyfin:
            let provider = JellyfinProvider.shared
            return ({ provider.reloadConfig() }, { provider.accessUnknown }, { provider.isAvailable })
        }
    }

    /// The app's two sources are no own stores: a case that lets one read
    /// its settings lets it read the app's again at its end.
    @MainActor static func sourcesReadTheAppAgain() {
        OwnSettings.$store.withValue(nil) {
            KeychainCalls.$own.withValue(nil) {
                SubsonicProvider.shared.reloadConfig()
                JellyfinProvider.shared.reloadConfig()
            }
        }
    }

    /// One step without a wait inside, so no other case sees the shared
    /// provider in between.
    @Test("a music server whose sign-in cannot be read has no client, the session says so, and the return of the scene builds it",
          .ownStores, arguments: [MusicSourceRule.Server.subsonic, .jellyfin])
    @MainActor func theProviderHoldsUntilTheReturn(_ server: MusicSourceRule.Server) throws {
        let own = try #require(OwnStores.current)
        let provider = shared(server)
        setUp(server)
        defer { Self.sourcesReadTheAppAgain() }
        own.keychain.lock()
        provider.reload()
        #expect(provider.unknown() && !provider.available(), "a client was built without its sign-in")
        #expect(AppSession.shared.musicAccessUnknown, "the session does not tell the unknown")
        AppSession.shared.rereadUnknownMusicAccess()
        #expect(provider.unknown(), "still locked, still unknown")
        own.keychain.lock(false)
        AppSession.shared.rereadUnknownMusicAccess()
        #expect(!provider.unknown() && provider.available(), "the return of the scene does not read the sign-in again")
        #expect(!AppSession.shared.musicAccessUnknown)
    }

    /// The guard answers before any wait, so no other case sees the shared
    /// provider in between.
    @Test("while the sign-in of a music server cannot be read, a place its server keeps is owed and not reported as written",
          .ownStores, arguments: [MusicSourceRule.Server.subsonic, .jellyfin])
    @MainActor func aPlaceIsOwedWhileTheSignInIsUnread(_ server: MusicSourceRule.Server) async throws {
        let own = try #require(OwnStores.current)
        setUp(server)
        defer { Self.sourcesReadTheAppAgain() }
        own.keychain.lock()
        shared(server).reload()
        let provider: any AudioProvider = server == .subsonic ? SubsonicProvider.shared : JellyfinProvider.shared
        let id = server == .subsonic ? "sub:album:a" : "jf:book:b1"
        await #expect(throws: (any Error).self, "the place counts as sent, and the next start does not send it") {
            try await provider.updateProgress(itemId: id, currentTime: 40, duration: 100, isFinished: false)
        }
    }

    @Test("a music server that is switched off is not unknown, whatever the keychain says",
          .ownStores, arguments: [MusicSourceRule.Server.subsonic, .jellyfin])
    @MainActor func aServerSwitchedOffIsNotUnknown(_ server: MusicSourceRule.Server) throws {
        setUp(server, enabled: false)
        defer { Self.sourcesReadTheAppAgain() }
        try #require(OwnStores.current).keychain.lock()
        let provider = shared(server)
        provider.reload()
        #expect(!provider.unknown() && !provider.available())
    }
}
#endif
