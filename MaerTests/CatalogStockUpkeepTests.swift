// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// How a kept stock is looked after: when it comes whole again, that one
/// gathering runs, that no slice leaves Wi-Fi or a source switched off, and
/// what a failed write says.
@MainActor
struct CatalogStockUpkeepTests {
    private static let day: Double = 86_400
    private static let gutenberg = CatalogSource.gutenberg.rawValue

    /// A service over a folder of its own whose Wi-Fi and switches the case
    /// holds and whose writes it sees.
    @MainActor
    private struct Rig {
        let folder: OwnFolder
        let settings: OwnDefaults
        let store: CatalogStockStore
        let wire: StockWire
        let service: CatalogStockService

        init(_ answers: StockWire.Answers, onWiFi: @escaping @MainActor () async -> Bool = { true },
             decode: (@Sendable (String) -> CatalogStockStore.Reading)? = nil,
             write: (@Sendable (CatalogStock) -> Bool)? = nil, clock: HandClock = HandClock(),
             allowed: @escaping (ExternalSource) -> Bool = { _ in true }) throws {
            folder = try OwnFolder()
            settings = OwnDefaults()
            store = CatalogStockStore(folder: folder.url)
            wire = StockWire(answers)
            service = CatalogStockService(fetch: wire, store: store, onWiFi: onWiFi, retryDefaults: settings.defaults,
                                          now: clock.date, decode: decode, write: write, allowed: allowed)
        }

        func remove() {
            folder.remove()
            settings.remove()
        }

        func failures(_ surface: String) -> Int { CatalogStockRetry.load(surface: surface, defaults: settings.defaults).failures }
    }

    /// Something that is on until an answer switches it off.
    nonisolated private final class Switch: Sendable {
        private let held = Mutex(true)
        var isOn: Bool { held.withLock { $0 } }
        func set(_ value: Bool) { held.withLock { $0 = value } }
    }

    /// Two slices; `between` runs while the first one is answered.
    nonisolated private static func twoSlices(_ between: @escaping @Sendable () -> Void) -> StockWire.Answers {
        var answers = StockWire.Answers()
        answers.slice = { _, cursor in
            guard cursor == nil else { return .init(entries: [OwnStockService.entry("b")], cursor: nil, total: 2) }
            between()
            return .init(entries: [OwnStockService.entry("a")], cursor: "c1", total: 2)
        }
        return answers
    }

    @Test("the daily delta does not put off the whole fetch: what was whole a month ago is fetched whole")
    func theDeltaKeepsTheMonth() async throws {
        var answers = StockWire.Answers()
        answers.since = { _, _ in .init(entries: [OwnStockService.entry("b")], cursor: nil, total: 1) }
        answers.slice = { _, _ in .init(entries: [OwnStockService.entry("c")], cursor: nil, total: 1) }
        let rig = try Rig(answers)
        defer { rig.remove() }
        let taken = Date().timeIntervalSince1970 - 20 * Self.day
        #expect(rig.store.save(OwnStockService.stock("s", ["a"], takenAt: taken, watermark: "w")))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        var stock = try #require(rig.store.load(surface: "s"))
        #expect(rig.wire.questions == ["since q w"], "the precondition: within the month only the news is asked")
        #expect(stock.takenAt > taken && stock.wholeAt == taken, "the delta counts as a whole fetch: \(stock.wholeAt ?? 0)")

        stock.takenAt = Date().timeIntervalSince1970 - Self.day
        stock.wholeAt = Date().timeIntervalSince1970 - 31 * Self.day
        #expect(rig.store.save(stock))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions.last == "slice q -", "a stock kept up daily is never fetched whole again")
        let whole = try #require(rig.store.load(surface: "s"))
        #expect(whole.entries.map(\.id) == ["c"], "a title the source dropped stays")
        #expect(whole.wholeAt == whole.takenAt)
    }

    /// A collection fetched whole 31 days ago and brought up to date `daysAgo`.
    private static func monthOld(daysAgo: Double) -> CatalogStock {
        let now = Date().timeIntervalSince1970
        var stock = OwnStockService.stock("s", ["old"], takenAt: now - daysAgo * day, watermark: "w")
        stock.wholeAt = now - 31 * day
        return stock
    }

    @Test("a monthly whole fetch cut off by Wi-Fi keeps its half beside the old stock, waits, lets the news in and goes on from there")
    func theMonthGoesOnFromItsHalf() async throws {
        let wifi = Switch(), clock = HandClock()
        var answers = Self.twoSlices { wifi.set(false) }
        answers.since = { _, _ in .init(entries: [OwnStockService.entry("news")], cursor: nil, total: 1) }
        let rig = try Rig(answers, onWiFi: { wifi.isOn }, clock: clock)
        defer { rig.remove() }
        #expect(rig.store.save(Self.monthOld(daysAgo: 1)))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -"], "the precondition: Wi-Fi went after the first slice")
        #expect(rig.store.load(surface: "s")?.entries.map(\.id) == ["old"], "the half stands in place of the old stock")
        #expect(rig.service.state("s") == .ready(1) && rig.failures("s") == 0)
        let next = CatalogStockStore.next(of: "s")
        #expect(rig.store.load(surface: next)?.fetchCursor == "c1", "the first slice of the month is lost")

        wifi.set(true)
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -", "since q w"], "the news of the day wait for the month, or the month does not wait")
        #expect(rig.store.load(surface: "s")?.entries.map(\.id).sorted() == ["news", "old"])

        clock.advance(900)
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions.last == "slice q c1", "the month begins at its first slice again: \(rig.wire.questions)")
        let whole = try #require(rig.store.load(surface: "s"))
        #expect(whole.entries.map(\.id) == ["a", "b"] && whole.fetchCursor == nil && whole.begunAt == nil)
        #expect(!CatalogStockRules.needsFullRefetch(whole))
        #expect(rig.store.load(surface: next) == nil, "the half outlives the stock it became")
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions.count == 3, "a whole stock of today asks again")
    }

    @Test("a stock fetched whole over several days counts from the day it began, and the next news ask from there")
    func aLongMonthCountsFromItsBegin() async throws {
        let rig = try Rig(Self.twoSlices {})
        defer { rig.remove() }
        let begun = Date().timeIntervalSince1970 - 3 * Self.day
        var half = OwnStockService.stock(CatalogStockStore.next(of: "s"), ["a"], takenAt: 0, cursor: "c1")
        half.begunAt = begun
        #expect(rig.store.save(half) && rig.store.save(Self.monthOld(daysAgo: 0)))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q c1"], "the half is not taken up")
        let whole = try #require(rig.store.load(surface: "s"))
        #expect(whole.wholeAt == begun && whole.takenAt == begun)
        let mark = ISO8601DateFormatter()
        mark.formatOptions = [.withFullDate]
        #expect(whole.watermark == mark.string(from: Date(timeIntervalSince1970: begun)),
                "what appeared behind the slices already read is never asked")
    }

    @Test("a half of a month ago is no half of today's collection")
    func anOldHalfIsDropped() async throws {
        let rig = try Rig(Self.twoSlices {})
        defer { rig.remove() }
        var half = OwnStockService.stock(CatalogStockStore.next(of: "s"), ["gone"], takenAt: 0, cursor: "c1")
        half.begunAt = Date().timeIntervalSince1970 - 31 * Self.day
        #expect(rig.store.save(half) && rig.store.save(Self.monthOld(daysAgo: 0)))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -", "slice q c1"])
        #expect(rig.store.load(surface: "s")?.entries.map(\.id) == ["a", "b"])
    }

    @Test("the half of a stock goes with the lever and with its retired surface, and starts its own surface first")
    func theHalfGoesWithItsStock() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = CatalogStockStore(folder: own.url)
        let next = CatalogStockStore.next(of: "s")
        #expect(CatalogStockSurfaces.known(inDirectoryNamed: ["\(next).json", "s.json"]) == ["s"], "the half is started as a surface of its own")
        #expect(store.save(OwnStockService.stock(next, ["a"])))
        store.removeRetired(["s"])
        #expect(store.load(surface: next) == nil, "the half of a retired surface stays")
        #expect(store.save(OwnStockService.stock(next, ["a"])))
        store.clear()
        #expect(store.load(surface: next) == nil, "the lever leaves the half")
    }

    @Test("the news of the day ask before every further slice whether they may go on, and the service answers with its Wi-Fi")
    func noNewsOnCellular() async throws {
        let asked = Mutex(0)
        let wifi = Switch()
        await #expect(throws: CatalogStockFetch.MayNotGoOn.self, "the news went on without Wi-Fi") {
            _ = try await CatalogStockFetch.archiveSince(query: "q", watermark: "w", mayGoOn: { wifi.isOn }) { _, _ in
                asked.withLock { $0 += 1 }
                wifi.set(false)
                return .init(entries: [OwnStockService.entry("a")], cursor: asked.withLock { $0 } < 3 ? "c" : nil, total: 3)
            }
        }
        #expect(asked.withLock { $0 } == 1)

        wifi.set(true)
        let told = Mutex<Bool?>(nil)
        var answers = StockWire.Answers()
        answers.since = { _, _ in .init(entries: [], cursor: nil, total: 0) }
        answers.toldBySince = { mayGoOn in
            wifi.set(false)
            let may = await mayGoOn()
            told.withLock { $0 = may }
        }
        let rig = try Rig(answers, onWiFi: { wifi.isOn })
        defer { rig.remove() }
        #expect(rig.store.save(OwnStockService.stock("s", ["a"], takenAt: Date().timeIntervalSince1970 - Self.day, watermark: "w")))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(told.withLock { $0 } == false, "the news are told they may go on over cellular")
    }

    @Test("a second occasion joins the gathering of the ranking instead of starting one beside it")
    func oneGathering() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        var answers = StockWire.Answers()
        answers.popularity = { _ in
            for await _ in gate {}
            return (counts: ["gut:1": 5], hasMore: false)
        }
        // Every read finds the ranking open, so a second gathering asks
        // whenever it comes to read.
        let stock = OwnStockService.stock(Self.gutenberg, ["gut:1"], takenAt: Date().timeIntervalSince1970, music: false)
        let rig = try Rig(answers, decode: { _ in .init(stock: stock, file: "present") })
        defer { rig.remove() }
        #expect(rig.store.save(stock))
        let first = Task { await rig.service.gatherGutenbergPopularity() }
        await eventually("the first page is asked") { rig.wire.questions == ["popularity 1"] }
        let came = Mutex(false)
        let second = Task {
            came.withLock { $0 = true }
            await rig.service.gatherGutenbergPopularity()
        }
        // It waits for the first one by the time this is seen: nothing
        // suspends between the two lines.
        await eventually("the second occasion came") { came.withLock { $0 } }
        open.finish()
        await first.value
        await second.value
        #expect(rig.wire.questions == ["popularity 1"], "two gatherings ask side by side")
        #expect(rig.store.load(surface: Self.gutenberg)?.popularityComplete == true)
    }

    @Test("a run that leaves Wi-Fi asks no further slice, keeps what it has and goes on when Wi-Fi is back")
    func noSliceOnCellular() async throws {
        let wifi = Switch()
        let rig = try Rig(Self.twoSlices { wifi.set(false) }, onWiFi: { wifi.isOn })
        defer { rig.remove() }
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -"], "a slice went over cellular unasked")
        #expect(rig.service.state("s") == .waitingForWiFi)
        #expect(rig.store.load(surface: "s")?.fetchCursor == "c1")
        #expect(rig.failures("s") == 0, "leaving Wi-Fi counts as a failure of the host")
        wifi.set(true)
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -", "slice q c1"])
        #expect(rig.store.load(surface: "s")?.entries.map(\.id) == ["a", "b"])
    }

    @Test("a source switched off is asked for no stock, whoever asks, and a run under way stops at its slice")
    func noStockOfASourceSwitchedOff() async throws {
        let source = Switch()
        let rig = try Rig(Self.twoSlices { source.set(false) }, allowed: { _ in source.isOn })
        defer { rig.remove() }
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions == ["slice q -"], "a run goes on for a source switched off")
        #expect(rig.service.state("s") == .idle && rig.failures("s") == 0)
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        await rig.service.ensureStock(surface: Self.gutenberg, archiveQuery: nil)
        #expect(rig.wire.questions == ["slice q -"], "an open page fetches the stock of a source switched off")
        source.set(true)
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions.last == "slice q c1")
    }

    @Test("the gathering of the ranking stops when Wi-Fi goes")
    func noPageOnCellular() async throws {
        let wifi = Switch()
        var answers = StockWire.Answers()
        answers.popularity = { page in
            wifi.set(false)
            return (counts: ["gut:\(page)": 1], hasMore: page < 3)
        }
        let rig = try Rig(answers, onWiFi: { wifi.isOn })
        defer { rig.remove() }
        #expect(rig.store.save(OwnStockService.stock(Self.gutenberg, ["gut:1"], takenAt: Date().timeIntervalSince1970, music: false)))
        await rig.service.gatherGutenbergPopularity()
        #expect(rig.wire.questions == ["popularity 1"], "a page went over cellular")
        #expect(rig.store.load(surface: Self.gutenberg)?.popularityPage == 2, "the page that came is lost")
    }

    @Test("the dump asks before every slice whether it may go on, and the service answers with its Wi-Fi")
    func noDumpOnCellular() async throws {
        typealias Tear = GutenbergDumpTearTests
        let file = try GutenbergDumpTests.excerpt()
        let own = try OwnFolder()
        defer { own.remove() }
        let wifi = Switch()
        let log = Tear.Log()
        var partial = CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: own.url)
        partial.mayGoOn = { wifi.isOn }
        let held = partial
        await #expect(throws: (any Error).self, "the dump went on without Wi-Fi") {
            _ = try await CatalogStockFetch.gutenbergStock(partial: held, open: { request in
                log.note(Tear.start(of: request))
                wifi.set(false)
                return Tear.tearing(file, request, cut: 1000)
            }, pause: { _ in })
        }
        #expect(log.starts == [0])
        #expect(held.load().body.count == 1000, "the bytes that came are lost")

        let told = Mutex<Bool?>(nil)
        var answers = StockWire.Answers()
        answers.dump = { partial in
            wifi.set(false)
            let may = await partial.mayGoOn()
            told.withLock { $0 = may }
            return []
        }
        wifi.set(true)
        let rig = try Rig(answers, onWiFi: { wifi.isOn })
        defer { rig.remove() }
        await rig.service.ensureStock(surface: Self.gutenberg, archiveQuery: nil)
        #expect(told.withLock { $0 } == false, "the dump is told it may go on over cellular")
    }

    @Test("a stock that could not be written is a failed run: it waits before the next one, and the kept stock goes on counting")
    func aFailedWriteIsAFailure() async throws {
        var answers = StockWire.Answers()
        answers.slice = { _, _ in .init(entries: [OwnStockService.entry("b"), OwnStockService.entry("c")], cursor: nil, total: 2) }
        let rig = try Rig(answers, write: { _ in false })
        defer { rig.remove() }
        #expect(rig.store.save(OwnStockService.stock("s", ["a"], takenAt: 1)))
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.service.state("s") == .ready(1), "a stock that stands is called failed")
        #expect(rig.failures("s") == 1, "the next occasion fetches the whole collection again at once")
        await rig.service.ensureStock(surface: "s", archiveQuery: "q")
        #expect(rig.wire.questions.count == 1)
    }

    @Test("a finished stock and every page of the ranking are written off the main thread")
    func writtenOffMain() async throws {
        let onMain = Mutex<[Bool]>([])
        var answers = StockWire.Answers()
        answers.dump = { _ in [OwnStockService.entry("gut:1", music: false)] }
        answers.popularity = { _ in (counts: ["gut:1": 5], hasMore: false) }
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        let store = CatalogStockStore(folder: folder.url)
        let service = CatalogStockService(fetch: StockWire(answers), store: store, onWiFi: { true }, retryDefaults: settings.defaults,
                                          write: { stock in
                                              onMain.withLock { $0.append(Thread.isMainThread) }
                                              return store.save(stock)
                                          }, allowed: { _ in true })
        await service.ensureStock(surface: Self.gutenberg, archiveQuery: nil)
        await eventually("the ranking is written") { store.load(surface: Self.gutenberg)?.popularityComplete == true }
        #expect(onMain.withLock { $0 } == [false, false], "a stock of tens of thousands of entries is encoded on the main thread")
        await eventually("the written stock is held") { service.stock(Self.gutenberg)?.popularity == ["gut:1": 5] }
    }
}

/// The two ways the dump never ended or ended too early.
struct GutenbergDumpSizeTests {
    private typealias Tear = GutenbergDumpTearTests

    @Test("a server that keeps sending more than the total it names ends the run instead of going round for ever")
    func moreThanTheTotalEnds() async throws {
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(open: { request in
                let start = Tear.start(of: request)
                log.note(start)
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return Tear.answer(request, bytes: Data(repeating: 65, count: start == 0 ? 500 : 700), tears: false,
                                   contentRange: "bytes \(start)-999/1000")
            }, pause: { _ in })
        }
        #expect(log.starts.count == 2 * (CatalogStockFetch.gutenbergStartsOver + 1), "asked \(log.starts.count) times")
    }

    @Test("a refusal past the end before the named total is reached is no end: the run starts over")
    func aShortFileIsNoWhole() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let log = Tear.Log()
        let works = try await CatalogStockFetch.gutenbergStock(open: { request in
            log.note(Tear.start(of: request))
            switch log.starts.count {
            case 1: return Tear.tearing(file, request, cut: 1000)
            case 2: return GutenbergDumpNTests.status(request, 416)
            default: return Tear.tearing(file, request, cut: file.count)
            }
        }, pause: { _ in })
        #expect(log.starts == [0, 1000, 0], "a torso was taken for the whole file")
        #expect(works.map(\.id) == Tear.works)
    }
}
#endif
