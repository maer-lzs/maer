// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Since the port belongs to a Subsonic server's key, a server at a port
/// that is not the default of its scheme finds its kept values under the
/// old key, without the port. The start takes them over once.
@MainActor
struct SubsonicKeyMoveTests {
    static let prefixes = ["subsonicSignIn.", "subsonicKeyOffered.", "subsonicType.",
                           "subsonicServerVersion.", "navidromeRekeyed."]

    static func fresh() -> UserDefaults {
        let name = "keymove-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static func source(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("a foreign port moves the five values from the key without the port to the key with it")
    func portKeyMoves() {
        let moves = SubsonicKeyMove.moves(address: "http://h:4533/sub")
        #expect(moves == Self.prefixes.map { SubsonicKeyMove.Move(from: $0 + "h/sub", to: $0 + "h:4533/sub") })
        #expect(moves.last?.to == NavidromeRekey.markerKey(server: SubsonicClient.serverKey(for: URL(string: "http://h:4533/sub")!)))
        // Anchors: the default port of a scheme kept its key, nothing moves.
        #expect(SubsonicKeyMove.moves(address: "https://h/sub").isEmpty)
        #expect(SubsonicKeyMove.moves(address: "https://h:443/sub").isEmpty)
        #expect(SubsonicKeyMove.moves(address: "http://h:80/sub").isEmpty)
        #expect(SubsonicKeyMove.moves(address: "").isEmpty)
        #expect(SubsonicKeyMove.moves(address: "http://").isEmpty)
    }

    @Test("the move fills only an empty new key, keeps the old one, and a second run changes nothing")
    func theMoveFillsOnlyEmpty() {
        let defaults = Self.fresh()
        defaults.set("apiKey", forKey: "subsonicSignIn.h/sub")
        defaults.set("1", forKey: "subsonicKeyOffered.h/sub")
        defaults.set("navidrome", forKey: "subsonicType.h/sub")
        defaults.set("0.64.0", forKey: "subsonicServerVersion.h/sub")
        defaults.set(true, forKey: "navidromeRekeyed.h/sub")
        // A value the new key already holds stays as it is.
        defaults.set("0.65.0", forKey: "subsonicServerVersion.h:4533/sub")

        let first = SubsonicKeyMove.run(address: "http://h:4533/sub", defaults: defaults)
        #expect(first.count == 4)
        #expect(defaults.string(forKey: "subsonicSignIn.h:4533/sub") == "apiKey")
        #expect(defaults.string(forKey: "subsonicKeyOffered.h:4533/sub") == "1")
        #expect(defaults.string(forKey: "subsonicType.h:4533/sub") == "navidrome")
        #expect(defaults.string(forKey: "subsonicServerVersion.h:4533/sub") == "0.65.0")
        #expect(defaults.bool(forKey: "navidromeRekeyed.h:4533/sub"))
        // The old keys stay: they are also the keys of the default port.
        #expect(defaults.string(forKey: "subsonicSignIn.h/sub") == "apiKey")
        #expect(defaults.bool(forKey: "navidromeRekeyed.h/sub"))

        #expect(SubsonicKeyMove.run(address: "http://h:4533/sub", defaults: defaults).isEmpty)
        #expect(defaults.string(forKey: "subsonicServerVersion.h:4533/sub") == "0.65.0")
    }

    @Test("a key sign-in kept before the port belonged to the key survives the port, and the rekey stays done", .ownStores)
    func theStoredKeyModeSurvivesThePort() {
        let server = SubsonicClient.serverKey(for: URL(string: "http://h.example:4533/sub")!)
        SubsonicClient.persistSignIn(.apiKey, server: "h.example/sub")
        SubsonicClient.noteKeyOffered(server: "h.example/sub")
        AppStorageKeys.store.set(true, forKey: NavidromeRekey.markerKey(server: "h.example/sub"))
        #expect(SubsonicClient.negotiatedSignIn(server: server) == nil, "the precondition: the port has its own key")

        // As at the start: the stored address, the app's own settings.
        AppStorageKeys.subsonicServerURLValue = "http://h.example:4533/sub"
        SubsonicKeyMove.run()

        #expect(SubsonicClient.negotiatedSignIn(server: server) == .apiKey)
        #expect(SubsonicClient.keyOffered(server: server))
        #expect(!NavidromeRekeyRun.isPending(server: server, applies: true, defaults: AppStorageKeys.store))
    }
}
#endif
