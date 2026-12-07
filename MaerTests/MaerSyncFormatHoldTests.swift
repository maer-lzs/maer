// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A 409 for a document written in a newer form: the kind rests until a
/// build reads that form, instead of writing again on every occasion. After
/// a 409 the carrier asks for the document once; its `X-Maer-Format` says
/// which gate refused. A form not newer is the gate of a shrink, as before.
@MainActor
struct MaerSyncFormatHoldTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    private let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
    private let olderForm = "written at a newer format"

    private func suite() -> (UserDefaults, String) {
        let name = "format-hold-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func session(_ transport: FakeTransport, defaults: UserDefaults,
                         ownFormats: [String: Int]? = nil) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                        access: { access }, deviceId: { "dev-a" }, defaults: defaults,
                        ownFormats: ownFormats)
    }

    /// The stands of another device, in a form this build does not read.
    private func newerStands(_ transport: FakeTransport) throws {
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] =
            .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: MaerSyncStandsWire.format + 1, version: 1)
    }

    private func writes(_ transport: FakeTransport, _ kind: String) -> Int {
        transport.writes.filter { $0.kind == kind }.count
    }

    @Test("the rule reads the vectors the other platforms take byte for byte", .needsTheSources)
    func theRuleFollowsTheVectors() throws {
        let url = SourceTree.root.appendingPathComponent("MaerTests/Fixtures/MaerSyncFormatHold/vektoren.json")
        let table = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(table["faelle"] as? [[String: Any]])
        #expect(cases.count == 6)
        for item in cases {
            let own = try #require(item["eigene"] as? Int)
            let stored = item["gespeicherte"] as? Int
            let rests = try #require(item["ruht"] as? Bool)
            #expect(MaerSyncFormatHold.rests(own: own, stored: stored) == rests, "\(item)")
        }
    }

    @Test("a refusal at a newer form lets the stands rest: no write on the next occasions")
    func aRefusalAtANewerFormHoldsTheKind() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.formatHolds[MaerSyncSession.standsKind] == MaerSyncStandsWire.format + 1, "the stands do not rest")
        let first = writes(transport, MaerSyncSession.standsKind)
        #expect(first <= 1)
        for i in 0..<5 {
            carrier.write(upserts: ["rss:a:\(i + 2)": [Double(i), 2_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
        }
        #expect(writes(transport, MaerSyncSession.standsKind) == first, "the resting stands wrote on an occasion")
    }

    @Test("a refusal that is the gate of a shrink lets nothing rest, as before")
    func aRefusalThatIsAShrinkDoesNotHold() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.refuseEveryWrite = "shrank below the floor"
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        let first = writes(transport, MaerSyncSession.standsKind)
        carrier.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.formatHolds.isEmpty)
        #expect(writes(transport, MaerSyncSession.standsKind) > first, "a shrink refusal stopped the writes")
        #expect(s.lastRefusal?.kind == MaerSyncSession.standsKind)
    }

    @Test("the rest outlasts a launch, and the page reads its refusal sentence")
    func theHoldOutlastsALaunch() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let before = MaerSyncStandCarrier(session: session(transport, defaults: defaults))
        before.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await before.refresh(by: "witness")
        let written = writes(transport, MaerSyncSession.standsKind)

        let s = session(transport, defaults: defaults)
        #expect(s.formatHolds[MaerSyncSession.standsKind] != nil, "the rest did not outlast the launch")
        #expect(s.lastRefusal?.kind == MaerSyncSession.standsKind, "the page has no line for the resting kind")
        #expect(s.lastRefusal?.reason == olderForm, "the line is not the refusal sentence")
        let after = MaerSyncStandCarrier(session: s)
        after.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await after.refresh(by: "witness")
        #expect(writes(transport, MaerSyncSession.standsKind) == written, "the resting stands wrote after a launch")
    }

    @Test("a build that reads the form ends the rest and sends what waited, in one write")
    func aBuildThatReadsTheFormLifts() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let resting = session(transport, defaults: defaults)
        let before = MaerSyncStandCarrier(session: resting)
        before.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await before.refresh(by: "witness")
        before.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await before.refresh(by: "witness")
        try #require(resting.formatHolds[MaerSyncSession.standsKind] != nil, "the stands never rested")
        transport.refuseEveryWrite = nil
        let written = writes(transport, MaerSyncSession.standsKind)

        let s = session(transport, defaults: defaults,
                        ownFormats: [MaerSyncSession.standsKind: MaerSyncStandsWire.format + 1])
        #expect(s.formatHolds.isEmpty, "the build that reads the form still rests")
        await MaerSyncStandCarrier(session: s).refresh(by: "witness")
        #expect(writes(transport, MaerSyncSession.standsKind) == written + 1)
        let stored = try transport.stands()
        #expect(stored["rss:a:1"] != nil && stored["rss:a:2"] != nil, "what waited did not go out")
        #expect(!s.refusalWaitsForUpdate, "the page still says the stands wait for an update")
    }

    // MARK: - A record of the rests that does not read

    /// The stands rest after a refusal; the key their rest is stored under.
    private func restingRecord(_ transport: FakeTransport, defaults: UserDefaults) async throws -> String {
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let before = MaerSyncStandCarrier(session: session(transport, defaults: defaults))
        before.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await before.refresh(by: "witness")
        return try #require(defaults.dictionaryRepresentation().keys.first { $0.contains(MaerSyncSession.restsKey) },
                            "the precondition: the rest is stored")
    }

    /// The stored record with one entry replaced by something that is no rest.
    private func breakEntry(_ kind: String, under key: String, in defaults: UserDefaults) throws -> Data {
        let data = try #require(defaults.data(forKey: key))
        var record = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        record[kind] = "not a rest"
        let broken = try JSONSerialization.data(withJSONObject: record)
        defaults.set(broken, forKey: key)
        return broken
    }

    @Test("a record of the rests that does not read keeps the stands from writing until a fetch decides, without a sentence")
    func anUnreadableRecordKeepsResting() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        defaults.set(Data("not a record".utf8), forKey: key)
        let written = writes(transport, MaerSyncSession.standsKind)

        let s = session(transport, defaults: defaults)
        let after = MaerSyncStandCarrier(session: s)
        after.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await after.refresh(by: "witness")
        #expect(writes(transport, MaerSyncSession.standsKind) == written, "the stands wrote again after an unreadable record")
        #expect(s.formatHolds[MaerSyncSession.standsKind] == MaerSyncStandsWire.format + 1, "the fetch did not let the stands rest")
        #expect(s.lastRefusal == nil, "the page shows a sentence for a rest it could not read")
    }

    @Test("an entry that does not read takes no other kind's rest with it")
    func aBrokenEntryLeavesTheOthers() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        _ = try breakEntry(MaerSyncSession.playlistsKind, under: key, in: defaults)

        let s = session(transport, defaults: defaults)
        #expect(s.formatHolds[MaerSyncSession.standsKind] == MaerSyncStandsWire.format + 1, "a broken entry took the stands' rest with it")
        #expect(s.lastRefusal?.reason == olderForm, "the page lost the stands' sentence")
    }

    @Test("an unreadable entry stays stored while its kind waits for a fetch, even when another rest ends")
    func theRecordStaysUntilAFetchDecides() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        let broken = try breakEntry(MaerSyncSession.playlistsKind, under: key, in: defaults)

        let s = session(transport, defaults: defaults,
                        ownFormats: [MaerSyncSession.standsKind: MaerSyncStandsWire.format + 1])
        #expect(s.formatHolds[MaerSyncSession.standsKind] == nil, "the precondition: the stands' rest ended at the start")
        #expect(defaults.data(forKey: key) == broken, "the unreadable entry was dropped before a fetch decided its kind")
    }

    @Test("an unreadable record and a document this build reads: the fetch ends the wait, what waited goes in one write")
    func aReadableDocumentEndsTheWait() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        defaults.set(Data("not a record".utf8), forKey: key)
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] =
            .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: MaerSyncStandsWire.format, version: 1)
        transport.refuseEveryWrite = nil
        let written = writes(transport, MaerSyncSession.standsKind)

        let s = session(transport, defaults: defaults)
        let after = MaerSyncStandCarrier(session: s)
        after.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await after.refresh(by: "witness")
        #expect(writes(transport, MaerSyncSession.standsKind) == written + 1, "what waited did not go in one write")
        #expect(s.formatHolds.isEmpty, "the stands still rest after a document in a form this build reads")
        #expect(try transport.stands()["rss:a:2"] != nil)
    }

    // MARK: - A kind this build does not know

    /// The stored record with an entry under a kind no build of today knows.
    private func addForeign(_ entry: Any, under key: String, in defaults: UserDefaults) throws {
        let data = try #require(defaults.data(forKey: key))
        var record = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        record["newkind"] = entry
        defaults.set(try JSONSerialization.data(withJSONObject: record), forKey: key)
    }

    /// The entry stored under `newkind`, as JSON.
    private func foreign(under key: String, in defaults: UserDefaults) -> NSDictionary? {
        guard let data = defaults.data(forKey: key),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return record["newkind"] as? NSDictionary
    }

    @Test("an entry under a kind this build does not know is skipped, not unknown")
    func aForeignKindIsSkipped() throws {
        let rest = try JSONEncoder().encode(MaerSyncRest(format: 3, reason: "r", at: 1))
        let restJSON = try #require(String(data: rest, encoding: .utf8))
        let data = Data("{\"\(MaerSyncSession.standsKind)\":\(restJSON),\"newkind\":{\"format\":\"x\"}}".utf8)
        let read = MaerSyncRestRecord.read(data, kinds: MaerSyncSession.allKinds)
        #expect(read.unread.isEmpty, "a kind this build does not know counts as unknown: \(read.unread)")
        #expect(Set(read.rests.keys) == [MaerSyncSession.standsKind], "the foreign kind went among the rests")
        #expect(read.trouble == nil)
    }

    @Test("with a foreign entry in the record a rest that ends is written again, and the foreign entry stays")
    func aForeignKindLetsTheRestsBeWritten() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        try addForeign(["format": "x"], under: key, in: defaults)

        let s = session(transport, defaults: defaults,
                        ownFormats: [MaerSyncSession.standsKind: MaerSyncStandsWire.format + 1])
        #expect(s.formatHolds.isEmpty, "the precondition: the stands' rest ended at the start")
        let data = try #require(defaults.data(forKey: key), "the record with the foreign entry was removed")
        let record = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(record[MaerSyncSession.standsKind] == nil, "the ended rest was not written: the record stays as stored")
        #expect(foreign(under: key, in: defaults) == ["format": "x"], "the foreign entry did not stay without an own rest")
    }

    @Test("a foreign entry is carried as stored and never rests on this build")
    func aForeignEntryIsCarriedAsStored() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let key = try await restingRecord(transport, defaults: defaults)
        let entry: NSDictionary = ["format": 9, "reason": "r", "at": 1, "since": "a newer build"]
        try addForeign(entry, under: key, in: defaults)

        let s = session(transport, defaults: defaults)
        #expect(s.formatHolds["newkind"] == nil, "a kind this build does not know rests on this build")
        #expect(s.formatHolds[MaerSyncSession.standsKind] != nil, "the precondition: the stands rest")
        // A build that reads the stands' form ends their rest and writes the record anew.
        let ended = session(transport, defaults: defaults,
                            ownFormats: [MaerSyncSession.standsKind: MaerSyncStandsWire.format + 1])
        #expect(ended.formatHolds[MaerSyncSession.standsKind] == nil, "the precondition: the stands' rest ended")
        #expect(foreign(under: key, in: defaults) == entry, "the foreign entry was not carried as stored")
    }

    @Test("Fence: a foreign kind in the record is a line of state", .needsTheSources)
    func aForeignKindSaysSo() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let start = try #require(source.range(of: "private func loadRests()"), "the reading of the rests")
        let end = try #require(source.range(of: "private func saveRests()"), "the end of the reading")
        let body = source[start.lowerBound..<end.lowerBound]
        #expect(body.contains("Logger.library.info(\"MAERSYNC rests carry unknown kinds"), "a foreign kind is carried without a line of state")
    }

    @Test("Fence: reading and writing the rests do not fail without a line in the log", .needsTheSources)
    func theRestsFailAloud() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let start = try #require(source.range(of: "private func loadRests()"), "the reading of the rests")
        let end = try #require(source.range(of: "private func showRest()"), "the end of the writing")
        let body = source[start.lowerBound..<end.lowerBound]
        #expect(!body.contains("try?"), "the rests read or write through a silent try?")
        #expect(body.contains("rests unreadable"), "an unreadable record has no line in the log")
        #expect(body.contains("rests not written"), "a record that does not encode has no line in the log")
    }

    // MARK: - The sentence under a refusal

    @Test("the rule: a kind that rests waits for an update, every other one tries again")
    func theFooterRule() {
        let holds = [MaerSyncSession.standsKind: 3]
        #expect(MaerSyncRefusalFooter.of(kind: MaerSyncSession.standsKind, formatHolds: holds) == .waitsForUpdate)
        #expect(MaerSyncRefusalFooter.of(kind: MaerSyncSession.playlistsKind, formatHolds: holds) == .triesAgain,
                "another kind rests, this one tries again")
        #expect(MaerSyncRefusalFooter.of(kind: MaerSyncSession.standsKind, formatHolds: [:]) == .triesAgain)
    }

    @Test("a refusal at a newer form waits for an update; the refusal of a shrink tries again")
    func theSessionNamesTheFooterOfItsRefusal() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        try #require(s.lastRefusal?.kind == MaerSyncSession.standsKind)
        #expect(s.refusalWaitsForUpdate, "the refusal of a resting kind says it tries again")

        let (shrinkDefaults, shrinkName) = suite()
        defer { shrinkDefaults.removePersistentDomain(forName: shrinkName) }
        let shrinking = FakeTransport()
        shrinking.refuseEveryWrite = "shrank below the floor"
        let other = session(shrinking, defaults: shrinkDefaults)
        let otherCarrier = MaerSyncStandCarrier(session: other)
        otherCarrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await otherCarrier.refresh(by: "witness")
        try #require(other.lastRefusal?.kind == MaerSyncSession.standsKind)
        #expect(!other.refusalWaitsForUpdate, "the refusal of a shrink says it waits for an update")
    }

    @Test("after a launch the page still reads that the resting kind waits for an update")
    func theFooterOutlastsALaunch() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let before = MaerSyncStandCarrier(session: session(transport, defaults: defaults))
        before.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await before.refresh(by: "witness")
        let s = session(transport, defaults: defaults)
        try #require(s.lastRefusal?.kind == MaerSyncSession.standsKind)
        #expect(s.refusalWaitsForUpdate, "after a launch the resting kind says it tries again")
    }

    @Test("the page chooses the sentence under a refusal through the rule, in one place", .needsTheSources)
    func thePageChoosesThroughTheRule() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/MaerSyncSettingsView.swift")
        #expect(page.components(separatedBy: "refusalFooterText(").count == 3, "one definition and one use")
        #expect(page.contains("case .waitsForUpdate"), "the page does not name the case of a resting kind")
        let session = try FetchAnswerTests.squeezedSource("Sources/Networking/MaerSyncCarriers.swift")
        #expect(session.contains("MaerSyncRefusalFooter.of(kind:"), "the session does not ask the rule")
    }

    @Test("what is noted while the kind rests waits, and goes out once the document is gone")
    func theQueueIsKeptWhileHeld() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        for i in 0..<3 {
            carrier.write(upserts: ["rss:q:\(i)": [Double(i), 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
        }
        try #require(s.formatHolds[MaerSyncSession.standsKind] != nil, "the stands never rested")
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] = nil
        transport.refuseEveryWrite = nil
        await carrier.refresh(by: "witness")
        await carrier.refresh(by: "witness")
        let stored = try transport.stands()
        #expect(Set(stored.keys).isSuperset(of: ["rss:q:0", "rss:q:1", "rss:q:2"]), "what waited was lost")
    }

    /// The page says "the service refused a write", so the rest begins at
    /// the refusal, not at the fetch: the fetch takes the version and none
    /// of the body, and the next write meets the gate of the form.
    @Test("a document in a newer form is not taken, and the next write's refusal starts the rest")
    func aFetchAtANewerFormTakesNothing() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        await carrier.refresh(by: "witness")
        #expect(carrier.stands()["rss:x:1"] == nil, "a document in a newer form was read as this build's")
        transport.refuseEveryWrite = olderForm
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(transport.writes.last?.ifMatch == "1", "the write did not name the version of the newer document")
        #expect(s.formatHolds[MaerSyncSession.standsKind] == MaerSyncStandsWire.format + 1)
        #expect(s.lastRefusal?.reason == olderForm)
    }

    @Test("a document gone, or in a form not newer, ends the rest")
    func aDocumentGoneOrOlderLifts() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        try #require(s.formatHolds[MaerSyncSession.standsKind] != nil)
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] =
            .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: MaerSyncStandsWire.format, version: 2)
        await carrier.refresh(by: "witness")
        #expect(s.formatHolds.isEmpty, "a document in this build's form did not end the rest")
    }

    @Test("the playlists rest the same way")
    func thePlaylistsRest() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.playlistsKind, "")] =
            .init(body: Data("later".utf8), format: MaerSyncPlaylistWire.format + 1, version: 1)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        for i in 0..<3 {
            s.writePlaylists(Data("own \(i)".utf8), by: "witness")
            await s.refresh(by: "witness")
        }
        #expect(writes(transport, MaerSyncSession.playlistsKind) <= 1, "the resting playlists wrote again")
        #expect(s.formatHolds[MaerSyncSession.playlistsKind] != nil)
    }

    @Test("the choices rest the same way")
    func theChoicesRest() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.choicesKind, "")] =
            .init(body: Data("later".utf8), format: MaerSyncChoiceWire.format + 1, version: 1)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        for i in 0..<3 {
            s.writeChoices(Data("own \(i)".utf8), by: "witness")
            await s.refresh(by: "witness")
        }
        #expect(writes(transport, MaerSyncSession.choicesKind) <= 1, "the resting choices wrote again")
        #expect(s.formatHolds[MaerSyncSession.choicesKind] != nil)
    }

    @Test("a family with a scope rests the same way")
    func aScopedFamilyRests() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.statsKind, "dev-a")] =
            .init(body: Data("later".utf8), format: MaerSyncStatsWire.format + 1, version: 1)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        for i in 0..<3 {
            s.writeStats(Data("own \(i)".utf8), deviceId: "dev-a", by: "witness")
            await s.refresh(by: "witness")
        }
        #expect(writes(transport, MaerSyncSession.statsKind) == 1, "the resting statistics wrote again")
        #expect(s.formatHolds[MaerSyncSession.statsKind] != nil)
    }

    @Test("a rest asks for the document once, not on every occasion")
    func theHoldAsksOnce() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.statsKind, "dev-a")] =
            .init(body: Data("later".utf8), format: MaerSyncStatsWire.format + 1, version: 1)
        transport.refuseEveryWrite = olderForm
        let s = session(transport, defaults: defaults)
        s.writeStats(Data("own".utf8), deviceId: "dev-a", by: "witness")
        await s.refresh(by: "witness")
        let asked = transport.fetches.filter { $0 == FakeTransport.key(MaerSyncSession.statsKind, "dev-a") }.count
        #expect(asked == 1, "the refusal did not ask for the document once: \(asked)")
        try #require(s.formatHolds[MaerSyncSession.statsKind] != nil, "the statistics never rested")
        for i in 0..<4 {
            s.writeStats(Data("own \(i)".utf8), deviceId: "dev-a", by: "witness")
            await s.refresh(by: "witness")
        }
        #expect(transport.fetches.filter { $0 == FakeTransport.key(MaerSyncSession.statsKind, "dev-a") }.count == asked,
                "the rest asked again on an occasion")
    }

    @Test("every refused write goes through the one rule, and no write path passes a rest", .needsTheSources)
    func everyRefusalGoesThroughTheRule() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let refusals = source.components(separatedBy: "case .refused(let reason):").dropFirst()
        // Three write paths: the stands, the whole documents (playlists and
        // choices, one path since they were twins) and the families per device.
        #expect(refusals.count == 3, "the fence finds \(refusals.count) refusals")
        for branch in refusals {
            let body = branch.components(separatedBy: "} catch {").first ?? branch
            #expect(body.contains("await restsAfterRefusal("), "a refusal passes the rule: \(body.prefix(100))")
        }
        for send in ["private func sendStands(", "private func sendWhole(",
                     "private func send(_ family: ScopedFamily"] {
            let body = source.components(separatedBy: send).dropFirst().first ?? ""
            let head = body.components(separatedBy: "while generation").first ?? body
            #expect(head.contains("formatHolds["), "\(send) writes past a rest")
        }
    }

    @Test("the own forms are those of the wires unless a witness hands others in")
    func theOwnFormsAreTheWires() throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let s = session(FakeTransport(), defaults: defaults)
        #expect(s.ownFormats[MaerSyncSession.standsKind] == MaerSyncStandsWire.format)
        #expect(s.ownFormats[MaerSyncSession.playlistsKind] == MaerSyncPlaylistWire.format)
        #expect(s.ownFormats[MaerSyncSession.choicesKind] == MaerSyncChoiceWire.format)
        #expect(s.ownFormats[MaerSyncSession.statsKind] == MaerSyncStatsWire.format)
        #expect(s.ownFormats[MaerSyncSession.claimKind] == MaerSyncClaimWire.format)
        #expect(s.ownFormats[MaerSyncSession.feedAuthKind] == FeedAuthCrypto.format)
    }

    /// A kind that rests waits for an update of this app and does not try
    /// again at the next occasion, so the branch of the rest says the update
    /// and the other branch says the next occasion, with no placeholder. The
    /// page is a view, so its source is read; the choice of the branch is
    /// witnessed above.
    @Test("a resting kind says it syncs again once Mär is updated", .needsTheSources)
    func aRestingKindSaysTheUpdate() throws {
        let english = "Nothing was lost. This device syncs again once Mär is updated."
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"))
        let start = try #require(page.range(of: "    private func refusalFooterText(_ footer: MaerSyncRefusalFooter) -> Text {"))
        let body = page[start.upperBound...].prefix(900)
        let rest = try #require(body.range(of: "case .waitsForUpdate:"))
        #expect(body[rest.upperBound...].contains("Text(\"\(english)\")"), "the resting kind says another sentence")
        #expect(body[..<rest.lowerBound].contains("tries again at the next occasion"), "the other case lost its sentence")
        #expect(!page.contains("until the wording of a resting kind is set") && !page.contains("Until the wording"),
                "a placeholder is left")
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let entry = try #require((json["strings"] as? [String: Any])?[english] as? [String: Any], "the catalog lacks the sentence")
        let german = ((entry["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
        #expect(german?["value"] as? String == "Nichts ist verloren. Dieses Gerät gleicht wieder ab, sobald Mär aktualisiert ist.")
    }

    /// The line of a refusal says when, in the language of the person. The
    /// reason is the service's own English text; it stays in the model and
    /// in the log line, and the footer below says what follows.
    @Test("the line of a refusal says only its date, and the reason stays out of the page", .needsTheSources)
    func aRefusalLineSaysTheDate() throws {
        let english = "The service refused a write on %@."
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"))
        #expect(page.contains("Text(\"The service refused a write on \\(refusal.at.formatted(date: .abbreviated, time: .shortened)).\")"),
                "the line is not the sentence of the date")
        #expect(!page.contains("refusal.reason"), "the page shows the reason of the service")
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: Any])
        #expect(strings["The service refused a write on %@: %@"] == nil, "the old key stands")
        let entry = try #require(strings[english] as? [String: Any], "the catalog lacks the sentence")
        let german = ((entry["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
        #expect(german?["value"] as? String == "Der Dienst hat am %@ ein Schreiben abgelehnt.")
    }
}
#endif
