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

    @Test("a key sign-in kept before the port belonged to the key survives the port, and the rekey stays done")
    func theStoredKeyModeSurvivesThePort() {
        let host = "keymove-\(UUID().uuidString.lowercased()).test"
        let address = "http://\(host):4533/sub"
        let old = "\(host)/sub"
        let server = SubsonicClient.serverKey(for: URL(string: address)!)
        defer {
            for prefix in Self.prefixes {
                AppStorageKeys.set(nil, for: prefix + old)
                AppStorageKeys.set(nil, for: prefix + server)
            }
        }
        SubsonicClient.persistSignIn(.apiKey, server: old)
        SubsonicClient.noteKeyOffered(server: old)
        UserDefaults.standard.set(true, forKey: NavidromeRekey.markerKey(server: old))

        SubsonicKeyMove.run(address: address, defaults: .standard)

        #expect(SubsonicClient.negotiatedSignIn(server: server) == .apiKey)
        #expect(SubsonicClient.keyOffered(server: server))
        #expect(!NavidromeRekeyRun.isPending(server: server, applies: true, defaults: .standard))
    }

    @Test("the start runs the move before the first client, and its log line names keys, never a value", .needsTheSources)
    func theMoveRunsBeforeTheFirstClient() throws {
        let app = try Self.source("Sources/MaerApp.swift")
        let start = try #require(app.range(of: "    init() {"))
        let body = String(app[start.upperBound...])
        let move = try #require(body.range(of: "SubsonicKeyMove.run()"))
        let session = try #require(body.range(of: "AppSession.shared"))
        #expect(move.lowerBound < session.lowerBound)

        let rule = try Self.source("Sources/Models/SubsonicKeyMove.swift")
        let lines = rule.split(separator: "\n").filter { $0.contains("Logger.music") }
        #expect(lines.count == 1)
        for line in lines {
            #expect(line.contains("\\(move.from, privacy: .private(mask: .hash))"))
            #expect(line.contains("\\(move.to, privacy: .private(mask: .hash))"))
            #expect(!line.contains("value"))
        }
    }

    @Test("the inventory row of the Subsonic sign-in names the move", .needsTheSources)
    func theInventoryNamesTheMove() throws {
        let rows = try Self.source("docs/components.md").split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.contains("**Subsonic-Anmeldung: Token oder Schluessel") })
        #expect(row.contains("`SubsonicKeyMove`"))
        #expect(row.contains("Host, fremder Port und Pfad"))
    }
}
#endif
