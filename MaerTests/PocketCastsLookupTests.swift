// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The asking round: every state without a handle is asked for
/// once, within the budget, one request after the other; 404 is a clean
/// "not known" and the round goes on; a refusal (429, 5xx), another
/// status, an unreachable host or an unknown shape ends the round with
/// its name, and the import runs on without it.
struct PocketCastsLookupTests {
    private func answer(_ uuid: String, title: String? = "T", url: String? = "https://cdn.example.invalid/x.mp3") -> Data {
        var row: [String: Any] = ["uuid": uuid]
        if let title { row["title"] = title }
        if let url { row["url"] = url }
        return try! JSONSerialization.data(withJSONObject: row)
    }

    @Test("each missing episode once, within the cap, in order; 404 carries on")
    func asksEachOnceWithinBudget() async {
        var seen: [String] = []
        let round = await PocketCastsClient.lookupRound(uuids: ["a", "b", "c", "d"], budget: 3) { uuid in
            seen.append(uuid)
            if uuid == "b" { return (Data(), 404) }
            return (answer(uuid, url: uuid == "c" ? nil : "https://cdn.example.invalid/\(uuid).mp3"), 200)
        }
        #expect(seen == ["a", "b", "c"], "the budget of three leaves d unasked")
        #expect(round.asked == 3)
        #expect(round.answered == 2)
        #expect(round.titled == 2)
        #expect(round.addressed == 1)
        #expect(round.status == "ok")
        #expect(round.details.map(\.uuid) == ["a", "c"])
    }

    @Test("429 or 5xx ends the round with the status, what was asked stays counted")
    func refusalEndsTheRound() async {
        var seen: [String] = []
        let throttled = await PocketCastsClient.lookupRound(uuids: ["a", "b", "c"], budget: 300) { uuid in
            seen.append(uuid)
            return uuid == "b" ? (Data(), 429) : (answer(uuid), 200)
        }
        #expect(seen == ["a", "b"])
        #expect(throttled.asked == 2 && throttled.answered == 1)
        #expect(throttled.status == "429")
        let down = await PocketCastsClient.lookupRound(uuids: ["a"], budget: 300) { _ in (Data(), 503) }
        #expect(down.status == "503" && down.answered == 0)
        let forbidden = await PocketCastsClient.lookupRound(uuids: ["a", "b"], budget: 300) { _ in (Data(), 403) }
        #expect(forbidden.status == "403" && forbidden.asked == 1)
    }

    @Test("unknown form and unreachable host end the round, nothing is guessed")
    func unknownShapeAndUnreachableEndTheRound() async {
        let shape = await PocketCastsClient.lookupRound(uuids: ["a", "b"], budget: 300) { _ in
            (Data("{\"result\":\"something else\"}".utf8), 200)
        }
        #expect(shape.status == "decode" && shape.asked == 1 && shape.details.isEmpty)
        struct Down: Error {}
        let unreachable = await PocketCastsClient.lookupRound(uuids: ["a", "b"], budget: 300) { _ in throw Down() }
        #expect(unreachable.status == "unreachable" && unreachable.asked == 1)
        let none = await PocketCastsClient.lookupRound(uuids: [], budget: 300) { _ in (Data(), 200) }
        #expect(none == PocketCastsClient.LookupOutcome())
        let spent = await PocketCastsClient.lookupRound(uuids: ["a"], budget: 0) { _ in (Data(), 200) }
        #expect(spent.asked == 0)
    }

    @Test("one import asks for three hundred episodes by themselves, over all its shows together")
    func capIsThreeHundred() async throws {
        func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
        var lookups = 0
        let library = try await PocketCastsClient.readLibrary(token: "t", wire: { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let uuid = body?["uuid"] as? String ?? ""
            switch request.url?.path ?? "" {
            case "/user/podcast/list":
                return (json(["podcasts": [["uuid": "p1", "title": "One"], ["uuid": "p2", "title": "Two"]]]), 200)
            case "/import/export_feed_urls":
                return (json(["result": ["p1": "https://one.example.invalid/feed", "p2": "https://two.example.invalid/feed"]]), 200)
            case "/user/podcast/episodes":
                let states: [[String: Any]] = (0..<200).map { ["uuid": "\(uuid)-\($0)", "playingStatus": 3, "playedUpTo": 1800, "duration": 1800] }
                return (json(["episodes": states]), 200)
            case "/user/episode":
                lookups += 1
                return (answer(uuid), 200)
            default:
                return (json(["podcast": ["title": "", "episodes": [[String: Any]]()]]), 200)
            }
        })
        #expect(lookups == 300)
        #expect(library.lookupAsked == 300 && library.lookupAnswered == 300)
    }

    /// The sentence the person reads about a library Pocket Casts refused.
    private func sentence(at refused: String, status: Int) async -> String? {
        do {
            _ = try await PocketCastsClient.readLibrary(email: "a@example.org", password: "pc-value-7", sending: { request, _ in
                let path = request.url?.path ?? ""
                let answer = path == "/user/login" ? #"{"token": "t"}"# : #"{"podcasts": [{"uuid": "p1", "title": "One"}]}"#
                let response = request.url.flatMap {
                    HTTPURLResponse(url: $0, statusCode: path == refused ? status : 200, httpVersion: nil, headerFields: nil)
                }
                return (Data(answer.utf8), response)
            })
            return nil
        } catch {
            return ErrorSentence.of(error)
        }
    }

    @Test("a service that is busy or down is not reachable; it did not change its interface",
          arguments: ["/user/login", "/user/podcast/list", "/import/export_feed_urls"], [429, 500, 503])
    func aBusyServiceDidNotChange(at refused: String, status: Int) async {
        #expect(await sentence(at: refused, status: status) == ErrorSentence.of(PocketCastsError.unreachable))
    }

    @Test("a redirect of the sign-in and a status nobody expects are a changed interface",
          arguments: ["/user/login", "/user/podcast/list"], [302, 404])
    func anUnknownAnswerIsAChange(at refused: String, status: Int) async {
        #expect(await sentence(at: refused, status: status) == ErrorSentence.of(PocketCastsError.changed("x")))
    }

    @Test("one show whose states or cache fail costs only that show; the import goes on with the others")
    func oneFailedShowCostsOnlyItself() async throws {
        func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
        func asked(_ request: URLRequest) -> String {
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            return body?["uuid"] as? String ?? ""
        }
        let state: [String: Any] = ["uuid": "e1", "playingStatus": 3, "playedUpTo": 1800, "duration": 1800]
        let library = try await PocketCastsClient.readLibrary(token: "t", wire: { request in
            let path = request.url?.path ?? ""
            switch path {
            case "/user/podcast/list":
                return (json(["podcasts": [["uuid": "p1", "title": "One"], ["uuid": "p2", "title": "Two"], ["uuid": "p3", "title": "Three"]]]), 200)
            case "/import/export_feed_urls":
                return (json(["result": ["p1": "https://one.example.invalid/feed", "p2": "https://two.example.invalid/feed",
                                         "p3": "https://three.example.invalid/feed"]]), 200)
            case "/user/podcast/episodes":
                if asked(request) == "p2" { return (Data(), 500) }
                return (json(["episodes": [state]]), 200)
            case "/podcast/full/p3":
                throw PocketCastsError.unreachable
            default:
                return (json(["podcast": ["title": "One", "episodes": [["uuid": "e1", "title": "E", "url": "https://one.example.invalid/e1.mp3"]]]]), 200)
            }
        })
        #expect(library.feedURLs.count == 3, "every show still subscribes")
        #expect(library.states.contains { $0.feedURL == "https://one.example.invalid/feed" }, "the first show's state arrived")
        #expect(library.states.contains { $0.feedURL == "https://three.example.invalid/feed" },
                "a show whose cache failed keeps its states, unmatched by title")
    }
}
#endif
