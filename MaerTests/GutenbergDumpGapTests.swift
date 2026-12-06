// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// After a server error that does not rest the host at the door (500, 502,
/// 504), the dump waits a growing gap before it asks again, at most 8 s.
/// A 429 and a 503 rest the host at the door, so the run does not wait a
/// second time.
@Suite(.serialized)
struct GutenbergDumpGapTests {
    typealias Tear = GutenbergDumpTearTests
    typealias N = GutenbergDumpNTests

    /// The waits the run asked for.
    nonisolated final class Pauses: Sendable {
        private let held = Mutex<[Duration]>([])
        func note(_ gap: Duration) { held.withLock { $0.append(gap) } }
        var all: [Duration] { held.withLock { $0 } }
    }

    private func partial() throws -> (CatalogStockFetch.DumpPartial, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gutenberg-gap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (CatalogStockFetch.DumpPartial(surface: "gutenberg", directory: folder), folder)
    }

    private func counting(_ pauses: Pauses) -> CatalogStockFetch.DumpPause {
        { gap in
            pauses.note(gap)
            try Task.checkCancellation()
        }
    }

    // MARK: - The gap

    @Test("the rule: 500, 502 and 504 wait 2, 4, 8, 8 s; 429 and 503 rest at the door; 404 and 200 never wait",
          arguments: [
              (500, 1, Duration.seconds(2)), (500, 2, .seconds(4)), (500, 3, .seconds(8)), (500, 4, .seconds(8)),
              (502, 1, .seconds(2)), (502, 2, .seconds(4)), (504, 3, .seconds(8)), (504, 9, .seconds(8)),
          ] as [(Int, Int, Duration)])
    func theGapGrowsToItsCeiling(status: Int, retry: Int, gap: Duration) {
        #expect(CatalogStockFetch.DumpRetry.spacing(status: status, retry: retry) == gap)
    }

    @Test("a status that rests at the door or costs no attempt waits nothing here",
          arguments: [429, 503, 404, 200, 206])
    func noGapWhereTheDoorRests(status: Int) {
        #expect(CatalogStockFetch.DumpRetry.spacing(status: status, retry: 1) == nil)
    }

    @Test("two 502 and then the slice: the run waits 2 s and 4 s, and the bytes arrive")
    func twoBadGatewaysWaitThenTheBytesCome() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            return log.starts.count <= 2 ? N.status(request, 502) : Tear.tearing(file, request, cut: file.count)
        }, pause: counting(pauses))
        #expect(log.starts == [0, 0, 0], "the precondition: three questions, \(log.starts)")
        #expect(pauses.all == [.seconds(2), .seconds(4)], "the waits: \(pauses.all)")
        #expect(works?.map(\.id) == N.works)
    }

    @Test("a host that always answers 504 ends the run after the budget, with a gap between every two questions")
    func anEverFailingGatewayEndsWithGaps() async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return N.status(request, 504)
            }, pause: counting(pauses))
        }
        #expect(log.starts.count == CatalogStockFetch.gutenbergSliceAttempts, "the precondition: the budget, \(log.starts.count)")
        #expect(pauses.all.count == log.starts.count - 1, "not a gap between every two questions: \(pauses.all)")
        #expect(pauses.all.allSatisfy { $0 <= .seconds(8) }, "a gap over the ceiling: \(pauses.all)")
    }

    @Test("Fence: the comment of the retry names which statuses rest at the door and which wait here", .needsTheSources)
    func theCommentSaysWhatIsTrue() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/CatalogStockFetch.swift"))
        let branch = try #require(source.range(of: "if DumpRetry.retries(status: http.statusCode) {"), "the retry of a slice")
        let comment = source[..<branch.lowerBound].suffix(900)
        #expect(comment.contains("503") && comment.contains("spacing"),
                "the comment over the retry does not say that only 429 and 503 rest and the others wait here")
    }

    // MARK: - What must keep working

    @Test("a 429 with Retry-After waits only at the door: the run does not wait a second time")
    func aTooManyWaitsOnlyAtTheDoor() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            return log.starts.count == 1 ? N.status(request, 429, headers: ["Retry-After": "7"])
                : Tear.tearing(file, request, cut: file.count)
        }, pause: counting(pauses))
        #expect(log.starts == [0, 0], "\(log.starts)")
        #expect(pauses.all.isEmpty, "the run waited after a 429: \(pauses.all)")
        #expect(works?.map(\.id) == N.works)
    }

    @Test("a 503 waits only at the door as well")
    func aServiceUnavailableWaitsOnlyAtTheDoor() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            log.note(Tear.start(of: request))
            return log.starts.count == 1 ? N.status(request, 503) : Tear.tearing(file, request, cut: file.count)
        }, pause: counting(pauses))
        #expect(log.starts == [0, 0], "\(log.starts)")
        #expect(pauses.all.isEmpty, "the run waited after a 503: \(pauses.all)")
        #expect(works?.map(\.id) == N.works)
    }

    @Test("a 502 costs one attempt and leaves the bytes held")
    func aBadGatewayKeepsTheBytes() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return log.starts.count == 1 ? Tear.tearing(file, request, cut: 1000) : N.status(request, 502)
            }, pause: counting(Pauses()))
        }
        #expect(log.starts == [0, 1000, 1000, 1000, 1000], "\(log.starts)")
        #expect(partial.load().body.count == 1000, "the bytes held did not stay")
    }

    /// The run goes in a task of its own, so the cancellation it meets is
    /// that task's and never the witness's.
    @Test("a cancellation after a 502 ends the run without another question")
    func aCancellationEndsTheRun() async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pause = counting(Pauses())
        let run = Task {
            try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                if log.starts.count == 2 { withUnsafeCurrentTask { $0?.cancel() } }
                return N.status(request, 502)
            }, pause: pause)
        }
        let result = await run.result
        #expect(!Task.isCancelled, "the precondition: the witness itself was not cancelled")
        guard case .failure(let error) = result else { Issue.record("the run ended without an error"); return }
        #expect(error is CancellationError, "the run did not end with its cancellation: \(error)")
        #expect(log.starts.count == 2, "the run asked after its cancellation: \(log.starts.count)")
    }

    @Test("a cancellation during the gap reaches the sleep of the seam and ends the run without another question")
    func aCancellationInTheGapEndsTheRun() async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = Tear.Log()
        let pauses = Pauses()
        let run = Task {
            try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                guard log.starts.count <= 40 else { throw Tear.Torn() }
                return N.status(request, 502)
            }, pause: { gap in
                pauses.note(gap)
                withUnsafeCurrentTask { $0?.cancel() }
                try await CatalogStockFetch.dumpPause(gap)
            })
        }
        let result = await run.result
        #expect(!Task.isCancelled, "the precondition: the witness itself was not cancelled")
        guard case .failure(let error) = result else { Issue.record("the run ended without an error"); return }
        #expect(error is CancellationError, "the sleep of the seam did not end the run with the cancellation: \(error)")
        #expect(pauses.all == [.seconds(2)], "the precondition: the run went into its first gap, \(pauses.all)")
        #expect(log.starts.count == 1, "the run asked after its cancellation: \(log.starts.count)")
    }

    @Test("a slice that does not open waits before it is asked again, as a server error does")
    func aSliceThatDoesNotOpenWaits() async throws {
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pauses = Pauses()
        let log = Tear.Log()
        await #expect(throws: (any Error).self) {
            _ = try await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
                log.note(Tear.start(of: request))
                throw URLError(.networkConnectionLost)
            }, pause: counting(pauses))
        }
        #expect(log.starts.count == CatalogStockFetch.gutenbergSliceAttempts, "the precondition: the budget of attempts")
        #expect(pauses.all == [.seconds(2), .seconds(4), .seconds(8)],
                "four questions in a row without a gap: \(pauses.all)")
    }

    @Test("a run without an error never waits")
    func aCleanRunNeverWaits() async throws {
        let file = try GutenbergDumpTests.excerpt()
        let (partial, folder) = try partial()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pauses = Pauses()
        let works = try? await CatalogStockFetch.gutenbergStock(partial: partial, open: { request in
            Tear.tearing(file, request, cut: file.count)
        }, pause: counting(pauses))
        #expect(pauses.all.isEmpty, "\(pauses.all)")
        #expect(works?.map(\.id) == N.works)
    }
}
#endif
