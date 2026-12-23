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

    // MARK: - Starting over has a ceiling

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
            })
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
        })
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

    // MARK: - A server error costs an attempt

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
            })
        }
        #expect(log.starts == [0, 1000, 1000, 1000, 1000], "\(log.starts)")
        #expect(partial.load().body.count == 1000, "the bytes held did not stay")
    }

    /// The wait of its `Retry-After` is the door's courtesy, which rests the
    /// host (`HostCourtesyTests`); the run itself does not wait a second time.
    @Test("a 429 costs one attempt, and the run goes on")
    func aTooManyCostsAnAttempt() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            return log.starts.count == 1 ? Self.status(request, 429, headers: ["Retry-After": "7"])
                : Tear.tearing(file, request, cut: file.count)
        })
        #expect(log.starts == [0, 0], "\(log.starts)")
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
            })
        }
        #expect(log.starts.count == 1)
    }

    // MARK: - A rest of more than 30 s at the door

    /// A rest longer than the door waits for ends the question unasked
    /// (`HostCourtesy.Resting`); in the run that is one attempt without
    /// bytes, no end of the run and no loop.
    @Test("a long rest at the door costs one attempt, the bytes held stay, and the run goes on")
    func aLongRestCostsAnAttempt() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        // The gaps are counted, not waited out.
        let pauses = GutenbergDumpGapTests.Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            switch log.starts.count {
            case 1: return Tear.tearing(file, request, cut: 1000)
            case 2: throw HostCourtesy.Resting(host: GutenbergRoute.mirrorHost, remaining: .seconds(600))
            default: return Tear.tearing(file, request, cut: file.count)
            }
        }, pause: { pauses.note($0) })
        #expect(pauses.all == [.seconds(2)], "the run did not wait before it asked again: \(pauses.all)")
        #expect(log.starts == [0, 1000, 1000], "\(log.starts)")
        #expect(works?.map(\.id) == Self.works)
        #expect(partial.load().body == file)
    }

    @Test("the wait of the app takes the time it is given")
    func theWaitOfTheAppWaits() async throws {
        let clock = ContinuousClock()
        let began = clock.now
        try await CatalogStockFetch.dumpPause(.milliseconds(30))
        #expect(began.duration(to: clock.now) >= .milliseconds(30))
    }

    /// Nobody hands a pause in here, so the run takes the app's own. A
    /// question that fails goes straight into it, and in a cancelled task a
    /// sleep ends at once with the cancellation: nothing is waited out. A
    /// pause that does nothing would go on to the next question.
    @Test("without a pause handed in the run really waits between its attempts", arguments: ["open", "wire"])
    func theRunWaitsByItself(way: String) async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let refuse: @Sendable (URLRequest) throws -> Never = { request in
            log.note(Tear.start(of: request))
            guard log.starts.count <= 40 else { throw Tear.Torn() }
            withUnsafeCurrentTask { $0?.cancel() }
            throw URLError(.timedOut)
        }
        let run = Task {
            if way == "open" {
                return try await CatalogStockFetch.gutenbergStock(partial: partial, open: { try refuse($0) })
            }
            return try await CatalogStockFetch.gutenbergStock(partial: partial, wire: { try refuse($0) })
        }
        let result = await run.result
        #expect(!Task.isCancelled, "the precondition: the witness itself was not cancelled")
        guard case .failure(let error) = result else { Issue.record("the run ended without an error"); return }
        #expect(error is CancellationError, "the run did not wait: \(error)")
        #expect(log.starts.count == 1, "the run asked \(log.starts.count) times without a wait")
    }

    @Test("a rest that does not end costs the budget and ends the run, with the bytes held, without a loop")
    func aLastingRestEndsTheRun() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        // The gaps are counted, not waited out.
        let pauses = GutenbergDumpGapTests.Pauses()
        await #expect(throws: HostCourtesy.Resting.self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                if log.starts.count == 1 { return Tear.tearing(file, request, cut: 1000) }
                throw HostCourtesy.Resting(host: GutenbergRoute.mirrorHost, remaining: .seconds(3600))
            }, pause: { pauses.note($0) })
        }
        #expect(pauses.all == [.seconds(2), .seconds(4), .seconds(8)], "the run did not wait between its attempts: \(pauses.all)")
        #expect(log.starts == [0, 1000, 1000, 1000, 1000], "\(log.starts)")
        #expect(partial.load().body.count == 1000, "the bytes held did not stay")
    }

    @MainActor
    @Test("a long rest of www asks pglaf instead")
    func aLongRestOfWwwAsksTheMirror() async throws {
        var hosts: [String] = []
        let status = try await GutenbergMirror.open(URLRequest(url: GutenbergDumpTearTests.dumpOnWww), rests: { _ in false },
                                                    status: { (code: Int) in code }) { request in
            let host = request.url?.host() ?? "-"
            hosts.append(host)
            if host == GutenbergRoute.mainHost {
                throw HostCourtesy.Resting(host: host, remaining: .seconds(600))
            }
            return 206
        }
        #expect(hosts == [GutenbergRoute.mainHost, GutenbergRoute.mirrorHost], "\(hosts)")
        #expect(status == 206)
    }

    // MARK: - Small documents only when they change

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
        })
        #expect(works?.map(\.id) == Self.works)
        #expect(saves.count(partial.totalName) == 1, "the total was written \(saves.count(partial.totalName)) times")
        #expect(saves.count(partial.tagName) == 1, "the tags were written \(saves.count(partial.tagName)) times")
    }
}
#endif
