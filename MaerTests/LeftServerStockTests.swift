// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Network
import os
@testable import Maer

/// After a sign-out or a change of account nothing the former one held is
/// shown: neither its books nor its podcast shows, and an answer still under
/// way for it does not land with the next one.
@MainActor
@Suite(.serialized)
struct LeftServerStockTests {
    /// The one book source of a model, whose account changes under it.
    final class Books: AudioProvider {
        var books: [Maer.LibraryItem]
        var recent: [Maer.LibraryItem]
        var signedIn = true
        var progress: [String: BookProgress] = [:]
        /// The books answer and their progress does not.
        var progressFails = false
        /// While set, the progress answer waits until `release`.
        var holds = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        var isHeld: Bool { !waiting.isEmpty }
        init(_ ids: [String], recent: [String] = []) {
            books = ids.map(ABSServerSwitchTests.Server.book)
            self.recent = recent.map(ABSServerSwitchTests.Server.book)
        }
        func hold(_ ids: [String], recent: [String]) {
            books = ids.map(ABSServerSwitchTests.Server.book)
            self.recent = recent.map(ABSServerSwitchTests.Server.book)
        }
        func release() {
            holds = false
            let held = waiting
            waiting = []
            for one in held { one.resume() }
        }
        var providerId: String { "abs-left" }
        var isAvailable: Bool { signedIn }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [ABSLibrary(id: "books", name: "Books", mediaType: "book")] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { books }
        func fetchLibrarySeed(libraryId: String) async throws -> LibrarySeed { LibrarySeed(recentlyAdded: recent) }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "abs-left", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            if holds { await withCheckedContinuation { waiting.append($0) } }
            if progressFails { throw NSError(domain: "abs-left", code: 500) }
            return progress
        }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static let keys = [AppStorageKeys.selectedLibraryId, AppStorageKeys.absLastFullLoadServer,
                               AppStorageKeys.absSignedInServer, AppStorageKeys.absMoreThanOneServer]

    /// Every id the model shows on any of its lists, among `ids`.
    private func shown(_ model: LibraryViewModel, among ids: [String]) -> [String] {
        let all = Set((model.entries + model.continueListening + model.continueAll + model.recentlyAdded).map(\.id))
        return ids.filter(all.contains)
    }

    /// Waits for a state, not for a clock: each turn hands the main actor on.
    private func until(_ holds: () -> Bool) async -> Bool {
        for _ in 0..<20_000 where !holds() { await Task.yield() }
        return holds()
    }

    private func withoutLibraryChoice(_ body: () async throws -> Void) async rethrows {
        try await Leftover.defaults([:], keeping: Self.keys) {
            for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
            try await body()
        }
    }

    @Test("after the server left no book of it stands on any list, not under recently added either, and none is stored for the next start")
    func noBookOfTheFormerServerStays() async throws {
        try await withoutLibraryChoice {
            let tag = UUID().uuidString
            let (listed, seeded) = ("left-listed-\(tag)", "left-seeded-\(tag)")
            let database = OwnDatabase.make()
            let source = Books([listed], recent: [seeded])
            let model = LibraryViewModel(provider: source, database: database)
            await model.showCachedLibraryIfAvailable()
            await model.loadLibrary()
            #expect(shown(model, among: [listed, seeded]) == [listed, seeded], "the precondition: both stand there")

            source.signedIn = false
            await model.forgetServer()
            #expect(shown(model, among: [listed, seeded]).isEmpty, "a book of the former account stands there")
            await model.refreshContinueRows()
            #expect(shown(model, among: [listed, seeded]).isEmpty, "a rebuild brought a book of the former account back")
            await model._testAwaitCacheWrite()
            let next = LibraryViewModel(provider: source, database: database)
            await next.showCachedLibraryIfAvailable()
            #expect(shown(next, among: [listed, seeded]).isEmpty, "the next start shows the former account's books")
        }
    }

    @Test("books whose progress did not come say so, with the last known one or with none, until an answer comes or the account goes")
    func progressThatDidNotComeIsSaid() async throws {
        try await withoutLibraryChoice {
            let book = "unread-\(UUID().uuidString)"
            let source = Books([book])
            source.progressFails = true
            let model = LibraryViewModel(provider: source, database: OwnDatabase.make())
            await model.loadLibrary()
            try #require(shown(model, among: [book]) == [book], "the precondition: the book stands there")
            #expect(model.progressNotice == .nothingKnown, "a book somebody began passes for unheard")

            source.progressFails = false
            source.progress = [book: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1_000, currentTime: 50)]
            await model.loadLibrary()
            #expect(model.progressNotice == nil, "the answer came and the line stands")

            source.progressFails = true
            await model.refreshProgress()
            #expect(model.progressNotice == .lastKnown, "old progress passes for new")
            source.signedIn = false
            await model.forgetServer()
            #expect(model.progressNotice == nil, "the next account reads the failure of the former one")
        }
    }

    @Test("a server signed in within the app is asked for its books, once, and the former one's do not stand beside them")
    func theNextServersBooksCome() async throws {
        try await withoutLibraryChoice {
            let tag = UUID().uuidString
            let (former, seeded, next) = ("came-former-\(tag)", "came-seeded-\(tag)", "came-next-\(tag)")
            let source = Books([former], recent: [seeded])
            let model = LibraryViewModel(provider: source, database: OwnDatabase.make())
            await model.loadLibrary()
            await model.loadIfServerCame()
            source.signedIn = false
            await model.forgetServer()
            await model.loadIfServerCame()
            #expect(shown(model, among: [former, seeded]).isEmpty)

            source.hold([next], recent: [])
            source.signedIn = true
            await model.loadIfServerCame()
            #expect(shown(model, among: [former, seeded, next]) == [next], "the next account's books are not the ones shown")
        }
    }

    @Test("a load and a refresh still under way for the former account land nowhere", arguments: [true, false])
    func aLateAnswerOfTheFormerServerIsDropped(byLoad: Bool) async throws {
        try await withoutLibraryChoice {
            let book = "late-\(UUID().uuidString)"
            let source = Books([book], recent: [book])
            let model = LibraryViewModel(provider: source, database: OwnDatabase.make())
            if !byLoad { await model.loadLibrary() }
            source.holds = true
            let running = Task { if byLoad { await model.loadLibrary() } else { await model.refreshProgress() } }
            #expect(await until { source.isHeld }, "the precondition: the answer is under way")
            source.signedIn = false
            await model.forgetServer()
            source.release()
            await running.value
            #expect(shown(model, among: [book]).isEmpty, "a late answer brought the former account's book back")
        }
    }

    /// The leaving waits between its first step and the last one, and the
    /// next server is noted by then: a list landing there would stand as the
    /// next one's.
    @Test("a load of the former server that ends while the leaving still waits lands nowhere, and none of its books is noted as the next server's")
    func aListInTheMidstOfTheLeavingIsDropped() async {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        await withoutLibraryChoice {
            let book = "midst-\(UUID().uuidString)"
            AppStorageKeys.set("https://former.example", for: AppStorageKeys.absSignedInServer)
            let source = Books([book], recent: [book])
            let model = LibraryViewModel(provider: source, database: OwnDatabase.make())
            source.holds = true
            let running = Task { await model.loadLibrary() }
            #expect(await until { source.isHeld }, "the precondition: the answer is under way")
            // The next server is noted, the first step of the leaving is done.
            AppStorageKeys.set("https://next.example", for: AppStorageKeys.absSignedInServer)
            model.forgetHeldUnfinished()
            source.release()
            await running.value
            #expect(shown(model, among: [book]).isEmpty, "the former server's list landed in the midst of the leaving")
            #expect(ItemOwnerShelf.app?.read().value?.owner(of: book) == nil, "the former server's book is noted as the next one's")
        }
    }

    // MARK: - The podcast shows

    private static let podcastsOn: [String: Any] = [AppStorageKeys.absPodcastsEnabled: true, AppStorageKeys.podcastsTabEnabled: true]

    @Test("after the server left its podcast shows are gone, and with nobody signed in the empty list is an answer")
    func noShowOfTheFormerServerStays() async throws {
        let server = try await ShowsLoopback.start()
        defer { server.stop() }
        try await Leftover.defaults(Self.podcastsOn, keeping: [AppStorageKeys.absPendingPlayedWrites]) {
            let client = APIClient(baseURL: try #require(URL(string: server.address)), token: "T")
            let provider = ABSPodcastProvider.witness(client: client)
            await provider.refresh()
            #expect(provider.shows.map(\.id) == ["abspod:pod"], "the precondition: the show was read")
            #expect(provider.hasPodcasts && provider.showsRead)

            provider.forgetServerSets()
            #expect(provider.shows.isEmpty, "a show of the former account stands there")
            #expect(!provider.hasPodcasts, "the former server still counts as one with podcasts")
            #expect(!provider.showsRead, "the former server's answer counts for the next one")
            client.clearToken()
            #expect(provider.showsRead, "with nobody signed in there is no server that could hold a show")
        }
    }

    @Test("a refresh still under way for the former account does not bring its shows back; the next server is asked")
    func aLateRefreshIsDropped() async throws {
        let server = try await ShowsLoopback.start()
        defer { server.stop() }
        try await Leftover.defaults(Self.podcastsOn, keeping: [AppStorageKeys.absPendingPlayedWrites]) {
            let client = APIClient(baseURL: try #require(URL(string: server.address)), token: "T")
            let provider = ABSPodcastProvider.witness(client: client)
            server.holdDetails()
            let running = Task { await provider.refresh() }
            await server.detailAsked()
            provider.forgetServerSets()
            server.release()
            await running.value
            #expect(provider.shows.isEmpty && !provider.showsRead, "a late answer brought the former account's shows back")

            await provider.loadIfServerChanged()
            #expect(provider.shows.map(\.id) == ["abspod:pod"], "the next server was not asked")
        }
    }

    @Test("Fence: the change of the sources asks a server that came for its books and shows", .needsTheSources)
    func theSourcesAskTheNewServer() throws {
        let view = try FetchAnswerTests.squeezedSource("Sources/Views/LibraryView.swift")
        let start = try #require(view.range(of: ".onChange(of: session.sourcesVersion) {"))
        let end = try #require(view.range(of: "if TabSelectionPolicy.shouldFallBackToHome(", range: start.upperBound..<view.endIndex))
        let body = view[start.upperBound..<end.lowerBound]
        #expect(body.contains("viewModel.loadIfServerCame()"), "nothing loads the books of a server signed in within the app")
        #expect(body.contains("ABSPodcastProvider.shared.loadIfServerChanged()"), "nothing loads the shows of the next server")
    }
}

/// A server with one podcast library holding one show; the answer of the
/// show's detail can be held back. Unchecked because one lock guards the
/// held connections.
nonisolated final class ShowsLoopback: @unchecked Sendable {
    private let listener: NWListener
    private let taken = OpenConnections()
    private let lock = NSLock()
    private var holding = false
    private var held: [NWConnection] = []
    private var askers: [CheckedContinuation<Void, Never>] = []
    private(set) var port: UInt16 = 0
    var address: String { "http://127.0.0.1:\(port)" }

    private init() throws { listener = try LoopbackListener.make() }

    static func start() async throws -> ShowsLoopback {
        let server = try ShowsLoopback()
        server.listener.newConnectionHandler = { [server] connection in
            server.taken.hold(connection)
            connection.start(queue: .global())
            server.receiveHead(connection, buffer: Data())
        }
        server.port = try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock(initialState: false)
            server.listener.stateUpdateHandler = { [server] state in
                let first = once.withLock { done in
                    let was = done
                    if case .ready = state { done = true } else if case .failed = state { done = true }
                    return !was && done
                }
                if first, case .ready = state { continuation.resume(returning: server.listener.port?.rawValue ?? 0) }
                if first, case .failed(let error) = state { continuation.resume(throwing: error) }
            }
            server.listener.start(queue: .global())
        }
        return server
    }

    func stop() {
        listener.cancel()
        taken.end()
    }

    func holdDetails() { lock.withLock { holding = true } }

    /// Returns once a detail was asked for and is held.
    func detailAsked() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock { () -> Bool in
                if held.isEmpty { askers.append(continuation) }
                return !held.isEmpty
            }
            if now { continuation.resume() }
        }
    }

    func release() {
        let waiting = lock.withLock { () -> [NWConnection] in
            holding = false
            defer { held = [] }
            return held
        }
        for connection in waiting { send(connection, Self.detail) }
    }

    private static let detail = #"{"id":"pod","media":{"metadata":{"title":"Show","feedUrl":"https://example.org/left/feed.xml"},"episodes":[]}}"#

    private func receiveHead(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                answer(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if !done, error == nil {
                receiveHead(connection, buffer: buffer)
            } else {
                connection.cancel()
            }
        }
    }

    private func answer(_ connection: NWConnection, head: String) {
        let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        switch URLComponents(string: target)?.path ?? target {
        case "/api/libraries": send(connection, #"{"libraries":[{"id":"lib","name":"Podcasts","mediaType":"podcast"}]}"#)
        case "/api/libraries/lib/items": send(connection, #"{"results":[{"id":"pod"}],"total":1}"#)
        case "/api/items/pod":
            let askersNow = lock.withLock { () -> [CheckedContinuation<Void, Never>]? in
                guard holding else { return nil }
                held.append(connection)
                defer { askers = [] }
                return askers
            }
            if let askersNow { askersNow.forEach { $0.resume() } } else { send(connection, Self.detail) }
        default: send(connection, "{}")
        }
    }

    private func send(_ connection: NWConnection, _ json: String) {
        let body = Data(json.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
