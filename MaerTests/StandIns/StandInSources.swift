// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// A server with one library in memory. It hands its list out in pages, as
/// the server does, keeps the stands and bookmarks it is sent and answers
/// with them from then on, and can refuse each kind of question.
///
/// Set `available` or `unknownAccess` and it still answers: a case that says
/// a source without access is not asked sees the question in `asked`, where
/// a refusal would hide it behind the app's own handling of errors.
/// `refusesWithoutAccess` makes it refuse, as the client does.
@MainActor
final class MockProvider: AudioProvider {
    /// A stand as it was sent.
    struct Write: Equatable {
        let itemId: String
        let currentTime: Double
        let duration: Double
        let isFinished: Bool
    }

    var providerId: String { "mock" }
    var keepsMarksOnDevice: Bool { false }
    var capabilities: ProviderCapabilities { [.progressSync] }
    var streamAuthHeaders: [String: String] { [:] }

    // MARK: What the server holds

    /// The books of every library without a list of its own in `itemsByLibrary`.
    var items: [LibraryItem] = []
    /// Lists per library id. Once one is set, the server has these libraries
    /// and no other: an id it does not have answers 404.
    var itemsByLibrary: [String: [LibraryItem]] = [:]
    var progress: [String: BookProgress] = [:]
    /// The details it can answer, with the stand from `progress`; a title
    /// without one answers 404.
    var details: [String: LibraryItemDetail] = [:]
    var bookmarks: [ABSBookmark] = []
    /// The prebuilt start rows the server answers (`fetchLibrarySeed`).
    var seed = LibrarySeed()
    /// The server's clock, in milliseconds: the moment a sent stand gets.
    var now: () -> Double = { Date().timeIntervalSince1970 * 1000 }

    // MARK: How it fails

    /// The list of libraries does not arrive; what a library holds still does.
    var failLibraries = false
    var failProgress = false
    /// Every stand sent is refused, and none is kept.
    var failWrites = false
    /// Library ids whose item fetch fails (simulates a vanished library).
    var failForLibraryIds: Set<String> = []
    /// Every list of a library fails with this.
    var listFailure: (any Error)?
    /// Pages from this number on fail (a connection lost while loading on).
    var failsFromPage = Int.max
    /// The detail fetch fails as if the device were offline, not with a 404.
    var failDetailOffline = false
    /// Whether the source can be asked (switched off, or its access unreadable).
    var available = true
    var isAvailable: Bool { available }
    /// Whether its access could not be read yet (`AudioProvider.accessUnknown`).
    var unknownAccess = false
    var accessUnknown: Bool { unknownAccess }
    var refusesWithoutAccess = false
    /// Runs once while the answer of the whole list travels, which holds
    /// what the server had when it was asked.
    var whileItemsTravel: (@MainActor () async -> Void)?

    // MARK: What it was asked

    /// Every question in order: the function's name, and the id it named.
    private(set) var asked: [String] = []
    /// Every stand sent, a refused one too.
    private(set) var writes: [Write] = []

    private func answer(_ question: String, _ id: String? = nil) throws {
        asked.append(id.map { "\(question) \($0)" } ?? question)
        if refusesWithoutAccess && unknownAccess { throw APIError.accessUnknown }
        if refusesWithoutAccess && !available { throw APIError.http(401, "") }
    }

    private func list(_ libraryId: String) throws -> [LibraryItem] {
        if let listFailure { throw listFailure }
        if failForLibraryIds.contains(libraryId) { throw NSError(domain: "mock", code: 404) }
        if itemsByLibrary.isEmpty { return items }
        guard let own = itemsByLibrary[libraryId] else { throw APIError.http(404, "") }
        return own
    }

    func fetchLibraries() async throws -> [ABSLibrary] {
        try answer("libraries")
        if failLibraries { throw URLError(.notConnectedToInternet) }
        if itemsByLibrary.isEmpty { return [ABSLibrary(id: "mock-lib", name: "Mock")] }
        return itemsByLibrary.keys.sorted().map { ABSLibrary(id: $0, name: $0) }
    }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        try answer("items", libraryId)
        let listed = try list(libraryId)
        let meanwhile = whileItemsTravel
        whileItemsTravel = nil
        await meanwhile?()
        return listed
    }
    func fetchLibraryItemsPage(libraryId: String, limit: Int, page: Int) async throws
        -> (items: [LibraryItem], total: Int) {
        try answer("page \(page)", libraryId)
        let all = try list(libraryId)
        if page >= failsFromPage { throw URLError(.networkConnectionLost) }
        return (Array(all.dropFirst(limit * page).prefix(limit)), all.count)
    }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        try answer("detail", itemId)
        if failDetailOffline { throw URLError(.notConnectedToInternet) }
        guard let detail = details[itemId] else { throw NSError(domain: "mock", code: 404) }
        guard let stand = progress[itemId] else { return detail }
        return LibraryItemDetail(id: detail.id, media: detail.media, userMediaProgress: MediaProgress(
            currentTime: stand.currentTime, duration: detail.media.duration, progress: stand.fraction,
            isFinished: stand.isFinished, lastUpdate: stand.lastUpdate))
    }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? { nil }
    func fetchLibrarySeed(libraryId: String) async throws -> LibrarySeed {
        try answer("seed", libraryId)
        return seed
    }
    func fetchAllProgress() async throws -> [String: BookProgress] {
        try answer("progress")
        if failProgress { throw URLError(.notConnectedToInternet) }
        return progress
    }
    /// Without a length the server cannot tell the share: the one it had stays.
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        try answer("write", itemId)
        writes.append(Write(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished))
        if failWrites { throw APIError.http(500, "") }
        let fraction = duration > 0 ? min(max(currentTime / duration, 0), 1) : progress[itemId]?.fraction ?? 0
        progress[itemId] = BookProgress(fraction: fraction, isFinished: isFinished, lastUpdate: now(), currentTime: currentTime)
    }

    /// Bookmarks by whole seconds, which name them, the earliest first; a
    /// time that is no countable number names none.
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] {
        try answer("bookmarks", itemId)
        return bookmarks.filter { $0.libraryItemId == itemId }.sorted { $0.time < $1.time }
    }
    func createBookmark(itemId: String, time: Double, title: String) async throws {
        try answer("bookmark", itemId)
        removeBookmark(at: time, of: itemId)
        if let seconds = WholeNumber.of(time) {
            bookmarks.append(ABSBookmark(libraryItemId: itemId, title: title, time: Double(seconds), createdAt: now()))
        }
    }
    func deleteBookmark(itemId: String, time: Double) async throws {
        try answer("bookmark removed", itemId)
        removeBookmark(at: time, of: itemId)
    }
    private func removeBookmark(at time: Double, of itemId: String) {
        let seconds = WholeNumber.of(time).map(Double.init)
        bookmarks.removeAll { $0.libraryItemId == itemId && $0.time == seconds }
    }
}

/// A source whose sign-in is bound to one host name: it answers the
/// form with the address, and the form without it only says readable.
/// Every other host gets `elsewhere`: none, or nil for a sign-in that
/// cannot be read there now.
final class OneHostSignInProvider: AudioProvider {
    let host: String
    let elsewhere: [String: String]?
    init(host: String, elsewhere: [String: String]? = [:]) {
        self.host = host
        self.elsewhere = elsewhere
    }
    var providerId: String { "host-bound" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { [] }
    var streamAuthHeaders: [String: String] { [:] }
    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        url.host == host ? ["Authorization": "Basic cGxhbjpwbGFu"] : elsewhere
    }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "host-bound", code: 404) }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}

/// A source whose capability says whether its download is the file.
final class StatedSizeProvider: AudioProvider {
    let original: Bool
    init(original: Bool) { self.original = original }
    var providerId: String { "sized" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { original ? [.downloadable, .downloadsTheOriginalFile] : [.downloadable] }
    var streamAuthHeaders: [String: String] { [:] }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "sized", code: 404) }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? {
        contentPath.hasPrefix("/") ? URL(fileURLWithPath: contentPath) : URL(string: contentPath)
    }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}

/// A source whose every track lives at a loopback port nothing listens
/// on: the item fails to load at once, as a stream does without network.
final class UnreachableProvider: AudioProvider {
    var providerId: String { "dead-address" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { [] }
    var streamAuthHeaders: [String: String] { [:] }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        throw NSError(domain: "dead-address", code: 404)
    }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? {
        URL(string: DeadTrack.address(contentPath))
    }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}

/// Tracks with an absolute path play from that file, a track that names
/// an address uses it, every other track sits at the dead loopback port.
final class FileOrUnreachableProvider: AudioProvider {
    var providerId: String { "mixed-address" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { [] }
    var streamAuthHeaders: [String: String] { [:] }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        throw NSError(domain: "mixed-address", code: 404)
    }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? {
        if contentPath.hasPrefix("/") { return URL(fileURLWithPath: contentPath) }
        if contentPath.hasPrefix("http") { return URL(string: contentPath) }
        return URL(string: DeadTrack.address(contentPath))
    }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}

/// A server that can be cut off: its writes then fail like a sign-out
/// or a dead network, and the stand goes into the queue.
final class CutOffServer: AudioProvider {
    let file: String
    var position: Double
    var lastUpdate: Double
    var refuses = false
    var writes = 0
    /// The address its title streams from, where a witness names one.
    var stream: URL?
    init(file: String, position: Double) {
        self.file = file
        self.position = position
        self.lastUpdate = Date().timeIntervalSince1970 * 1000 - 600_000
    }
    var providerId: String { "halt" }
    var keepsMarksOnDevice: Bool { false }
    var capabilities: ProviderCapabilities { [.progressSync] }
    var streamAuthHeaders: [String: String] { [:] }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        LibraryItemDetail(
            id: itemId,
            media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: file, metadata: nil),
            ]),
            userMediaProgress: MediaProgress(currentTime: position, duration: 60, progress: nil,
                                             isFinished: false, lastUpdate: lastUpdate))
    }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? {
        stream ?? (contentPath.hasPrefix("http") ? URL(string: contentPath) : URL(fileURLWithPath: contentPath))
    }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    /// The next write waits until `release()`, so a round stays in flight.
    var holdsNextWrite = false
    private var held: CheckedContinuation<Void, Never>?
    var isHolding: Bool { held != nil }
    func release() {
        held?.resume()
        held = nil
    }
    /// A write whose task was cancelled throws once it is let go, as a
    /// request over URLSession does.
    var throwsOnCancellation = false
    /// Who waits for a write to be held, and for a position to be
    /// written: events instead of a clock.
    private var holdingWaiters: [CheckedContinuation<Void, Never>] = []
    private var positionWaiters: [(position: Double, waiter: CheckedContinuation<Void, Never>)] = []
    func untilHolding() async {
        if isHolding { return }
        await withCheckedContinuation { holdingWaiters.append($0) }
    }
    func untilPosition(_ wanted: Double) async {
        if position == wanted { return }
        await withCheckedContinuation { positionWaiters.append((wanted, $0)) }
    }
    /// Takes a write in place of this server, for a witness of a real client.
    var write: ((String, Double, Double, Bool) async throws -> Void)?
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        if let write { return try await write(itemId, currentTime, duration, isFinished) }
        if holdsNextWrite {
            holdsNextWrite = false
            await withCheckedContinuation {
                held = $0
                let waiting = holdingWaiters
                holdingWaiters = []
                waiting.forEach { $0.resume() }
            }
        }
        if throwsOnCancellation { try Task.checkCancellation() }
        if refuses { throw URLError(.notConnectedToInternet) }
        writes += 1
        position = currentTime
        let reached = positionWaiters.filter { $0.position == currentTime }
        positionWaiters.removeAll { $0.position == currentTime }
        reached.forEach { $0.waiter.resume() }
        lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
    }
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
}
#endif
