// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Testing
@testable import Maer

/// A kept catalogue stock is decoded off the main thread; while it loads a
/// surface says so, and unknown never reads as none.
@MainActor
@Suite(.serialized)
struct KeptReadTests {
    private static func stock(_ surface: String, entries: Int, takenAt: Double = 1) -> CatalogStock {
        CatalogStock(surface: surface, takenAt: takenAt, entries: (0..<entries).map {
            CatalogStockEntry(id: "e\($0)", title: "e\($0)", creator: nil, subjects: ["fiction"],
                              downloads: 1, licenseurl: nil, year: nil)
        })
    }

    /// A service whose decode waits at the gate, at most two seconds, and
    /// notes on which thread it ran; the file stands while the box says so.
    private final class Box { var stands = true }

    private static func service(decoded: (stock: CatalogStock?, file: String), gate: DispatchSemaphore,
                                threads: OSAllocatedUnfairLock<[Bool]>, box: Box = Box(),
                                fetch: CatalogStockRetryTests.FailingFetch = .init(),
                                defaults: UserDefaults) -> CatalogStockService {
        CatalogStockService(fetch: fetch, onWiFi: { true }, retryDefaults: defaults, now: Date.init,
                            decode: { _ in
                                threads.withLock { $0.append(Thread.isMainThread) }
                                _ = gate.wait(timeout: .now() + 2)
                                return CatalogStockStore.Reading(stock: decoded.stock, file: decoded.file)
                            },
                            fileStands: { _ in box.stands })
    }

    private static func defaults() throws -> (UserDefaults, String) {
        let suite = "KeptReadTests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    @Test("the read of a stock: held, loading, none or unreadable, and unknown is never none")
    func theReadHasFourStates() {
        #expect(KeptRead.of(heldEntries: 5, fileStands: true, loading: false, unreadable: false) == .held(entries: 5))
        #expect(KeptRead.of(heldEntries: nil, fileStands: true, loading: false, unreadable: false) == .loading,
                "a file that stands and is not read yet became none")
        #expect(KeptRead.of(heldEntries: nil, fileStands: true, loading: true, unreadable: false) == .loading)
        #expect(KeptRead.of(heldEntries: nil, fileStands: false, loading: false, unreadable: false) == .none)
        #expect(KeptRead.of(heldEntries: nil, fileStands: true, loading: false, unreadable: true) == .unreadable)
    }

    @Test("two first reads in one turn say loading, one decode runs off the main thread, then both read held")
    func oneDecodeOffTheMainThread() async throws {
        let (defaults, suite) = try Self.defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = DispatchSemaphore(value: 0)
        let threads = OSAllocatedUnfairLock(initialState: [Bool]())
        let service = Self.service(decoded: (Self.stock("one", entries: 3), "present"), gate: gate, threads: threads, defaults: defaults)
        let first = service.read("one")
        let second = service.read("one")
        #expect(first == .loading && second == .loading, "the first reads did not say loading: \(first), \(second)")
        gate.signal()
        let held = await service.awaitStock("one")
        #expect(held?.entries.count == 3)
        #expect(service.read("one") == .held(entries: 3))
        #expect(service.decodes == 1, "two readers decoded \(service.decodes) times")
        #expect(threads.withLock { $0 } == [false], "the decode ran on the main thread: \(threads.withLock { $0 })")
    }

    @Test("while a kept stock loads, the run of its surface asks the network nothing")
    func noNetworkWhileLoading() async throws {
        let (defaults, suite) = try Self.defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = DispatchSemaphore(value: 0)
        let fetch = CatalogStockRetryTests.FailingFetch()
        let fresh = Self.stock("fresh", entries: 2, takenAt: Date().timeIntervalSince1970)
        let service = Self.service(decoded: (fresh, "present"), gate: gate, threads: .init(initialState: []),
                                   fetch: fetch, defaults: defaults)
        async let run: Void = service.ensureStock(surface: "fresh", archiveQuery: "collection:fresh")
        gate.signal()
        await run
        #expect(fetch.calls == 0, "the run asked the network \(fetch.calls) times while the stock loaded")
    }

    @Test("a stock file that does not decode reads unreadable after its load, never none")
    func unreadableStaysUnreadable() async throws {
        let (defaults, suite) = try Self.defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        // Open for every decode; a semaphore freed below its starting value
        // traps, so it starts at zero.
        let gate = DispatchSemaphore(value: 0)
        for _ in 0..<4 { gate.signal() }
        let service = Self.service(decoded: (nil, "undecodable"), gate: gate, threads: .init(initialState: []), defaults: defaults)
        _ = service.read("broken")
        _ = await service.awaitStock("broken")
        #expect(service.read("broken") == .unreadable, "an undecodable stock read \(service.read("broken"))")
    }

    @Test("a stock whose file goes while it loads holds no copy")
    func aFileGoneWhileLoadingHoldsNothing() async throws {
        let (defaults, suite) = try Self.defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = DispatchSemaphore(value: 0)
        let box = Box()
        let service = Self.service(decoded: (Self.stock("gone", entries: 4), "present"), gate: gate,
                                   threads: .init(initialState: []), box: box, defaults: defaults)
        _ = service.read("gone")
        box.stands = false
        gate.signal()
        #expect(await service.awaitStock("gone") == nil, "a stock whose file went was handed out")
        #expect(service.read("gone") == .none)
    }

    @Test("the placeholder: loading shows it, held takes it away, none decides as before, unreadable says so, also in passing")
    func thePlaceholderFollowsTheRead() {
        #expect(KeptRead.placeholder(.loading) == .loading)
        #expect(KeptRead.placeholder(.held(entries: 3)) == .hidden)
        #expect(KeptRead.placeholder(.none) == .asToday)
        #expect(KeptRead.placeholder(.unreadable) == .unreadable)
        #expect([KeptRead.loading, .held(entries: 3)].map(KeptRead.placeholder) == [.loading, .hidden],
                "loading to held kept the placeholder")
        #expect([KeptRead.loading, .unreadable].map(KeptRead.placeholder) == [.loading, .unreadable],
                "loading to unreadable did not say unreadable")
    }

    @Test("the task on the count of entries waits while loading and runs once with the real count")
    func theCountTaskWaitsForTheLoad() {
        #expect(KeptRead.entriesKey(.loading) == -1, "the task would run with a count it does not have")
        #expect(KeptRead.entriesKey(.none) == -1)
        #expect(KeptRead.entriesKey(.unreadable) == -1)
        #expect(KeptRead.entriesKey(.held(entries: 7)) == 7)
        #expect([KeptRead.loading, .held(entries: 7)].map(KeptRead.entriesKey) == [-1, 7], "the key changed other than once")
    }

    private static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    @Test("the three surfaces ask the one rule of the placeholder, and the page keys its task on the count rule", .needsTheSources)
    func theSurfacesAskTheOneRule() throws {
        var missing: [String] = []
        for path in ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/Music/ArchiveMusicPages.swift",
                     "Sources/Views/Music/GutenbergMusicRow.swift"] where !(try Self.source(path)).contains("KeptRead.placeholder(") {
            missing.append(path)
        }
        #expect(missing.isEmpty, "surfaces past the rule of the placeholder: \(missing)")
        #expect(try Self.source("Sources/Views/CatalogSourcePage.swift").contains(".task(id: KeptRead.entriesKey("),
                "the task of the page keys on another count")
    }

    @Test("the passes that build shelves and rows wait for the kept stock instead of reading nil", .needsTheSources)
    func thePassesAwaitTheStock() throws {
        var missing: [String] = []
        for path in ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/Music/ArchiveMusicPages.swift",
                     "Sources/ViewModels/CatalogSourceLoader.swift"] where !(try Self.source(path)).contains(".awaitStock(") {
            missing.append(path)
        }
        #expect(missing.isEmpty, "passes that read the stock without waiting: \(missing)")
    }

    @Test("every read of a stock file goes through the one load of the service", .needsTheSources)
    func oneLoadPath() throws {
        var sites: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() where file.lastPathComponent != "CatalogStockStore.swift" {
            let lines = try SourceTree.text(file).components(separatedBy: "\n")
            // A read of a stock file is a call on a `CatalogStockStore`: the
            // service's `store` or the shared one; the record of a gap
            // (`CatalogStockRetry.load(surface:`) is another file.
            for (index, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && (line.contains(".loadDiagnosed(") || line.contains("store.load(surface:")
                    || line.contains("CatalogStockStore.shared.load(")) {
                sites.append("\(file.lastPathComponent):\(index + 1)")
            }
        }
        #expect(sites.count == 1, "the stock files are read at \(sites)")
    }
}
#endif
