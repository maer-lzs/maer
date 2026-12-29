// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A press on the Pinchflat form belongs to what stood in the fields when it
/// was pressed. In every case the fields say something else from the moment
/// the server was asked.
@MainActor
struct PinchflatConnectTests {
    nonisolated private static let list = #"<opml version="2.0"><body><outline type="rss" text="Channel" xmlUrl="https://tube.example/sources/1/feed.xml"/></body></opml>"#
    private static let elsewhere = "https://never-asked.example"

    /// The fields: `asked` until the server was asked, `later` from then on.
    private static func fields(_ asked: PinchflatConnect.Form, then later: PinchflatConnect.Form,
                               at server: LoopbackServer) -> () -> PinchflatConnect.Form {
        { server.requests.isEmpty ? asked : later }
    }

    private static func known() -> [String] {
        KnownServers.all().filter { $0.service == .pinchflat }.map(\.url)
    }

    @Test("the access and the address the server confirmed are kept, not what was typed while it answered",
          .ownStores, .timeLimit(.minutes(1)))
    func whatTheServerConfirmedIsKept() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        defer { server.stop() }
        let url = server.url()
        let host = try #require(url.host)
        var stored = 0
        let outcome = await PinchflatConnect.run(
            Self.fields(.init(address: url.absoluteString, token: "token", user: "anna", password: "confirmed"),
                        then: .init(address: Self.elsewhere, token: "other", user: "berta", password: "typed later"), at: server),
            signingInAt: url, stored: { _ in stored += 1 })
        guard case .connected = outcome else {
            Issue.record("the sign-in did not pass: \(outcome)")
            return
        }
        #expect(stored == 1)
        #expect(PinchflatClient.serverURL == url)
        #expect(PinchflatClient.routeToken(host: host) == "token")
        let login = try #require(PinchflatClient.credentials(host: host))
        #expect(login.user == "anna" && login.password == "confirmed", "a password no server confirmed is stored")
        #expect(Self.known() == [url.absoluteString], "an address nobody asked is remembered: \(Self.known())")
    }

    @Test("a refresh of the channels belongs to the server that is set up, whatever the field says",
          .ownStores, .timeLimit(.minutes(1)))
    func aRefreshIsAboutTheServerSetUp() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        let url = server.url()
        PinchflatClient.setServer(url: url, routeToken: "token", user: nil, password: nil)
        let typed = PinchflatConnect.Form(address: Self.elsewhere)
        AppStorageKeys.set(false, for: AppStorageKeys.pinchflatEnabled)
        _ = await PinchflatConnect.run({ typed }, signingInAt: nil)
        #expect(!Self.known().contains(Self.elsewhere), "the address in the field was never asked and is remembered")

        AppStorageKeys.set(true, for: AppStorageKeys.pinchflatEnabled)
        try #require(AppStorageKeys.pinchflatActive, "the precondition: the source is on")
        let outcome = await PinchflatConnect.run({ typed }, signingInAt: nil)
        try #require(!server.requests.isEmpty, "the precondition: the server was asked")
        guard case .failed(_, let address) = outcome else {
            Issue.record("a refused refresh passed: \(outcome)")
            return
        }
        #expect(address == url.absoluteString, "the sentence is about an address nobody asked")
    }

    @Test("a refused sign-in stores nothing and names the address it asked", .ownStores, .timeLimit(.minutes(1)))
    func aRefusedSignInNamesItsAddress() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        let url = server.url()
        var stored = 0
        let outcome = await PinchflatConnect.run(
            Self.fields(.init(address: url.absoluteString, token: "token"), then: .init(address: Self.elsewhere), at: server),
            signingInAt: url, stored: { _ in stored += 1 })
        guard case .failed(let error, let address) = outcome, case PinchflatClient.FetchError.unauthorized = error else {
            Issue.record("not the server's no: \(outcome)")
            return
        }
        #expect(address == url.absoluteString, "the sentence is about an address nobody asked")
        #expect(stored == 0 && PinchflatClient.serverURL == nil && Self.known().isEmpty)
    }

    // MARK: - The kept access belongs to its server

    private static let kept = (token: "kept-token", user: "anna", password: "kept-word")

    /// Whether anything of the kept access reached this server.
    private static func reached(_ server: LoopbackServer) -> Bool {
        let login = Data("\(kept.user):\(kept.password)".utf8).base64EncodedString()
        let word = Data("berta:\(kept.password)".utf8).base64EncodedString()
        return server.requests.contains { request in
            request.target.contains(kept.token) || [login, word].contains { request.header("Authorization") == "Basic \($0)" }
        }
    }

    private func store(_ url: URL) throws {
        try #require(PinchflatClient.setServer(url: url, routeToken: Self.kept.token, user: Self.kept.user, password: Self.kept.password))
    }

    private func signIn(at url: URL, token: String = "", user: String = "", password: String = "") async throws -> Bool {
        try await PinchflatClient.signIn(url: url, typedToken: token, typedUser: user, password: password)
    }

    @Test("another port of the same host is another server: nothing kept goes there, and once it answered the kept access is gone, also for the way back",
          .ownStores, .timeLimit(.minutes(1)), arguments: ["", "berta"])
    func anotherPortGetsNothingKept(typedUser: String) async throws {
        let old = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        let new = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        defer { old.stop(); new.stop() }
        try store(old.url())
        #expect(try await signIn(at: new.url(), user: typedUser))
        try #require(!new.requests.isEmpty, "the precondition: the new server was asked")
        #expect(!Self.reached(new), "the access of one server went to another")
        #expect(PinchflatClient.serverURL == new.url())
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == nil, "the token of the former server is kept for the new one")
        #expect(PinchflatClient.credentials(host: "127.0.0.1")?.password != Self.kept.password, "the login of the former server is kept for the new one")
        #expect(try await signIn(at: old.url()))
        try #require(!old.requests.isEmpty, "the precondition: the former server was asked again")
        #expect(!Self.reached(old), "an old access came back with the old address")
    }

    @Test("the same server no longer encrypted gets only what is typed now", .ownStores, .timeLimit(.minutes(1)), arguments: [false, true])
    func withoutEncryptionOnlyWhatIsTyped(typed: Bool) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        defer { server.stop() }
        try store(try #require(URL(string: "https://127.0.0.1:\(server.port)")))
        #expect(try await signIn(at: server.url(), token: typed ? "new-token" : ""))
        try #require(!server.requests.isEmpty, "the precondition: the server was asked")
        #expect(!Self.reached(server), "an access given under https went in the open")
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == (typed ? "new-token" : nil))
        #expect(PinchflatClient.credentials(host: "127.0.0.1") == nil)
    }

    @Test("the same server gets what is kept as before, also with a closing slash; the way up to https keeps it", .ownStores, .timeLimit(.minutes(1)))
    func theSameServerKeepsIt() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        defer { server.stop() }
        try store(server.url())
        #expect(try await signIn(at: server.url("/")))
        #expect(Self.reached(server), "an empty field no longer means the kept access")
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == Self.kept.token)
        #expect(PinchflatClient.setServer(url: try #require(URL(string: "https://127.0.0.1:\(server.port)")), routeToken: nil, user: nil, password: nil))
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == Self.kept.token && PinchflatClient.credentials(host: "127.0.0.1") != nil)
    }

    @Test("a new server that does not take the sign-in changes nothing: the address and the access of the former one stay",
          .ownStores, .timeLimit(.minutes(1)))
    func aRefusalKeepsTheFormerServer() async throws {
        let old = try await LoopbackServer.start { _ in .answer(.json(Self.list)) }
        let new = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { old.stop(); new.stop() }
        try store(old.url())
        await #expect(throws: PinchflatClient.FetchError.self) { _ = try await signIn(at: new.url()) }
        #expect(!Self.reached(new), "the access of one server went to another")
        #expect(PinchflatClient.serverURL == old.url())
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == Self.kept.token)
        #expect(PinchflatClient.credentials(host: "127.0.0.1")?.password == Self.kept.password)
    }

    @Test("a server at home that iOS keeps the app from is said as such, another silence as before")
    func theRefusedLocalNetworkIsSaid() async {
        func said(_ answer: AccessGuard.Answer) async -> String {
            await PinchflatConnect.sentence(for: PinchflatClient.FetchError.unreachable, address: "http://192.168.1.5:8945",
                                            ask: { _ in answer })
        }
        #expect(await said(.localNetworkRefused) == LocalNetworkAccess.sentence)
        #expect(await said(.nothing) == String(localized: "Server not reachable right now. Try again in your home network."))
    }

    @Test("an address refused for its plain connection is not asked again for the sentence")
    func aPlainAddressIsNotAsked() async {
        let sentence = await PinchflatConnect.sentence(for: CleartextRefusal(host: "tube.example"), address: "http://tube.example",
                                                       ask: { _ in .guardAhead })
        #expect(sentence == String(localized: "Server not reachable right now. Try again in your home network."))
    }
}
#endif
