// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A server that redirects to another host: it moved, or a sign-in page
/// stands in front of it. The sign-in stays with the server in both cases,
/// the person reads which one it is, and nothing kept on the device goes.
/// `127.0.0.1` is the server, `localhost` at the same port the other host.
@MainActor
@Suite(.serialized, .ownStores)
struct ForeignRedirectTests {
    nonisolated enum Service: CaseIterable, Sendable { case subsonic, jellyfin, audiobookshelf, gpodder }

    /// Where the server sends every request that reaches it.
    nonisolated enum Way: CaseIterable, Sendable {
        case moved, movedUnderAFolder, authelia, cloudflare, barePage

        func target(of request: LoopbackServer.Request, port: UInt16) -> String {
            let there = "http://localhost:\(port)"
            return switch self {
            case .moved: there + request.target
            case .movedUnderAFolder: there + "/media" + request.target
            case .authelia: there + "/?rd=http%3A%2F%2F127.0.0.1%2F&rm=GET"
            case .cloudflare: there + "/cdn-cgi/access/login/music.example?kid=1&redirect_url=%2F"
            case .barePage: there + "/"
            }
        }
        var isMove: Bool { self == .moved || self == .movedUnderAFolder }
        /// The address to enter at the other host.
        func address(port: UInt16) -> String { "localhost:\(port)" + (self == .movedUnderAFolder ? "/media" : "") }
        func finding(port: UInt16) -> ForeignRedirect { isMove ? .moved(to: address(port: port)) : .signInAhead }
    }

    nonisolated private static func atTheOther(_ request: LoopbackServer.Request) -> Bool {
        request.header("Host")?.hasPrefix("localhost") == true
    }

    /// A server that redirects everything `way`; the other host answers as a
    /// server of another version that refuses and offers the key.
    private static func server(_ way: Way) async throws -> LoopbackServer {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let port = server.port
        server.reply { request in
            guard atTheOther(request) else { return .answer(.redirect(to: way.target(of: request, port: port), status: 307)) }
            return .answer(.json(#"{"subsonic-response":{"status":"failed","version":"1.8.0","type":"other","serverVersion":"9.9","error":{"code":41,"message":"no"},"openSubsonicExtensions":[{"name":"apiKeyAuthentication","versions":[1]}]}}"#,
                                 status: 401))
        }
        return server
    }

    private static func movedSentence(_ port: UInt16, _ way: Way = .moved) -> String {
        String(localized: "Your server redirects to \(way.address(port: port)). If that is your server, enter this address.")
    }
    private static let guardSentence = String(localized: "A sign-in stands in front of the server (Cloudflare Access, for example). Enter what it asks for under Custom Headers.")

    /// One signed-in question to the server; what it failed with.
    private static func ask(_ service: Service, at address: String) async -> (any Error)? {
        do {
            switch service {
            case .subsonic:
                try await #require(SubsonicClient(serverURL: address, username: "anna", password: "secret-7")).ping()
            case .jellyfin:
                _ = try await JellyfinClient(serverURL: address, username: "anna", password: "secret-7", deviceId: "device",
                                             accessToken: "token-7", userId: "u").albums(sortBy: "SortName")
            case .audiobookshelf:
                _ = try await APIClient(baseURL: #require(URL(string: address)), token: "token-7").fetchLibraries()
            case .gpodder:
                _ = try await GPodderClient(config: GPodderConfig(baseURL: #require(URL(string: address)), username: "anna", password: "secret-7",
                                                                  deviceId: "device")).subscriptions()
            }
            return nil
        } catch {
            return error
        }
    }

    // MARK: - The rule

    @Test("moved is a server that hands on path and query as asked; everything else on another host is a sign-in page")
    func theRule() throws {
        func url(_ text: String) throws -> URL { try #require(URL(string: text)) }
        func found(_ asked: String, _ target: String, server: String = "https://example.org") throws -> ForeignRedirect? {
            ForeignRedirect.of(asked: try url(asked), target: try url(target), server: try url(server))
        }
        let ping = "/rest/ping.view?u=anna&t=0a1b&s=salt"
        #expect(try found("https://example.org\(ping)", "https://www.example.org\(ping)") == .moved(to: "www.example.org"))
        #expect(try found("https://example.org\(ping)", "https://new.example:8443\(ping)") == .moved(to: "new.example:8443"), "an address to enter needs its port")
        #expect(try found("https://example.org\(ping)", "https://new.example/music\(ping)") == .moved(to: "new.example/music"), "an address to enter needs its folder")
        #expect(try found("https://example.org/music\(ping)", "https://new.example\(ping)", server: "https://example.org/music/") == .moved(to: "new.example"))
        #expect(try found("https://example.org/music\(ping)", "https://new.example/music\(ping)", server: "https://example.org/music") == .moved(to: "new.example/music"))
        #expect(try found("https://example.org/a/music\(ping)", "https://new.example/music\(ping)", server: "https://example.org/a/music") == .moved(to: "new.example/music"))
        #expect(try found("https://example.org\(ping)", "https://new.example/my%20music\(ping)") == .moved(to: "new.example/my%20music"))
        #expect(try found("https://example.org\(ping)", "https://[2001:db8::1]:4533\(ping)") == .moved(to: "[2001:db8::1]:4533"))
        for page in ["https://auth.example.org/?rd=https%3A%2F%2Fexample.org%2Frest%2Fping.view", "https://auth.example.org/", "https://auth.example.org",
                     "https://team.cloudflareaccess.com/cdn-cgi/access/login/example.org?kid=1&redirect_url=%2Frest%2Fping.view",
                     "https://auth.example.org/rest/ping.view", "https://auth.example.org\(ping)&next=1"] {
            #expect(try found("https://example.org\(ping)", page) == .signInAhead, "\(page)")
        }
        // A request without a path of its own, and the one path a page has too.
        #expect(try found("https://example.org/", "https://auth.example.org/") == .signInAhead)
        #expect(try found("https://example.org/music", "https://auth.example.org/music", server: "https://example.org/music") == .signInAhead)
        #expect(try found("https://example.org/login", "https://auth.example.org/login") == .signInAhead)
        // The host itself, whatever the port and the case.
        #expect(try found("https://example.org\(ping)", "https://EXAMPLE.org:8443\(ping)") == nil)
        #expect(try found("http://example.org\(ping)", "https://example.org\(ping)") == nil)
        #expect(ForeignRedirect.moved(to: "www.example.org").sentence
                == String(localized: "Your server redirects to \("www.example.org"). If that is your server, enter this address."))
    }

    @Test("the address named contains the folder, and entering it is no other server; without the folder it is none either",
          arguments: ["https://old.example", "https://old.example/abs"])
    func theFolderBelongsToTheAddress(old: String) throws {
        let server = try #require(URL(string: old)), asked = server.appending(path: "api/libraries")
        let target = try #require(URL(string: "https://new.example/media/api/libraries"))
        // A server that hands on every path as asked keeps the old folder in it.
        let reached = old.hasSuffix("/abs") ? try #require(URL(string: "https://new.example/media/abs/api/libraries")) : target
        let folder = old.hasSuffix("/abs") ? "/media/abs" : "/media"
        NamedAddress.note(ForeignRedirect.of(asked: asked, target: reached, server: server), server: server)
        #expect(NamedAddress.isNamed("https://new.example\(folder)", for: old), "the address the app named is another server")
        #expect(NamedAddress.isNamed("https://new.example", for: old))
        #expect(!NamedAddress.isNamed("https://new.example/other", for: old))
    }

    // MARK: - The clients

    @Test("a redirect to another host is said as what it is, not as a failed request, and the other host is never asked",
          arguments: Service.allCases, Way.allCases)
    func theClientsSayIt(service: Service, way: Way) async throws {
        let server = try await Self.server(way)
        defer { server.stop() }
        let address = server.url().absoluteString
        let error = try #require(await Self.ask(service, at: address))
        let expected = way.finding(port: server.port)
        #expect((error as? any SaysForeignRedirect)?.foreignRedirect == expected, "\(ErrorSentence.of(error))")
        #expect(ErrorSentence.of(error) == (way.isMove ? Self.movedSentence(server.port, way) : Self.guardSentence))
        #expect(!server.requests.isEmpty && !server.requests.contains(where: Self.atTheOther), "another host was asked")
        #expect(RedirectFindings.shared.finding(at: address) == expected)
        // What waits for the server goes on waiting.
        #expect(SyncQueue.httpStatus(of: error) == nil)
        if [.subsonic, .jellyfin].contains(service) { #expect(HeldPlayRule.fate(of: error) == .waits) }
    }

    @Test("the same host at another port is followed as before")
    func anotherPortGoesOn() async throws {
        let new = try await LoopbackServer.start { _ in .answer(.json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)) }
        defer { new.stop() }
        let port = new.port
        let old = try await LoopbackServer.start { .answer(.redirect(to: "http://127.0.0.1:\(port)\($0.target)")) }
        defer { old.stop() }
        #expect(await Self.ask(.subsonic, at: old.url().absoluteString) == nil)
        #expect(new.requests.first?.query("t") != nil)
        #expect(RedirectFindings.shared.finding(at: old.url().absoluteString) == nil)
    }

    @Test("nothing another host answers changes the way of signing in, the version or the sign-in", arguments: Way.allCases)
    func theOtherHostTeachesNothing(way: Way) async throws {
        let server = try await Self.server(way)
        defer { server.stop() }
        let key = SubsonicClient.serverKey(for: server.url())
        SubsonicClient.persistSignIn(.token, server: key)
        SubsonicClient.persistReportedType("navidrome", server: key)
        // With the key field filled the offer is asked for first.
        let made = SubsonicClient(serverURL: server.url().absoluteString, username: "anna", password: "secret-7", apiKey: "key-7",
                                  keyTransportIsSafe: { _ in true })
        let keyed = try #require(made)
        await #expect(throws: SubsonicClient.SubsonicError.redirected(way.finding(port: server.port))) { try await keyed.ping() }
        #expect(!SubsonicClient.keyOfferKnown(server: key), "another host said whether the server offers the key")
        #expect(SubsonicClient.negotiatedSignIn(server: key) == .token && SubsonicClient.reportedType(server: key) == "navidrome")

        var doubted = false
        let books = APIClient(baseURL: server.url(), token: "token-7")
        books.onUnauthorized = { doubted = true }
        _ = try? await books.fetchLibraries()
        #expect(!doubted, "a 401 of another host raised doubt about the sign-in")
        #expect(await books.probeAuthorization() == .unreachable)
        #expect(!server.requests.contains(where: Self.atTheOther))
    }

    // MARK: - The forms

    @Test("the check of a connection says where the server moved to, and keeps its sentence for a sign-in page",
          arguments: [Service.subsonic, .jellyfin, .gpodder], Way.allCases)
    func theCheckSaysIt(service: Service, way: Way) async throws {
        let server = try await Self.server(way)
        defer { server.stop() }
        let address = server.url().absoluteString, own = OwnDefaults()
        defer { own.remove() }
        let answer = await SourceConnectionTest.run(service: service == .subsonic ? .subsonic : service == .gpodder ? .gpodder : .jellyfin, storedAddress: address,
                                                    fieldAddress: address, defaults: own.defaults) {
            await Self.ask(service, at: address).map(ErrorSentence.of)
        }
        #expect(answer.isError)
        #expect(answer.message == (way.isMove ? Self.movedSentence(server.port, way) : Self.guardSentence))
        #expect(KnownServers.all(defaults: own.defaults).isEmpty)
    }

    @Test("the sign-in at Audiobookshelf says the same, with a password and with a token",
          arguments: [AuthViewModel.LoginMode.password, .token], Way.allCases)
    func theSignInSaysIt(mode: AuthViewModel.LoginMode, way: Way) async throws {
        let server = try await Self.server(way)
        defer { server.stop() }
        let auth = AuthViewModel()
        auth.serverURLString = server.url().absoluteString
        auth.loginMode = mode
        auth.username = "anna"
        auth.password = "secret-7"
        auth.apiToken = "token-7"
        await auth.connect()
        #expect(auth.errorMessage == (way.isMove ? Self.movedSentence(server.port, way) : Self.guardSentence))
        #expect(!auth.isLoggedIn && !server.requests.contains(where: Self.atTheOther), "the password went to another host")
    }

    // MARK: - The ordinary update

    /// Signed in as the version before left it, at a server that redirects
    /// to its new name; the new name signs in whoever comes.
    private static func movedJellyfin(_ user: String) async throws -> LoopbackServer {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let port = server.port
        server.reply { request in
            guard atTheOther(request) else { return .answer(.redirect(to: "http://localhost:\(port)\(request.target)", status: 308)) }
            return .answer(.json(#"{"AccessToken":"token-new","ServerId":"s","User":{"Id":"\#(user)","Name":"anna"}}"#))
        }
        return server
    }

    @Test("after the update a moved server keeps its sign-in and its places, the line names it, and the new address takes them along",
          .ownWidgetFiles)
    func theUpdate() async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let user = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""), title = "jf:album:a"
        let server = try await Self.movedJellyfin(user)
        defer { server.stop() }
        let old = server.url().absoluteString, new = server.url(host: "localhost").absoluteString
        AppStorageKeys.jellyfinEnabledValue = false
        AppStorageKeys.jellyfinServerURLValue = old
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = user
        KeychainStore.save("token-old", forKey: KeychainKey.jellyfinToken)
        KeychainStore.save("secret-7", forKey: KeychainKey.jellyfinPassword)
        ListeningStore.record(title, position: 50, duration: 600, atMs: RestoreAsksFirstTests.ago(20))

        let client = try #require(JellyfinProvider.storedClient())
        for _ in 0..<2 { _ = try? await client.albums(sortBy: "SortName") }
        #expect(RedirectFindings.shared.movedSentences(of: [old, old]) == [Self.movedSentence(server.port)], "said once, however often it is asked")
        #expect(AppStorageKeys.jellyfinServerURLValue == old, "the app moved to the new address by itself")
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinToken) == "token-old")
        #expect(KeychainStore.load(forKey: KeychainKey.jellyfinPassword) == "secret-7")
        #expect(ListeningStore.position(title) == 50)

        JellyfinSourceView.keep(serverURL: new, username: "anna", password: "secret-7", passwordTyped: true)
        _ = try await #require(JellyfinProvider.storedClient()).authenticate()
        await eventually("the place goes on at the new address") { ListeningStore.position(title) == 50 }
        #expect(RedirectFindings.shared.movedSentences(of: [new]).isEmpty)
    }

    @Test("after the update a moved Subsonic server keeps its sign-in, its place and its own headers; at the new address it answers, and the headers and the place go there",
          .ownWidgetFiles)
    func theUpdateAtSubsonic() async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let server = try await Self.server(.moved), title = "sub:album:\(UUID().uuidString)"
        defer { server.stop() }
        let port = server.port
        server.reply { request in
            Self.atTheOther(request) ? .answer(.json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#))
                : .answer(.redirect(to: "http://localhost:\(port)\(request.target)", status: 308))
        }
        let old = server.url().absoluteString, new = server.url(host: "localhost").absoluteString
        let header = ServerHeaderRule.Header(name: "X-Gate", value: "secret-of-the-gate"), keys = CustomHeadersTests.Keys()
        AppStorageKeys.subsonicEnabledValue = false
        AppStorageKeys.subsonicServerURLValue = old
        AppStorageKeys.subsonicUsernameValue = "anna"
        AppStorageKeys.setSubsonicPassword("secret-7")
        ListeningStore.record(title, position: 50, duration: 600, atMs: RestoreAsksFirstTests.ago(20))
        try await ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([header], for: server.url())
            for _ in 0..<2 { try? await #require(SubsonicProvider.storedClient()).ping() }
            #expect(RedirectFindings.shared.movedSentences(of: [old]) == [Self.movedSentence(port)])
            #expect(!server.requests.contains(where: Self.atTheOther), "the sign-in or the headers went to the other host")
            #expect(!server.requests.isEmpty && server.requests.allSatisfy { $0.values("X-Gate") == [header.value] })
            #expect(AppStorageKeys.subsonicServerURLValue == old && AppStorageKeys.subsonicStoredPassword == Secret("secret-7"))
            #expect(ListeningStore.position(title) == 50 && ServerHeaders.stored(for: server.url()) == [header])

            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.addressTyped(new)
            draft.trying(at: new) {
                let kept = SubsonicSourceView.storeAddress(serverURL: new, username: "anna", password: "secret-7", passwordTyped: true).password
                if !kept.isEmpty { AppStorageKeys.setSubsonicPassword(kept) }
                ServerHeaders.finishAttempt(signedIn: true)
            }
            try await #require(SubsonicProvider.storedClient()).ping()
            let there = try #require(server.requests.last)
            #expect(Self.atTheOther(there) && there.query("t") != nil && there.values("X-Gate") == [header.value])
            #expect(RedirectFindings.shared.movedSentences(of: [new]).isEmpty)
        }
        // The person entered the address the app named: it is the same server.
        #expect(ListeningStore.position(title) == 50, "the place stays with the address before")
    }

    @Test("the secret of Quick Connect stays with the server", arguments: Way.allCases)
    func quickConnectStays(way: Way) async throws {
        let server = try await Self.server(way)
        defer { server.stop() }
        let client = try #require(JellyfinProvider.quickConnectClient(address: server.url().absoluteString))
        _ = await client.quickConnectAnswer(secret: Secret("code-7"))
        // bearable, because the case reads what the hosts were asked
        _ = try? await client.signIn(quickConnectSecret: Secret("code-7"))
        #expect(server.requests.first?.query("secret") == "code-7", "the precondition: the look carries it in its address")
        #expect(!server.requests.contains(where: Self.atTheOther), "another host got the secret")
    }

    /// The other host of these cases is reached without encryption at both
    /// ends, so this one asks the rules.
    @Test("a server that redirects to http under its own name is not followed there, and http is no address to enter")
    func theWayDownToHTTP() async throws {
        let server = try #require(URL(string: "https://example.org")), path = "/rest/ping.view?u=anna&t=0a1b&s=salt"
        let asked = try #require(URL(string: "https://example.org\(path)")), down = try #require(URL(string: "http://example.org\(path)"))
        #expect(ForeignRedirect.of(asked: asked, target: down, server: server) == nil)
        #expect(SignInReach.next(from: asked, to: down) == nil)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let response = try #require(HTTPURLResponse(url: asked, statusCode: 308, httpVersion: nil, headerFields: ["Location": down.absoluteString]))
        // One guard as the clients of the music servers and of Audiobookshelf build it, one that follows all.
        for guardian in [RedirectGuard { SignInReach.mayCarry(own: server, target: $0) }, .following()] {
            let next = await withCheckedContinuation { done in
                guardian.urlSession(session, task: session.dataTask(with: asked), willPerformHTTPRedirection: response,
                                    newRequest: URLRequest(url: down)) { done.resume(returning: $0) }
            }
            #expect(next == nil && guardian.refused)
        }
    }

    @Test("the sentence goes once the server answers itself again, and a server that is away has none")
    func theSentenceGoes() async throws {
        let server = try await Self.server(.moved)
        defer { server.stop() }
        let address = server.url().absoluteString
        _ = await Self.ask(.subsonic, at: address)
        #expect(RedirectFindings.shared.movedSentences(of: [address]).count == 1)
        server.reply { _ in .answer(.json(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)) }
        #expect(await Self.ask(.subsonic, at: address) == nil)
        #expect(RedirectFindings.shared.movedSentences(of: [address]).isEmpty)
        #expect(RedirectFindings.shared.movedSentences(of: ["", "https://never-asked.example"]).isEmpty)
    }

    // MARK: - Covers and sound

    nonisolated private static let signedIn = "u=anna&t=0a1b&s=salt&v=1.16.1&c=Maer&f=json"

    @Test("on the way to another host and back the sign-in reaches only the server itself")
    func theWayBack() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let port = server.port
        server.reply { request in
            if Self.atTheOther(request) { return .answer(.redirect(to: "http://127.0.0.1:\(port)/back?\(request.target.split(separator: "?").last ?? "")")) }
            return request.path == "/back" ? .answer(.file(Data("picture".utf8), type: "image/png"))
                : .answer(.redirect(to: "http://localhost:\(port)\(request.target)"))
        }
        let answer = try await HTTP.data(from: server.url("/rest/getCoverArt.view?id=1&\(Self.signedIn)"), lane: .cover)
        #expect(answer.1?.statusCode == 200 && server.requests.count == 3)
        for request in server.requests.dropFirst() {
            #expect(request.query("id") == "1")
            #expect(["u", "t", "s"].allSatisfy { request.query($0) == nil }, "\(request.path) got the sign-in")
        }
    }

    @Test("a cover from a host asked without the sign-in counts only as a picture")
    func onlyAPictureCounts() throws {
        let asked = try #require(URL(string: "https://example.org/rest/getCoverArt.view?id=1&\(Self.signedIn)"))
        func accepted(_ host: String, _ type: String, status: Int = 200) throws -> Bool {
            let from = try #require(URL(string: "https://\(host)/rest/getCoverArt.view?id=1"))
            let response = HTTPURLResponse(url: from, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])
            return Artwork.accepted(data: Data([1]), response: response, url: asked) != nil
        }
        #expect(try accepted("new.example", "image/jpeg"))
        #expect(try !accepted("new.example", "application/json") && !accepted("new.example", "text/html"))
        #expect(try !accepted("new.example", "image/jpeg", status: 404))
        #expect(try accepted("example.org", "application/octet-stream"), "the server itself as before")
        #expect(SignInReach.answeredElsewhere(asked: asked, by: URL(string: "https://new.example/x")))
        #expect(!SignInReach.answeredElsewhere(asked: asked, by: URL(string: "https://EXAMPLE.org/x")))
    }

    /// What a server says instead of sound, by its type.
    nonisolated private static let messages = ["application/json", "text/xml", "application/xml", "text/html; charset=utf-8", "application/xhtml+xml",
                                               "application/problem+json", "text/javascript", "application/javascript", "application/x-javascript"]

    @Test("a message is no sound, whoever sent it; everything else counts, also a general type and none")
    func aMessageIsNoSound() throws {
        let songs = try ["https://example.org/rest/stream.view?id=1&\(Self.signedIn)", "https://example.org/music/Audio/s1/universal?userId=u"].map { try #require(URL(string: $0)) }
        let feeds = try ["https://pod.example/1.mp3", "https://pod.example/audio/1/universal.mp3"].map { try #require(URL(string: $0)) }
        for type in ["audio/mpeg", "audio/flac; charset=x", "application/ogg", "video/mp4", "application/octet-stream", "binary/octet-stream", "text/plain", nil] {
            #expect(songs.allSatisfy { SubsonicSoundAnswer.counts(type: type, asked: $0) }, "\(type ?? "no type")")
        }
        for type in Self.messages {
            #expect(songs.filter { SubsonicSoundAnswer.counts(type: type, asked: $0) }.isEmpty, "\(type)")
            #expect(feeds.allSatisfy { SubsonicSoundAnswer.counts(type: type, asked: $0) }, "another kind of source is held to nothing here")
        }
    }

    /// Downloads `/rest/stream.view` twice: over a track that stands and to
    /// a new place. `moved`: the answer comes from the other host, which is
    /// handed the query with the sign-in, or an address of its own.
    private static func download(_ answer: LoopbackServer.Answer, moved: Bool, handsOn: Bool = true) async throws -> (errors: [any Error], over: Data?, fresh: Data?) {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let port = server.port
        server.reply { request in
            moved && !atTheOther(request) ? .answer(.redirect(to: "http://localhost:\(port)\(handsOn ? request.target : "/files/1")")) : .answer(answer)
        }
        let own = OwnDefaults(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("no-track-\(UUID().uuidString)")
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        defer { downloader.testEndSession(); own.remove(); try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (old, new) = (folder.appendingPathComponent("0.mp3"), folder.appendingPathComponent("1.mp3"))
        try Data("the old track".utf8).write(to: old)
        var errors: [any Error] = []
        for destination in [old, new] {
            do {
                try await downloader.download(request: URLRequest(url: server.url("/rest/stream.view?id=1&\(signedIn)")), to: destination, onProgress: { _ in })
            } catch {
                errors.append(error)
            }
        }
        // bearable, because a file that is not there is one of the answers
        return (errors, try? Data(contentsOf: old), try? Data(contentsOf: new))
    }

    @Test("a message with the status 200 is no track of a download, and the file that stands stays", arguments: [true, false], messages)
    func aMessageIsNoTrack(moved: Bool, type: String) async throws {
        let message = Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":10,"message":"no sign-in"}}}"#.utf8)
        let done = try await Self.download(LoopbackServer.Answer(headers: [("Content-Type", type)], body: message), moved: moved)
        // At the other host it is not asked for at all: the sign-in would go along.
        #expect(done.errors.count == 2 && done.errors.allSatisfy { moved ? ($0 as? any SaysForeignRedirect)?.foreignRedirect != nil : $0 is NoSoundError },
                "\(done.errors)")
        #expect(done.over == Data("the old track".utf8), "the message lies over the track")
        #expect(done.fresh == nil, "the message is kept as a track")
    }

    @Test("a refusal is no track, and a file of a general type or of none is one, also from another host", arguments: [true, false])
    func aGeneralTypeIsATrack(moved: Bool) async throws {
        let refused = try await Self.download(.status(401), moved: moved)
        #expect(refused.errors.count == 2 && refused.over == Data("the old track".utf8) && refused.fresh == nil)
        let sound = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(repeating: 0, count: 2048)
        for headers in [[("Content-Type", "application/octet-stream")], []] as [[(name: String, value: String)]] {
            let done = try await Self.download(LoopbackServer.Answer(headers: headers, body: sound), moved: moved, handsOn: false)
            #expect(done.errors.isEmpty && done.over == sound && done.fresh == sound, "\(headers) \(done.errors)")
        }
    }
}

extension SignOutSuites {
/// Signed in as the version before left it, with a place that waits to be
/// sent and one kept on the device.
@MainActor
@Suite("Audiobookshelf under a new name", .serialized, .ownStores)
struct MovedBookshelfTests {
    private typealias SignIn = SyncQueueSignInTests

    nonisolated private static func isTheNew(_ request: LoopbackServer.Request) -> Bool {
        request.header("Host")?.hasPrefix("localhost") == true
    }

    @Test("after the update a moved Audiobookshelf keeps its sign-in and what waits, the line names it, and the new address takes everything along",
          .ownWidgetFiles, arguments: [SyncQueueSignInTests.anna, "root"])
    func theUpdate(user: String) async throws {
        let search = ABSSignInSwitchTests.Stand()
        defer { search.restore() }
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let port = server.port, book = "li_\(UUID().uuidString)"
        server.reply { request in
            Self.isTheNew(request) ? SignIn.answers(user)(request)
                : .answer(.redirect(to: "http://localhost:\(port)\(request.target)", status: 308))
        }
        let old = server.url().absoluteString, new = server.url(host: "localhost").absoluteString
        let device = SignIn.Device(at: server, user: user)
        AppStorageKeys.set(user, for: AppStorageKeys.absUserByServer)
        ListeningStore.record(book, position: 40, duration: 600, atMs: RestoreAsksFirstTests.ago(20))
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: device.queue)

        await device.auth.learnUser()
        // bearable, because the case reads what stands after it
        _ = try? await device.auth.apiClient.fetchLibraries()
        let client = device.auth.apiClient
        await device.queue.flush { _ in ProgressTarget(key: "main", client: client) }
        #expect(RedirectFindings.shared.movedSentences(of: [old])
                == [String(localized: "Your server redirects to \("localhost:\(port)"). If that is your server, enter this address.")])
        #expect(!server.requests.contains(where: Self.isTheNew), "the access went to the other host")
        #expect(device.auth.isLoggedIn && client.token == "token-of-before")
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken) == .value("token-of-before"))
        #expect(KeychainStore.read(forKey: KeychainKey.serverURL) == .value(Secret(old)), "the app moved to the new address by itself")
        #expect(device.storage.dict["a"] != nil && ListeningStore.position(book) == 40)

        device.auth.serverURLString = new
        device.auth.loginMode = .token
        device.auth.apiToken = "token-new"
        await device.auth.connect()
        try #require(device.auth.apiClient.token == "token-new", "\(device.auth.errorMessage ?? "-")")
        #expect(await device.sent() == ["a"], "what waited does not go to the new address")
        #expect(ListeningStore.position(book) == 40)
        #expect(RedirectFindings.shared.movedSentences(of: [new]).isEmpty)
        #expect(!server.requests.contains { Self.isTheNew($0) && $0.header("Authorization") == "Bearer token-of-before" })
    }
}
}
#endif
