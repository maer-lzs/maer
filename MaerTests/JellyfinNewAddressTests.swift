// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Jellyfin keeps no place in an album or a playlist, so the one on this
/// device is the only one. Under a new address it goes on with the user whom
/// both servers name by one id made by chance, and with nobody else.
@MainActor
@Suite(.serialized, .ownStores)
struct JellyfinNewAddressTests {
    /// The two users, made anew in every run.
    nonisolated private static let (annasId, bensId) = (UUID(), UUID())
    nonisolated private static let (anna, ben) = (asTheServerWrites(annasId), asTheServerWrites(bensId))
    nonisolated private static let first = "https://jf-first.example"
    private static let titles = ["jf:album:a", "jf:playlist:p"]

    /// Small letters, no dashes.
    nonisolated private static func asTheServerWrites(_ id: UUID) -> String {
        id.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    }

    /// A server that signs in whoever comes, as the user `id`; without an id
    /// it refuses.
    private static func server(_ id: String?) async throws -> LoopbackServer {
        try await LoopbackServer.start { request in
            guard request.path.hasPrefix("/Users/AuthenticateWith") || request.path == "/Users/AuthenticateByName", let id else {
                return .answer(.status(401))
            }
            return .answer(.json(#"{"AccessToken":"token-new","ServerId":"s","User":{"Id":"\#(id)","Name":"anna"}}"#))
        }
    }

    /// Signed in at the first address as the version before left it: address,
    /// name and id. Heard are an album and a playlist, the album last.
    private static func heardAtTheFirst(as id: String = anna) {
        AppStorageKeys.jellyfinEnabledValue = false
        AppStorageKeys.jellyfinServerURLValue = first
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = id
        for title in titles { ListeningStore.record(title, position: 50, duration: 600, atMs: RestoreAsksFirstTests.ago(20)) }
        AppStorageKeys.lastPlayedItemIdValue = titles[0]
    }

    /// The form stores the address and the name, then the client signs in.
    private static func signIn(at server: LoopbackServer, as name: String = "anna", byCode: Bool = false) async throws -> Bool {
        let address = server.url().absoluteString
        if byCode {
            let client = try #require(JellyfinProvider.quickConnectClient(address: address))
            return await JellyfinProvider.finishQuickConnect(client: client, secret: "code") { user in
                JellyfinSourceView.keep(serverURL: address, username: user, password: "")
            } == nil
        }
        JellyfinSourceView.keep(serverURL: address, username: name, password: "typed-anew")
        #expect(ListeningStore.position(titles[0]) == nil, "a place is shown before the server said who signed in")
        let client = try #require(JellyfinProvider.storedClient())
        do {
            _ = try await client.authenticate()
            return true
        } catch {
            return false
        }
    }

    /// What the return of the scene and every change of a source do.
    private static func settle() {
        let places = HeldStands(defaults: AppStorageKeys.store)
        places.settleLastTitles()
        places.settle()
    }

    nonisolated enum Way: CaseIterable, Sendable { case sameUser, byCode, theIdSpelledOtherwise, anotherUser, noIdMadeByChance, refused, neverNamed }

    @Test("under a new address the places in albums and playlists go on with the same user, and with nobody else",
          .ownWidgetFiles, arguments: Way.allCases)
    func thePlacesGoAlong(_ way: Way) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        // As long as an id made by chance, but one digit all through: it
        // names no version, so two servers may have it for two users.
        let simple = String(repeating: "1", count: Self.anna.count)
        let now: String? = switch way {
        case .sameUser, .byCode, .neverNamed: Self.anna
        case .theIdSpelledOtherwise: Self.annasId.uuidString
        case .anotherUser: Self.ben
        case .noIdMadeByChance: simple
        case .refused: nil
        }
        let server = try await Self.server(now)
        defer { server.stop() }
        Self.heardAtTheFirst(as: way == .noIdMadeByChance ? simple : way == .neverNamed ? "" : Self.anna)
        #expect(try await Self.signIn(at: server, byCode: way == .byCode) == (way != .refused), "the precondition")
        let goesOn = [.sameUser, .byCode, .theIdSpelledOtherwise].contains(way)
        if goesOn {
            await eventually("the places are back without a step of the person") { ListeningStore.position(Self.titles[0]) == 50 }
        }
        Self.settle()
        for title in Self.titles { #expect(ListeningStore.position(title) == (goesOn ? 50 : nil), "\(title)") }
        #expect((AppStorageKeys.lastPlayedItemIdValue == Self.titles[0]) == goesOn, "the title that waited does not go along with its places")
        #expect(HeldStands(defaults: AppStorageKeys.store).entries.isEmpty == goesOn, "a place is lost, or lies in two places")
    }

    /// The address in between never answered, so nobody was named there; at
    /// the last one the user has another name.
    @Test("the places find their user over an address that never answered, and at one more after it", .ownWidgetFiles, arguments: [false, true])
    func overADeadAddress(andOn: Bool) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let (dead, alive) = (try await Self.server(nil), try await Self.server(Self.anna))
        defer { dead.stop(); alive.stop() }
        Self.heardAtTheFirst()
        #expect(try await !Self.signIn(at: dead), "the precondition")
        #expect(try await Self.signIn(at: alive, as: "anna-new"), "the precondition")
        Self.settle()
        #expect(ListeningStore.position(Self.titles[0]) == 50)
        guard andOn else { return }
        ListeningStore.record(Self.titles[0], position: 70, duration: 600, atMs: RestoreAsksFirstTests.ago(1))
        let again = try await Self.server(Self.anna)
        defer { again.stop() }
        #expect(try await Self.signIn(at: again), "the precondition")
        Self.settle()
        #expect(ListeningStore.position(Self.titles[0]) == 70)
        #expect(ListeningStore.position(Self.titles[1]) == 50)
    }

    @Test("somebody else at the new address does not see the places, and the user they are of finds them there later", .ownWidgetFiles)
    func somebodyElseInBetween() async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let (bens, annas) = (try await Self.server(Self.ben), try await Self.server(Self.anna))
        defer { bens.stop(); annas.stop() }
        Self.heardAtTheFirst()
        #expect(try await Self.signIn(at: bens, as: "ben"), "the precondition")
        Self.settle()
        #expect(ListeningStore.position(Self.titles[0]) == nil)
        ListeningStore.record(Self.titles[0], position: 9, duration: 600, atMs: RestoreAsksFirstTests.ago(1))
        #expect(try await Self.signIn(at: annas), "the precondition")
        Self.settle()
        #expect(ListeningStore.position(Self.titles[0]) == 50, "the place of the other user, or none")
    }

    /// The new address may be a second server, set up from a backup.
    @Test("a place of a book that waits to be sent goes along, and gives way to a younger one there", .ownWidgetFiles, arguments: [30.0, 5])
    func whatWaitsGoesAlong(queued ago: Double) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let server = try await Self.server(Self.anna)
        defer { server.stop() }
        Self.heardAtTheFirst()
        let (book, storage) = ("jf:book:b", SyncQueueSwitchTests.Storage())
        let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: book, currentTime: 60, duration: 60, isFinished: true, account: AccountStamp.now(.jellyfin),
                            atMs: RestoreAsksFirstTests.ago(ago))
        #expect(try await Self.signIn(at: server), "the precondition")
        // The server there heard the book eleven minutes ago.
        let api = SignOutSuites.SyncQueueSignInTests.Knowing(book, at: 12)
        await queue.flush { _ in ProgressTarget(key: "jf", client: api) }
        #expect(api.written == (ago < 11 ? [book] : []))
        #expect(storage.dict.isEmpty, "it waits for an address that is gone")
    }
}
#endif
