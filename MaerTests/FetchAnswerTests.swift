// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// A failed fetch is not an empty answer (`FetchAnswer`), and the surfaces
/// that read `(try? fetch()) ?? []` ask through it now.
@MainActor
struct FetchAnswerTests {
    private static let logger = Logger(subsystem: "fm.maer.app.tests", category: "fetch-answer")

    @Test("a fetch has three answers: value, failure with a reason, cancellation is no failure")
    func threeAnswers() async throws {
        let value = await FetchAnswer.of("probe", logger: Self.logger) { [1, 2] }
        #expect(value.value == [1, 2])
        #expect(!value.failed)

        let failed = await FetchAnswer<[Int]>.of("probe", logger: Self.logger) { throw URLError(.timedOut) }
        guard case .failed(let reason, _) = failed else {
            Issue.record("a thrown error is not a failure: \(failed)")
            return
        }
        #expect(reason == "urlError=\(URLError.Code.timedOut.rawValue)")
        #expect(failed.value == nil)
        #expect(throws: FetchAnswer<[Int]>.Failure.self) { try failed.get() }

        let cancelled = await FetchAnswer<[Int]>.of("probe", logger: Self.logger) { throw CancellationError() }
        #expect(!cancelled.failed, "a cancellation was booked as a failure")
        let urlCancelled = FetchAnswer<[Int]>.from(URLError(.cancelled))
        #expect(!urlCancelled.failed)
        #expect(throws: CancellationError.self) { try cancelled.get() }
    }

    @Test("several fetches of a list: failed only if none answered")
    func joinedFailsOnlyWhenNoneAnswered() {
        let some = FetchAnswer.joined([.value([1]), .failed(reason: "a"), .value([2, 3])])
        #expect(some.value == [1, 2, 3], "an answer beside a failure was dropped")

        let none = FetchAnswer<[Int]>.joined([.failed(reason: "a"), .cancelled])
        #expect(none.failed, "no answer and a failure is not a failure")

        let emptyAnswer = FetchAnswer<[Int]>.joined([.value([]), .failed(reason: "a")])
        #expect(emptyAnswer.value == [], "an empty answer is an answer")

        let allCancelled = FetchAnswer<[Int]>.joined([.cancelled, .cancelled])
        #expect(!allCancelled.failed && allCancelled.value == nil)

        #expect(FetchAnswer<[Int]>.joined([]).value == [])
    }

}
#endif
