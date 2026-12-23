// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A page says a plain sentence, never a measured code or a step name; the
/// code and the step go to the log line.
struct CatalogPlainSentenceTests {
    private func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    @Test("the door gives the sentence of the page and stays silent on a cancellation")
    func theDoorGivesTheSentence() async {
        let error = APIError.http(429, "slow down")
        #expect(await CatalogPageFailure.sentence(for: error, at: "witness") == FreeCatalog.failureReason(error, online: true))
        #expect(await CatalogPageFailure.sentence(for: CancellationError(), at: "witness") == nil)
    }

    @Test("the door writes the measured reason of the failure and the place to the log")
    func theDoorLogsTheReason() async throws {
        let place = "witness-\(UUID().uuidString)"
        let error = URLError(.timedOut)
        let since = Date()
        _ = await CatalogPageFailure.sentence(for: error, at: place)
        let lines = try AppLogLines.library(since: since, prefix: "FREECAT page \(place) failed")
        let reason = try #require(FreeCatalog.logReason(error))
        #expect(lines.count == 1 && lines.first?.contains("reason=\(reason)") == true, "the lines: \(lines)")
    }

    /// A transport failure is worded by the device's reach, not by its
    /// code: online, a timeout or an unknown host is the source not
    /// answering; offline, every transport failure is the network.
    @Test("Timeout and unknown host: online the source does not answer, offline the network is missing", arguments: [
        URLError.Code.timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet,
    ])
    func aTransportFailureIsWordedByTheReach(code: URLError.Code) async {
        let noNetwork = String(localized: "No internet connection. Please check your network and try again.")
        #expect(FreeCatalog.failureReason(URLError(code), online: true) == String(localized: "The source did not answer.") + " (\(code.rawValue))")
        #expect(FreeCatalog.failureReason(URLError(code), online: false) == noNetwork)
        // The door asks the reach itself.
        let offline = await Reachability.$assumed.withValue(false) {
            await CatalogPageFailure.sentence(for: URLError(code), at: "witness")
        }
        #expect(offline == noNetwork)
    }

    /// The one transport code that is a verdict: what `isGone` writes down
    /// as dead says on the page that it is gone, online and offline, and
    /// does not invite another try.
    @Test("a source that reports the title as removed says on the page that it is gone, like the note as dead")
    func aGoneItemSaysItIsGone() {
        let error = URLError(.resourceUnavailable)
        #expect(FreeCatalog.isGone(error), "the precondition: the dead-item rule reads it as gone")
        for online in [true, false] {
            #expect(FreeCatalog.failureReason(error, online: online) == String(localized: "No longer available at the source"))
        }
    }

    @Test("Throttling: a source that asks for a pause says so in its own words")
    func aThrottledSourceSaysItIsBusy() {
        let busy = String(localized: "The source is busy. Please try again later.")
        #expect(FreeCatalog.failureReason(APIError.http(429, "slow down"), online: true) == busy)
        #expect(FreeCatalog.failureReason(APIError.http(503, ""), online: true) == String(localized: "The source did not answer.") + " (503)",
                "only the pause is busy, a failing host is not")
    }

    /// The server side of a subscribe: a refusal is worded by its meaning,
    /// the status goes to the log line. The status stands behind the
    /// sentence, never in it; the server's text never.
    @Test("Subscription on the server: the status behind the sentence, the status in the log line")
    func theServerRefusalCarriesItsStatusBehind() {
        for status in [400, 403, 404, 409, 429, 500, 503] {
            let sentence = ABSPodcastProvider.serverSentence(APIError.http(status, "detail"))
            #expect(sentence.hasSuffix(". (\(status))") && !sentence.contains("detail"), "the sentence carries the refusal: \(sentence)")
            #expect(ABSPodcastProvider.logReason(APIError.http(status, "detail")) == "HTTP \(status)")
        }
        #expect(ABSPodcastProvider.serverSentence(APIError.http(401, "")) == String(localized: "Your server rejected the saved sign-in.") + " (401)")
        #expect(ABSPodcastProvider.serverSentence(APIError.http(500, "")) == String(localized: "The server refused the request.") + " (500)")
        #expect(ABSPodcastProvider.serverSentence(APIError.http(409, "")) == String(localized: "The server refused the request.") + " (409)")
        let offline = URLError(.notConnectedToInternet)
        #expect(ABSPodcastProvider.serverSentence(offline) == ErrorSentence.of(offline), "a failure without an answer keeps its sentence")
        #expect(ABSPodcastProvider.logReason(offline) == FailureReason.of(offline))
    }

    /// A step of the server subscribe that fails: how the server answers,
    /// what the person reads and what the log line says.
    nonisolated struct FailingStep: Sendable, CustomTestStringConvertible {
        let step: String
        /// The request refused with 418, as "METHOD path"; nil refuses none.
        var refused: String?
        var libraries = #"{"libraries": [{"id": "l1", "name": "P", "mediaType": "podcast", "folders": [{"id": "f1", "fullPath": "/p"}]}]}"#
        /// The own sentence of the step; nil for the one of a refusal.
        var sentence: String?
        var testDescription: String { step }

        static let withoutFolders = #"{"libraries": [{"id": "l1", "name": "P", "mediaType": "podcast"}]}"#
        static let all = [
            FailingStep(step: "libraries failed", refused: "GET /api/libraries"),
            FailingStep(step: "libraries: no podcast library", libraries: #"{"libraries": [{"id": "b1", "name": "B", "mediaType": "book"}]}"#,
                        sentence: String(localized: "This server has no podcast library.")),
            FailingStep(step: "podcasts/feed failed", refused: "POST /api/podcasts/feed"),
            FailingStep(step: "libraries/id failed", refused: "GET /api/libraries/l1", libraries: withoutFolders),
            FailingStep(step: "folders: no folder", libraries: withoutFolders,
                        sentence: String(localized: "This library has no folder to import into.")),
            FailingStep(step: "POST podcasts failed", refused: "POST /api/podcasts"),
        ]
    }

    @Test("the subscription on the server returns only the sentence, step and reason are in the log line", arguments: FailingStep.all)
    @MainActor func theServerSubscribeSaysASentence(_ failing: FailingStep) async throws {
        let server = try await LoopbackServer.start { request in
            if "\(request.method) \(request.path)" == failing.refused { return .answer(.json(#"{"error": "detail"}"#, status: 418)) }
            switch request.path {
            case "/api/libraries": return .answer(.json(failing.libraries))
            case "/api/libraries/l1": return .answer(.json(#"{"id": "l1", "folders": []}"#))
            case "/api/podcasts/feed": return .answer(.json(#"{"podcast": {"metadata": {"title": "Show"}}}"#))
            default: return .answer(.status(500))
            }
        }
        defer { server.stop() }
        let since = Date()
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.url(), token: Secret("witness")))
        let said = await provider.subscribeOnServer(feedURL: "https://feeds.example/show.xml")
        #expect(said == failing.sentence ?? ABSPodcastProvider.serverSentence(APIError.http(418, "")), "a step or a raw text reaches the person")
        let lines = try AppLogLines.library(since: since, prefix: "ABSPOD new show step=\(failing.step)")
        #expect(!lines.isEmpty, "the log does not name the step")
        if failing.refused != nil { #expect(lines.contains { $0.hasSuffix("HTTP 418") }, "the log does not name the status: \(lines)") }
    }
}
#endif
