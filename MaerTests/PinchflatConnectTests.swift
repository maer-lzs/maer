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
