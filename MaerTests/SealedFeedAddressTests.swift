// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Subscriptions whose address travels sealed, read by this build and
/// written as before. An entry that does not open is no subscription and no
/// unsubscribe, and goes back as it came.
@MainActor
struct SealedFeedAddressTests {
    /// The cases live in `Fixtures/Shared/feedauth/versiegelte-abos.json`,
    /// read by Swift and Kotlin alike.
    nonisolated static let all = SharedCases.cases("versiegelte-abos", area: "feedauth")
    nonisolated static func asking(_ ask: String) -> [SharedCase] { all.filter { $0.ask == ask } }

    nonisolated private static let address = "https://feeds.probe.example/privat?token=erfunden123"
    nonisolated private static let open = "https://feeds.probe.example/offen.xml"
    nonisolated private static let prefix = UserChoiceCatalog.subscriptionPrefix
    nonisolated private static let entry = prefix + PodcastIdentity.feedKey(address)
    nonisolated private static let k1 = Data((0..<32).map { UInt8($0) }), k2 = Data((0..<32).map { UInt8(200 - $0) })
    nonisolated private static let (t0, t1, t2) = (1_790_000_000_000.0, 1_790_000_001_000.0, 1_790_000_002_000.0)

    /// The key a case names: made by the rule of the file, or the answer without one.
    nonisolated private static func answer(_ name: String?) throws -> FeedKeyStore.Answer {
        switch name {
        case "missing": return .missing
        case "unreadable": return .unreadable
        default:
            let data = try CorpusFixture.data("versiegelte-abos", ext: "json", subdirectory: "Shared/feedauth")
            let file = try JSONDecoder().decode(JSONValue.self, from: data)
            let rule = try #require(name.flatMap { file["material"]?[$0] })
            let (first, step) = (try #require(rule["first"]?.int), try #require(rule["step"]?.int))
            return .held(Data(try (0..<32).map { try #require(UInt8(exactly: first + $0 * step)) }))
        }
    }

    /// The field as the service's JSON carries it.
    nonisolated private static func json(_ value: JSONValue) -> Any {
        switch value {
        case .null: NSNull()
        case .bool(let bool): bool
        case .int(let int): int
        case .string(let string): string
        case .array(let array): array.map(json)
        case .object(let object): object.mapValues(json)
        }
    }

    /// A document of the service, read by the app's own reader.
    nonisolated private static func blob(_ entries: [String: Any]) throws -> [String: Any] {
        try #require(MaerSyncChoiceWire.decode(try JSONSerialization.data(withJSONObject: ["entries": entries])))
    }

    nonisolated private static func sealed(_ address: String, _ key: Data) throws -> [String: Any] {
        ["z": String(decoding: try #require(FeedAuthCrypto.seal(Data(address.utf8), feed: key)), as: UTF8.self)]
    }

    @MainActor
    private final class Device {
        let cloud = UserChoiceFakeCloud()
        let own = OwnDefaults()
        let sync: UserChoiceCloudSync
        var added: [(feedURL: String, t: Double)] = []
        var removed: [String] = []
        /// What the page was told by the rounds.
        var needsPassword: Bool? { told.last }
        private(set) var told: [Bool] = []
        var key: FeedKeyStore.Answer

        init(_ entries: [String: Any], key: FeedKeyStore.Answer, subscribed: [String] = []) throws {
            self.key = key
            cloud.storage[UserChoiceCloudSync.blobKey] = try SealedFeedAddressTests.blob(entries)
            var ask: () -> FeedKeyStore.Answer = { .missing }
            var tell: (Bool) -> Void = { _ in }
            sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true }, now: { SealedFeedAddressTests.t2 + 5_000 },
                                       idFormSettled: { true }, feedKey: { ask() }, sealedFeedsRead: { tell($0) })
            ask = { [unowned self] in self.key }
            tell = { [unowned self] in self.told.append($0) }
            let held = Dictionary(uniqueKeysWithValues: subscribed.map { (PodcastIdentity.feedKey($0), $0) })
            sync.localSubscriptions = { held }
            sync.subscriptionAdopter = { [unowned self] in self.added += $0; self.removed += $1 }
        }

        var blob: [String: Any] { cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:] }
        /// The document as it goes out to the service.
        func wire() throws -> [String: [String: Any]] {
            let object = try JSONSerialization.jsonObject(with: MaerSyncChoiceWire.encode(blob)) as? [String: Any]
            return try #require(object?["entries"] as? [String: [String: Any]])
        }
        func sealedText(_ entry: String) throws -> String? { (try wire()[entry]?["v"] as? [String: Any])?["z"] as? String }
    }

    // MARK: - Opening

    @Test("shared cases: ten to open, nine to decide, six for the page")
    func casesLoaded() {
        #expect(["open", "decide", "standing"].map { Self.asking($0).count } == [10, 9, 6])
        #expect(Self.all.count == 25)
    }

    @Test("shared cases: an entry opens to its address or stays as it came, and never reads as an unsubscribe", arguments: asking("open"))
    func opening(_ c: SharedCase) throws {
        let input = try c.value("input")
        let key = Self.prefix + (try #require(input["entry"]?.string))
        let blob = try Self.blob([key: ["t": Self.t1, "v": Self.json(try #require(input["value"]))]])
        let answer = try Self.answer(input["key"]?.string)
        let read = SealedFeedAddress.document(blob) { answer }.over(blob)
        let entry = try #require(UserChoiceEntry.from(plist: read[key]), "\(c.slug): the entry is gone")
        #expect(entry.t == Self.t1)
        #expect(entry.value?.text == c["expect"]?.string, "\(c.slug)")
        #expect(entry.unknownKind == (c["expect"]?.isNull ?? true), "\(c.slug): an entry that does not open reads as an unsubscribe")
    }

    @Test("the key is asked once for a document with sealed entries, and never for one without")
    func theKeyIsAskedOnlyWhenNeeded() throws {
        var asked = 0
        let key = { asked += 1; return FeedKeyStore.Answer.held(Self.k1) }
        _ = SealedFeedAddress.document(try Self.blob([Self.entry: ["t": Self.t1, "v": ["s": Self.address]]]), key: key)
        #expect(asked == 0)
        let other = "https://feeds.probe.example/zwei?token=erfunden789"
        let two = try Self.blob([Self.entry: ["t": Self.t1, "v": Self.sealed(Self.address, Self.k1)],
                                 Self.prefix + PodcastIdentity.feedKey(other): ["t": Self.t1, "v": Self.sealed(other, Self.k1)]])
        #expect(SealedFeedAddress.document(two, key: key).opened.count == 2)
        #expect(asked == 1)
    }

    // MARK: - Deciding

    @Test("shared cases: a round decides over the opened address, and over an entry it cannot open by its moment alone", arguments: asking("decide"))
    func deciding(_ c: SharedCase) throws {
        let input = try c.value("input")
        let subscribed = input["subscribed"]?.bool == true
        let wireEntry = Self.json(try #require(input["entry"]))
        let device = try Device([Self.entry: wireEntry], key: Self.answer(input["key"]?.string), subscribed: subscribed ? [Self.address] : [])
        defer { device.own.remove() }
        let feed = PodcastIdentity.feedKey(Self.address)
        if let stamp = input["stamp"]?.int { device.sync._seedStampsForWitness([Self.entry: Double(stamp)]) }
        if let at = input["removedAt"]?.int { device.own.defaults.set([feed: Double(at)], forKey: UserChoiceCloudSync.removalRecordKey) }
        let before = try device.sealedText(Self.entry)
        device.sync.reconcile()

        let expected = try #require(c["expect"]?.string)
        #expect(device.added.map(\.feedURL) == (expected == "offer" ? [Self.address] : []), "\(c.slug)")
        #expect(device.added.allSatisfy { $0.t == Self.t1 }, "\(c.slug): offered with another moment")
        #expect(device.removed == (expected == "remove" ? [feed] : []), "\(c.slug)")
        let stamp = device.sync.localStamps()?[Self.entry]
        switch expected {
        case "stamp", "remove": #expect(stamp == Self.t1, "\(c.slug)")
        case "offer": #expect(stamp == nil, "\(c.slug): stamped before the feed is followed")
        case "nothing": #expect(stamp == input["stamp"]?.int.map(Double.init), "\(c.slug)")
        default: break
        }
        let after = try #require(try device.wire()[Self.entry])
        if expected == "tombstone" {
            #expect(after["v"] == nil && after["t"] as? Double == Self.t2, "\(c.slug): the unsubscribe did not go out")
        } else {
            #expect(try device.sealedText(Self.entry) == before, "\(c.slug): the envelope did not stay as it came")
            #expect(after["t"] as? Double == Self.t1, "\(c.slug)")
        }
    }

    // MARK: - Reading and writing back

    @Test("a document goes back entry for entry as it came, with the key and without it", arguments: [true, false])
    func theDocumentGoesBackAsItCame(hasKey: Bool) throws {
        let entries: [String: Any] = [
            Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)],
            Self.prefix + PodcastIdentity.feedKey(Self.open): ["t": Self.t1, "v": ["s": Self.open]],
            Self.prefix + "00000000000000aa": ["t": Self.t0],
            "podcastSort.feed:one": ["t": Self.t1, "v": ["b": true]],
        ]
        let device = try Device(entries, key: hasKey ? .held(Self.k1) : .missing, subscribed: [Self.address, Self.open])
        defer { device.own.remove() }
        let before = try device.wire()
        device.sync.reconcile()
        // A choice of its own makes the device write the whole document.
        device.own.defaults.set(true, forKey: "podcastSort.feed:two")
        device.sync.noteScalar(key: "podcastSort.feed:two", value: true)
        device.sync.reconcile()
        let after = try device.wire()
        #expect(after["podcastSort.feed:two"] != nil, "the precondition: the document was written")
        for (key, entry) in before {
            #expect(NSDictionary(dictionary: after[key] ?? [:]) == NSDictionary(dictionary: entry), "\(key)")
        }
    }

    @Test("subscribing to a feed that stands sealed in the document says nothing new: no new moment, no open address")
    func theSameStatementIsRecognised() throws {
        let device = try Device([Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)]], key: .held(Self.k1), subscribed: [Self.address])
        defer { device.own.remove() }
        device.sync.noteSubscription(feedURL: Self.address, subscribed: true)
        #expect(try device.sealedText(Self.entry) != nil, "the open address went over the sealed one")
        #expect(device.sync.localStamps()?[Self.entry] == Self.t1)
    }

    @Test("a new subscription is written open as before, and an unsubscribe needs no key", arguments: ["held", "missing", "unreadable"])
    func whatThisBuildWrites(key: String) throws {
        let answer: FeedKeyStore.Answer = key == "held" ? .held(Self.k1) : key == "missing" ? .missing : .unreadable
        let fresh = try Device([:], key: answer, subscribed: [Self.address])
        defer { fresh.own.remove() }
        fresh.sync.noteSubscription(feedURL: Self.address, subscribed: true)
        #expect((try fresh.wire()[Self.entry]?["v"] as? [String: Any])?["s"] as? String == Self.address)

        let leaving = try Device([Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)]], key: answer)
        defer { leaving.own.remove() }
        leaving.sync.noteSubscription(feedURL: Self.address, subscribed: false)
        let gone = try #require(try leaving.wire()[Self.entry])
        #expect(gone["v"] == nil && (gone["t"] as? Double ?? 0) > Self.t1, "the unsubscribe waits for a key")
    }

    // MARK: - The forms that would unsubscribe

    /// How a version before 3.11 reads an entry of a subscription: without
    /// `v` it is an unsubscribe, and so is every kind it knows that is no
    /// text; a kind it does not know stays as it came.
    nonisolated private static func anEarlierVersionUnsubscribes(_ entry: [String: Any]) -> Bool {
        guard let value = entry["v"] as? [String: Any], let kind = value.first?.key, value.count == 1 else { return true }
        return ["b", "i", "d", "l", "x"].contains(kind)
    }

    @Test("a sealed address beside v reads as an unsubscribe here too, so the envelope stands inside v")
    func theFieldBesideTheValue() throws {
        let envelope = try #require(try Self.sealed(Self.address, Self.k1)["z"])
        let beside: [String: Any] = ["t": Self.t1, "z": envelope], inside: [String: Any] = ["t": Self.t1, "v": ["z": envelope]]
        #expect(Self.anEarlierVersionUnsubscribes(beside))
        #expect(!Self.anEarlierVersionUnsubscribes(inside))
        let harmed = try Device([Self.entry: beside], key: .held(Self.k1), subscribed: [Self.address])
        defer { harmed.own.remove() }
        harmed.sync._seedStampsForWitness([Self.entry: Self.t0])
        harmed.sync.reconcile()
        #expect(harmed.removed == [PodcastIdentity.feedKey(Self.address)], "a missing v is an unsubscribe in every version")
        let kept = try Device([Self.entry: inside], key: .held(Self.k1), subscribed: [Self.address])
        defer { kept.own.remove() }
        kept.sync._seedStampsForWitness([Self.entry: Self.t0])
        kept.sync.reconcile()
        #expect(kept.removed.isEmpty)
    }

    @Test("an envelope of the kind x is read as an unsubscribe by earlier versions, so the kind is z and no value of this build carries it")
    func theKindOfData() throws {
        let envelope = try #require(try Self.sealed(Self.address, Self.k1)["z"] as? String)
        #expect(Self.anEarlierVersionUnsubscribes(["t": Self.t1, "v": ["x": Data(envelope.utf8).base64EncodedString()]]))
        #expect(SealedFeedAddress.kind == "z" && MaerSyncChoiceWire.untagged([SealedFeedAddress.kind: envelope]) == nil,
                "an app from 3.5 on knows no such kind and hands it back")
        let asData = try Device([Self.entry: ["t": Self.t1, "v": ["x": Data(envelope.utf8).base64EncodedString()]]], key: .held(Self.k1), subscribed: [Self.address])
        defer { asData.own.remove() }
        asData.sync._seedStampsForWitness([Self.entry: Self.t0])
        asData.sync.reconcile()
        #expect(asData.added.isEmpty && asData.removed.isEmpty, "data is no address and no unsubscribe here")
    }

    @Test("whatever the key answers, no subscription goes out in a form an earlier version reads as an unsubscribe",
          arguments: ["held", "foreign", "missing", "unreadable"])
    func noSubscriptionGoesOutAsAnUnsubscribe(key: String) throws {
        let answers: [String: FeedKeyStore.Answer] = ["held": .held(Self.k1), "foreign": .held(Self.k2), "missing": .missing, "unreadable": .unreadable]
        let second = "https://feeds.probe.example/private/erfunden456/feed.xml"
        let device = try Device([Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)]],
                                key: try #require(answers[key]), subscribed: [Self.address, Self.open, second])
        defer { device.own.remove() }
        device.sync._seedStampsForWitness([Self.entry: Self.t0])
        device.sync.noteSubscription(feedURL: second, subscribed: true)
        for _ in 0..<2 { device.sync.reconcile() }
        let subscriptions = try device.wire().filter { $0.key.hasPrefix(Self.prefix) }
        #expect(subscriptions.count == 3)
        for (key, entry) in subscriptions { #expect(!Self.anEarlierVersionUnsubscribes(entry), "\(key): \(entry.keys.sorted())") }
    }

    // MARK: - What the page says

    @Test("shared cases: the page says it only when no address opens and one is sealed with another password", arguments: asking("standing"))
    func thePage(_ c: SharedCase) throws {
        let input = try c.value("input")
        let values = try #require(input["values"]?.strings)
        var entries: [String: Any] = [:]
        for (index, value) in values.enumerated() {
            entries[index == 0 ? Self.entry : Self.prefix + "00000000000000b\(index)"] = ["t": Self.t1, "v": ["z": value]]
        }
        let device = try Device(entries, key: Self.answer(input["key"]?.string))
        defer { device.own.remove() }
        device.sync.reconcile()
        #expect(device.needsPassword == c["expect"]?.bool, "\(c.slug)")
    }

    @Test("once the key fits the page falls silent, and a document without sealed addresses says nothing")
    func theSentenceGoes() throws {
        let device = try Device([Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)]], key: .missing)
        defer { device.own.remove() }
        device.sync.reconcile()
        #expect(device.needsPassword == true)
        device.key = .held(Self.k1)
        device.sync.reconcile()
        #expect(device.needsPassword == false)
        #expect(device.added.map(\.feedURL) == [Self.address], "the subscription waited for the key and does not come in")
        let plain = try Device([Self.entry: ["t": Self.t1, "v": ["s": Self.address]]], key: .missing)
        defer { plain.own.remove() }
        plain.sync.reconcile()
        #expect(plain.needsPassword == false)
    }

    @Test("sealed addresses that need the password bring the sentence of the credentials, and never over a switch, a missing account or a newer build")
    func theStanding() {
        func standing(_ block: FeedAuthStanding.Block, on: Bool = true, service: Bool = true) -> FeedAuthStanding.Standing {
            FeedAuthStanding.standing(syncAcrossDevices: on, hasService: service, block: block, sealedFeedsNeedPassword: true)
        }
        #expect(standing(.none) == .needsCode && standing(.opens) == .needsCode && standing(.sealedForAnother) == .needsCode)
        #expect(standing(.newerFormat(9)) == .newerBuild(9))
        #expect(standing(.none, on: false) == .switchedOff && standing(.none, service: false) == .noService)
        let runner = FeedAuthSync(syncEnabled: { false })
        runner.noteSealedFeeds(needPassword: true)
        #expect(runner.sealedFeedsNeedPassword)
        runner.noteSealedFeeds(needPassword: false)
        #expect(!runner.sealedFeedsNeedPassword)
    }

    // MARK: - The key

    @Test("the key of the feeds is there, missing or unreadable, and the three stay apart", .ownStores)
    func theThreeAnswers() throws {
        let base = try #require(URL(string: "https://sync-\(UUID().uuidString.lowercased()).example"))
        let keychain = try #require(OwnStores.current).keychain
        #expect(FeedKeyStore.answer(for: base) == .missing)
        FeedKeyStore.keep(Self.k1, for: base)
        #expect(FeedKeyStore.answer(for: base) == .held(Self.k1) && FeedKeyStore.held(for: base) == Self.k1)
        keychain.lock()
        #expect(FeedKeyStore.answer(for: base) == .unreadable, "a locked keychain reads as a missing key")
        #expect(FeedKeyStore.held(for: base) == nil)
    }

    // MARK: - No line names an address

    @Test("the line about the sealed addresses counts them and names none")
    func theLineNamesNoAddress() throws {
        let since = Date()
        let device = try Device([Self.entry: ["t": Self.t1, "v": try Self.sealed(Self.address, Self.k1)]], key: .unreadable)
        defer { device.own.remove() }
        device.sync.reconcile()
        let lines = try AppLogLines.library(since: since, prefix: "CHOICE")
        #expect(lines.contains { $0.contains("sealed subscriptions left as they came=1") && $0.contains("keyUnreadable=1") }, "\(lines)")
        #expect(!lines.contains { $0.contains("erfunden") || $0.contains("feeds.probe") }, "a line names the address")
    }
}
#endif
