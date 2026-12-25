// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// Audiobookshelf's side of one title's progress, with the rules measured at
/// 2.37.1 and 3.0.0, the same for a book and an episode:
/// - "not finished" over a finished entry sets the place to 0, whatever place
///   came with it;
/// - less than 10 s before the end an entry becomes finished by itself, a new
///   entry does not;
/// - a changed place before that takes "finished" off, the same place does not.
nonisolated final class BookshelfStandIn: Sendable {
    struct Entry: Equatable, Sendable {
        var place: Double
        var finished = false
        var updatedAt: Double = 1_000
    }

    /// One write as it came in.
    struct Write: Sendable {
        let place: Double?
        let finished: Bool?
    }

    private struct State {
        var entry: Entry?
        var writes: [Write] = []
        var reads = 0
        /// Another device's entry, there right after the next write.
        var writtenOver: Entry?
        var offline = false
    }

    static let length: Double = 60
    static let id = "li_shelf"
    private let state: Mutex<State>
    let server: LoopbackServer

    private init(server: LoopbackServer, entry: Entry?) {
        self.server = server
        state = Mutex(State(entry: entry))
    }

    static func start(_ entry: Entry?) async throws -> BookshelfStandIn {
        let server = try await LoopbackServer.start { _ in .answer(.status(500)) }
        let shelf = BookshelfStandIn(server: server, entry: entry)
        server.reply { [weak shelf] in shelf?.answer($0) ?? .answer(.status(500)) }
        return shelf
    }

    @MainActor var client: APIClient { APIClient(baseURL: server.url(), token: "t") }
    var entry: Entry? { state.withLock { $0.entry } }
    var writes: [Write] { state.withLock { $0.writes } }
    var reads: Int { state.withLock { $0.reads } }
    /// Another device writes now.
    func set(_ entry: Entry) { state.withLock { $0.entry = entry } }
    /// Another device writes between the next write and what asks after it.
    func writesOverTheNext(_ entry: Entry) { state.withLock { $0.writtenOver = entry } }
    func isOffline(_ offline: Bool) { state.withLock { $0.offline = offline } }

    private func answer(_ request: LoopbackServer.Request) -> LoopbackServer.Reply {
        state.withLock { state in
            // 503 like a proxy whose server is down.
            guard !state.offline else { return .answer(.status(503)) }
            if request.method == "PATCH" {
                let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
                let write = Write(place: body["currentTime"] as? Double, finished: body["isFinished"] as? Bool)
                state.writes.append(write)
                state.entry = Self.after(write, on: state.entry)
                if let other = state.writtenOver { state.entry = other; state.writtenOver = nil }
                return .answer(.json("{}"))
            }
            state.reads += 1
            let progress = state.entry.map {
                #"{"libraryItemId":"\#(Self.id)","currentTime":\#($0.place),"duration":\#(Self.length),"progress":\#($0.place / Self.length),"isFinished":\#($0.finished),"lastUpdate":\#($0.updatedAt)}"#
            }
            if request.target.contains("/api/items/") {
                let media = #""media":{"metadata":{"title":"Shelf"},"duration":\#(Self.length),"tracks":[{"index":0,"startOffset":0,"duration":\#(Self.length),"contentUrl":"/f.m4a"}]}"#
                return .answer(.json(#"{"id":"\#(Self.id)",\#(media)\#(progress.map { #","userMediaProgress":\#($0)"# } ?? "")}"#))
            }
            return .answer(.json(#"{"mediaProgress":[\#(progress ?? "")]}"#))
        }
    }

    static func after(_ write: Write, on held: Entry?) -> Entry {
        let now = max(Date().timeIntervalSince1970 * 1000, (held?.updatedAt ?? 0) + 1)
        guard var entry = held else { return Entry(place: write.place ?? 0, finished: write.finished ?? false, updatedAt: now) }
        entry.updatedAt = now
        if entry.finished, write.finished == false {
            entry.finished = false
            entry.place = 0
            return entry
        }
        let moved = write.place.map { $0 != entry.place } ?? false
        entry.place = write.place ?? entry.place
        if write.finished == true, entry.place >= length - 1 || !moved { entry.finished = true }
        else if length - entry.place < 10 { entry.finished = true }
        else if moved { entry.finished = false }
        return entry
    }
}
#endif
