// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Subsonic says "not there" in the body of its answer, with a number of its
/// own (70), and the HTTP status is 200.
@MainActor
@Suite(.ownStores)
struct GoneTitleInQueueTests {
    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// The question the server refuses: for the playlist, when its songs are
    /// not known in this run, or for the bookmark, when they are.
    @Test("a stand of a playlist the Subsonic server no longer has leaves the queue; after any other refusal it waits",
          arguments: ["getPlaylist", "createBookmark"], [70, 0])
    func aGoneTitleLeaves(refused: String, code: Int) async throws {
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        stand.server.reply { request in
            let endpoint = SubsonicStand.endpoint(request)
            if endpoint == refused {
                return .answer(.json(#"{"subsonic-response": {"status": "failed", "version": "1.16.1", "error": {"code": \#(code), "message": "refused"}}}"#))
            }
            let inner = endpoint == "getPlaylist"
                ? #", "playlist": {"id": "p", "name": "P", "entry": [{"id": "1", "title": "T", "duration": 600}]}"# : ""
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
        }
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        let provider = stand.provider, title = "sub:playlist:p"
        if refused == "createBookmark" { _ = try await provider.fetchItemDetail(itemId: title) }

        let rows = Rows()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: title, currentTime: 100, duration: 600, isFinished: false)
        let before = stand.asked(refused).count
        await queue.flush { _ in ProgressTarget(key: "source", client: provider) }
        #expect(stand.asked(refused).count > before, "the precondition: the stand was sent and refused")
        #expect((rows.held[title] == nil) == (code == 70),
                "code \(code): \(code == 70 ? "a title that is gone is asked for at every pass" : "a refusal that says nothing about the title lost its stand")")
    }

    nonisolated enum TitleNow: CaseIterable, Sendable {
        /// The title stands and holds another song at the place.
        case anotherSong
        /// The title cannot be read now.
        case notRead
        /// The title is gone.
        case gone
    }

    nonisolated private static func failed(_ code: Int) -> LoopbackServer.Reply {
        .answer(.json(#"{"subsonic-response": {"status": "failed", "version": "1.16.1", "error": {"code": \#(code), "message": "refused"}}}"#))
    }

    nonisolated private static func answer(_ inner: String) -> LoopbackServer.Reply {
        .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
    }

    nonisolated private static func list(_ song: String) -> String {
        #", "playlist": {"id": "p", "name": "P", "entry": [{"id": "\#(song)", "title": "T", "duration": 600}]}"#
    }

    private func signIn(to stand: SubsonicStand) {
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
    }

    /// The bookmark names a song, so its refusal says nothing about the
    /// title: the playlist learned with song 1 is asked for once more.
    @Test("a refused song does not lose the stand of a title that is still there", arguments: TitleNow.allCases)
    func aGoneSongIsNoGoneTitle(now: TitleNow) async throws {
        let stand = try await SubsonicStand.start(["getPlaylist": String(Self.list("1").dropFirst(2))])
        defer { stand.stop() }
        signIn(to: stand)
        let provider = stand.provider, title = "sub:playlist:p"
        _ = try await provider.fetchItemDetail(itemId: title)
        stand.server.reply { request in
            switch SubsonicStand.endpoint(request) {
            case "getPlaylist":
                switch now {
                case .anotherSong: Self.answer(Self.list("2"))
                case .notRead: Self.failed(0)
                case .gone: Self.failed(70)
                }
            case "createBookmark" where request.query("id") == "1": Self.failed(70)
            default: Self.answer("")
            }
        }

        let rows = Rows()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: title, currentTime: 100, duration: 600, isFinished: false)
        await queue.flush { _ in ProgressTarget(key: "source", client: provider) }
        let written = stand.asked("createBookmark")
        #expect(written.first?.query("id") == "1", "the precondition: the learned song was refused")
        #expect((rows.held[title] == nil) == (now != .notRead), "\(now)")
        guard now == .anotherSong else { return }
        #expect(written.last?.query("id") == "2", "the place is not written to the song the title holds now")
        #expect(written.last?.query("position") == "100000")

        // The player goes on with the list it loaded.
        try await provider.updateProgress(itemId: title, currentTime: 130, duration: 600, isFinished: false)
        #expect(stand.asked("createBookmark").map { $0.query("id") } == ["1", "2", "2"], "the refused song is asked for at every call")
        #expect(stand.asked("deleteBookmark").isEmpty, "the bookmark just written is taken away")
    }

    @Test("after the server renamed its ids a play counts under the new one, and the bookmark of the song before is removed under it")
    func aRenamedSongIsNamedAnewEverywhere() async throws {
        let old = [String(repeating: "0123abcd", count: 4), String(repeating: "dcba3210", count: 4)]
        let new = old.map { NavidromeID.canonical($0) }
        try #require(Set(old).isDisjoint(with: new))
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        stand.server.reply { request in
            let isList = SubsonicStand.endpoint(request) == "getPlaylist"
            let entries = old.map { #"{"id": "\#($0)", "title": "T", "duration": 600}"# }.joined(separator: ", ")
            let inner = isList ? #", "playlist": {"id": "p", "name": "P", "entry": [\#(entries)]}"# : ""
            return Self.answer(#", "type": "navidrome", "serverVersion": "\#(isList ? "0.63.0" : "0.64.0")"\#(inner)"#)
        }
        signIn(to: stand)
        let provider = stand.provider, title = "sub:playlist:p"
        _ = try await provider.fetchItemDetail(itemId: title)
        try await provider.updateProgress(itemId: title, currentTime: 100, duration: 1200, isFinished: false)
        try await provider.updateProgress(itemId: title, currentTime: 700, duration: 1200, isFinished: false)
        #expect(stand.asked("scrobble").last?.query("id") == new[1], "the play goes to an id the server no longer knows")
        #expect(stand.asked("deleteBookmark").map { $0.query("id") } == [new[0]], "the bookmark of the song before stays")
    }

    /// Navidrome gives every song a new id with 0.64 and answers the old one
    /// with 70: that is no word about a title that is still there.
    @Test("a song learned before the server renamed its ids is bookmarked under the new one, and the stand is not lost")
    func aRenamedSongKeepsItsStand() async throws {
        let old = String(repeating: "0123abcd", count: 4), new = NavidromeID.canonical(old)
        try #require(old != new)
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        let envelope = #""type": "navidrome", "version": "1.16.1""#
        stand.server.reply { request in
            let endpoint = SubsonicStand.endpoint(request)
            if endpoint == "getPlaylist" {
                return .answer(.json(#"{"subsonic-response": {"status": "ok", \#(envelope), "serverVersion": "0.63.0", "playlist": {"id": "p", "name": "P", "entry": [{"id": "\#(old)", "title": "T", "duration": 600}]}}}"#))
            }
            if request.query("id") == old {
                return .answer(.json(#"{"subsonic-response": {"status": "failed", \#(envelope), "serverVersion": "0.64.0", "error": {"code": 70, "message": "data not found"}}}"#))
            }
            return .answer(.json(#"{"subsonic-response": {"status": "ok", \#(envelope), "serverVersion": "0.64.0"}}"#))
        }
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        let provider = stand.provider, title = "sub:playlist:p"
        _ = try await provider.fetchItemDetail(itemId: title)

        let rows = Rows()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: title, currentTime: 100, duration: 600, isFinished: false)
        await queue.flush { _ in ProgressTarget(key: "source", client: provider) }
        #expect(stand.asked("createBookmark").last?.query("id") == new, "the bookmark names an id the server no longer knows")
        #expect(rows.held[title] == nil, "the written stand still waits")
    }
}
#endif
