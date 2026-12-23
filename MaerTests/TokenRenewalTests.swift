// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import os
import Testing
@testable import Maer

/// The renewal of an expiring access to an Audiobookshelf server: a sign-in
/// keeps the renewal token, a refused access is renewed once and the request
/// asked again, the renewal goes only to the server of the sign-in, and a
/// sign-out while it runs keeps nothing it brings.
extension SignOutSuites {
@MainActor
@Suite(.serialized)
struct TokenRenewalTests {
    /// A door in memory, in place of the keychain. Unchecked because one
    /// lock guards what it holds.
    nonisolated final class MemoryDoor: @unchecked Sendable {
        private let lock = NSLock()
        private var heldRenewal: Secret?
        private var heldAccess: Secret?
        private var deletes = 0
        /// Reads that cannot be read yet, as a keychain before the first
        /// unlock: the first ones answer nothing readable.
        private var unreadable: Int

        init(renewal: Secret? = nil, unreadableReads: Int = 0) {
            heldRenewal = renewal
            unreadable = unreadableReads
        }

        var renewal: Secret? { lock.withLock { heldRenewal } }
        var access: Secret? { lock.withLock { heldAccess } }
        var deleted: Int { lock.withLock { deletes } }

        /// One read of the door: nothing while reads are unreadable, then what it holds.
        private func read() -> KeychainRead {
            lock.withLock {
                if unreadable > 0 {
                    unreadable -= 1
                    return .unreadable
                }
                return heldRenewal.map { .value($0) } ?? .missing
            }
        }

        var door: TokenRenewal.Door {
            TokenRenewal.Door(read: { self.read() },
                              saveRenewal: { value in self.lock.withLock { self.heldRenewal = value } },
                              deleteRenewal: { self.lock.withLock { self.heldRenewal = nil; self.deletes += 1 } },
                              saveAccess: { value in self.lock.withLock { self.heldAccess = value } })
        }
    }

    private static func user(_ json: String) throws -> LoginUser {
        try JSONDecoder().decode(LoginResponse.self, from: Data(json.utf8)).user
    }

    /// A client signed in with the access `old` that expired, holding the
    /// renewal token `r1`.
    private func client(_ server: RenewalLoopback, door: MemoryDoor, renewal: Secret? = "r1") throws -> APIClient {
        let client = APIClient(baseURL: try #require(URL(string: server.address)), token: "old")
        client.renewalDoor = door.door
        client.updateRenewal(renewal)
        return client
    }

    @Test("the answer of a sign-in carries its renewal token")
    func theAnswerCarriesTheRenewal() throws {
        #expect(try Self.user(#"{"user":{"accessToken":"a","refreshToken":"r"}}"#).refreshToken == "r")
    }

    @Test("a long-lived token signs in without a renewal token, even beside expiring ones")
    func theLongLivedTokenHoldsNoRenewal() throws {
        let user = try Self.user(#"{"user":{"token":"legacy","accessToken":"a","refreshToken":"r"}}"#)
        #expect(SignInTokens.of(user) == SignInTokens(access: "legacy", renewal: nil))
    }

    @Test("a password sign-in answered only with expiring tokens keeps the access and the renewal token")
    func aPasswordSignInKeepsBoth() async throws {
        let stand = SignOutSuites.ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .acceptExpiring(access: "a1", renewal: "r1"), libraries: .accept)
        defer { server.stop() }
        let door = MemoryDoor()
        let stored = OSAllocatedUnfairLock<Secret?>(initialState: nil)
        let auth = AuthViewModel(read: { _ in .missing }, saveAddress: { _ in true },
                                 storeToken: { token in stored.withLock { $0 = token }; return .new },
                                 deleteKey: { _ in }, renewalDoor: door.door)
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "geheim"
        await auth.connect()
        #expect(stored.withLock { $0 } == "a1" && door.renewal == "r1",
                "access \(String(describing: stored.withLock { $0 })) renewal \(String(describing: door.renewal)) \(auth.errorMessage ?? "-")")
    }

    @Test("a single sign-on answered only with expiring tokens signs in with both")
    func aSingleSignOnWithExpiringTokensSignsIn() throws {
        let body = Data(#"{"user":{"id":"u1","accessToken":"short","refreshToken":"long"}}"#.utf8)
        #expect(try ABSSSO.tokens(status: 200, location: nil, body: body) == SignInTokens(access: "short", renewal: "long"))
    }

    @Test("a refused access is renewed once, with the renewal token in its header, and the request goes through")
    func aRefusedAccessIsRenewed() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        _ = try await client.fetchLibraries()
        let renewals = server.requests.filter { $0.path == "/auth/refresh" }
        let last = server.requests.last { $0.path == "/api/libraries" }
        #expect(renewals.count == 1 && renewals.first?.renewal == "r1" && renewals.first?.returnTokens == "true"
                && renewals.first?.bodyLength == 0 && last?.authorization == "Bearer new",
                "\(server.requests)")
    }

    @Test("the renewal token the server turns over is kept, with the access it renewed")
    func theTurnedOverTokenIsKept() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        _ = try await client.fetchLibraries()
        #expect(door.renewal == "r2" && door.access == "new")
    }

    @Test("a renewal answered without a renewal token keeps the old one, in the client and its door, and renews with it again")
    func anAnswerWithoutARenewalKeepsTheOld() async throws {
        let server = try await RenewalLoopback.start(.keep)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        _ = try await client.fetchLibraries()
        #expect(client.renewal == "r1" && door.renewal == "r1" && door.access == "new", "the old renewal token went")
        // The access expires again: the kept renewal token renews it.
        client.updateToken("old")
        _ = try await client.fetchLibraries()
        let renewals = server.requests.filter { $0.path == "/auth/refresh" }
        #expect(renewals.map(\.renewal) == ["r1", "r1"], "\(server.requests)")
    }

    @Test("a renewal answered with a new renewal token replaces the old one, in the client and its door")
    func anAnswerWithARenewalReplacesTheOld() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        _ = try await client.fetchLibraries()
        #expect(client.renewal == "r2" && door.renewal == "r2", "the new renewal token was not kept")
    }

    @Test("rule: a new renewal token wins, none given keeps the old, without both there is none")
    func theRuleOfTheKeptRenewal() {
        #expect(TokenRenewal.kept(old: "r1", answered: "r2") == "r2", "a new renewal token did not win")
        #expect(TokenRenewal.kept(old: "r1", answered: nil) == "r1", "an answer without a renewal token dropped the old")
        #expect(TokenRenewal.kept(old: nil, answered: nil) == nil)
    }

    @Test("the client keeps the renewal token through the rule of the renewal", .needsTheSources)
    func theClientKeepsThroughTheRule() throws {
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/APIClient.swift")
        #expect(client.contains("let kept = TokenRenewal.kept(old: self.renewal, answered: tokens.renewal)"),
                "the client decides itself what stays of the renewal token")
    }

    @Test("two requests refused at once share one renewal")
    func twoRefusalsShareOneRenewal() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: MemoryDoor(renewal: "r1"))
        async let first = client.fetchLibraries()
        async let second = client.fetchLibraries()
        _ = try await (first, second)
        #expect(server.requests.filter { $0.path == "/auth/refresh" }.count == 1, "\(server.requests)")
    }

    @Test("a refused renewal is not asked again with the same token, deletes nothing and says the access is refused")
    func aRefusedRenewalDeletesNothing() async throws {
        let server = try await RenewalLoopback.start(.refuse)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        _ = try? await client.fetchLibraries()
        _ = try? await client.fetchLibraries()
        #expect(server.requests.filter { $0.path == "/auth/refresh" }.count == 1 && door.renewal == "r1"
                && door.deleted == 0 && refused == 2, "\(server.requests) refused \(refused)")
    }

    @Test("without a renewal token a refused access is not renewed")
    func withoutARenewalNothingIsRenewed() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: MemoryDoor(), renewal: nil)
        _ = try? await client.fetchLibraries()
        #expect(!server.requests.contains { $0.path == "/auth/refresh" })
    }

    /// A keychain before the first unlock reads as unknown, not as no
    /// renewal token: the refused access that needs it reads it again.
    @Test("a renewal token that could not be read at the start is read again when a refused access needs it")
    func anUnreadRenewalIsReadAgain() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let stand = SignOutSuites.ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let door = MemoryDoor(renewal: "r1", unreadableReads: 1)
        let address = server.address
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value(Secret(address))
            case KeychainKey.apiToken: return .value("old")
            default: return .missing
            }
        }, deleteKey: { _ in }, renewalDoor: door.door)
        _ = try? await auth.apiClient.fetchLibraries()
        let renewals = server.requests.filter { $0.path == "/auth/refresh" }
        #expect(renewals.count == 1 && renewals.first?.renewal == "r1", "\(server.requests)")
    }

    /// A sign-out empties the client of the whole sign-in: the access, the
    /// renewal token and a refused one; a later access is never renewed
    /// with the token of the account that left.
    @Test("a sign-out takes the renewal token out of the client: a later access is never renewed with it")
    func theSignOutEmptiesTheClientsRenewal() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: MemoryDoor(renewal: "r1"))
        client.clearToken()
        #expect(client.renewal == nil, "the renewal token of the account that left stayed in the client")
        client.updateToken("old")
        _ = try? await client.fetchLibraries()
        #expect(!server.requests.contains { $0.path == "/auth/refresh" },
                "a later access was renewed with the token of the account that left: \(server.requests)")
    }

    @Test("the sign-out deletes the renewal token")
    func theSignOutDeletesTheRenewal() {
        let stand = SignOutSuites.ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let door = MemoryDoor(renewal: "r1")
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value("https://abs.a.example")
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, deleteKey: { _ in }, renewalDoor: door.door)
        auth.logout()
        #expect(door.renewal == nil)
    }

    @Test("a renewal sent away to another host is not followed: the renewal token reaches only the server of the sign-in")
    func theRenewalStaysOnItsHost() async throws {
        let foreign = try await RenewalLoopback.start(.rotate)
        defer { foreign.stop() }
        let server = try await RenewalLoopback.start(.redirect(foreign.address + "/steal"))
        defer { server.stop() }
        let client = try client(server, door: MemoryDoor(renewal: "r1"))
        _ = try? await client.fetchLibraries()
        #expect(server.requests.filter { $0.path == "/auth/refresh" }.count == 1 && foreign.requests.isEmpty,
                "server \(server.requests) foreign \(foreign.requests)")
    }

    @Test("a sign-out while the renewal runs keeps nothing it brings, and the request is not asked again")
    func aSignOutDuringTheRenewalKeepsNothing() async throws {
        let server = try await RenewalLoopback.start(.held)
        defer { server.stop() }
        let door = MemoryDoor(renewal: "r1")
        let client = try client(server, door: door)
        let request = Task { try await client.fetchLibraries() }
        for _ in 0..<500 where !server.requests.contains(where: { $0.path == "/auth/refresh" }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(server.requests.contains { $0.path == "/auth/refresh" }, "the renewal never ran: \(server.requests)")
        client.clearToken()
        server.release()
        let outcome = await request.result
        let asked = server.requests.filter { $0.path == "/api/libraries" }.count
        #expect((try? outcome.get()) == nil && door.access == nil && door.renewal == "r1" && client.token == nil && asked == 2,
                "asked \(asked) access \(String(describing: door.access)) renewal \(String(describing: door.renewal))")
    }

    @Test("Fence: the renewal token is read and written only by its door", .needsTheSources)
    func theRenewalHasOneDoor() throws {
        var users: Set<String> = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources")) where file.pathExtension == "swift" {
            if try SourceTree.text(file).contains("apiRefreshToken") { users.insert(file.lastPathComponent) }
        }
        let keys = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/KeychainStore.swift"))
        #expect(users == ["KeychainStore.swift", "TokenRenewal.swift"] && keys.contains("static let apiRefreshToken"),
                "\(users.sorted())")
    }

    @Test("Fence: the renewal writes its outcome in a line and never a token", .needsTheSources)
    func theRenewalLogsNoToken() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/TokenRenewal.swift"))
        let lines = text.components(separatedBy: "\n").filter { $0.contains("Logger.") }
        #expect(text.contains("AUTH renewal") && !lines.contains { $0.contains("reveal(") },
                "\(lines.filter { $0.contains("reveal(") })")
    }
}
}

/// An Audiobookshelf stand-in on the loopback for the renewal: `api/libraries`
/// answers the access `new` and refuses every other, `auth/refresh` answers
/// by its mode. Each request is written down with its path, its
/// Authorization, its renewal header and the length of its body.
/// Unchecked because one lock guards the state.
nonisolated final class RenewalLoopback: @unchecked Sendable {
    enum Mode: Sendable {
        /// Takes `r1` and answers the access `new` and the renewal token `r2`.
        case rotate
        /// Refuses every renewal.
        case refuse
        /// Sends the renewal away to this address.
        case redirect(String)
        /// Holds the renewal's answer until `release()`, then answers as `rotate`.
        case held
        /// Takes `r1` and answers the access `new` without a renewal token.
        case keep
        /// Answers a renewal with this status and body, never with tokens.
        case broken(Int, String)
        /// The first renewal is answered 502, every later one as `rotate`.
        case brokenOnce
        /// Closes the connection of a renewal without an answer.
        case dropped
        /// Answers as `rotate`, and refuses the renewed access as well.
        case deaf
    }
    struct Seen: Sendable, CustomStringConvertible {
        let path: String
        let authorization: String?
        let renewal: String?
        let returnTokens: String?
        let bodyLength: Int
        var description: String { "\(path) auth=\(authorization ?? "-") renewal=\(renewal ?? "-")" }
    }

    private let listener: NWListener
    private let lock = NSLock()
    private var seen: [Seen] = []
    private var waiting: [NWConnection] = []
    private var released = false
    private let mode: Mode
    /// The version `/status` names; nil answers it 502.
    private let version: String?
    private(set) var port: UInt16 = 0

    var requests: [Seen] { lock.withLock { seen } }
    var address: String { "http://127.0.0.1:\(port)" }

    private init(mode: Mode, version: String?) throws {
        self.mode = mode
        self.version = version
        listener = try LoopbackListener.make()
    }

    static func start(_ mode: Mode, version: String? = nil) async throws -> RenewalLoopback {
        let server = try RenewalLoopback(mode: mode, version: version)
        server.listener.newConnectionHandler = { [server] connection in
            connection.start(queue: .global())
            server.receiveHead(connection, buffer: Data())
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock(initialState: false)
            server.listener.stateUpdateHandler = { state in
                let first = once.withLock { done in
                    let was = done
                    if case .ready = state { done = true } else if case .failed = state { done = true }
                    return !was && done
                }
                if first, case .ready = state { continuation.resume(returning: server.listener.port?.rawValue ?? 0) }
                if first, case .failed(let error) = state { continuation.resume(throwing: error) }
            }
            server.listener.start(queue: .global())
        }
        server.port = port
        return server
    }

    func stop() { listener.cancel() }

    /// Answers the held renewal.
    func release() {
        let held = lock.withLock { () -> [NWConnection] in
            released = true
            defer { waiting = [] }
            return waiting
        }
        for connection in held { rotate(connection, renewal: "r1") }
    }

    private func receiveHead(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                answer(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if !done, error == nil {
                receiveHead(connection, buffer: buffer)
            } else {
                connection.cancel()
            }
        }
    }

    private func answer(_ connection: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        func header(_ name: String) -> String? {
            lines.dropFirst().first { $0.lowercased().hasPrefix(name + ":") }
                .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
        let bare = URLComponents(string: path)?.path ?? path
        let renewal = header("x-refresh-token")
        lock.withLock {
            seen.append(Seen(path: bare, authorization: header("authorization"), renewal: renewal,
                             returnTokens: header("x-return-tokens"),
                             bodyLength: Int(header("content-length") ?? "0") ?? 0))
        }
        switch bare {
        case "/status":
            if let version {
                send(connection, status: "200 OK", headers: ["Content-Type: application/json"],
                     body: "{\"app\":\"audiobookshelf\",\"serverVersion\":\"\(version)\"}")
            } else {
                send(connection, status: "502 Bad Gateway", headers: [], body: "")
            }
        case "/api/libraries", "/api/me", "/api/me/progress/title":
            if case .deaf = mode {
                send(connection, status: "401 Unauthorized", headers: [], body: "Unauthorized")
            } else if header("authorization") == "Bearer new" {
                send(connection, status: "200 OK", headers: ["Content-Type: application/json"], body: #"{"libraries":[]}"#)
            } else {
                send(connection, status: "401 Unauthorized", headers: [], body: "Unauthorized")
            }
        case "/auth/refresh":
            switch mode {
            case .rotate, .deaf:
                rotate(connection, renewal: renewal)
            case .broken(let status, let body):
                send(connection, status: "\(status) Answer", headers: ["Content-Type: application/json"], body: body)
            case .brokenOnce:
                if lock.withLock({ seen.filter { $0.path == "/auth/refresh" }.count }) == 1 {
                    send(connection, status: "502 Bad Gateway", headers: [], body: "")
                } else {
                    rotate(connection, renewal: renewal)
                }
            case .dropped:
                connection.cancel()
            case .refuse:
                send(connection, status: "401 Unauthorized", headers: [], body: "Unauthorized")
            case .redirect(let target):
                send(connection, status: "302 Found", headers: ["Location: \(target)"], body: "")
            case .held:
                let now = lock.withLock { () -> Bool in
                    if released { return true }
                    waiting.append(connection)
                    return false
                }
                if now { rotate(connection, renewal: renewal) }
            case .keep:
                guard renewal == "r1" else {
                    send(connection, status: "401 Unauthorized", headers: [], body: "Unauthorized")
                    return
                }
                send(connection, status: "200 OK", headers: ["Content-Type: application/json"],
                     body: #"{"user":{"id":"u","accessToken":"new"}}"#)
            }
        default:
            send(connection, status: "404 Not Found", headers: [], body: "")
        }
    }

    private func rotate(_ connection: NWConnection, renewal: String?) {
        guard renewal == "r1" else {
            send(connection, status: "401 Unauthorized", headers: [], body: "Unauthorized")
            return
        }
        send(connection, status: "200 OK", headers: ["Content-Type: application/json"],
             body: #"{"user":{"id":"u","accessToken":"new","refreshToken":"r2"}}"#)
    }

    private func send(_ connection: NWConnection, status: String, headers: [String], body text: String) {
        let body = Data(text.utf8)
        let head = (["HTTP/1.1 \(status)"] + headers + ["Content-Length: \(body.count)", "Connection: close"])
            .joined(separator: "\r\n") + "\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
