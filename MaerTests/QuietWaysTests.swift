// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// The quiet ways: an older service is named and stops the rounds, and
/// every failure of a sign-in or a password change says itself in the log.
struct QuietWaysTests {
    private func failure(_ body: () throws -> Void) -> MaerSyncFailure? {
        do { try body(); return nil } catch { return error as? MaerSyncFailure }
    }

    // MARK: - An older service

    @Test("older service: 426 at the key and on every data path is called by name; 404 at the handshake and in the tunnel is a status")
    func anOlderServiceIsNamedWhereTheNumberIsRead() {
        #expect(failure { _ = try MaerSyncAnswer.serviceKey(MaerSyncReply(status: 426)) } == .serviceIsOlder,
                "what a service of contract 5 answers on the key")
        #expect(failure { _ = try MaerSyncAnswer.session(MaerSyncReply(status: 404)) } == .status(404),
                "no service answers 404 at the handshake")
        #expect(failure { _ = try MaerSyncAnswer.tunnel(MaerSyncReply(status: 404)) } == .status(404),
                "no service answers 404 in the tunnel")
        #expect(failure { _ = try MaerSyncAnswer.tunnel(MaerSyncReply(status: 426)) } == .serviceIsOlder)
        #expect(failure { _ = try MaerSyncAnswer.document(MaerSyncReply(status: 426)) } == .serviceIsOlder)
        #expect(failure { _ = try MaerSyncAnswer.written(MaerSyncReply(status: 426)) } == .serviceIsOlder)
        #expect(failure { _ = try MaerSyncAnswer.listing(MaerSyncReply(status: 426)) } == .serviceIsOlder)
        // What stays as it was: a missing document is "not there yet".
        #expect(failure { _ = try MaerSyncAnswer.document(MaerSyncReply(status: 404)) } == nil)
    }

    @Test("older service: 426 on /v2/key through the real door stops the runners")
    @MainActor
    func theMeasuredCaseStops() async throws {
        // A service of contract 5 answers 426 on /v2/key. Every request of
        // this door meets exactly that.
        let paths = PathLog()
        let wire: MaerSyncWire = { request in
            await paths.note(request.url?.path ?? "")
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 426, httpVersion: nil, headerFields: nil))
        }
        let door = MaerSyncHTTP(tunnels: MaerSyncTunnels(wire: wire), wire: wire)
        let name = "quiet-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let base = URL(string: "https://\(UUID().uuidString.lowercased()).test")!
        let announcer = MaerSyncCarrierTests.FakeAnnouncer()
        let session = MaerSyncSession(transport: door, announcer: announcer,
                                      access: { MaerSyncAccess(baseURL: base, token: "a-token") },
                                      deviceId: { "dev-a" }, defaults: defaults)
        await session.refresh(by: "scene active")
        #expect(session.serviceOlder, "the first 426 on the key stops the rounds")
        let asked = await paths.count
        #expect(await paths.all.allSatisfy { $0 == "/v2/key" }, "nothing but the key path was asked")
        await session.refresh(by: "start")
        await session.refresh(by: "housekeeping")
        #expect(await paths.count == asked, "no occasion asks again")
        // Coming back asks ONCE more, and stops again on the same answer.
        session.askAgainOnReturn()
        await session.refresh(by: "scene active")
        #expect(await paths.count > asked)
        #expect(session.serviceOlder)
    }

    /// The paths a door asked, in order.
    actor PathLog {
        private(set) var all: [String] = []
        var count: Int { all.count }
        func note(_ path: String) { all.append(path) }
    }

    /// Whether the rounds were stopped when the refresh of a return ran.
    @MainActor private final class Seen { var stopped: Bool? }

    @Test("older service: a return to the foreground clears the stop before its refresh, so the service is asked once more on each return")
    @MainActor
    func theReturnAsksOnce() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let service = MaerSyncCarrierTests.FakeTransport()
        service.serviceOlder = true
        let base = try #require(URL(string: "https://\(UUID().uuidString.lowercased()).test"))
        let session = MaerSyncSession(transport: service, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { MaerSyncAccess(baseURL: base, token: "a-token") },
                                      deviceId: { "dev-a" }, defaults: own.defaults)
        await session.refresh(by: "start")
        #expect(session.serviceOlder, "the precondition: the rounds are stopped")
        for turn in 1...2 {
            let before = service.requests
            let seen = Seen()
            await AppHousekeeping.refreshCarriersOnReturn(session: session) {
                seen.stopped = session.serviceOlder
                await session.refresh(by: "scene active")
            }.value
            #expect(seen.stopped == false, "the refresh of return \(turn) found the rounds stopped")
            #expect(service.requests > before, "return \(turn) did not ask")
            #expect(session.serviceOlder, "the same answer stops the rounds again")
        }
    }

    @Test("older service: the page says so, before the token and after the switch")
    func thePageSaysIt() {
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true,
                                          tokenRefused: true, serviceOlder: true) == .serviceOlder)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: false, signedIn: true,
                                          serviceOlder: true) == .switchedOff)
    }

    @Test("older service: the login names it also on the path via salt and token")
    func theSignInNamesItOnEveryStep() {
        for step in [MaerSyncSignIn.Step.signInSalt, .signInToken, .changeSalt, .change] {
            #expect(MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.serviceIsOlder, host: "h", step: step) == .serviceIsOlder)
        }
    }

    // MARK: - Every refusal says itself

    @Test("Rejection: 401, 428 and 429 at login and switch lead to their sentence")
    func refusalsKeepTheirOutcome() {
        #expect(MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.unauthorized, host: nil, step: .change) == .refused)
        #expect(MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.passwordChanged, host: nil, step: .signInToken) == .refused)
        #expect(MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.operatorSetPassword, host: nil, step: .signInToken) == .needsNewPassword)
        #expect(MaerSyncSignIn.outcome(forSignInError: MaerSyncFailure.tooManyAttempts(retryAfter: 30), host: nil, step: .change)
                == .tooManyAttempts(retryAfter: 30))
    }

    /// The lines the app wrote about a host since a moment. The store sorts by
    /// subsystem and category itself: the log of the process holds every line
    /// of the system's frameworks too.
    private func lines(about host: String, since: Date) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let library = NSPredicate(format: "subsystem == %@ AND category == %@", AppLogSubsystem.value, "library")
        return try store.getEntries(at: store.position(date: since), matching: library)
            .compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
            .filter { $0.contains("host=\(host) ") }
    }

    @Test("a refusal of any kind writes one line, with the step it happened at and its reason",
          arguments: [(MaerSyncFailure.unauthorized, "unauthorized"), (.passwordChanged, "passwordChanged"),
                      (.operatorSetPassword, "operatorSetPassword"), (.tooManyAttempts(retryAfter: 30), "tooManyAttempts"),
                      (.status(403), "status(403)"), (.serviceIsOlder, "serviceIsOlder")] as [(MaerSyncFailure, String)])
    func everyFailureWritesItsLine(failure: MaerSyncFailure, reason: String) throws {
        let since = Date()
        let host = "\(UUID().uuidString.lowercased()).test"
        _ = MaerSyncSignIn.outcome(forSignInError: failure, host: host, step: .change)
        let written = try lines(about: host, since: since)
        try #require(written.count == 1, "the lines: \(written)")
        #expect(written[0].hasPrefix("MAERSYNC password change failed host=\(host) reason=") && written[0].contains(reason))
    }

    /// A service that meets the device and refuses at one step of the way.
    @MainActor private final class RefusingAt: MaerSyncTransport {
        let step: MaerSyncSignIn.Step
        init(_ step: MaerSyncSignIn.Step) { self.step = step }

        private func refuse(at asked: [MaerSyncSignIn.Step]) throws {
            if asked.contains(step) { throw MaerSyncFailure.unauthorized }
        }
        func salt(owner: String, at baseURL: URL) async throws -> MaerSyncSalt {
            try refuse(at: [.signInSalt, .changeSalt])
            return MaerSyncSalt(salt: Data(repeating: 1, count: 16), rounds: SignInDerivation.minimumRounds, form: .proof)
        }
        func token(owner: String, proof: Secret, device: String, at baseURL: URL) async throws -> Secret {
            try refuse(at: [.signInToken])
            return "a-token"
        }
        func changePassword(owner: String, device: String, current: MaerSyncCurrent,
                            new: MaerSyncNewPassword, at baseURL: URL) async throws -> Secret {
            try refuse(at: [.change])
            return "a-token"
        }
        func serviceKey(at baseURL: URL) async throws -> MaerSyncServiceKey {
            MaerSyncServiceKey(key: Data(repeating: 7, count: 32), fingerprint: "", contract: MaerSyncSignIn.contractVersion)
        }
        func fetch(kind: String, scope: String, access: MaerSyncAccess) async throws -> MaerSyncDocument? { nil }
        func write(kind: String, scope: String, body: Data, format: Int, ifMatch: String?,
                   declaredShrink: Bool, access: MaerSyncAccess) async throws -> MaerSyncWriteOutcome { .written(etag: "1") }
        func list(kind: String, access: MaerSyncAccess) async throws -> [MaerSyncListed] { [] }
        func health(at baseURL: URL) async throws -> Int? { 200 }
    }

    @Test("a sign-in or a password change that is refused names the step it stood at",
          arguments: [(MaerSyncSignIn.Step.signInSalt, "sign-in salt"), (.signInToken, "sign-in token"),
                      (.changeSalt, "password change salt"), (.change, "password change")] as [(MaerSyncSignIn.Step, String)])
    @MainActor
    func everyWayNamesItsStep(step: MaerSyncSignIn.Step, named: String) async throws {
        let since = Date()
        let host = "\(UUID().uuidString.lowercased()).test"
        let service = RefusingAt(step)
        let outcome: MaerSyncSignIn.Outcome
        switch step {
        case .signInSalt, .signInToken:
            outcome = await MaerSyncSignIn.perform(address: "https://\(host)", owner: "somebody", password: "the password in force",
                                                   device: "dev-a", transport: service, pinAdding: { _ in errSecSuccess })
        case .changeSalt, .change:
            outcome = await MaerSyncSignIn.changePassword(address: "https://\(host)", owner: "somebody", current: "the password in force",
                                                          new: "another password", repeated: "another password", device: "dev-a",
                                                          transport: service, pinAdding: { _ in errSecSuccess })
        }
        #expect(outcome == .refused)
        let written = try lines(about: host, since: since)
        #expect(written.count { $0.hasPrefix("MAERSYNC \(named) failed host=") } == 1, "the lines: \(written)")
    }
}
#endif
