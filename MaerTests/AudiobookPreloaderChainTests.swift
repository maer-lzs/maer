// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The download while listening runs once at a time. It starts from the
/// app's start, a book started, a book finished and its switch, each in a
/// task of its own; a second run that began while the first still loads
/// waits for it, so it sees the first one's books in its space and in
/// what the automatism holds, and never writes over that list.
@MainActor
@Suite(.serialized, .ownStores)
struct AudiobookPreloaderChainTests {
    /// A run held open until the witness lets it go.
    final class Gate {
        private var waiting: CheckedContinuation<Void, Never>?
        private var open = false

        func pass() async {
            if open { return }
            await withCheckedContinuation { waiting = $0 }
        }

        func release() {
            open = true
            waiting?.resume()
            waiting = nil
        }
    }

    /// What the runs did, in order.
    final class Log {
        var lines: [String] = []
        func add(_ line: String) { lines.append(line) }
    }

    /// Long enough for an unchained run to have begun, without a sleep.
    private func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }

    @Test("a run that begins while another still loads starts after it ends, never beside it")
    func oneRunAtATime() async {
        let gate = Gate()
        let log = Log()
        let first = Task { @MainActor in
            await AudiobookPreloader.chained {
                log.add("first begins")
                await gate.pass()
                log.add("first ends")
            }
        }
        await settle()
        #expect(log.lines == ["first begins"], "the first run did not begin: \(log.lines)")
        let second = Task { @MainActor in
            await AudiobookPreloader.chained {
                log.add("second begins")
                log.add("second ends")
            }
        }
        await settle()
        #expect(log.lines == ["first begins"], "the second run began beside the first: \(log.lines)")
        gate.release()
        await first.value
        await second.value
        #expect(log.lines == ["first begins", "first ends", "second begins", "second ends"], "the runs crossed: \(log.lines)")
    }

    @Test("the entry of the download while listening waits for the run before it")
    func everyRunIsChained() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let library = LibraryViewModel(provider: MockProvider(), database: own.database())
        let manager = DownloadManager(documents: own.url, database: own.database())
        await manager.ensureScanned()
        let gate = Gate()
        let log = Log()
        let first = Task { @MainActor in
            await AudiobookPreloader.chained {
                log.add("first begins")
                await gate.pass()
                log.add("first ends")
            }
        }
        await settle()
        try #require(log.lines == ["first begins"], "the precondition: the first run holds the chain: \(log.lines)")
        let second = Task { @MainActor in
            await AudiobookPreloader.run(library: library, router: .empty, downloads: manager,
                                         onWiFi: { log.add("second begins"); return false })
        }
        await settle()
        #expect(log.lines == ["first begins"], "the entry ran beside the chain: \(log.lines)")
        gate.release()
        await first.value
        await second.value
        #expect(log.lines == ["first begins", "first ends", "second begins"], "the runs crossed: \(log.lines)")
    }

    /// Books whose one track a loopback server holds, each stating its size.
    private final class Shelf: AudioProvider {
        let track: URL
        let sizes: [String: Int64]
        init(track: URL, sizes: [String: Int64]) { self.track = track; self.sizes = sizes }
        var providerId: String { "preload-shelf" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            guard let size = sizes[itemId] else { throw ItemNotHere.fileGone }
            return TrackSample.book(itemId, path: track.absoluteString, size: size)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("a run loads the started book and notes it as its own; without its switch, without Wi-Fi or past the space it loads nothing",
          arguments: [(true, true, 20_000, true), (false, true, 20_000, false), (true, false, 20_000, false),
                      (true, true, 6_000_000_000, false)] as [(Bool, Bool, Int64, Bool)])
    func theRunAsksTheRuleAndNotesItsOwn(on: Bool, wifi: Bool, size: Int64, loads: Bool) async throws {
        let bytes = TrackSample.audioBytes(20_000)
        let server = try await LoopbackServer.start { _ in .answer(.file(bytes, type: "audio/mpeg")) }
        let own = try OwnFolder()
        defer { server.stop(); own.remove() }
        let book = "preload-\(UUID().uuidString)"
        let shelf = Shelf(track: server.url("/0.mp3"), sizes: [book: size])
        var router = ItemRouter.empty
        router.provider = { _ in shelf }
        let manager = DownloadManager(documents: own.url, database: own.database())
        await manager.ensureScanned()
        AppStorageKeys.set(on, for: AppStorageKeys.audiobookPreloadEnabled)
        await AudiobookPreloader.run(started: book, library: LibraryViewModel(provider: MockProvider(), database: own.database()),
                                     router: router, downloads: manager, onWiFi: { wifi })
        #expect(manager.isDownloaded(itemId: book) == loads)
        #expect(AudiobookPreloader.owned == (loads ? [book] : []), "the download is not noted as the run's own")
        #expect(server.requests.isEmpty == !loads)
    }
}
#endif
