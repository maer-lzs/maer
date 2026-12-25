// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import Security
import Synchronization
import Testing
@testable import Maer

/// Measures what happens to a feed whose https address answers with a
/// redirect to http: whether the app loads it, and which keys of the feed
/// arrive at the http address, readable for everyone on the way. The line
/// `H1MESS` carries the answers. The cases require that the first request
/// carried every key, and that neither the sign-in nor a header the device
/// keeps for the server comes down to http; whether the feed loads, and
/// whether a key inside the address or a cookie arrives, is only said.
@MainActor
struct FeedRedirectToHTTPMeasureTests {
    static let feed = Data("""
    <rss version="2.0"><channel><title>Show</title><item><title>One</title><guid>g-1</guid>
    <enclosure url="https://audio.example.test/1.mp3" type="audio/mpeg" length="1"/></item></channel></rss>
    """.utf8)

    @Test("Measurement: a feed at https that redirects to http: does it load, and what arrives there",
          arguments: ["127.0.0.1", "localhost"])
    func aFeedThatRedirectsToHTTP(name: String) async throws {
        let target = try HeadRecordingHost(body: Self.feed, contentType: "application/rss+xml")
        try await target.start()
        defer { target.stop() }
        let port = target.port
        let cookie = "c-\(UUID().uuidString.lowercased().prefix(8))"
        let origin = try await TLSRedirectHost.start(cookie: "maer-probe=\(cookie)") { "http://\(name):\(port)\($0)" }
        defer { origin.stop() }

        let inAddress = "k-\(UUID().uuidString.lowercased().prefix(8))"
        let address = try #require(URL(string: "https://127.0.0.1:\(origin.port)/feed.xml?token=\(inAddress)"))
        let keys = MemoryHeaderKeys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            _ = ServerHeaders.set([.init(name: GateHeader.name, value: GateHeader.value)],
                                  for: URL(string: "https://127.0.0.1:\(origin.port)")!)
        }
        // As the session of the app, with a cookie store of the case's own and
        // the one certificate of the stand-in trusted.
        let session = URLSession(configuration: .ephemeral, delegate: TrustsOne(certificate: origin.certificate), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let feedKey = PodcastIdentity.feedKey(address.absoluteString)
        let (data, http) = try await PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(feedKey, .value("user\nsecret"))) {
            try await ServerHeaders.$witness.withValue(keys.keys()) {
                let request = try #require(PodcastSubscriptions.feedRequest(address, sendsAccess: true))
                return try await RequestRetryPolicy.fetch(request, session: session, once: true)
            }
        }

        let first = try #require(origin.heads.first, "the https address was not asked")
        try #require(first.contains("\r\nauthorization: basic "), "the control: the first request carries the sign-in")
        try #require(GateHeader.carried(first) == 1, "the control: the first request carries the server's header")
        try #require(first.contains("token=\(inAddress)"), "the control: the first request carries the key in its address")

        let arrived = target.recorded
        let loaded = http?.statusCode == 200 && RSSFeedParser(feedURL: address.absoluteString).parse(data)?.episodes.count == 1
        #expect(!arrived.isEmpty || http?.statusCode == 302, "neither followed nor ended with the redirect")
        let signIn = arrived.contains { $0.contains("\r\nauthorization:") }
        let header = arrived.contains { GateHeader.carried($0) > 0 }
        print("H1MESS feed https to http name=\(name) asked=\(arrived.count) loaded=\(loaded) signIn=\(signIn) serverHeader=\(header)"
              + " keyInAddress=\(arrived.contains { $0.contains(inAddress) }) cookie=\(arrived.contains { $0.contains(cookie) })")
        #expect(!signIn, "the sign-in of the feed went from https down to http")
        #expect(!header, "a header kept for the server went from https down to http")
    }

    /// One port cannot answer both schemes, so the drop on one and the same
    /// server is asked of the guard every feed request is sent with.
    @Test("a redirect of one server from https to http leaves the sign-in and the server's header behind")
    func aDropOfTheSchemeAlone() async throws {
        let start = try #require(URL(string: "https://feeds.example.test/private.xml"))
        let below = try #require(URL(string: "http://feeds.example.test/private.xml"))
        let keys = MemoryHeaderKeys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            _ = ServerHeaders.set([.init(name: GateHeader.name, value: GateHeader.value)], for: start.deletingLastPathComponent())
        }
        let redirects = ServerHeaders.$witness.withValue(keys.keys()) { RedirectGuard.following() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var first = URLRequest(url: start)
        first.setValue("Basic dTpw", forHTTPHeaderField: "Authorization")
        first.setValue(GateHeader.value, forHTTPHeaderField: GateHeader.name)
        var next = first
        next.url = below
        let response = try #require(HTTPURLResponse(url: start, statusCode: 302, httpVersion: nil, headerFields: ["Location": below.absoluteString]))
        let task = session.dataTask(with: first)
        let sent: URLRequest? = await withCheckedContinuation { done in
            redirects.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: next) { done.resume(returning: $0) }
        }
        print("H1MESS guard https to http followed=\(sent != nil)")
        #expect(sent?.value(forHTTPHeaderField: "Authorization") == nil, "the sign-in went from https down to http")
        #expect(sent?.value(forHTTPHeaderField: GateHeader.name) == nil, "a header kept for the server went from https down to http")
    }

    /// Trusts exactly the one certificate, and nothing else.
    fileprivate nonisolated final class TrustsOne: NSObject, URLSessionDelegate, Sendable {
        private let certificate: Data
        init(certificate: Data) { self.certificate = certificate }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard let trust = challenge.protectionSpace.serverTrust,
                  let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
                  SecCertificateCopyData(leaf) as Data == certificate
            else { return completionHandler(.cancelAuthenticationChallenge, nil) }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }
}

/// A feed with access never follows its server from https down to http: a key
/// in its address, or the fact that this person reads it, would lie open on
/// the way. An open feed goes on as before.
@MainActor
@Suite(.ownStores)
struct FeedStaysEncryptedTests {
    /// What the feed carries.
    enum Access: CaseIterable, Sendable { case none, signIn, keyInAddress, segmentInAddress }

    private static func path(_ access: Access) -> String {
        switch access {
        case .none, .signIn: "/feed.xml"
        case .keyInAddress: "/feed.xml?token=k-1234"
        case .segmentInAddress: "/private/k-1234/feed.xml"
        }
    }

    @Test("a feed with access is not followed from https to http, an open one is", arguments: Access.allCases)
    func whatFollowsDown(_ access: Access) async throws {
        let target = try HeadRecordingHost(body: FeedRedirectToHTTPMeasureTests.feed, contentType: "application/rss+xml")
        try await target.start()
        defer { target.stop() }
        let port = target.port
        let origin = try await TLSRedirectHost.start(cookie: "a=b") { "http://127.0.0.1:\(port)\($0)" }
        defer { origin.stop() }
        let address = try #require(URL(string: "https://127.0.0.1:\(origin.port)\(Self.path(access))"))
        if access == .signIn {
            try #require(PodcastFeedAuth.set(feedKey: PodcastIdentity.feedKey(address.absoluteString), user: "anna", password: "geheim"))
        }
        let session = URLSession(configuration: .ephemeral,
                                 delegate: FeedRedirectToHTTPMeasureTests.TrustsOne(certificate: origin.certificate), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let outcome = await PodcastSubscriptions.fetchOutcome(feedURL: address, patience: .bulk) {
            try await RequestRetryPolicy.fetch($0, session: session, redirects: $1, once: $2, carriesServerHeaders: $3)
        }
        try #require(!origin.heads.isEmpty, "the precondition: the https address was asked")
        switch (access, outcome) {
        case (.none, .show(let show)):
            #expect(show.episodes.count == 1)
        case (.none, _):
            Issue.record("an open feed was not followed: \(outcome)")
        case (_, .leadsToHTTP):
            break
        default:
            Issue.record("a feed with access went on without encryption: \(outcome)")
        }
        #expect(target.recorded.isEmpty == (access != .none), "what arrived at the http address")
    }

    /// Where the guard of a feed goes on to from `start`.
    private func followed(from start: String, over response: String? = nil, to target: String, hasAccess: Bool) async throws -> Bool {
        let begin = try #require(URL(string: start)), answers = try #require(URL(string: response ?? start))
        let next = try #require(URL(string: target))
        let redirects = RedirectGuard.feed(begin, hasAccess: hasAccess)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let answer = try #require(HTTPURLResponse(url: answers, statusCode: 302, httpVersion: nil, headerFields: ["Location": target]))
        let sent: URLRequest? = await withCheckedContinuation { done in
            redirects.urlSession(session, task: session.dataTask(with: URLRequest(url: begin)), willPerformHTTPRedirection: answer,
                                 newRequest: URLRequest(url: next)) { done.resume(returning: $0) }
        }
        return sent != nil
    }

    @Test("a feed with access goes on over https, also to another host, and not over http in between")
    func theWayOverHTTPS() async throws {
        let feed = "https://feeds.example.test/private/k/feed.xml"
        #expect(try await followed(from: feed, to: "https://cdn.example.test/feed.xml", hasAccess: true))
        #expect(try await !followed(from: feed, to: "http://feeds.example.test/feed.xml", hasAccess: true))
        #expect(try await !followed(from: feed, over: "https://cdn.example.test/feed.xml", to: "http://cdn.example.test/feed.xml",
                                    hasAccess: true), "the second step went down")
        #expect(try await followed(from: feed, to: "http://feeds.example.test/feed.xml", hasAccess: false))
        #expect(try await followed(from: "http://nas.example.test/private/k/feed.xml", to: "http://nas.example.test/feed.xml",
                                   hasAccess: true), "a feed that began without encryption goes on as before")
    }

    /// A feed stored as http is asked over https. Where the person allowed
    /// its host without encryption, a server that sends it back is followed.
    @Test("a feed whose host the person allowed without encryption is followed back there, and nowhere else")
    func anAllowedHostIsFollowed() async throws {
        CleartextConsent.giveOrigin("http://feeds.example.test/feed.xml")
        let feed = "https://feeds.example.test/feed.xml?token=k"
        #expect(try await followed(from: feed, to: "http://feeds.example.test/feed.xml?token=k", hasAccess: true),
                "a feed that was allowed stands still")
        CleartextConsent.giveOrigin("http://cdn.example.test/feed.xml")
        #expect(try await !followed(from: feed, to: "http://cdn.example.test/feed.xml", hasAccess: true), "another host got the key")
    }

    @Test("the show keeps its episodes and says why it is not refreshed, until the feed answers again")
    func theShowSaysWhy() async throws {
        try await OwnPodcastStore.run { subs in
            let address = "https://feeds.example.test/feed.xml?token=k"
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            _ = await subs.subscribeUnlessOnServer(urlString: address, notesCloud: false, isSingleUserAct: false)
            let show = try #require(subs.shows.first, "the precondition: the feed is followed")
            #expect(!subs.leadsToHTTP(show))
            subs._testFeedFetcher = { _ in .leadsToHTTP }
            await subs.refreshAll()
            #expect(subs.leadsToHTTP(show), "the show does not say why")
            #expect(subs.shows.first?.episodes.count == show.episodes.count, "the episodes went")
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            await subs.refreshAll()
            #expect(!subs.leadsToHTTP(show), "the reason outlived the answer")
        }
    }

    @Test("a feed that is not followed yet for this reason names it")
    func theRowNamesIt() {
        #expect(FeedAdoptionPending.phrase(.withoutEncryption, status: nil) != FeedAdoptionPending.phrase(.unreachable, status: nil))
    }
}

/// A host on the loopback that speaks TLS and answers every request with a
/// redirect and a cookie without `Secure`.
private nonisolated final class TLSRedirectHost: Sendable {
    let certificate: Data
    let port: UInt16
    private let listener: NWListener
    private let taken: OpenConnections
    private let seen: Heads

    /// The heads of the requests, lowercased, in their order.
    final class Heads: Sendable {
        private let all = Mutex<[String]>([])
        var values: [String] { all.withLock { $0 } }
        func add(_ head: String) { all.withLock { $0.append(head.lowercased()) } }
    }

    var heads: [String] { seen.values }

    private init(listener: NWListener, taken: OpenConnections, certificate: Data, port: UInt16, seen: Heads) {
        self.listener = listener
        self.taken = taken
        self.certificate = certificate
        self.port = port
        self.seen = seen
    }

    func stop() {
        listener.cancel()
        taken.end()
    }

    static func start(cookie: String, to location: @escaping @Sendable (_ target: String) -> String) async throws -> TLSRedirectHost {
        let (identity, certificate) = try stored()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try #require(sec_identity_create(identity)))
        let listener = try LoopbackListener.make(NWParameters(tls: tls))
        let seen = Heads()
        let taken = OpenConnections()
        listener.newConnectionHandler = { connection in
            taken.hold(connection)
            connection.start(queue: .global())
            answer(connection, Data(), cookie: cookie, location: location, seen: seen)
        }
        let states = AsyncStream<NWListener.State> { states in
            listener.stateUpdateHandler = { states.yield($0) }
            listener.start(queue: .global())
        }
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        return TLSRedirectHost(listener: listener, taken: taken, certificate: certificate, port: try #require(listener.port).rawValue, seen: seen)
    }

    private static func answer(_ connection: NWConnection, _ before: Data, cookie: String,
                               location: @escaping @Sendable (String) -> String, seen: Heads) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, done, error in
            let buffer = before + (data ?? Data())
            guard buffer.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if done || error != nil { connection.cancel() } else {
                    answer(connection, buffer, cookie: cookie, location: location, seen: seen)
                }
                return
            }
            let head = String(decoding: buffer, as: UTF8.self)
            seen.add(head)
            let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let reply = "HTTP/1.1 302 Found\r\nLocation: \(location(target))\r\nSet-Cookie: \(cookie); Path=/\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(reply.utf8), contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in })
        }
    }

    /// The identity of the stand-in and the bytes of its certificate.
    private static func stored() throws -> (SecIdentity, Data) {
        let bytes = try #require(Data(base64Encoded: loopbackOnly, options: .ignoreUnknownCharacters))
        var items: CFArray?
        let status = SecPKCS12Import(bytes as CFData, [kSecImportExportPassphrase as String: "loopback"] as CFDictionary, &items)
        try #require(status == errSecSuccess, "the identity of the stand-in did not read: \(status)")
        let entry = try #require((items as? [[String: Any]])?.first)
        let held = try #require(entry[kSecImportItemIdentity as String])
        // The import names this entry an identity; a CoreFoundation type has no checked cast.
        let identity = held as! SecIdentity
        var certificate: SecCertificate?
        try #require(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
        return (identity, SecCertificateCopyData(try #require(certificate)) as Data)
    }

    /// A certificate for 127.0.0.1 and localhost, signed by itself, with its
    /// key. It protects nothing: no app and no system trusts it.
    private static let loopbackOnly = """
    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
    tUBMJXKqL3wCAggA
    """
}
#endif
