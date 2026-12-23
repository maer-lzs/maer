// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// A stock run that is interrupted loses at most a slice and says so,
/// and the runs start with the app for every collection this device holds.
struct CatalogStockRunTests {
    // MARK: - Which run a surface has

    @Test("Runs: every surface with a stock has its run from the key alone, as the pages give it")
    func everySurfaceHasItsRun() throws {
        #expect(CatalogStockSurfaces.fetch(for: CatalogSource.gutenberg.rawValue) == .dump)
        for source in [CatalogSource.librivox, .archiveBooks, .oldTimeRadio] {
            let query = try #require(ArchiveOrgClient.archiveBaseQuery(for: source))
            #expect(CatalogStockSurfaces.fetch(for: source.rawValue) == .archive(query), "\(source)")
        }
        for area in ArchiveMusicCatalog.all {
            #expect(CatalogStockSurfaces.fetch(for: area.key) == .archive(area.query), "\(area.key)")
        }
        // A feed-based source has no stock, and an unknown key none either:
        // never the dump by default (a nil query MEANS the dump there).
        #expect(CatalogStockSurfaces.fetch(for: CatalogSource.oerr.rawValue) == nil)
        #expect(CatalogStockSurfaces.fetch(for: "somethingElse") == nil)
    }

    @Test("Runs: only a source that is on is asked at start")
    func onlyAnAllowedSourceRuns() {
        let everything: (ExternalSource) -> Bool = { _ in true }
        #expect(CatalogStockSurfaces.mayRun(surface: "gutenberg", allowed: everything))
        #expect(!CatalogStockSurfaces.mayRun(surface: "gutenberg", allowed: { $0.key != ExternalSources.gutenberg.key }))
        #expect(!CatalogStockSurfaces.mayRun(surface: "librivox", allowed: { $0.key != ExternalSources.internetArchive.key }),
                "the librivox stock comes from archive.org")
        #expect(CatalogStockSurfaces.mayRun(surface: "librivox", allowed: { $0.key != ExternalSources.gutenberg.key }))
    }

    @Test("Runs: the start knows every collection with a stock or a partial piece, and only those")
    func theStartKnowsWhatIsHeld() {
        let names = ["librivox.json", "gutenberg" + CatalogStockFetch.partialSuffix,
                     "gutenberg" + CatalogStockFetch.partialSuffix + ".total",
                     "netlabels.json", "archiveBooks.json.corrupt", ".DS_Store"]
        #expect(CatalogStockSurfaces.known(inDirectoryNamed: names) == ["gutenberg", "librivox", "netlabels"])
        #expect(CatalogStockSurfaces.known(inDirectoryNamed: []).isEmpty, "nothing held on this device")
    }

    @Test("Runs: every collection has a run, and the order takes the held ones first, each once")
    func theStartOrder() {
        let all = CatalogStockSurfaces.all
        #expect(all.count == 4 + ArchiveMusicCatalog.all.count && ArchiveMusicCatalog.all.count == 11,
                "oldTimeRadio, librivox, archiveBooks, gutenberg and eleven music shelves: \(all)")
        #expect(all.allSatisfy { CatalogStockSurfaces.fetch(for: $0) != nil }, "every one has a run")
        #expect(Set(all).count == all.count)
        #expect(!all.contains(CatalogSource.oerr.rawValue), "a feed-based row has no stock")
        let order = CatalogStockSurfaces.startOrder(known: ["netlabels", "gutenberg"], all: ["gutenberg", "librivox", "netlabels"])
        #expect(order == ["netlabels", "gutenberg", "librivox"], "held first, then the rest, each once")
        #expect(CatalogStockSurfaces.startOrder(known: [], all: all) == all, "a fresh device runs every collection")
    }

    @Test("Runs: the start asks every collection once, an unfinished one first and from where it stood; a source that is off is not asked")
    @MainActor
    func theStartRunsEveryCollection() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        let netlabels = ArchiveMusicCatalog.netlabels
        #expect(own.store.save(OwnStockService.stock(netlabels.key, ["a"], takenAt: 0, cursor: "c1")))
        await own.service.startRuns(allowed: { _ in true })
        let rest = CatalogStockSurfaces.all.filter { $0 != netlabels.key }.map { surface in
            switch CatalogStockSurfaces.fetch(for: surface) {
            case .archive(let query): "slice \(query) -"
            case .dump: "dump \(surface)\(CatalogStockFetch.partialSuffix)"
            case nil: "no run for \(surface)"
            }
        }
        #expect(own.wire.questions == ["slice \(netlabels.query) c1"] + rest)

        let off = try OwnStockService()
        defer { off.remove() }
        await off.service.startRuns(allowed: { $0.key != ExternalSources.internetArchive.key })
        #expect(off.wire.questions == ["dump gutenberg" + CatalogStockFetch.partialSuffix], "a source that is off was asked")
    }

    @Test("Gutenberg: no run between two full runs, day 30 full; an archive asks daily for new items")
    @MainActor
    func gutenbergRunsOnlyWhole() async throws {
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_756_900_000)
        let taken = now.timeIntervalSince1970 - 60
        func stock(_ daysAgo: Double) -> CatalogStock {
            CatalogStock(surface: "gutenberg", takenAt: taken - daysAgo * day, watermark: nil, entries: [])
        }
        for daysAgo in [0.0, 1, 2, 15, 29] {
            #expect(!CatalogStockRules.needsRun(stock(daysAgo), isDump: true, now: now), "day \(daysAgo): no run")
            #expect(CatalogStockRules.loadVerdict(stock(daysAgo), isDump: true, now: now) == "ready")
        }
        #expect(CatalogStockRules.needsRun(stock(30), isDump: true, now: now), "day 30: the full run")
        #expect(CatalogStockRules.loadVerdict(stock(30), isDump: true, now: now) == "full")
        #expect(CatalogStockRules.needsRun(stock(1), isDump: false, now: now), "an archive asks for what is new after a day")
        #expect(CatalogStockRules.loadVerdict(stock(1), isDump: false, now: now) == "delta")
        #expect(!CatalogStockRules.needsRun(stock(0), isDump: false, now: now))

        // The service, over stocks of these ages.
        func asked(_ surface: String, daysAgo: Double, query: String?) async throws -> [String] {
            let own = try OwnStockService()
            defer { own.remove() }
            var held = OwnStockService.stock(surface, ["gut:1"], takenAt: Date().timeIntervalSince1970 - daysAgo * day,
                                             watermark: "2026-12-01", music: false)
            // A whole ranking, so no gathering starts beside the run.
            held.popularityComplete = true
            #expect(own.store.save(held))
            await own.service.ensureStock(surface: surface, archiveQuery: query)
            #expect(own.service.state(surface) == .ready(1))
            return own.wire.questions
        }
        #expect(try await asked("gutenberg", daysAgo: 5, query: nil).isEmpty, "the dump was asked between two full runs")
        #expect(try await asked("gutenberg", daysAgo: 31, query: nil) == ["dump gutenberg" + CatalogStockFetch.partialSuffix])
        #expect(try await asked("netlabels", daysAgo: 0, query: "q").isEmpty)
        #expect(try await asked("netlabels", daysAgo: 5, query: "q") == ["since q 2026-12-01"], "only what is new")
        #expect(try await asked("netlabels", daysAgo: 31, query: "q") == ["slice q -"], "the whole collection again")
    }

    // MARK: - The unfinished dump on the disk

    @Test("Partial piece: it lies on the disk, grows per slice, names its size and disappears at the end")
    func thePartialDumpLivesOnTheDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dump-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: folder)
        #expect(partial.load().body.isEmpty && partial.load().total == nil, "a first run starts at zero")
        try partial.append(Data("id,title\n".utf8), after: 0, total: 21_196_613)
        try partial.append(Data("1,Alice\n".utf8), after: 9, total: 21_196_613)
        let held = partial.load()
        #expect(String(decoding: held.body, as: UTF8.self) == "id,title\n1,Alice\n", "slices append in order")
        #expect(held.total == 21_196_613)
        #expect(partial.data.lastPathComponent == "gutenberg" + CatalogStockFetch.partialSuffix)
        partial.reset()
        #expect(partial.load().body.isEmpty && partial.load().total == nil)
    }

    @Test("Partial piece: a dump that changed in between starts from the beginning")
    func aChangedDumpStartsOver() {
        #expect(CatalogStockFetch.dumpChangedUpstream(held: 4_194_304, known: 21_196_613, stated: 21_200_000))
        #expect(!CatalogStockFetch.dumpChangedUpstream(held: 4_194_304, known: 21_196_613, stated: 21_196_613))
        #expect(!CatalogStockFetch.dumpChangedUpstream(held: 0, known: 21_196_613, stated: 21_200_000), "nothing held, nothing to splice")
        #expect(!CatalogStockFetch.dumpChangedUpstream(held: 4_194_304, known: nil, stated: 21_200_000))
    }

    @Test("Partial piece: a 416 on a continued partial piece means shrunk, unless it is the whole")
    func a416OnAResumedDumpIsAShrunkenFile() async throws {
        #expect(CatalogStockFetch.dumpShrankUnderResume(resumed: true, held: 8_388_608, known: 21_223_958),
                "held the head of a longer file that is now shorter than that head")
        #expect(!CatalogStockFetch.dumpShrankUnderResume(resumed: true, held: 21_223_958, known: 21_223_958),
                "the app died after the last slice: it is whole")
        #expect(!CatalogStockFetch.dumpShrankUnderResume(resumed: false, held: 8_388_608, known: 21_223_958),
                "within one run a 416 is the end, as before")
        #expect(CatalogStockFetch.dumpShrankUnderResume(resumed: true, held: 4_194_304, known: nil),
                "held without a known total: start over rather than trust it")

        typealias Tear = GutenbergDumpTearTests
        let file = try GutenbergDumpTests.excerpt()
        func run(held: Int, total: Int?, _ answers: @escaping @Sendable (_ question: Int, _ request: URLRequest) -> CatalogStockFetch.DumpAnswer)
            async throws -> (starts: [Int], works: [String]) {
            let own = try OwnFolder()
            defer { own.remove() }
            let partial = CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: own.url)
            try partial.append(file.subdata(in: 0..<held), after: 0, total: total)
            let log = Tear.Log()
            let works = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 12 else { throw Tear.Torn() }
                return answers(log.starts.count, request)
            }, pause: { _ in })
            return (log.starts, works.map(\.id))
        }
        let shrunk = try await run(held: 1000, total: 21_223_958) { question, request in
            question == 1 ? GutenbergDumpNTests.status(request, 416) : Tear.tearing(file, request, cut: file.count)
        }
        #expect(shrunk.starts == [1000, 0], "the head of an older, longer file was taken for the whole: \(shrunk.starts)")
        #expect(shrunk.works == Tear.works)
        // The rest arrives without a named total, then the question past the
        // end: what is held now came from the service, so the 416 is the end.
        let ended = try await run(held: 1000, total: nil) { question, request in
            question == 1
                ? Tear.answer(request, bytes: file.subdata(in: 1000..<file.count), tears: true, contentRange: "bytes 1000-\(file.count - 1)/*")
                : GutenbergDumpNTests.status(request, 416)
        }
        #expect(ended.starts == [1000, file.count], "a slice from the service left the run in the resumed state: \(ended.starts)")
        #expect(ended.works == Tear.works)
    }

    // MARK: - Wiring

    @Test("Wiring: the whole fetch continues the partial piece beside the stock; it goes once the stock stands, and stays when none came",
          arguments: [nil, 31] as [Double?])
    @MainActor
    func theDumpIsWired(daysAgo: Double?) async throws {
        let partials = Mutex<[Data]>([])
        var answers = StockWire.Answers()
        answers.dump = { partial in
            let held = partial.load().body
            partials.withLock { $0.append(held) }
            try partial.append(Data("more".utf8), after: held.count, total: nil)
            // The first run brings no work, the second the stock.
            return held.isEmpty ? [] : [OwnStockService.entry("gut:1", music: false)]
        }
        let own = try OwnStockService(answers)
        defer { own.remove() }
        if let daysAgo {
            #expect(own.store.save(OwnStockService.stock("gutenberg", ["gut:0"], takenAt: Date().timeIntervalSince1970 - daysAgo * 86_400, music: false)))
        }
        let partial = CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: own.store.folder)
        await own.service.ensureStock(surface: "gutenberg", archiveQuery: nil)
        #expect(partial.load().body == Data("more".utf8), "the unfinished file went although no stock was written")
        #expect(own.store.load(surface: "gutenberg")?.entries.map(\.id) == (daysAgo == nil ? nil : ["gut:0"]), "an empty run wrote a stock")
        await own.service.ensureStock(surface: "gutenberg", archiveQuery: nil)
        #expect(partials.withLock { $0 } == [Data(), Data("more".utf8)], "the second run does not continue what the first reached")
        #expect(own.store.load(surface: "gutenberg")?.entries.map(\.id) == ["gut:1"])
        #expect(partial.load().body.isEmpty, "the unfinished file outlives its stock")
    }

    @Test("Wiring: a cancelled run says so in the log")
    @MainActor
    func aCancelledRunSaysSo() async throws {
        var answers = StockWire.Answers()
        answers.slice = { _, _ in throw CancellationError() }
        let own = try OwnStockService(answers)
        defer { own.remove() }
        let surface = "cancelled-\(UUID().uuidString)"
        let since = Date()
        await own.service.ensureStock(surface: surface, archiveQuery: "q")
        let lines = try AppLogLines.library(since: since, prefix: "STOCK \(surface) run cancelled")
        #expect(lines.count == 1, "a run that ended without a word: \(lines)")
    }

    /// That the start of the app calls the runs is held by the fence
    /// `CatalogStockStartFenceTests`.
    @Test("Wiring: the test host starts no run")
    @MainActor
    func theRunsStaySilentInTheTestHost() {
        #expect(AppHousekeeping.catalogRunsMustStaySilent, "this very suite is the test host")
    }
}
#endif
