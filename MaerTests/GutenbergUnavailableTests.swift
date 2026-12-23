// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// When gutendex does not answer, every catalogue surface says that
/// Gutenberg is not answering, not that an answer could not be read.
struct GutenbergUnavailableTests {
    @Test("a 5xx of gutendex is Gutenberg not answering; a 2xx and a 4xx are not")
    func status() {
        #expect(throws: GutenbergUnavailable.self) { try GutenbergClient.answered(status: 503) }
        #expect(throws: GutenbergUnavailable.self) { try GutenbergClient.answered(status: 500) }
        #expect(throws: Never.self) { try GutenbergClient.answered(status: 200) }
        #expect(throws: Never.self) { try GutenbergClient.answered(status: 404) }
    }

    @Test("past the last page is the end; any other 4xx is an error, not an empty shelf")
    func anotherFourHundredIsNoEmptyShelf() {
        #expect(throws: Never.self, "the page past the last is a clean end") { try GutenbergClient.answered(status: 404) }
        for status in [400, 403, 429] {
            #expect(throws: (any Error).self, "\(status) with a JSON body read as nothing there") {
                try GutenbergClient.answered(status: status)
            }
        }
    }

    @Test("a timeout or a refused connection is Gutenberg not answering; no network stays no network")
    func transport() {
        #expect(GutenbergClient.unavailable(URLError(.timedOut)) is GutenbergUnavailable)
        #expect(GutenbergClient.unavailable(URLError(.cannotConnectToHost)) is GutenbergUnavailable)
        #expect(GutenbergClient.unavailable(URLError(.notConnectedToInternet)) is URLError)
    }

    @Test("the page says the sentence of Gutenberg for it")
    @MainActor func sentence() {
        #expect(FreeCatalog.failureReason(GutenbergUnavailable(), online: true)
                == String(localized: "Gutenberg is not answering right now."))
    }

    /// What the read of gutendex makes of one answer.
    private static func read(_ status: Int, _ body: String) async throws -> (books: [GutenbergClient.Book], total: Int?) {
        try await GutenbergClient.audiobooksWithTotal(languages: ["en"]) { request in
            let url = try #require(request.url)
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        }
    }

    @Test("the read asks the status before it decodes: a maintenance page is Gutenberg not answering, a throttled answer is an error and no empty shelf")
    func readAsks() async throws {
        await #expect(throws: GutenbergUnavailable.self, "a page of the maintenance was decoded") { try await Self.read(503, "<html></html>") }
        await #expect(throws: APIError.self, "a throttled answer reads as an empty shelf") { try await Self.read(429, #"{"detail":"slow down"}"#) }
        let end = try await Self.read(404, #"{"detail":"Invalid page."}"#)
        #expect(end.books.isEmpty, "the page past the last is the end")
        let page = try await Self.read(200, #"{"count":7,"results":[{"id":829,"title":"T"}]}"#)
        #expect(page.books.map(\.id) == [829] && page.total == 7)
    }

    @Test("a timeout of the read is Gutenberg not answering")
    func aTimedOutReadSaysSo() async {
        await #expect(throws: GutenbergUnavailable.self) {
            try await GutenbergClient.audiobooksWithTotal(languages: ["en"]) { _ in throw URLError(.timedOut) }
        }
    }
}
#endif
