// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The page walk of the catalogue index ends: a cursor the walk has asked
/// already ends it without taking anything, and so does a walk that goes
/// over the most pages. The address the device asks is the one the vectors
/// of the service name.
struct CatalogIndexWalkTests {
    typealias T = CatalogIndexTests

    /// Raised by a service in the test once a walk has asked far more than
    /// it should; without it a walk that never ends would hang the suite.
    struct Runaway: Error {}

    // MARK: - The walk ends

    @Test("a service that names the same cursor on every page: the walk ends after two questions and takes nothing")
    func theSameCursorEndsTheWalk() async throws {
        let store = try await T.store()
        let calls = Mutex(0)
        let service = T.Service { _ in
            guard calls.withLock({ $0 += 1; return $0 }) <= 50 else { throw Runaway() }
            return T.page(version: 3, [T.row("lva:a")], next: "lva:a")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 1, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("a walk over a repeated cursor was taken: \(outcome)") }
        #expect(service.asked.map(\.after) == [nil, "lva:a"], "asked: \(service.asked.count) pages")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("a cursor that comes back after another ends the walk as well")
    func aCursorThatComesBackEndsTheWalk() async throws {
        let store = try await T.store()
        let calls = Mutex(0)
        let service = T.Service { query in
            guard calls.withLock({ $0 += 1; return $0 }) <= 50 else { throw Runaway() }
            return T.page(version: 3, [T.row("lva:\(query.after ?? "start")")], next: query.after == "lva:a" ? "lva:b" : "lva:a")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 1, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("a walk over a cursor that came back was taken: \(outcome)") }
        #expect(service.asked.map(\.after) == [nil, "lva:a", "lva:b"], "asked: \(service.asked.count) pages")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("a service that names a new cursor on every empty page: the walk ends at the pages the row ceiling allows, 200 at 1000, and takes nothing")
    func aWalkOverTheMostPagesEnds() async throws {
        let store = try await T.store()
        let calls = Mutex(0)
        let service = T.Service { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            guard call <= 300 else { throw Runaway() }
            return T.page(version: 3, [], next: "lva:\(call)")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 1000, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("an endless walk was taken: \(outcome)") }
        #expect(service.asked.count == 200, "asked \(service.asked.count) pages, the most at 1000 is 200")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("full pages of 5000 rows, each with a new cursor: the walk ends after 40 pages, before it holds more than 200 000 rows, and takes nothing")
    func fullPagesEndAtTheRowCeiling() async throws {
        let store = try await T.store()
        let full = Array(repeating: T.row("lva:same"), count: 5000)
        let calls = Mutex(0)
        let service = T.Service { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            guard call <= 100 else { throw Runaway() }
            return T.page(version: 3, full, next: "lva:\(call)")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 5000, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("a walk over the row ceiling was taken: \(outcome)") }
        #expect(service.asked.count == 40, "asked \(service.asked.count) pages of 5000 rows")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("a page with more rows than asked, over the ceiling, is not taken, even as the last page")
    func anOversizedPageEndsTheWalk() async throws {
        let store = try await T.store()
        let over = Array(repeating: T.row("lva:same"), count: 250_000)
        let calls = Mutex(0)
        let service = T.Service { _ in
            guard calls.withLock({ $0 += 1; return $0 }) <= 50 else { throw Runaway() }
            return T.page(version: 3, over, next: nil)
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 5000, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("a page over the row ceiling was taken: \(outcome)") }
        #expect(service.asked.count == 1, "asked \(service.asked.count) pages")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("the ceiling: over twice the largest source measured (netlabel, 77 299 rows on 29.11.2026), under 250 000; 40 pages at 5000")
    func theCeiling() {
        #expect(CatalogIndexRun.rowsAtMost > 2 * 77_299)
        #expect(CatalogIndexRun.rowsAtMost < 250_000)
        #expect(CatalogIndexRun.pageCeiling(pageSize: 5000) == 40)
        #expect(CatalogIndexRun.pageCeiling(pageSize: 1000) == 200)
        #expect(CatalogIndexRun.pageCeiling(pageSize: 3) == 66_667, "the pages are rounded up")
    }

    @Test("a walk that reaches the ceiling says so in a line of its own that names the source")
    func theCeilingIsLogged() async throws {
        let store = try await T.store()
        let calls = Mutex(0)
        let service = T.Service { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            guard call <= 50 else { throw Runaway() }
            return T.page(version: 3, [], next: "lva:\(call)")
        }
        let since = Date()
        // No other case walks this source to the ceiling.
        _ = await CatalogIndexRun.run(.otr, store: store, ask: service.ask, pageSize: 50_000, nowMs: 1)
        let lines = try AppLogLines.library(since: since, prefix: "CATALOG index otr reached the ceiling")
        #expect(lines.count == 1, "the lines: \(lines)")
        #expect(lines.first?.contains("after 4 pages") == true, "the line does not name the pages: \(lines)")
    }

    // MARK: - What must keep working

    @Test("a source the size of the largest measured, 77 299 rows in 16 pages of 5000, is taken whole")
    func theLargestSourceIsTaken() async throws {
        let store = try await T.store()
        let rows = (0..<77_299).map { T.row(String(format: "lva:%06d", $0)) }
        let service = T.Service { query in
            let start = query.after.flatMap { Int($0.dropFirst(4)) }.map { $0 + 1 } ?? 0
            let page = Array(rows[start..<min(start + 5000, rows.count)])
            return T.page(version: 3, page, next: start + 5000 < rows.count ? page.last?.id : nil)
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 5000, nowMs: 1)
        #expect(outcome == .taken(version: 3))
        #expect(service.asked.count == 16)
        #expect(try await store.indexRows("archive-buch").count == 77_299)
    }

    @Test("a version that moves on every second page starts the walk again at most three times, then takes nothing")
    func theWalkStartsAgainAtMostThreeTimes() async throws {
        let store = try await T.store()
        let calls = Mutex(0)
        let service = T.Service { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            guard call <= 50 else { throw Runaway() }
            return T.page(version: call, [T.row("lva:\(call)")], next: "lva:\(call)")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 1, nowMs: 1)
        #expect(outcome == .nothingTaken("the version moved in every walk"))
        #expect(service.asked.count == 6, "asked \(service.asked.count) pages")
        #expect(service.asked.map(\.after) == [nil, "lva:1", nil, "lva:3", nil, "lva:5"])
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    // MARK: - The address against the vectors of the service

    @Test("every case of the vectors: the path and each field of its query are the ones this device asks", .needsTheSources)
    func theAddressOfEveryCase() throws {
        let url = SourceTree.root.appendingPathComponent("MaerTests/Fixtures/MaerSyncCatalog/wege.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(object["faelle"] as? [[String: Any]])
        #expect(cases.count == 13, "the precondition: the cases were read, \(cases.count)")
        let base = try #require(URL(string: "https://sync.example"))
        for entry in cases {
            let name = entry["name"] as? String ?? "?"
            let ask = try #require(entry["anfrage"] as? [String: Any], "\(name): no question")
            let path = try #require(ask["pfad"] as? String, "\(name): no path")
            var fields: [String: String] = [:]
            for pair in (ask["frage"] as? String ?? "").split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                fields[parts[0]] = parts.count > 1 ? parts[1] : ""
            }
            let query = MaerSyncCatalogQuery(source: (path as NSString).lastPathComponent, after: fields["nach"],
                                             count: fields["anzahl"].flatMap(Int.init) ?? CatalogIndexRun.pageSize,
                                             since: fields["seit"].flatMap(Int.init), ifNoneMatch: nil)
            let asked = MaerSyncPaths.catalog(base, query)
            #expect(asked.path == path, "\(name): the path \(asked.path)")
            let items = URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let sent = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            for (key, value) in fields {
                #expect(sent[key] == value, "\(name): the field \(key) is \(sent[key] ?? "missing"), the vector says \(value)")
            }
            // This device always sends the page size; nothing else beyond the vector.
            #expect(Set(sent.keys).subtracting(fields.keys).subtracting(["anzahl"]).isEmpty,
                    "\(name): fields the vector does not name: \(sent.keys.sorted())")
        }
    }
}
#endif
