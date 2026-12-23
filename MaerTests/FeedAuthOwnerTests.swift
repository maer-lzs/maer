// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The feed credentials follow the account (a new
/// beginning): at a switch the holder's credentials rest in the keychain
/// under its name with the live item's attributes, read back before
/// anything is replaced; the shelf holds only hashes and moments; the new
/// account's block carries nothing of the holder, sealed with the feed key
/// or with the code; and the way back brings the holder's credential back,
/// also without a second device.
@MainActor
struct FeedAuthOwnerTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport

    @MainActor
    final class Box {
        var access: MaerSyncAccess?
        var identity: MaerSyncIdentity?
        /// Runs once when the device id is asked: a round asks it after its
        /// first check and before it opens the blocks.
        var whenTheIdIsAsked: (@MainActor () -> Void)?
        func deviceId() -> String {
            let run = whenTheIdIsAsked
            whenTheIdIsAsked = nil
            run?()
            return "dev-a"
        }
    }

    /// One device's keychain in memory: every item with its place, written
    /// through the store's own functions.
    final class Keychain {
        var items: [String: (value: String, synchronizable: Bool)] = [:]
        var feed: Data?
        var code: String?
        /// A resting item reads back otherwise than it was written.
        var restReadsBackWrong = false
        /// Items that cannot be read (the device locked since it started).
        var unreadable: Set<String> = []
        let defaults: UserDefaults
        init(defaults: UserDefaults, feed: Data?, code: String?) {
            self.defaults = defaults; self.feed = feed; self.code = code
        }

        func save(_ account: String, _ value: String, _ synchronizable: Bool) -> Bool {
            items[account] = (value, synchronizable)
            return true
        }
        func load(_ account: String) -> String? {
            guard let value = items[account]?.value else { return nil }
            return restReadsBackWrong && account.hasPrefix("feedAuthRest.") ? value + "x" : value
        }

        func read(_ account: String) -> KeychainRead {
            if unreadable.contains(account) { return .unreadable }
            return load(account).map { KeychainRead.value(Secret($0)) } ?? .missing
        }

        /// The person's own sign-in for a feed, as `PodcastFeedAuth.set` writes it.
        func signIn(_ feedKey: String, user: String, at: Double) {
            _ = save("feedAuth.\(feedKey)", "\(user)\ngeheim-\(user)", PodcastFeedAuth.travelsOverApple())
            var stamps = (defaults.dictionary(forKey: PodcastFeedAuth.stampsKey) as? [String: Double]) ?? [:]
            stamps[feedKey] = at
            defaults.set(stamps, forKey: PodcastFeedAuth.stampsKey)
        }

        var live: [String: FeedAuthBlock.Entry] {
            var out: [String: FeedAuthBlock.Entry] = [:]
            for (account, item) in items where account.hasPrefix("feedAuth.") {
                let feedKey = String(account.dropFirst("feedAuth.".count))
                let sep = item.value.firstIndex(of: "\n")!
                out[feedKey] = FeedAuthBlock.Entry(
                    credentials: .init(user: String(item.value[..<sep]), password: Secret(String(item.value[item.value.index(after: sep)...]))),
                    at: PodcastFeedAuth.moment(feedKey: feedKey, defaults: defaults) ?? 0)
            }
            return out
        }

        var keys: FeedAuthSync.Keys {
            FeedAuthSync.Keys(
                code: { self.code }, forgetCode: {}, feed: { _ in self.feed }, mine: { self.live },
                apply: { merged, mine in
                    PodcastFeedAuth.apply(merged, mine: mine, defaults: self.defaults,
                                          writing: { self.save("feedAuth.\($0)", $1.keychainLine, PodcastFeedAuth.travelsOverApple()) })
                },
                rest: { PodcastFeedAuth.rest($1, for: $0, saving: self.save, loading: self.load) },
                rested: { PodcastFeedAuth.rested($1, of: $0, reading: self.read) },
                replace: {
                    PodcastFeedAuth.replaceForNewOwner(with: $0, leaving: $1, defaults: self.defaults,
                                                       saving: self.save, reading: self.read,
                                                       deleting: { self.items[$0] = nil })
                },
                clearRest: { PodcastFeedAuth.clearRest(of: $0, feedKeys: $1, deleting: { self.items[$0] = nil }) },
                removals: { PodcastFeedAuth.removals(defaults: self.defaults) },
                setRemovals: { PodcastFeedAuth.setRemovals($0, defaults: self.defaults) })
        }
    }

    static let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
    static let identityA = MaerSyncIdentity(service: "fp-service", owner: "anna")
    static let identityB = MaerSyncIdentity(service: "fp-service", owner: "bert")
    /// A premium address carrying its own token: neither may leave the keychain.
    static let premiumURL = "https://premium.example/feed.xml?token=streng-geheim"
    static var premium: String { PodcastIdentity.feedKey(premiumURL) }

    private struct Rig {
        let session: MaerSyncSession
        let transport: FakeTransport
        let box: Box
        let keychain: Keychain
        let runner: FeedAuthSync
        let suite: String
        let folder: URL
        var shelf: RestingShelf { RestingShelf(directory: folder) }
        func cleanup() {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig(feed: Data?, code: String?) -> Rig {
        let suite = "feed-owner-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let transport = FakeTransport()
        let box = Box()
        box.access = Self.access
        box.identity = Self.identityA
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { box.access }, identity: { box.identity },
                                      deviceId: { box.deviceId() }, defaults: defaults)
        let keychain = Keychain(defaults: defaults, feed: feed, code: code)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("feed-owner-\(UUID().uuidString)")
        let runner = FeedAuthSync(syncEnabled: { true }, keys: keychain.keys,
                                  identity: { box.identity?.scope }, shelf: RestingShelf(directory: folder))
        return Rig(session: session, transport: transport, box: box, keychain: keychain, runner: runner,
                   suite: suite, folder: folder)
    }

    /// Signs in with another account: one pot per account, swapped here.
    private func switchTo(_ rig: Rig, _ identity: MaerSyncIdentity,
                          pots: inout [String: [String: FakeTransport.Stored]]) async {
        if let current = rig.box.identity { pots[current.scope] = rig.transport.documents }
        rig.transport.documents = pots[identity.scope] ?? [:]
        rig.box.identity = identity
        rig.session.reloadAccess()
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        _ = await rig.runner.noteLocalChange(by: "witness")
    }

    /// What this device's own block in the pot says, opened with its keys.
    private func ownBlock(_ rig: Rig) -> [String: FeedAuthBlock.Entry]? {
        let key = FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-a")
        guard let body = rig.transport.documents[key]?.body,
              case .plaintext(let plain) = FeedAuthCrypto.open(body, code: rig.keychain.code, feed: rig.keychain.feed),
              case .entries(let entries) = FeedAuthBlock.decode(plain) else { return nil }
        return entries
    }

    /// The case from the decision, once sealed with the feed key and once
    /// with the code alone.
    @Test("A's credential rests in the keychain, B's block carries nothing of A, also sealed with the code, the way back brings A's credential back without a second device",
          arguments: [true, false])
    func theCredentialsRestUnderTheirAccount(sealedWithTheFeedKey: Bool) async throws {
        let rig = rig(feed: sealedWithTheFeedKey ? FeedKeySealingTests.feedK : nil,
                      code: sealedWithTheFeedKey ? nil : FeedKeySealingTests.codeX)
        defer { rig.cleanup() }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        rig.runner.start(session: rig.session, by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        #expect(ownBlock(rig)?[Self.premium]?.credentials.user == "anna", "A's block did not go up")

        // Under the build before, this device's block in B's pot carried
        // A's credential already: the first block under B must heal it.
        let leaked = try #require(FeedAuthBlock.encode([Self.premium: FeedKeySealingTests.entry("anna", at: 1000)]))
        let sealed = try #require(sealedWithTheFeedKey
            ? FeedAuthCrypto.seal(leaked, feed: FeedKeySealingTests.feedK)
            : FeedAuthCrypto.seal(leaked, code: FeedKeySealingTests.codeX))
        pots[Self.identityB.scope] = [FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-a"):
                                        .init(body: sealed, format: FeedAuthCrypto.format, version: 1)]

        await switchTo(rig, Self.identityB, pots: &pots)
        #expect(rig.keychain.live[Self.premium] == nil, "A's credential is live under B")
        let ofB = ownBlock(rig)
        #expect(ofB != nil && ofB?[Self.premium] == nil, "B's block carries A's credential (or none went up)")
        let rested = rig.keychain.items.filter { $0.key.hasPrefix("feedAuthRest.") }
        #expect(rested.count == 1, "A's credential does not rest")
        #expect(rested.values.allSatisfy { !$0.synchronizable }, "a resting credential travels off this device")
        #expect(!rested.keys.contains { $0.contains("anna") || $0.contains("premium") }, "the resting name says whose or which")

        // Nothing secret outside the keychain: the shelf and the settings.
        var outside = ""
        for file in FileManager.default.enumerator(atPath: rig.folder.path)?.allObjects as? [String] ?? [] {
            outside += (try? String(contentsOf: rig.folder.appendingPathComponent(file), encoding: .utf8)) ?? ""
        }
        try #require(outside.contains(Self.premium), "the shelf names the feed by its hash: without it no shelf was read")
        outside += "\(UserDefaults(suiteName: rig.suite)!.dictionaryRepresentation())"
        for secret in ["anna", "geheim", "premium.example", "streng-geheim"] {
            #expect(!outside.contains(secret), "\(secret) stands outside the keychain")
        }

        // B signs in to the same feed with its own credential.
        rig.keychain.signIn(Self.premium, user: "bert", at: 2000)
        _ = await rig.runner.noteLocalChange(by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        #expect(ownBlock(rig)?[Self.premium]?.credentials.user == "bert")

        await switchTo(rig, Self.identityA, pots: &pots)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna", "A's credential did not come back")
        #expect(rig.keychain.live[Self.premium]?.at == 1000)
        #expect(ownBlock(rig)?[Self.premium]?.credentials.user == "anna", "A's pot holds B's credential")
        let resting = rig.keychain.items.keys.filter { $0.hasPrefix("feedAuthRest.") }
        #expect(resting == ["feedAuthRest.\(Self.identityB.scope).\(Self.premium)"],
                "B's credential does not rest, or A's copy stayed beside the live one: \(resting)")
        withExtendedLifetime(rig.runner) {}
    }

    /// The other device's block under one account, as it stands in the pot.
    private func otherDevice(_ entries: [String: FeedAuthBlock.Entry]) throws -> FakeTransport.Stored {
        let plain = try #require(FeedAuthBlock.encode(entries))
        let sealed = try #require(FeedAuthCrypto.seal(plain, feed: FeedKeySealingTests.feedK))
        return .init(body: sealed, format: FeedAuthCrypto.format, version: 1)
    }

    /// Why the round of the next account ends before it starts one that would
    /// overtake the round under way.
    enum NoRoundOfTheNext: CaseIterable, Sendable { case hasNoKey, handOverHeld }
    enum ChangeOfAccount: CaseIterable, Sendable { case beforeTheRoundRunsOn, whileItOpensTheBlocks }

    @Test("a round begun for one account lays no sign-in down and puts no block up once another is signed in, also when that one starts no round",
          arguments: NoRoundOfTheNext.allCases, ChangeOfAccount.allCases)
    func aRoundEndsWithItsAccount(next: NoRoundOfTheNext, change: ChangeOfAccount) async throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        let own = FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-a")
        let held = PodcastIdentity.feedKey("https://other.example/feed.xml")
        rig.keychain.signIn(held, user: "anna", at: 1000)
        rig.transport.documents[FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-pad")] =
            try otherDevice([Self.premium: FeedKeySealingTests.entry("anna", at: 1000)])
        rig.runner.start(session: rig.session, by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna", "the precondition: it arrived from the other device")
        #expect(rig.transport.documents[own] != nil, "the precondition: A's block goes up")

        func changeTheAccount() {
            switch next {
            case .hasNoKey: rig.keychain.feed = nil
            case .handOverHeld: rig.keychain.restReadsBackWrong = true
            }
            rig.transport.documents = [:]
            rig.box.identity = Self.identityB
            rig.session.reloadAccess()
            // B's first listing came in while the round waited: from then on
            // nothing else holds the block back.
            rig.session.feedAuthFamily.listed = true
            rig.runner.start(session: rig.session, by: "witness")
        }
        // The round under way would lay the sign-in down again.
        rig.keychain.items["feedAuth.\(Self.premium)"] = nil
        if change == .whileItOpensTheBlocks { rig.box.whenTheIdIsAsked = changeTheAccount }
        rig.runner.start(session: rig.session, by: "witness")
        if change == .beforeTheRoundRunsOn { changeTheAccount() }
        await rig.runner.settled()
        #expect(rig.box.identity == Self.identityB, "the precondition: the account changed during the round")
        #expect(rig.keychain.live[Self.premium] == nil, "the round of A laid its sign-in down under B")
        #expect(rig.session.feedAuthFamily.pending == nil, "A's block waits in B's session")
        // Where the hand-over is held A's sign-in stays, or it would be lost.
        #expect((rig.keychain.live[held] != nil) == (next == .handOverHeld))
        for _ in 0..<2 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        #expect(rig.transport.documents[own] == nil, "A's block stands in B's pot")
        withExtendedLifetime(rig.runner) {}
    }

    @Test("a sign-in removed here stays removed while another device holds it, also after another account; the other device keeps it, a newer one arrives")
    func aRemovedSignInStaysRemoved() async throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        let pad = FakeTransport.key(MaerSyncSession.feedAuthKind, "dev-pad")
        let defaults = rig.keychain.defaults
        func rounds() async {
            for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
            _ = await rig.runner.noteLocalChange(by: "witness")
            // The block goes out on its own; one more round waits for it.
            await rig.session.refresh(by: "witness")
        }
        rig.transport.documents[pad] = try otherDevice([Self.premium: FeedKeySealingTests.entry("anna", at: 1000)])
        rig.runner.start(session: rig.session, by: "witness")
        await rounds()
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna", "the precondition: it arrived from the other device")

        PodcastFeedAuth.set(feedKey: Self.premium, user: "", password: "", now: Date(timeIntervalSince1970: 2),
                            defaults: defaults, deleting: { rig.keychain.items[$0] = nil })
        await rounds()
        #expect(rig.keychain.live[Self.premium] == nil, "the removed sign-in came back")
        #expect(ownBlock(rig)?[Self.premium] == nil, "this device still carries the removed sign-in")
        #expect(rig.transport.documents[pad] != nil, "a removal reached the other device")

        // Another account on this device and back: the removal is A's.
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        pots[Self.identityB.scope] = [pad: try otherDevice([Self.premium: FeedKeySealingTests.entry("bert", at: 1000)])]
        await switchTo(rig, Self.identityB, pots: &pots)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "bert", "A's removal holds B's sign-in back")
        await switchTo(rig, Self.identityA, pots: &pots)
        #expect(rig.keychain.live[Self.premium] == nil, "the removed sign-in came back with the account")

        // Entered anew on the other device, after the removal.
        rig.transport.documents[pad] = .init(body: try otherDevice([Self.premium: FeedKeySealingTests.entry("carla", at: 3000)]).body,
                                             format: FeedAuthCrypto.format, version: 2)
        await rounds()
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "carla", "a sign-in entered anew does not arrive")
        withExtendedLifetime(rig.runner) {}
    }

    @Test("entered again here the removal is gone, and a failed add is no removal")
    func enteredAgainAndAFailedAdd() throws {
        let suite = "feed-removed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PodcastFeedAuth.set(feedKey: "a", user: "", password: "", now: Date(timeIntervalSince1970: 2), defaults: defaults, deleting: { _ in })
        #expect(PodcastFeedAuth.removals(defaults: defaults) == ["a": 2000], "the removal is not noted")
        #expect(PodcastFeedAuth.set(feedKey: "a", user: "u", password: "p", defaults: defaults, writing: { _, _, _ in true }))
        #expect(PodcastFeedAuth.removals(defaults: defaults).isEmpty, "the removal outlived the new sign-in")
        PodcastFeedAuth.takeBack(feedKey: "a", removedAtMs: 2000, defaults: defaults, deleting: { _ in })
        PodcastFeedAuth.takeBack(feedKey: "b", removedAtMs: nil, defaults: defaults, deleting: { _ in })
        #expect(PodcastFeedAuth.removals(defaults: defaults) == ["a": 2000], "a failed add reads as a removal")
    }

    @Test("an open replacement of an earlier run and a third account: B's rest carries no credential of A, A's keeps resting with A")
    func aThirdAccountAfterAnOpenReplacement() async throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        let other = PodcastIdentity.feedKey("https://other.example/feed.xml")
        let scopeA = Self.identityA.scope
        let scopeB = Self.identityB.scope
        // The replacement of a run before never landed: A's credential is
        // live, and it rests for A as well.
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        #expect(rig.keychain.keys.rest(scopeA, [Self.premium: FeedKeySealingTests.entry("anna", at: 1000)]))
        #expect(rig.keychain.keys.rest(scopeB, [other: FeedKeySealingTests.entry("bert", at: 2000)]))
        try rig.shelf.lay(FeedAuthSync.Resting(moments: [Self.premium: 1000]), of: "feedAuth", owner: scopeA)
        try rig.shelf.lay(FeedAuthSync.Resting(moments: [other: 2000]), of: "feedAuth", owner: scopeB)
        try rig.shelf.setHolding(.init(owner: scopeB, replacing: true, from: scopeA, replacement: "open"), of: "feedAuth")
        rig.box.identity = MaerSyncIdentity(service: "fp-service", owner: "carl")
        rig.runner.start(session: rig.session, by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        _ = await rig.runner.noteLocalChange(by: "witness")
        #expect(rig.keychain.keys.rested(scopeB, [Self.premium])?.credentials[Self.premium] == nil, "A's credential was laid as B's")
        #expect(try rig.shelf.rest(FeedAuthSync.Resting.self, of: "feedAuth", owner: scopeB)?.moments.keys.sorted() == [other])
        #expect(rig.keychain.keys.rested(scopeA, [Self.premium])?.credentials[Self.premium]?.user == "anna")
        #expect(rig.keychain.live.isEmpty, "C holds a credential of another account")
        withExtendedLifetime(rig.runner) {}
    }

    @Test("a switch without a holder hands over the credentials even before the runner starts: A's rests under A, B holds none")
    func aSwitchWithoutAHolder() throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        rig.box.identity = Self.identityB
        rig.runner.followOwner(previous: Self.identityA.scope)
        #expect(rig.keychain.keys.rested(Self.identityA.scope, [Self.premium])?.credentials[Self.premium]?.user == "anna",
                "A's credential does not rest under A")
        #expect(rig.keychain.live.isEmpty, "B holds A's credential")
        #expect(try rig.shelf.holding(of: "feedAuth")?.owner == Self.identityB.scope)
        withExtendedLifetime(rig.runner) {}
    }

    @Test("a resting credential that is missing does not hold: log line, the name drops off the shelf, the hand-over goes on; one that is not readable holds")
    func aMissingRestGoesOnAnUnreadableOneHolds() throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        let other = PodcastIdentity.feedKey("https://other.example/feed.xml")
        let scopeA = Self.identityA.scope
        let scopeB = Self.identityB.scope
        // B rests with two names, but only one credential is there.
        #expect(rig.keychain.keys.rest(scopeB, [other: FeedKeySealingTests.entry("bert", at: 2000)]))
        try rig.shelf.lay(FeedAuthSync.Resting(moments: [other: 2000, Self.premium: 2100]), of: "feedAuth", owner: scopeB)
        try rig.shelf.setHolding(.init(owner: scopeA), of: "feedAuth")

        // Unreadable: the hand-over holds, nothing replaced.
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        let restOfOther = "feedAuthRest.\(scopeB).\(other)"
        rig.keychain.unreadable = [restOfOther]
        rig.box.identity = Self.identityB
        rig.runner.followOwner(previous: scopeA)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna", "an unreadable rest replaced the live credential")
        #expect(try rig.shelf.holding(of: "feedAuth")?.replacing == true, "the open replacement is not left to finish")
        #expect(rig.keychain.keys.rested(scopeA, [Self.premium])?.credentials[Self.premium]?.user == "anna")

        // Readable again, one name missing: it goes on without it.
        rig.keychain.unreadable = []
        let fresh = FeedAuthSync(syncEnabled: { true }, keys: rig.keychain.keys,
                                 identity: { rig.box.identity?.scope }, shelf: rig.shelf)
        fresh.followOwner(previous: scopeA)
        #expect(rig.keychain.live[other]?.credentials.user == "bert", "the readable rest did not come in")
        #expect(rig.keychain.live[Self.premium] == nil, "A's credential stayed live under B")
        let shelfOfB = try rig.shelf.rest(FeedAuthSync.Resting.self, of: "feedAuth", owner: scopeB)
        #expect(shelfOfB?.moments.keys.sorted() == [other], "the missing name stayed on the shelf")
        #expect(try rig.shelf.holding(of: "feedAuth") == .init(owner: scopeB), "the hand-over held for a missing rest")
        withExtendedLifetime(fresh) {}
    }

    @Test("if a credential of the account before stays in place during the replacement, nothing is replaced and the round holds")
    func aRemovalThatDidNotLandHolds() {
        let suite = "feed-leave-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var items: [String: String] = ["feedAuth.a-key": "anna\ngeheim"]
        let replaced = PodcastFeedAuth.replaceForNewOwner(
            with: [:], leaving: ["a-key"], defaults: defaults,
            saving: { account, value, _ in items[account] = value; return true },
            reading: { items[$0].map { KeychainRead.value(Secret($0)) } ?? .missing },
            deleting: { _ in })
        #expect(!replaced, "a credential that did not leave counted as left")
        items = ["feedAuth.a-key": "anna\ngeheim"]
        #expect(PodcastFeedAuth.replaceForNewOwner(
            with: [:], leaving: ["a-key"], defaults: defaults,
            saving: { account, value, _ in items[account] = value; return true },
            reading: { items[$0].map { KeychainRead.value(Secret($0)) } ?? .missing },
            deleting: { items[$0] = nil }))
    }

    @Test("if an entry whose bytes do not decode stays in place during the replacement, it does not count as gone")
    func anUndecodableReadBackAfterARemovalHolds() {
        let suite = "feed-leave-undecodable-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let replaced = PodcastFeedAuth.replaceForNewOwner(
            with: [:], leaving: ["a-key"], defaults: defaults,
            saving: { _, _, _ in true },
            reading: { _ in .undecodable },
            deleting: { _ in })
        #expect(!replaced, "an item still there counted as left because its bytes do not decode")
    }

    /// How the incoming credential reads back after it was written.
    enum IncomingReadBack: CaseIterable { case missing, different, unreadable }

    @Test("if the incoming credential does not read back after writing, the live credential of the account before does not go",
          arguments: IncomingReadBack.allCases)
    func anIncomingCredentialNotReadBackReplacesNothing(_ readBack: IncomingReadBack) {
        let suite = "feed-incoming-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set(["a-key": 1000.0], forKey: PodcastFeedAuth.stampsKey)
        var items: [String: String] = ["feedAuth.a-key": "anna\ngeheim"]
        let incoming = ["b-key": FeedAuthBlock.Entry(credentials: .init(user: "bert", password: "pw"), at: 2000)]
        let replaced = PodcastFeedAuth.replaceForNewOwner(
            with: incoming, leaving: ["a-key"], defaults: defaults,
            saving: { account, value, _ in items[account] = value; return true },
            reading: { account in
                guard account == "feedAuth.b-key" else { return items[account].map { KeychainRead.value(Secret($0)) } ?? .missing }
                switch readBack {
                case .missing: return .missing
                case .different: return .value("bert\nanderes")
                case .unreadable: return .unreadable
                }
            },
            deleting: { items[$0] = nil })
        #expect(!replaced, "an incoming credential that did not read back counted as landed")
        #expect(items["feedAuth.a-key"] == "anna\ngeheim", "the live credential of the account before left")
        #expect(PodcastFeedAuth.moment(feedKey: "a-key", defaults: defaults) == 1000, "its moment was cleared")
        #expect(PodcastFeedAuth.moment(feedKey: "b-key", defaults: defaults) == nil, "the new one got a moment")
    }

    @Test("if the read-back after the removal is unreadable, the credential does not count as gone: nothing replaced, no moment cleared away")
    func anUnreadableReadBackAfterARemovalHolds() {
        let suite = "feed-leave-unreadable-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        defaults.set(["a-key": 1000.0], forKey: PodcastFeedAuth.stampsKey)
        let replaced = PodcastFeedAuth.replaceForNewOwner(
            with: [:], leaving: ["a-key"], defaults: defaults,
            saving: { _, _, _ in true }, reading: { _ in .unreadable }, deleting: { _ in })
        #expect(!replaced, "an unreadable read back counted as gone")
        #expect(PodcastFeedAuth.moment(feedKey: "a-key", defaults: defaults) == 1000, "the moment was cleared")
    }

    @Test("if a resting credential does not read back, nothing is replaced and the round holds")
    func anUnreadRestReplacesNothing() async throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        rig.runner.start(session: rig.session, by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }

        rig.keychain.restReadsBackWrong = true
        await switchTo(rig, Self.identityB, pots: &pots)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna", "a credential left without its rest")
        #expect(ownBlock(rig) == nil, "the held round put a block up in B's pot")
        #expect(try rig.shelf.holding(of: "feedAuth") == .init(owner: Self.identityA.scope))
        withExtendedLifetime(rig.runner) {}
    }

    @Test("if the person removes a credential, that touches only the live account; the switch to the other brings its credential")
    func thePersonsRemovalTouchesTheLiveAccountAlone() async throws {
        let rig = rig(feed: FeedKeySealingTests.feedK, code: nil)
        defer { rig.cleanup() }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        rig.keychain.signIn(Self.premium, user: "anna", at: 1000)
        rig.runner.start(session: rig.session, by: "witness")
        for _ in 0..<3 { await rig.session.refresh(by: "witness"); await rig.runner.settled() }
        await switchTo(rig, Self.identityB, pots: &pots)
        rig.keychain.signIn(Self.premium, user: "bert", at: 2000)
        _ = await rig.runner.noteLocalChange(by: "witness")
        await switchTo(rig, Self.identityA, pots: &pots)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "anna")

        // Under A the person removes the feed's sign-in.
        var deleted: [String] = []
        PodcastFeedAuth.set(feedKey: Self.premium, user: "", password: "", defaults: rig.keychain.defaults,
                            deleting: { deleted.append($0); rig.keychain.items[$0] = nil })
        #expect(deleted == ["feedAuth.\(Self.premium)"], "the removal reached past the live item: \(deleted)")
        #expect(rig.keychain.live[Self.premium] == nil)

        // B's credential still rests, and the way to B brings it.
        await switchTo(rig, Self.identityB, pots: &pots)
        #expect(rig.keychain.live[Self.premium]?.credentials.user == "bert", "B's hand-over held or lost B's credential")
        withExtendedLifetime(rig.runner) {}
    }

    /// The credential store knows its named removals: the person's own,
    /// and the change of account. A third needs its reason here first.
    nonisolated static let removalStock: [String: String] = [
        "set": "the person cleared the sign-in",
        "takeBack": "an add that failed takes back the sign-in it had just stored",
        "clearRest": "the account's own credentials are live again and settled, its resting copies go",
        "remove": "the person disconnected the feed",
        "replaceForNewOwner": "another account owns the device; the credential rests under the name of the account before, read back",
    ]

    /// A shelf with one rest file of `family` for `owner`, its bytes or a
    /// folder in its place.
    private func shelfWithRest(_ bytes: Data?) throws -> (RestingShelf, URL, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rest-\(UUID().uuidString)", isDirectory: true)
        let file = folder.appendingPathComponent("choices", isDirectory: true).appendingPathComponent("anna.json")
        if let bytes {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        } else {
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        }
        return (RestingShelf(directory: folder), file, folder)
    }

    @Test("a rest that cannot be read still holds")
    func anUnreadableRestStillHolds() throws {
        let (shelf, _, folder) = try shelfWithRest(nil)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: (any Error).self) { _ = try shelf.rest([String: Double].self, of: "choices", owner: "anna") }
    }

    @Test("a rest that was read and does not decode holds its owner and its error names the file")
    func anUndecodableRestHoldsAndNamesItsFile() throws {
        let (shelf, file, folder) = try shelfWithRest(Data("not json".utf8))
        defer { try? FileManager.default.removeItem(at: folder) }
        var said: String?
        do { _ = try shelf.rest([String: Double].self, of: "choices", owner: "anna") } catch { said = String(describing: error) }
        #expect(said?.contains("choices/anna.json") == true, "the hold does not name its file: \(said ?? "no error")")
        #expect(FileManager.default.fileExists(atPath: file.path), "the undecodable rest left its place")
    }
}
#endif
