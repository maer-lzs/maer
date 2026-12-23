// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// A server's own headers travel in the round of the feed credentials: two
/// devices against one service, each with its own keychain and directory.
@MainActor
@Suite(.serialized)
struct FeedAuthSyncHeadersTests {
    typealias Device = ServerHeaderMomentsTests.Device
    typealias Transport = MaerSyncCarrierTests.FakeTransport

    static let base = ServerHeaderMomentsTests.base
    static let gate = ServerHeaderMomentsTests.gate

    /// One device of the witness: its runner, session and header store.
    struct Rig {
        let runner: FeedAuthSync
        let session: MaerSyncSession
        let store: Device
        let id: String
        let cleanup: () -> Void
    }

    final class Account {
        var scope: String? = "anna"
    }

    static func rig(_ id: String, _ transport: Transport, account: Account, on: @escaping () -> Bool = { true }) -> Rig {
        let store = Device()
        let keychain = FeedKeySealingTests.Keychain(code: nil, feed: FeedKeySealingTests.feedK, mine: [:])
        var keys = keychain.keys
        keys.headers = { owner in store.run { ServerHeaders.travelling(owner: owner) } }
        keys.arriveHeaders = { entries in store.run { ServerHeaders.arrive(entries) } }
        let name = "header-round-\(id)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { FeedKeySealingTests.access }, deviceId: { id }, defaults: defaults)
        let runner = FeedAuthSync(syncEnabled: on, keys: keys, identity: { account.scope })
        runner.start(session: session, by: "witness")
        return Rig(runner: runner, session: session, store: store, id: id,
                   cleanup: { defaults.removePersistentDomain(forName: name) })
    }

    static func round(_ rigs: [Rig]) async {
        for rig in rigs {
            await rig.session.refresh(by: "witness")
            await rig.runner.settled()
            _ = await rig.runner.noteLocalChange(by: "witness")
        }
    }

    static func stored(_ rig: Rig) -> [ServerHeaderRule.Header]? {
        rig.store.run { ServerHeaders.stored(for: base) }
    }

    @Test("A sets, B empties later: after a round of both, neither has headers, in both orders of reading", arguments: [false, true])
    func aLaterEmptyingWins(bFirst: Bool) async {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account)
        let b = Self.rig("dev-b", transport, account: account)
        defer { a.cleanup(); b.cleanup() }
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        await Self.round([a, b])
        #expect(Self.stored(b) == [Self.gate], "the precondition: B got A's headers")
        b.store.at(5_000)
        b.store.run { _ = ServerHeaders.set([], for: Self.base) }
        await Self.round(bFirst ? [b, a] : [a, b])
        await Self.round(bFirst ? [b, a] : [a, b])
        #expect(Self.stored(a) == [] && Self.stored(b) == [], "the headers came back: A \(String(describing: Self.stored(a)))")
    }

    @Test("A sets under anna, the device signs in as bert: bert's block carries nothing; bert sets anew, then it does")
    func theBlockOfAnotherAccountCarriesNothing() async {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account)
        let b = Self.rig("dev-b", transport, account: account)
        defer { a.cleanup(); b.cleanup() }
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        account.scope = "bert"
        a.store.at(2_000, owner: "bert")
        b.store.at(2_000, owner: "bert")
        await Self.round([a, b])
        #expect(Self.stored(b) == [], "bert's device got anna's headers")
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        await Self.round([a, b])
        #expect(Self.stored(b) == [Self.gate])
    }

    @Test("only a header changed, the credentials the same: the block goes up")
    func aChangedHeaderGoesUp() async {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account)
        defer { a.cleanup() }
        await Self.round([a])
        let before = FeedKeySealingTests.feedWrites(transport, "dev-a")
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        // Two rounds: the block's write leaves in a task of its own.
        await Self.round([a])
        await Self.round([a])
        #expect(FeedKeySealingTests.feedWrites(transport, "dev-a") > before)
    }

    @Test("nothing changed: no write")
    func nothingChangedWritesNothing() async {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account)
        defer { a.cleanup() }
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        await Self.round([a])
        let before = FeedKeySealingTests.feedWrites(transport, "dev-a")
        for _ in 0..<3 { await Self.round([a]) }
        #expect(FeedKeySealingTests.feedWrites(transport, "dev-a") == before)
    }

    @Test("the switch off: no header travels")
    func theSwitchOffCarriesNothing() async {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account, on: { false })
        let b = Self.rig("dev-b", transport, account: account)
        defer { a.cleanup(); b.cleanup() }
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        await Self.round([a, b])
        #expect(Self.stored(b) == [])
    }

    @Test("A with old headers without a moment signs in, B has newer ones under the account: after both rounds B's count on both")
    func newerHeadersWinOverOldOnesWithoutAMoment() async throws {
        let transport = Transport()
        let account = Account()
        let a = Self.rig("dev-a", transport, account: account)
        let b = Self.rig("dev-b", transport, account: account)
        defer { a.cleanup(); b.cleanup() }
        let old = ServerHeaderRule.Header(name: "X-Gate", value: "alt-1")
        let value = String(decoding: try JSONEncoder().encode([old]), as: UTF8.self)
        a.store.keychain.state.withLock { $0.items[ServerHeaders.account(for: Self.base)] = value }
        b.store.at(2_000)
        b.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        await Self.round([a, b])
        await Self.round([a, b])
        #expect(Self.stored(a) == [Self.gate] && Self.stored(b) == [Self.gate],
                "A \(String(describing: Self.stored(a))), B \(String(describing: Self.stored(b)))")
    }

    @Test("the round's log line counts the headers and names no server and no value")
    func theLogCountsOnly() async throws {
        let transport = Transport()
        let a = Self.rig("dev-a", transport, account: Account())
        defer { a.cleanup() }
        await Self.round([a])
        a.store.run { _ = ServerHeaders.set([Self.gate], for: Self.base) }
        let caller = "witness-\(UUID().uuidString)"
        let start = Date()
        _ = await a.runner.noteLocalChange(by: caller)
        let lines = try AppLogLines.library(since: start, prefix: "FEEDAUTH ").filter { $0.hasSuffix("by=\(caller)") }
        #expect(lines.count == 1, "the precondition: one line for the round: \(lines)")
        #expect(lines.first?.hasPrefix("FEEDAUTH put up entries=0 headers=1 ") == true, "\(lines)")
        #expect(!lines.contains { $0.contains(Self.gate.name) || $0.contains(Self.gate.value) || $0.contains(Self.base.host ?? "//") },
                "the line names what travels: \(lines)")
    }
}
#endif
