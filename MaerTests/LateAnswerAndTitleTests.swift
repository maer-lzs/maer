// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import os
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// What stays when something goes: the next server's song list after the
/// answer of the former one, and the name of a page after its last list.
@MainActor
@Suite(.serialized)
struct LateAnswerAndTitleTests {
    // MARK: - The song list after a change of server

    private static let settings = [AppStorageKeys.subsonicServerURL, AppStorageKeys.subsonicUsername,
                                   AppStorageKeys.subsonicEnabled, AppStorageKeys.musicTabEnabled,
                                   AppStorageKeys.subsonicServesMusicKey, AppStorageKeys.subsonicServesAudiobooksKey]

    private static func signIn(at server: SongServer) {
        AppStorageKeys.subsonicServerURLValue = server.url.absoluteString
        SubsonicProvider.shared.reloadConfig()
    }

    private static func titles(_ sort: MusicSortOption) async throws -> [String] {
        try await SubsonicProvider.shared.songPage(offset: 0, size: 50, sort: sort).items.compactMap { $0.item.media?.metadata?.title }
    }

    @Test("a song list that arrives after a change of server does not stand under the next one", .timeLimit(.minutes(1)))
    func aLateSongListDoesNotLand() async throws {
        let former = try await SongServer.start(song: "former", holdsSongs: true)
        let next = try await SongServer.start(song: "next", holdsSongs: false)
        let defaults = UserDefaults.standard
        let before = Self.settings.map { ($0, defaults.object(forKey: $0)) }
        let password = AppStorageKeys.subsonicStoredPassword
        func putBack() async {
            for (key, value) in before { defaults.set(value, forKey: key) }
            AppStorageKeys.setSubsonicPassword(password?.reveal() ?? "")
            for server in [former, next] {
                _ = await SubsonicProvider.shared.forgetSongCatalog(at: server.url)
                server.stop()
            }
            SubsonicProvider.shared.reloadConfig()
        }
        AppStorageKeys.musicTabEnabledValue = true
        AppStorageKeys.subsonicEnabledValue = true
        defaults.set(true, forKey: AppStorageKeys.subsonicServesMusicKey)
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        do {
            try #require(AppStorageKeys.setSubsonicPassword("geheim-42"), "the precondition: the keychain takes the password")
            Self.signIn(at: former)
            let underWay = Task { try await Self.titles(.kuenstler) }
            await former.isAskedForSongs()
            Self.signIn(at: next)
            #expect(try await Self.titles(.nameAZ) == ["next"], "the precondition: the next server answered first")
            former.release()
            #expect(try await underWay.value == ["former"], "the precondition: the late list is its caller's answer")
            #expect(try await Self.titles(.kuenstler) == ["next"], "the former server's songs stand under the next one")
        } catch {
            former.release()
            await putBack()
            throw error
        }
        await putBack()
    }

    // MARK: - The page of all playlists

    private enum Case: CaseIterable, Sendable {
        case library, podcasts, startOpenedEmpty, startAfterTheLastRoutine, startAfterTheLastMixedList

        var home: PlaylistHome {
            switch self {
            case .library: .library
            case .podcasts: .podcasts
            case .startOpenedEmpty, .startAfterTheLastRoutine, .startAfterTheLastMixedList: .start
            }
        }
        /// What the one list holds that goes while the page is open.
        var goes: [String]? {
            switch self {
            case .startAfterTheLastRoutine: ["rule:newest:feed"]
            case .startAfterTheLastMixedList: ["sub:song:1", "rss:feed:ep1"]
            case .library, .podcasts, .startOpenedEmpty: nil
            }
        }
        var name: String { self == .startAfterTheLastRoutine ? String(localized: "Routines") : String(localized: "Playlists") }
    }

    /// Tells when a view was drawn again after the lists changed.
    private struct Follower: View {
        @ObservedObject private var lists = MaerPlaylists.shared
        let drawn: () -> Void
        var body: some View {
            Color.clear.frame(height: 1).onChange(of: lists.playlists.count) { drawn() }
        }
    }

    @Test("the page of all playlists carries its name without a list, on Start the one it showed last",
          .timeLimit(.minutes(1)), arguments: Case.allCases)
    private func thePageWithoutAListKeepsItsName(_ now: Case) async throws {
        let lists = MaerPlaylists.shared
        try #require(SharedRows.playlists(at: now.home).isEmpty, "the precondition: no list stands there")
        let list = now.goes.map { lists.create(name: "Goes", itemIds: $0) }
        defer { if let list { lists.delete(playlistId: list.id) } }
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let page = NavigationStack {
            VStack {
                Follower { change.yield() }
                MaerPlaylistsPage(home: now.home, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
            }
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        window.rootViewController = UIHostingController(rootView: page)
        window.isHidden = false
        defer { window.isHidden = true }
        if let list {
            await Self.waitForTitle(now.name, in: window)
            try #require(Self.title(in: window) == now.name, "the precondition: the page is named after its list")
            lists.delete(playlistId: list.id)
            for await _ in changes { break }
            await Self.turns(of: window)
        } else {
            await Self.waitForTitle(now.name, in: window)
        }
        #expect(Self.title(in: window) == now.name)
    }

    private static func title(in window: UIWindow) -> String {
        func bars(_ view: UIView) -> [UINavigationBar] {
            view.subviews.flatMap { ($0 as? UINavigationBar).map { [$0] } ?? bars($0) }
        }
        return bars(window).compactMap { $0.topItem?.title }.first { !$0.isEmpty } ?? ""
    }

    /// Until the title stands, five seconds at the most.
    private static func waitForTitle(_ name: String, in window: UIWindow) async {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(5)
        while title(in: window) != name, clock.now < end { await turns(of: window) }
    }

    /// The turns of the main queue in which a change of a view reaches the
    /// navigation bar.
    private static func turns(of window: UIWindow) async {
        for _ in 0..<20 {
            window.layoutIfNeeded()
            await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
        }
    }
}

/// A Subsonic server on the loopback with one song. `holdsSongs`: the
/// answer to the question for the songs waits for `release`.
private nonisolated final class SongServer: Sendable {
    private struct State {
        var held: [@Sendable () -> Void] = []
        var asked: CheckedContinuation<Void, Never>?
        var wasAsked = false
        var holds: Bool
    }

    private let listener: NWListener
    private let song: String
    private let state: OSAllocatedUnfairLock<State>

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")! }

    private init(song: String, holdsSongs: Bool) throws {
        self.song = song
        state = OSAllocatedUnfairLock(initialState: State(holds: holdsSongs))
        listener = try LoopbackListener.make()
    }

    static func start(song: String, holdsSongs: Bool) async throws -> SongServer {
        let server = try SongServer(song: song, holdsSongs: holdsSongs)
        server.listener.newConnectionHandler = { [server] connection in
            connection.start(queue: .global())
            server.read(connection, Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OSAllocatedUnfairLock(initialState: false)
            server.listener.stateUpdateHandler = { state in
                let failure: Error?
                switch state {
                case .ready: failure = nil
                case .failed(let error): failure = error
                default: return
                }
                let isFirst = once.withLock { done in defer { done = true }; return !done }
                if isFirst { continuation.resume(with: failure.map { .failure($0) } ?? .success(())) }
            }
            server.listener.start(queue: .global())
        }
        return server
    }

    func stop() { listener.cancel() }

    /// Returns once the songs were asked for.
    func isAskedForSongs() async {
        await withCheckedContinuation { continuation in
            let already = state.withLock { state in
                if !state.wasAsked { state.asked = continuation }
                return state.wasAsked
            }
            if already { continuation.resume() }
        }
    }

    /// The held answers go out, and none is held from now on.
    func release() {
        let held = state.withLock { state in
            defer { state.held = [] }
            state.holds = false
            return state.held
        }
        held.forEach { $0() }
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            let all = before + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil { connection.cancel() } else { read(connection, all) }
                return
            }
            answer(connection, String(decoding: all[..<end.lowerBound], as: UTF8.self))
        }
    }

    private func answer(_ connection: NWConnection, _ head: String) {
        let asksSongs = head.contains("/search3")
        let inner = asksSongs ? #", "searchResult3": {"song": [{"id": "\#(song)", "title": "\#(song)"}]}"#
            : head.contains("/getScanStatus") ? #", "scanStatus": {"count": 1}"# : ""
        let body = #"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#
        let whole = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
        let send: @Sendable () -> Void = {
            connection.send(content: Data(whole.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        guard asksSongs else { return send() }
        let (asked, holds) = state.withLock { state in
            defer { state.asked = nil }
            state.wasAsked = true
            if state.holds { state.held.append(send) }
            return (state.asked, state.holds)
        }
        asked?.resume()
        if !holds { send() }
    }
}
#endif
