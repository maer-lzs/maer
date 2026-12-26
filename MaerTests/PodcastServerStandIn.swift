// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// An Audiobookshelf with one podcast library, holding the shows a case
/// names, each with the episodes "ep1" and "ep2" of 600 seconds. An endpoint
/// a case fails answers 400, which is asked once and not again. The case
/// asks for its own settings (`.ownStores`), where `provider` switches the
/// podcasts of the server on.
nonisolated final class PodcastServerStandIn: Sendable {
    enum Endpoint: CaseIterable, Sendable {
        case libraries, library, items, detail, progress, write, feed, create, cover, download, delete
    }

    struct State: Sendable {
        var shows: [String]
        var failing: Set<Endpoint> = []
        /// Shows the library names and whose detail is refused.
        var failingShows: Set<String> = []
        /// The shows of a second podcast library, "lib2"; none, no such library.
        var otherShows: [String] = []
        /// Whether the list of the second library is refused.
        var otherListFails = false
        /// Whether the list of a library carries the feed address of each show.
        var listNamesFeeds = false
        /// Endpoints that take the request and never answer.
        var silent: Set<Endpoint> = []
        /// What a failing endpoint answers.
        var refusal = 400
        /// A server whose podcast library was taken away.
        var hasLibrary = true
        /// Whether the list of libraries names their folders.
        var listNamesFolders = true
        /// The picture the server reads from a feed.
        var feedPicture = "https://pictures.example.com/feed.jpg"
        /// The entries of the person's progress, as JSON.
        var progress = ""
        /// The episodes of every show as JSON objects with commas between
        /// them, in place of "ep1" and "ep2".
        var heldEpisodes: String?
        /// The episodes the server reads from a feed, as JSON.
        var feedEpisodes = "[]"
    }

    /// Holds the state for the server's queue and the case at once.
    private final class Board: Sendable {
        let state: Mutex<State>
        init(_ state: State) { self.state = Mutex(state) }
    }

    let server: LoopbackServer
    private let board: Board

    private init(server: LoopbackServer, board: Board) {
        self.server = server
        self.board = board
    }

    static let feed = "https://feeds.example.com/show.xml"
    static func episode(_ number: Int, of show: String) -> String { "abspod:\(show):ep\(number)" }
    static func feedEpisode(_ number: Int, of show: String) -> String {
        "rss:\(PodcastIdentity.feedKey("\(feed)?show=\(show)")):guid-\(show)-\(number)"
    }

    static func start(shows: [String]) async throws -> PodcastServerStandIn {
        let board = Board(State(shows: shows))
        let server = try await LoopbackServer.start { request in answer(request, board.state.withLock { $0 }) }
        return PodcastServerStandIn(server: server, board: board)
    }

    func change(_ change: @Sendable (inout State) -> Void) { board.state.withLock { change(&$0) } }
    func stop() { server.stop() }

    /// A provider of this server, its source switched on in the settings of
    /// the case.
    @MainActor
    func provider() -> ABSPodcastProvider {
        AppStorageKeys.absPodcastsEnabledValue = true
        return ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: "T"))
    }

    /// The bodies sent to a path by a method, as they were decoded.
    func bodies(_ method: String, _ path: String) -> [NSDictionary] {
        server.requests.filter { $0.method == method && $0.path == path }.compactMap {
            // may be nil: a body that does not decode is missing in the count the case expects.
            try? JSONSerialization.jsonObject(with: $0.body) as? NSDictionary
        }
    }

    private static let folders = #""folders":[{"id":"fol","fullPath":"/podcasts"}]"#

    private static func endpoint(_ method: String, _ path: String) -> Endpoint? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1, let last = parts.last else { return nil }
        return switch (method, parts[1], parts.count, last) {
        case ("GET", "libraries", 2, _): .libraries
        case ("GET", "libraries", 3, _): .library
        case ("GET", "libraries", 4, _): .items
        case ("GET", "items", 3, _): .detail
        case ("DELETE", "items", 3, _): .delete
        case ("POST", "items", 4, "cover"): .cover
        case ("GET", "me", 2, _): .progress
        case ("PATCH", "me", 5, _): .write
        case ("POST", "podcasts", 3, "feed"): .feed
        case ("POST", "podcasts", 2, _): .create
        case ("POST", "podcasts", 4, "download-episodes"): .download
        default: nil
        }
    }

    private static func answer(_ request: LoopbackServer.Request, _ state: State) -> LoopbackServer.Reply {
        guard let endpoint = endpoint(request.method, request.path) else { return .answer(.status(404)) }
        guard !state.silent.contains(endpoint) else { return .silence }
        guard !state.failing.contains(endpoint) else { return .answer(.status(state.refusal)) }
        switch endpoint {
        case .libraries:
            let named = state.listNamesFolders ? ",\(folders)" : ""
            let other = state.otherShows.isEmpty ? "" : #",{"id":"lib2","name":"More","mediaType":"podcast"}"#
            return .answer(.json(state.hasLibrary
                ? #"{"libraries":[{"id":"lib","name":"Podcasts","mediaType":"podcast"\#(named)}\#(other)]}"#
                : #"{"libraries":[]}"#))
        case .library:
            return .answer(.json(#"{"id":"lib",\#(folders)}"#))
        case .items:
            let isOther = request.path.contains("/lib2/")
            guard !(isOther && state.otherListFails) else { return .answer(.status(400)) }
            let shows = isOther ? state.otherShows : state.shows
            let rows = shows.map {
                let media = state.listNamesFeeds ? #","media":{"metadata":{"title":"\#($0)","feedUrl":"\#(feed)?show=\#($0)"}}"# : ""
                return #"{"id":"\#($0)"\#(media)}"#
            }.joined(separator: ",")
            return .answer(.json(#"{"results":[\#(rows)],"total":\#(shows.count)}"#))
        case .detail:
            let show = request.path.split(separator: "/").last.map(String.init) ?? ""
            guard state.shows.contains(show) || state.otherShows.contains(show) else { return .answer(.status(404)) }
            guard !state.failingShows.contains(show) else { return .answer(.status(state.refusal)) }
            let episodes = state.heldEpisodes ?? (1...2).map {
                #"{"id":"ep\#($0)","title":"Episode \#($0)","publishedAt":\#($0)000,"duration":600,"guid":"guid-\#(show)-\#($0)","enclosure":{"url":"https://media.example.com/\#(show)-\#($0).mp3"}}"#
            }.joined(separator: ",")
            return .answer(.json(#"{"id":"\#(show)","media":{"metadata":{"title":"\#(show)","feedUrl":"\#(feed)?show=\#(show)"},"episodes":[\#(episodes)]}}"#))
        case .progress:
            return .answer(.json(#"{"id":"u","username":"u","mediaProgress":[\#(state.progress)]}"#))
        case .feed:
            return .answer(.json(#"{"podcast":{"metadata":{"title":"New Show","image":"\#(state.feedPicture)","feedUrl":"\#(feed)?show=new"},"episodes":\#(state.feedEpisodes)}}"#))
        case .write, .create, .cover, .download, .delete:
            return .answer(.json("{}"))
        }
    }
}
#endif
