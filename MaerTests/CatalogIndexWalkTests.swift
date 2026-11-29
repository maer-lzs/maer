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

    @Test("a service that names a new cursor on every page: the walk ends at the most pages and takes nothing")
    func aWalkOverTheMostPagesEnds() async throws {
        let store = try await T.store()
        let most = CatalogIndexRun.pagesAtMost
        let calls = Mutex(0)
        let service = T.Service { _ in
            let call = calls.withLock { $0 += 1; return $0 }
            guard call <= most + 50 else { throw Runaway() }
            return T.page(version: 3, [], next: "lva:\(call)")
        }
        let outcome = await CatalogIndexRun.run(.archiveBuch, store: store, ask: service.ask, pageSize: 1, nowMs: 1)
        if case .nothingTaken = outcome {} else { Issue.record("an endless walk was taken: \(outcome)") }
        #expect(service.asked.count == most, "asked \(service.asked.count) pages, the most is \(most)")
        #expect(try await store.indexRows("archive-buch").isEmpty)
    }

    @Test("the most pages lie far above the largest source: ten thousand pages of the page size")
    func theCeiling() {
        #expect(CatalogIndexRun.pagesAtMost == 10_000)
        #expect(CatalogIndexRun.pagesAtMost * CatalogIndexRun.pageSize >= 50_000_000)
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
