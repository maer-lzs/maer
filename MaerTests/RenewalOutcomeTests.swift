// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a refused request does after its 401: it is asked again only with an
/// access of the sign-in it was sent under, and only a renewal the server
/// refused puts the sign-in in doubt. One that got no answer says nothing
/// about it.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores)
struct RenewalOutcomeTests {
    typealias Door = SignOutSuites.TokenRenewalTests.MemoryDoor

    private func client(_ server: RenewalLoopback, door: Door, token: Secret = "old",
                        renewal: Secret? = "r1") throws -> APIClient {
        let client = APIClient(baseURL: try #require(URL(string: server.address)), token: token)
        client.renewalDoor = door.door
        client.updateRenewal(renewal)
        return client
    }

    /// A sign-in of its own, signed in at `server` with the access `old`.
    private func signedIn(_ server: RenewalLoopback, door: Door, deleted: @escaping (String) -> Void = { _ in }) -> AuthViewModel {
        let address = server.address
        return AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value(Secret(address))
            case KeychainKey.apiToken: return .value("old")
            default: return .missing
            }
        }, deleteKey: deleted, renewalDoor: door.door)
    }

    private func asked(_ server: RenewalLoopback, _ path: String, with access: String? = nil) -> Int {
        server.requests.filter { $0.path == path && (access == nil || $0.authorization == access) }.count
    }

    // MARK: Another sign-in

    /// The door asks a 401 a second time after half a second; the switch
    /// lands in that time, so the refusal of the first sign-in comes while
    /// the next one holds.
    @Test("a refusal that comes after a switch to another server is not asked again: the first server never sees the access of the second, and the second is not in doubt")
    func aLateRefusalNeverCarriesTheNextAccess() async throws {
        let first = try await RenewalLoopback.start(.rotate)
        defer { first.stop() }
        let second = try await RenewalLoopback.start(.rotate)
        defer { second.stop() }
        let client = try client(first, door: Door(renewal: "r1"))
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        let request = Task { try await client.fetchLibraries() }
        await eventually("the request reaches the first server") { asked(first, "/api/libraries") == 1 }
        client.updateBaseURL(try #require(URL(string: second.address)))
        client.updateToken("new")
        client.updateRenewal("r1")
        let outcome = await request.result
        #expect(asked(first, "/api/libraries", with: "Bearer new") == 0, "the access of the second sign-in reached the first server: \(first.requests)")
        #expect((try? outcome.get()) == nil, "a request of the sign-in that left answered as if it were the next one's")
        #expect(refused == 0, "the refusal of the sign-in that left put the next one in doubt")
    }

    @Test("a stand sent by one account and refused after a switch to another at the same server is not written there")
    func aLateStandIsNotWrittenToTheNextAccount() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        let write = Task { try await client.updateProgress(itemId: "title", currentTime: 10, duration: 100, isFinished: false) }
        await eventually("the stand reaches the server") { asked(server, "/api/me/progress/title") == 1 }
        client.updateToken("new")
        client.updateRenewal("r9")
        _ = await write.result
        #expect(asked(server, "/api/me/progress/title", with: "Bearer new") == 0, "\(server.requests)")
    }

    @Test("signed out and in again as the same person: the request before is not asked again and puts nothing in doubt")
    func aSignInAgainIsAnotherSignIn() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        let request = Task { try await client.fetchLibraries() }
        await eventually("the request reaches the server") { asked(server, "/api/libraries") == 1 }
        client.clearToken()
        client.updateToken("new")
        client.updateRenewal("r1")
        _ = await request.result
        #expect(asked(server, "/api/libraries", with: "Bearer new") == 0 && refused == 0, "refused \(refused) \(server.requests)")
    }

    @Test("a switch while the renewed request is asked again: its refusal puts the next sign-in not in doubt")
    func aRefusalOfTheRepeatAfterASwitch() async throws {
        let server = try await RenewalLoopback.start(.deaf)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        let request = Task { try await client.fetchLibraries() }
        await eventually("the renewed request is asked") { asked(server, "/api/libraries", with: "Bearer new") == 1 }
        try #require(asked(server, "/api/libraries", with: "Bearer new") == 1, "the renewed request was never asked")
        client.updateToken("next")
        _ = await request.result
        #expect(refused == 0)
    }

    /// The second request goes out with the old access while the renewal of
    /// the first is on its way, and its refusal comes after the renewal: the
    /// door asks a 401 once more before it counts.
    @Test("an access renewed meanwhile, same sign-in: the later refusal takes it, with one renewal")
    func aRenewalMeanwhileIsTaken() async throws {
        let server = try await RenewalLoopback.start(.held)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        let first = Task { try await client.fetchLibraries() }
        await eventually("the renewal is asked") { asked(server, "/auth/refresh") == 1 }
        let second = Task { try await client.fetchLibraries() }
        await eventually("the second request is refused once") { asked(server, "/api/libraries", with: "Bearer old") >= 3 }
        server.release()
        _ = try await first.value
        _ = try await second.value
        #expect(asked(server, "/auth/refresh") == 1, "\(server.requests)")
        #expect(asked(server, "/api/libraries", with: "Bearer new") == 2, "both take the renewed access: \(server.requests)")
    }

    // MARK: A renewal without an answer

    nonisolated static let unanswered: [RenewalLoopback.Mode] = [.broken(502, ""), .broken(200, "no tokens"), .dropped]

    @Test("a renewal without a usable answer puts nothing in doubt, and the caller gets an error without a status", arguments: [0, 1, 2])
    func aRenewalWithoutAnAnswerIsNoRefusal(_ index: Int) async throws {
        let server = try await RenewalLoopback.start(Self.unanswered[index])
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        var failure: Error?
        do { _ = try await client.fetchLibraries() } catch { failure = error }
        try #require(asked(server, "/auth/refresh") >= 1, "the renewal was never asked: \(server.requests)")
        #expect(refused == 0, "a renewal without an answer counted as a refusal")
        #expect(failure != nil && (failure as? ReportedStatus)?.reportedStatus == nil, "\(String(describing: failure))")
    }

    @Test("after a renewal without an answer the next request renews and goes through")
    func theNextRequestRenews() async throws {
        let server = try await RenewalLoopback.start(.brokenOnce)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1"))
        _ = try? await client.fetchLibraries()
        let answered = (try? await client.fetchLibraries()) != nil
        #expect(answered && asked(server, "/auth/refresh") == 2, "\(server.requests)")
    }

    @Test("a renewal token that cannot be read now puts nothing in doubt")
    func anUnreadableRenewalIsNoRefusal() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let client = try client(server, door: Door(renewal: "r1", unreadableReads: 9), renewal: nil)
        client.updateRenewal(read: .unreadable)
        var refused = 0
        client.onUnauthorized = { refused += 1 }
        await #expect(throws: (any Error).self) { _ = try await client.fetchLibraries() }
        #expect(asked(server, "/api/libraries", with: "Bearer old") == 2, "the request was not refused: \(server.requests)")
        #expect(refused == 0 && asked(server, "/auth/refresh") == 0)
    }

    @Test("a refused renewal offers the sign-in and deletes nothing")
    func aRefusedRenewalOffersTheSignIn() async throws {
        let server = try await RenewalLoopback.start(.refuse)
        defer { server.stop() }
        let door = Door(renewal: "r1")
        var deleted: [String] = []
        let auth = signedIn(server, door: door) { deleted.append($0) }
        _ = try? await auth.apiClient.fetchLibraries()
        await eventually("the rejection offers a sign-in") { auth.needsReauth }
        #expect(auth.needsReauth && deleted.isEmpty && door.deleted == 0 && door.renewal == "r1")
        #expect(auth.errorMessage == String(localized: "Session expired. Please sign in again."))
    }

    @Test("the probe renews before it judges: an expired access that renews is in order, a renewal without an answer is asked later")
    func theProbeRenewsFirst() async throws {
        let renews = try await RenewalLoopback.start(.rotate)
        defer { renews.stop() }
        #expect(await (try client(renews, door: Door(renewal: "r1"))).probeAuthorization() == .authorized)
        let broken = try await RenewalLoopback.start(.broken(502, ""))
        defer { broken.stop() }
        #expect(await (try client(broken, door: Door(renewal: "r1"))).probeAuthorization() == .unreachable)
    }

    @Test("a request of the same sign-in that goes through takes a wrong doubt away")
    func anAnsweredRequestEndsTheDoubt() async throws {
        let server = try await RenewalLoopback.start(.rotate)
        defer { server.stop() }
        let auth = signedIn(server, door: Door(renewal: "r1"))
        auth._seedSessionState(rejected: true)
        try #require(auth.needsReauth && auth.sessionSuspect && auth.errorMessage != nil, "the precondition: a doubt stands")
        _ = try await auth.apiClient.fetchLibraries()
        #expect(!auth.needsReauth && !auth.sessionSuspect && auth.errorMessage == nil)
    }

    @Test("a stand refused or left without an answer waits in the queue: only an absence drops it")
    func aRefusedStandWaits() {
        #expect(!SyncRules.queueDrops(status: 401))
        #expect(SyncRules.queueDrops(status: 404))
    }

    // MARK: The update of the server

    private static let updated = "Your server was updated. Please sign in once more; your downloads and listening progress stay."

    /// A long-lived access the server refuses, and what the app says.
    private func refusal(version: String?, renewal: Secret? = nil) async throws -> (updated: Bool, sentence: String?, deleted: [String], password: String, address: String) {
        let server = try await RenewalLoopback.start(.refuse, version: version)
        defer { server.stop() }
        var deleted: [String] = []
        let auth = signedIn(server, door: Door(renewal: renewal)) { deleted.append($0) }
        _ = try? await auth.apiClient.fetchLibraries()
        await eventually("the rejection offers a sign-in") { auth.needsReauth }
        #expect(auth.needsReauth, "the rejection offered no sign-in")
        return (auth.serverWasUpdated, auth.errorMessage, deleted, auth.password, auth.serverURLString)
    }

    @Test("a long-lived access refused by a server from 3.0 on says that the server was updated; nothing is deleted, the address stands in the form, the password never")
    func theUpdateHasItsSentence() async throws {
        let said = try await refusal(version: "3.0.0")
        #expect(said.updated && said.sentence == String(localized: String.LocalizationValue(Self.updated)), "\(said)")
        #expect(said.deleted.isEmpty && said.password.isEmpty && said.address.hasPrefix("http://127.0.0.1"))
    }

    @Test("a server before 3.0, one whose version is unknown, and an access whose renewal was refused keep the sentence of today")
    func everyOtherRefusalKeepsItsSentence() async throws {
        let today = String(localized: "Session expired. Please sign in again.")
        for (version, renewal) in [("2.37.2", nil), (nil, nil), ("no version", nil), ("3.0.0", "r1")] as [(String?, Secret?)] {
            let said = try await refusal(version: version, renewal: renewal)
            #expect(!said.updated && said.sentence == today, "version \(version ?? "none"): \(said)")
        }
    }

    @Test("the rule: from 3.0 on by numbers, never by letters, and an unreadable version is no update")
    func theRuleOfTheVersion() {
        for version in ["3.0.0", "3.0.0-beta", "3", "v3.1.0", "10.1"] {
            #expect(ServerRelease.endedLongLivedAccess(version: version), "\(version)")
        }
        for version in ["2.37.2", "2.99", "", "no version", "beta-3.0"] {
            #expect(!ServerRelease.endedLongLivedAccess(version: version), "\(version)")
        }
        #expect(!ServerRelease.endedLongLivedAccess(version: nil))
    }
}
}
#endif
