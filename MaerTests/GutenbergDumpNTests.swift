// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The dump in chunks, the points after: starting over has a ceiling, the
/// same tag with and without `W/` is one version, a 429 or a server error
/// costs one attempt and keeps the bytes held, and the small documents
/// beside the file are written only when they change.
@Suite(.serialized)
struct GutenbergDumpNTests {
    typealias Tear = GutenbergDumpTearTests
    static let works = Tear.works

    /// What the run waited for.
    nonisolated final class Pauses: Sendable {
        private let held = Mutex<[Double]>([])
        func note(_ seconds: Double) { held.withLock { $0.append(seconds) } }
        var seconds: [Double] { held.withLock { $0 } }
    }

    /// The names of the small documents written beside the file.
    nonisolated final class Saves: Sendable {
        private let held = Mutex<[String]>([])
        func note(_ name: String) { held.withLock { $0.append(name) } }
        func count(_ name: String) -> Int { held.withLock { $0.filter { $0 == name }.count } }
    }

    nonisolated static func status(_ request: URLRequest, _ code: Int, headers: [String: String] = [:]) -> CatalogStockFetch.DumpAnswer {
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)
        return CatalogStockFetch.DumpAnswer(response: response, chunks: AsyncThrowingStream { $0.finish() })
    }

    private func partial() throws -> (CatalogStockFetch.DumpPartial, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gutenberg-n-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: folder), folder)
    }

    // MARK: - N1

    @Test("a server that names another tag on every answer ends the run after at most three starts over")
    func anEverChangingTagEnds() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                // A run without a ceiling never ends; the witness stops it.
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return Tear.tearing(file, request, cut: 1000, etag: "\"v\(log.starts.count)\"")
            }, pause: { _ in })
        }
        #expect(log.starts.count <= 12, "the run started over without a ceiling: \(log.starts.count) questions")
    }

    @Test("the same tag with and without W/ is one version: no start over")
    func aTagWithAndWithoutTheWeakMarkIsOneVersion() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            guard log.starts.count <= 40 else { throw Tear.Torn() }
            return Tear.tearing(file, request, cut: 1000, etag: log.starts.count % 2 == 1 ? "W/\"x\"" : "\"x\"")
        }, pause: { _ in })
        #expect(log.starts == [0, 1000, 2000, 3000, 4000], "\(log.starts.prefix(12))")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("the rule of the tag: with W/ and without is the same, another is not",
          arguments: [
              ("\"x\"", "\"x\"", true),
              ("W/\"x\"", "\"x\"", true),
              ("\"x\"", "\"y\"", false),
              ("W/\"x\"", "\"y\"", false),
          ] as [(String, String, Bool)])
    func theRuleOfTheTag(one: String, other: String, same: Bool) {
        #expect(CatalogStockFetch.DumpTag.same(one, other) == same)
    }

    // MARK: - N2

    @Test("four server errors without a byte end the run, and the bytes held stay on the disk")
    func fourServerErrorsEndTheRun() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return log.starts.count == 1 ? Tear.tearing(file, request, cut: 1000) : Self.status(request, 503)
            }, pause: { _ in })
        }
        #expect(log.starts == [0, 1000, 1000, 1000, 1000], "\(log.starts)")
        #expect(partial.load().body.count == 1000, "the bytes held did not stay")
    }

    @Test("a 429 waits what its Retry-After asks, and the run goes on")
    func aTooManyWaitsItsRetryAfter() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            return log.starts.count == 1 ? Self.status(request, 429, headers: ["Retry-After": "7"])
                : Tear.tearing(file, request, cut: file.count)
        }, pause: { pauses.note($0) })
        #expect(pauses.seconds == [7], "\(pauses.seconds)")
        #expect(works?.map(\.id) == Self.works)
    }

    @Test("a 404 ends the run at once, as before")
    func anAbsenceEndsTheRun() async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                return Self.status(request, 404)
            }, pause: { _ in })
        }
        #expect(log.starts.count == 1)
    }

    // MARK: - N4

    @Test("the total and the tags beside the file are written once, not per chunk")
    func theSmallDocumentsAreWrittenWhenTheyChange() async throws {
        let file = try GutenbergDumpTests.excerpt()
        var (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let saves = Saves()
        partial.onSave = { saves.note($0) }
        // One answer of 46 chunks of a hundred bytes.
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            Tear.tearing(file, request, cut: file.count)
        }, pause: { _ in })
        #expect(works?.map(\.id) == Self.works)
        #expect(saves.count(partial.totalName) == 1, "the total was written \(saves.count(partial.totalName)) times")
        #expect(saves.count(partial.tagName) == 1, "the tags were written \(saves.count(partial.tagName)) times")
    }
}
#endif
