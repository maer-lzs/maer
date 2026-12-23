// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// A service that turns a request away without deciding about it: 503 with
/// `Retry-After` while it has no room, and 408 or 429 from what stands in
/// front of it. The documents of the app stay in its queue and go out with
/// the next round, and a sign-in says that the service answered with an
/// error. Driven through the door, the tunnel and a real Noise responder.
@MainActor
@Suite(.ownStores)
struct MaerSyncBusyServiceTests {
    /// Where the answer comes from: around the sealed request, as the service
    /// answers before it opened it, or sealed inside the session.
    nonisolated enum Place: String, CaseIterable, Sendable { case around, inside }

    /// The documents a service holds, and the status it turns writes away with.
    nonisolated final class FarSide: Sendable {
        struct Held: Sendable {
            var body: Data
            var version: Int
        }
        struct State: Sendable {
            var documents: [String: Held] = [:]
            var turnsAway: (status: Int, place: Place)?
            /// The targets of the writes turned away inside the session.
            var refusedTargets: Set<String> = []
            /// How many sealed requests were turned away unopened.
            var refusedAround = 0
        }
        let state = Mutex(State())

        static let reason = Data(#"{"reason": "this service is busy; ask again shortly"}"#.utf8)

        var documents: [String: Held] { state.withLock { $0.documents } }
        var refusedTargets: Set<String> { state.withLock { $0.refusedTargets } }
        var refusedAround: Int { state.withLock { $0.refusedAround } }

        func turnAway(with status: Int, _ place: Place) { state.withLock { $0.turnsAway = (status, place) } }
        func takeAgain() { state.withLock { $0.turnsAway = nil } }

        /// The status for a sealed request that is not opened; nil lets it through.
        func statusAround() -> Int? {
            state.withLock { state in
                guard let away = state.turnsAway, away.place == .around else { return nil }
                state.refusedAround += 1
                return away.status
            }
        }

        func answer(_ method: String, _ target: String, _ body: Data) -> (Int, [String: String], Data) {
            state.withLock { state in
                if method == "PUT" {
                    if let away = state.turnsAway, away.place == .inside {
                        state.refusedTargets.insert(target)
                        return (away.status, ["retry-after": "5"], Self.reason)
                    }
                    let version = (state.documents[target]?.version ?? 0) + 1
                    state.documents[target] = Held(body: body, version: version)
                    return (200, ["etag": String(version)], Data())
                }
                if target.hasPrefix("/v1/docs/") { return (200, [:], Data(#"{"documents": []}"#.utf8)) }
                guard let held = state.documents[target] else { return (404, [:], Data()) }
                return (200, ["etag": String(held.version), "x-maer-format": "1"], held.body)
            }
        }
    }

    private nonisolated static func busy(_ url: URL, status: Int = 503) -> (Data, HTTPURLResponse?) {
        (FarSide.reason, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                         headerFields: ["Retry-After": "5", "Content-Type": "application/json"]))
    }

    /// The door of the app on a service with this far side.
    private func door(_ far: FarSide) async -> MaerSyncHTTP {
        let service = MaerSyncTunnelTests.FakeService()
        await service.set { method, target, body in far.answer(method, target, body) }
        let wire: MaerSyncWire = { request in
            if request.value(forHTTPHeaderField: "X-Maer-Session") != nil, let url = request.url, let status = far.statusAround() {
                return Self.busy(url, status: status)
            }
            return try await service.answer(request)
        }
        return MaerSyncHTTP(tunnels: MaerSyncTunnels(wire: wire), wire: wire)
    }

    private func session(_ door: MaerSyncHTTP, at base: URL, defaults: UserDefaults) -> MaerSyncSession {
        let access = MaerSyncAccess(baseURL: base, token: "a-token")
        return MaerSyncSession(transport: door, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { access },
                               deviceId: { "dev-a" }, defaults: defaults)
    }

    private func address() -> URL { URL(string: "https://\(UUID().uuidString.lowercased()).test")! }

    private static let stands = "/v1/doc/stands"
    private static let playlists = "/v1/doc/playlists"
    private static let choices = "/v1/doc/choices"
    private static func own(_ kind: String) -> String { "/v1/doc/\(kind)?scope=dev-a" }

    // MARK: - The documents

    @Test("a document the service turned away with 503, 408 or 429 waits and goes out with the next round, every kind of it",
          arguments: [503, 408, 429], Place.allCases)
    func whatWasTurnedAwayGoesOutWithTheNextRound(status: Int, place: Place) async throws {
        let far = FarSide()
        let session = session(await door(far), at: address(), defaults: try #require(OwnStores.current).defaults)
        let claim = PlaybackClaim(deviceId: "dev-a", itemId: "rss:a:1", t: 1_000)
        let lists = Data(#"{"lists": {}, "tombstones": {"l": 1}}"#.utf8)
        let chosen = Data(#"{"k": {"t": 1}}"#.utf8)
        let pot = Data(#"{"days": {}}"#.utf8)
        let sealed = Data("sealed".utf8)

        far.turnAway(with: status, place)
        session.enqueue(upserts: ["rss:a:1": [12, 1_000]], removing: [], by: "witness")
        session.writePlaylists(lists, by: "witness")
        session.writeChoices(chosen, by: "witness")
        session.writeClaim(claim, by: "witness")
        session.writeStats(pot, deviceId: "dev-a", by: "witness")
        session.writeFeedAuth(sealed, deviceId: "dev-a", by: "witness")
        await session.refresh(by: "witness")

        let every = [Self.stands, Self.playlists, Self.choices, Self.own("claim"), Self.own("stats"), Self.own("feedauth")]
        #expect(far.documents.isEmpty, "the precondition: the service took nothing")
        switch place {
        case .inside: #expect(far.refusedTargets == Set(every), "the precondition: every kind was sent and turned away")
        case .around: #expect(far.refusedAround >= every.count, "the precondition: the requests were turned away unopened")
        }
        #expect(!session.halted, "a busy service stops no round")
        #expect(session.lastRefusal == nil, "nothing was decided about the documents, so nothing was refused")

        far.takeAgain()
        await session.refresh(by: "witness")
        #expect(Set(far.documents.keys) == Set(every), "a document turned away once never went out")
        #expect(far.documents.values.allSatisfy { $0.version == 1 }, "each went out once")
        #expect(try MaerSyncStandsWire.decode(try #require(far.documents[Self.stands]).body) == ["rss:a:1": [12, 1_000]])
        #expect(far.documents[Self.playlists]?.body == lists)
        #expect(far.documents[Self.choices]?.body == chosen)
        #expect(MaerSyncClaimWire.decode(try #require(far.documents[Self.own("claim")]).body) == claim)
        #expect(far.documents[Self.own("stats")]?.body == pot)
        #expect(far.documents[Self.own("feedauth")]?.body == sealed)
    }

    @Test("the stands with a removal, the playlists and the choices turned away with 503 go out after a restart of the app")
    func whatWasTurnedAwaySurvivesARestart() async throws {
        let far = FarSide()
        let base = address()
        let defaults = try #require(OwnStores.current).defaults
        // One service for both starts: it keeps its key.
        let service = await door(far)
        let first = session(service, at: base, defaults: defaults)
        first.enqueue(upserts: ["rss:a:1": [12, 1_000], "rss:a:2": [30, 1_000]], removing: [], by: "witness")
        await first.refresh(by: "witness")
        try #require(try MaerSyncStandsWire.decode(try #require(far.documents[Self.stands]).body).count == 2)

        far.turnAway(with: 503, .inside)
        let lists = Data(#"{"lists": {}, "tombstones": {"l": 1}}"#.utf8)
        let chosen = Data(#"{"k": {"t": 1}}"#.utf8)
        first.enqueue(upserts: ["rss:a:2": [60, 2_000]], removing: ["rss:a:1"], by: "witness")
        first.writePlaylists(lists, by: "witness")
        first.writeChoices(chosen, by: "witness")
        await first.refresh(by: "witness")
        try #require(far.refusedTargets.isSuperset(of: [Self.stands, Self.playlists, Self.choices]))

        far.takeAgain()
        let second = session(service, at: base, defaults: defaults)
        await second.refresh(by: "witness")
        #expect(try MaerSyncStandsWire.decode(try #require(far.documents[Self.stands]).body) == ["rss:a:2": [60, 2_000]])
        #expect(far.documents[Self.playlists]?.body == lists)
        #expect(far.documents[Self.choices]?.body == chosen)
    }

    // MARK: - The sign-in

    /// The questions of a sign-in, in their order.
    nonisolated enum Question: String, CaseIterable, Sendable { case key, handshake, sealed, salt, token }

    /// One question of the sign-in is answered with 503 until it is let go.
    private nonisolated final class BusyAt: Sendable {
        private let question: Mutex<Question?>
        init(_ question: Question) { self.question = Mutex(question) }
        func isBusy(_ asked: Question) -> Bool { question.withLock { $0 == asked } }
        func letGo() { question.withLock { $0 = nil } }
    }

    @Test("a sign-in answered with 503 on any of its questions says that the service answered with an error, and the next press signs in",
          arguments: Question.allCases)
    func aBusyServiceAtTheSignIn(question: Question) async throws {
        let base = address()
        let busy = BusyAt(question)
        let service = MaerSyncTunnelTests.FakeService()
        await service.set { _, target, _ in
            if target.hasPrefix("/v1/salt") {
                if busy.isBusy(.salt) { return (503, ["retry-after": "5"], FarSide.reason) }
                let salt = Data(repeating: 1, count: 16).base64EncodedString()
                return (200, [:], Data(#"{"salt": "\#(salt)", "kdf": "pbkdf2-hmac-sha256", "rounds": 600000, "form": "proof"}"#.utf8))
            }
            if busy.isBusy(.token) { return (503, ["retry-after": "5"], FarSide.reason) }
            return (200, [:], Data(#"{"token": "t-1"}"#.utf8))
        }
        let wire: MaerSyncWire = { request in
            guard let url = request.url else { throw URLError(.badURL) }
            let asked: Question = url.path.hasSuffix("/v2/key") ? .key
                : request.value(forHTTPHeaderField: "X-Maer-Session") == nil ? .handshake : .sealed
            if busy.isBusy(asked) { return Self.busy(url) }
            return try await service.answer(request)
        }
        let door = MaerSyncHTTP(tunnels: MaerSyncTunnels(wire: wire), wire: wire)
        func signIn() async -> MaerSyncSignIn.Outcome {
            await MaerSyncSignIn.perform(address: base.absoluteString, owner: "owner-a", password: "ein langes passwort",
                                         device: "dev-a", transport: door)
        }

        let turnedAway = await signIn()
        #expect(turnedAway == .answeredWithError(status: 503), "\(question.rawValue): \(turnedAway)")
        #expect(MaerSyncSignIn.sentence(answeredWithError: 503)
                == ErrorSentence.with(String(localized: "The service answered with an error."), code: 503))

        busy.letGo()
        #expect(await signIn() == .signedIn(MaerSyncAccess(baseURL: base, token: "t-1"), account: "owner-a"))
    }
}
#endif
