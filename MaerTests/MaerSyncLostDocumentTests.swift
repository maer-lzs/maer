// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A document of the account that the service lost, or holds in bytes that
/// do not read: what a device does with it (`MaerSyncDocumentRule`). The
/// document holds more than a device can build again by itself, so a copy
/// goes back whole, and a device without one writes nothing.
@MainActor
@Suite(.ownStores)
struct MaerSyncLostDocumentTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    typealias Rule = MaerSyncDocumentRule

    private static let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")

    private func suite() -> (UserDefaults, String) {
        let name = "lost-document-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func session(_ transport: FakeTransport, _ defaults: UserDefaults) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { Self.access },
                        deviceId: { "dev-a" }, defaults: defaults)
    }

    nonisolated static let whole = [MaerSyncSession.playlistsKind, MaerSyncSession.choicesKind]

    /// Cut in the middle of a letter, so the bytes are no text either.
    private static let broken = Data(#"{"entries":{"favorite":{"t":1,"v":{"s":"M"#.utf8) + Data([0xC3])

    /// What this device cannot build again: a subscription it does not
    /// follow, the mark of one that was left, a value of a newer build, an
    /// entry that does not read; and for the lists a deleted one beside a
    /// list and a damaged one.
    private static let choicesHeld = Data(#"{"entries":{"feed.gone":{"t":5},"feed.waits":{"t":4,"v":{"s":"https://feed.test"}},"later":{"t":6,"v":{"zz":1}},"odd":{"v":{"s":"x"}}}}"#.utf8)
    private static let listsHeld = Data(#"{"lists":{"l":{"items":["jam:1"],"name":"l","updatedAt":3},"odd":{"name":7}},"tombstones":{"gone":5}}"#.utf8)
    private static func held(_ kind: String) -> Data { kind == MaerSyncSession.choicesKind ? choicesHeld : listsHeld }
    private static func keys(_ kind: String) -> Set<String> {
        kind == MaerSyncSession.choicesKind ? ["feed.gone", "feed.waits", "later", "odd"] : ["l", "odd", "gone"]
    }

    /// Every entry a stored document names, those that do not read included.
    private func names(_ body: Data?) throws -> Set<String> {
        let data = try #require(body)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return Set(object.values.flatMap { ($0 as? [String: Any])?.keys.map { $0 } ?? [] })
    }

    private func body(_ session: MaerSyncSession, _ kind: String) -> Data? {
        kind == MaerSyncSession.choicesKind ? session.choicesBody : session.playlistsBody
    }

    private func write(_ session: MaerSyncSession, _ kind: String, _ name: String) {
        switch kind {
        case MaerSyncSession.standsKind: session.enqueue(upserts: [name: [1, 1_000]], removing: [], by: "runner")
        case MaerSyncSession.choicesKind: session.writeChoices(FakeTransport.document(name), by: "runner")
        default: session.writePlaylists(FakeTransport.document(name), by: "runner")
        }
    }

    private func aside(_ kind: String, _ defaults: UserDefaults) -> Data? {
        CarrierDocumentRows.matching(defaults).body(MaerSyncSession.asideKey(kind)).flatMap { Data(base64Encoded: $0) }
    }

    // MARK: - The rule

    @Test("the table: a copy goes out again, a device without one holds, a document begun anew is joined, every other one is taken")
    func theTable() {
        // No document: the first of an account, or one that was lost.
        for (copy, version) in [(false, nil), (true, nil), (true, "7")] as [(Bool, String?)] {
            #expect(Rule.step(.none, copyRead: copy, version: version) == .send)
        }
        // One that does not read.
        #expect(Rule.step(.unreadable, copyRead: true, version: "7") == .send)
        #expect(Rule.step(.unreadable, copyRead: true, version: nil) == .send)
        #expect(Rule.step(.unreadable, copyRead: false, version: nil) == .hold)
        // One that reads.
        #expect(Rule.step(.readable(version: "8"), copyRead: false, version: nil) == .take)
        #expect(Rule.step(.readable(version: "8"), copyRead: true, version: "7") == .take)
        #expect(Rule.step(.readable(version: "1"), copyRead: true, version: "7") == .join)
        #expect(Rule.step(.readable(version: "1"), copyRead: true, version: nil) == .join)
        #expect(Rule.step(.readable(version: "b"), copyRead: true, version: "a") == .take, "versions without an order")
        // A body that waits is owed until the service has it.
        for (copy, version) in [(false, nil), (true, nil), (true, "7"), (true, "9")] as [(Bool, String?)] {
            #expect(Rule.step(.readable(version: "8"), copyRead: copy, version: version, waits: true) == .join)
        }
    }

    // MARK: - Lost

    @Test("a document the service lost comes back whole from a device that read it, with what that device cannot build again",
          arguments: whole)
    func aLostDocumentComesBackWhole(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.held(kind), format: 1, version: 40)
        let session = session(transport, defaults)
        await session.refresh(by: "witness")
        transport.documents[key] = nil
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.body == Self.held(kind), "the document did not come back as it was")
        #expect(body(session, kind) == Self.held(kind), "the copy left with the document")
        let writes = transport.writes.count
        await session.refresh(by: "witness")
        #expect(transport.writes.count == writes, "it goes out again without a reason")
    }

    @Test("another device began the lost document anew first: the copy joins it, nothing of either is lost",
          arguments: whole, [true, false])
    func aCopyJoinsADocumentBegunAnew(kind: String, sawItGone: Bool) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.held(kind), format: 1, version: 40)
        let session = session(transport, defaults)
        await session.refresh(by: "witness")
        transport.documents[key] = nil
        if sawItGone {
            // The device learns of the loss, the other one is faster.
            transport.duringWrite = {
                transport.documents[key] = .init(body: FakeTransport.document("other"), format: 1, version: 1)
            }
        } else {
            transport.documents[key] = .init(body: FakeTransport.document("other"), format: 1, version: 1)
        }
        await session.refresh(by: "witness")
        let stored = try names(transport.documents[key]?.body)
        #expect(stored.isSuperset(of: Self.keys(kind).union(["other"])), "the document holds only \(stored.sorted())")
        let writes = transport.writes.count
        await session.refresh(by: "witness")
        #expect(transport.writes.count == writes, "the joined document goes round in circles")
    }

    @Test("a device that never read a document begins it with its own state", arguments: whole)
    func theFirstDocumentOfAnAccount(kind: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults)
        write(session, kind, "own")
        await session.refresh(by: "witness")
        #expect(transport.documents[FakeTransport.key(kind, "")]?.body == FakeTransport.document("own"))
    }

    // MARK: - Unreadable

    @Test("a document that does not read is replaced by the last one this device read, and its bytes are kept", arguments: whole)
    func theLastReadableCopyGoesOut(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.held(kind), format: 1, version: 1)
        let session = session(transport, defaults)
        await session.refresh(by: "witness")
        transport.documents[key] = .init(body: Self.broken, format: 1, version: 2)
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.body == Self.held(kind), "the service does not hold the last readable document")
        #expect(aside(kind, defaults) == Self.broken, "the bytes that did not read are gone")
    }

    @Test("a pot of stands that does not read is replaced by the copy at once, without a new stand", arguments: [true, false])
    func theStandsGoOutAgain(afterARestart: Bool) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(MaerSyncSession.standsKind, "")
        transport.documents[key] = .init(body: try MaerSyncStandsWire.encode(["rss:a": [10, 1_000]]), format: 1, version: 65)
        var session = session(transport, defaults)
        await session.refresh(by: "witness")
        transport.documents[key] = .init(body: Data(#"{"rss:a":[10,1000],"rss:b":[7,20"#.utf8), format: 1, version: 66)
        if afterARestart { session = self.session(transport, defaults) }
        await session.refresh(by: "witness")
        #expect(try transport.stands() == ["rss:a": [10, 1_000]], "the pot still does not read")
        #expect(aside(MaerSyncSession.standsKind, defaults)?.isEmpty == false, "the bytes that did not read are gone")
    }

    @Test("a device without a copy writes nothing over a document that does not read, also after a restart, and takes the next one that reads",
          arguments: [MaerSyncSession.standsKind] + whole)
    func withoutACopyNothingIsWritten(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.broken, format: 1, version: 81)
        let first = session(transport, defaults)
        write(first, kind, "own")
        await first.refresh(by: "witness")
        write(first, kind, "own again")
        await first.refresh(by: "witness")
        #expect(transport.documents[key]?.body == Self.broken, "a device put what it holds by itself over the account's document")

        let second = session(transport, defaults)
        let writes = transport.writes.filter { $0.kind == kind }.count
        await second.refresh(by: "witness")
        write(second, kind, "own once more")
        await second.refresh(by: "witness")
        #expect(transport.writes.filter { $0.kind == kind }.count == writes, "the restart forgot that nothing may go out")
        #expect(transport.documents[key]?.version == 81)

        // Another device holds a copy and brings it back.
        var woken = 0
        second.onStandsChange = { woken += 1 }
        second.onPlaylistsChange = { woken += 1 }
        second.onChoicesChange = { woken += 1 }
        let healed = kind == MaerSyncSession.standsKind ? try MaerSyncStandsWire.encode(["other": [2, 2_000]]) : FakeTransport.document("other")
        transport.documents[key] = .init(body: healed, format: 1, version: 82)
        await second.refresh(by: "witness")
        #expect(woken > 0, "the runner does not hear that the document reads again")
        if kind == MaerSyncSession.standsKind {
            #expect(second.stands["other"] == [2, 2_000])
        } else {
            #expect(try names(transport.documents[key]?.body).isSuperset(of: ["other", "own once more"]), "what waited is lost, or the document is")
            #expect(body(second, kind) == transport.documents[key]?.body)
        }
        write(second, kind, "after")
        await second.refresh(by: "witness")
        #expect(try #require(transport.documents[key]).version > 82, "the device stays held")
    }

    // MARK: - Beginning anew, on a tap alone

    @Test("beginning anew is offered only where a kind is held and it is known which other devices the account has")
    func whenItIsOffered() {
        #expect(Rule.offersANewStart(held: [MaerSyncSession.choicesKind], otherDevices: 0))
        #expect(!Rule.offersANewStart(held: [], otherDevices: 0), "nothing is held")
        #expect(Rule.offersANewStart(held: [MaerSyncSession.choicesKind], otherDevices: 1), "a device given away long ago ends the offer for good")
        #expect(!Rule.offersANewStart(held: [MaerSyncSession.choicesKind], otherDevices: nil), "nobody knows of other devices yet")
        #expect(Rule.step(.unreadable, copyRead: false, version: nil, startsAnew: true) == .send)
        #expect(Rule.step(.readable(version: "8"), copyRead: false, version: nil, startsAnew: true) == .take, "a document that reads is taken")
    }

    /// A device without a copy, held by a document that does not read, with
    /// a state of its own.
    private func heldAlone(_ kind: String, _ transport: FakeTransport, _ defaults: UserDefaults) async throws -> MaerSyncSession {
        transport.documents[FakeTransport.key(kind, "")] = .init(body: Self.broken, format: 1, version: 81)
        let session = session(transport, defaults)
        write(session, kind, "own")
        await session.refresh(by: "witness")
        await session.refresh(by: "witness")
        try #require(session.heldKinds == [kind], "the precondition: the kind is held")
        return session
    }

    private func ownState(_ kind: String) throws -> Data {
        kind == MaerSyncSession.standsKind ? try MaerSyncStandsWire.encode(["own": [1, 1_000]]) : FakeTransport.document("own")
    }

    @Test("the only device begins anew on a tap: its own state goes out, the bytes are kept, and then nothing more is sent",
          arguments: [MaerSyncSession.standsKind] + whole)
    func theOnlyDeviceBeginsAnew(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = try await heldAlone(kind, transport, defaults)
        #expect(session.offersANewStart, "it is not offered")
        #expect(transport.documents[key]?.version == 81, "it began anew by itself")
        await session.startAnew(by: "witness")
        let own = try ownState(kind)
        #expect(transport.documents[key]?.body == own, "the service does not hold this device's state")
        #expect(aside(kind, defaults) == Self.broken, "the bytes that did not read are gone")
        #expect(session.heldKinds.isEmpty && !session.offersANewStart)
        let writes = transport.writes.count
        await session.refresh(by: "witness")
        #expect(transport.writes.count == writes, "it goes out again without a reason")
    }

    private static let costs = String(localized: "Mär Sync holds data that cannot be read: \(String(localized: "playlists")). You can start over with the data on this device. Anything only Mär Sync had will be gone.")

    @Test("the line says that the device may start over and what that costs; beside another device it says to open Mär there first, and an open page hears that")
    func theLineFollowsTheOffer() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.playlistsKind, transport = FakeTransport()
        let session = try await heldAlone(kind, transport, defaults)
        try #require(session.offersANewStart, "the precondition: it is offered")
        #expect(session.heldLine == Self.costs, "it waits for another device that does not exist")
        var rings = 0
        session.onRefusalChange = { rings += 1 }
        anotherDevice(transport)
        await session.refresh(by: "witness")
        #expect(session.heldKinds == [kind] && session.offersANewStart, "the other device ends the offer")
        #expect(session.heldLine == Self.costs + " " + String(localized: "Another device still has data there. If you still have that device, open Mär on it first."))
        #expect(rings > 0, "an open page keeps the old line")
    }

    @Test("a tap whose write the service refused goes out with the next round")
    func theWriteAfterTheTapIsRefused() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.choicesKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = try await heldAlone(kind, transport, defaults)
        transport.refuseNextWrite = "busy"
        await session.startAnew(by: "witness")
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.body == FakeTransport.document("own"), "the tap is forgotten")
    }

    @Test("stands begun anew may be smaller than what did not read, their write alone; cut off before the service took it, the next start offers it again")
    func theStandsBegunAnewMayBeSmaller() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.standsKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let cutOff = try await heldAlone(kind, transport, defaults)
        transport.refuseNextWrite = "busy"
        await cutOff.startAnew(by: "witness")
        let session = session(transport, defaults)
        await session.refresh(by: "witness")
        await session.refresh(by: "witness")
        try #require(session.offersANewStart, "the tap that was cut off leaves the device refused for good")
        #expect(transport.documents[key]?.version == 81, "it began anew by itself")
        await session.startAnew(by: "witness")
        let own = try ownState(kind)
        #expect(transport.documents[key]?.body == own, "the service refuses a state smaller than what did not read")
        write(session, kind, "after")
        await session.settleStands()
        #expect(transport.writes.filter { $0.kind == kind }.suffix(2).map(\.declared) == [true, false], "a later write may shrink the pot too")
    }

    /// What another device of the account wrote for itself.
    private func anotherDevice(_ transport: FakeTransport) {
        transport.documents[FakeTransport.key(MaerSyncSession.claimKind, "dev-b")] = .init(body: Data("{}".utf8), format: 1, version: 1)
    }

    /// Held beside the documents of another device, and offered to begin anew.
    private func heldBesideAnother(_ kind: String, _ transport: FakeTransport, _ defaults: UserDefaults) async throws -> MaerSyncSession {
        anotherDevice(transport)
        let session = try await heldAlone(kind, transport, defaults)
        try #require(session.offersANewStart, "it is not offered beside the documents of another device")
        return session
    }

    @Test("beside the documents of another device a tap begins anew as well: this device's state goes out, the other's documents stay",
          arguments: [MaerSyncSession.standsKind] + whole)
    func besideAnotherDeviceItBeginsAnew(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = try await heldBesideAnother(kind, transport, defaults)
        await session.startAnew(by: "witness")
        let own = try ownState(kind)
        #expect(transport.documents[key]?.body == own, "the service does not hold this device's state")
        #expect(aside(kind, defaults) == Self.broken, "the bytes that did not read are gone")
        #expect(transport.documents[FakeTransport.key(MaerSyncSession.claimKind, "dev-b")]?.version == 1, "a document of the other device was written")
    }

    @Test("two documents that do not read are begun anew, the one that reads stays as it is")
    func onlyTheUnreadableOnesAreBegunAnew() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), stands = FakeTransport.key(MaerSyncSession.standsKind, "")
        let read = try MaerSyncStandsWire.encode(["rss:a": [10, 1_000]])
        transport.documents[stands] = .init(body: read, format: 1, version: 65)
        for kind in Self.whole { transport.documents[FakeTransport.key(kind, "")] = .init(body: Self.broken, format: 1, version: 81) }
        anotherDevice(transport)
        let session = session(transport, defaults)
        for kind in Self.whole { write(session, kind, "own") }
        await session.refresh(by: "witness")
        await session.refresh(by: "witness")
        try #require(session.heldKinds == Set(Self.whole) && session.offersANewStart, "two are held, and it is not offered")
        await session.startAnew(by: "witness")
        for kind in Self.whole {
            #expect(transport.documents[FakeTransport.key(kind, "")]?.body == FakeTransport.document("own"), "\(kind) was not begun anew")
        }
        #expect(transport.documents[stands]?.version == 65 && transport.documents[stands]?.body == read, "the document that reads was written")
    }

    /// The ways a service says nothing about a document.
    enum Silence: CaseIterable, Sendable {
        case offline, noAnswer, error
        /// The key of the service could not be stored, so nothing opens.
        case keyNotArrived

        @MainActor
        func set(_ transport: FakeTransport, _ on: Bool) {
            switch self {
            case .offline: transport.offline = on
            case .noAnswer: transport.noAnswer = on
            case .error: transport.failStatus = on ? 503 : nil
            case .keyNotArrived: transport.keyNotStored = on ? -25_308 : nil
            }
        }
    }

    @Test("a service that does not answer proves nothing: nothing is offered, and a tap into the silence writes nothing, then or later", arguments: Silence.allCases)
    func silenceIsNoProof(silence: Silence) async throws {
        let (defaults, name) = suite(), (early, earlyName) = suite()
        defer {
            defaults.removePersistentDomain(forName: name)
            early.removePersistentDomain(forName: earlyName)
        }
        let kind = MaerSyncSession.choicesKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let held = try await heldBesideAnother(kind, transport, defaults)
        silence.set(transport, true)
        let first = session(transport, early)
        await first.refresh(by: "witness")
        #expect(first.heldKinds.isEmpty && !first.offersANewStart, "silence counts as a document that does not read")
        await first.startAnew(by: "witness")
        await held.startAnew(by: "witness")
        silence.set(transport, false)
        await held.refresh(by: "witness")
        #expect(transport.documents[key]?.version == 81, "a tap into the silence wrote later, by itself")
        #expect(held.offersANewStart, "the offer is gone though the document still does not read")
    }

    @Test("a locked keychain offers nothing, and a tap writes nothing")
    func aLockedKeychainOffersNothing() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.choicesKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.broken, format: 1, version: 81)
        anotherDevice(transport)
        var locked = false
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { locked ? nil : Self.access },
                                      deviceId: { locked ? nil : "dev-a" }, defaults: defaults)
        write(session, kind, "own")
        await session.refresh(by: "witness")
        try #require(session.offersANewStart, "it is not offered beside the documents of another device")
        locked = true
        #expect(!session.offersANewStart, "without this device's id its own documents count as another's")
        session.reloadAccess()
        #expect(!session.offersANewStart)
        await session.startAnew(by: "witness")
        #expect(transport.documents[key]?.version == 81, "a tap wrote while the keychain was locked")
    }

    @Test("without a yes nothing is written, however many rounds follow, also after a restart")
    func aNoChangesNothing() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.playlistsKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        var session = try await heldBesideAnother(kind, transport, defaults)
        for restarts in [false, true] {
            if restarts { session = self.session(transport, defaults) }
            await session.refresh(by: "witness")
            await session.refresh(by: "witness")
            #expect(transport.documents[key]?.version == 81, "restarts=\(restarts): it began anew without a yes")
            #expect(session.offersANewStart, "restarts=\(restarts): it is not offered again")
        }
    }

    @Test("the app ends after the yes and before the write: nothing is written by itself, and it is offered again")
    func theAppEndsBeforeTheWrite() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.choicesKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let first = try await heldBesideAnother(kind, transport, defaults)
        // The question before the write is still answered, then nothing is.
        transport.answerHeld = (kind, { transport.offline = true })
        await first.startAnew(by: "witness")
        try #require(transport.offline && transport.documents[key]?.version == 81, "the precondition: the write did not go out")
        transport.offline = false
        let next = session(transport, defaults)
        await next.refresh(by: "witness")
        await next.refresh(by: "witness")
        #expect(transport.documents[key]?.version == 81, "the next start wrote without a question")
        #expect(next.offersANewStart, "it is not offered again")
    }

    @Test("another device is found only at the tap: the question did not name it, so nothing is written until it is asked again")
    func aDeviceFoundAtTheTapIsAskedAbout() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kind = MaerSyncSession.playlistsKind, transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = try await heldAlone(kind, transport, defaults)
        anotherDevice(transport)
        await session.startAnew(by: "witness")
        #expect(transport.documents[key]?.version == 81, "it began anew though the question did not name the other device")
        await session.startAnew(by: "witness")
        #expect(transport.documents[key]?.body == FakeTransport.document("own"), "the second yes counts as little")
    }

    @Test("the other device comes back after a new start: what waited on it joins the document, and what it holds itself is asked for", arguments: whole)
    func theOtherDeviceBringsItsState(kind: String) async throws {
        let (ofA, nameA) = suite(), (ofB, nameB) = suite()
        defer {
            ofA.removePersistentDomain(forName: nameA)
            ofB.removePersistentDomain(forName: nameB)
        }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: FakeTransport.document("before"), format: 1, version: 80)
        let b = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { Self.access },
                                deviceId: { "dev-b" }, defaults: ofB)
        await b.refresh(by: "witness")
        transport.offline = true
        write(b, kind, "theirs")
        await b.refresh(by: "witness")
        transport.offline = false
        let a = try await heldBesideAnother(kind, transport, ofA)
        await a.startAnew(by: "witness")
        try #require(transport.documents[key]?.body == FakeTransport.document("own"), "the precondition: begun anew")
        var asked = 0
        (kind == MaerSyncSession.choicesKind ? b.choicesFamily : b.playlistsFamily).onChange = { asked += 1 }
        await b.refresh(by: "witness")
        #expect(try names(transport.documents[key]?.body).isSuperset(of: ["own", "theirs"]), "one of the two is lost")
        #expect(asked > 0, "the other device does not lay what it holds itself beside the new document")
        await a.refresh(by: "witness")
        #expect(body(a, kind) == transport.documents[key]?.body)
    }

    @Test("the document reads again by the time of the tap: it is taken, and what waited here joins it", arguments: whole)
    func itReadsAgainAtTheTap(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = try await heldAlone(kind, transport, defaults)
        transport.documents[key] = .init(body: FakeTransport.document("other"), format: 1, version: 82)
        await session.startAnew(by: "witness")
        await session.refresh(by: "witness")
        #expect(try names(transport.documents[key]?.body).isSuperset(of: ["other", "own"]), "one of the two is lost")
    }

    @Test("an open page hears that a kind is held, and hears it go once the document reads again",
          arguments: [MaerSyncSession.standsKind] + whole)
    func anOpenPageHearsTheHold(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.broken, format: 1, version: 81)
        let session = session(transport, defaults)
        var page = session.heldKinds
        #expect(page.isEmpty, "the precondition: nothing is held before the first question")
        session.onRefusalChange = { [unowned session] in page = session.heldKinds }
        await session.refresh(by: "witness")
        #expect(page == [kind])
        await session.refresh(by: "witness")
        #expect(page == [kind], "the next round takes the line away though the document still does not read")

        transport.documents[key] = .init(body: kind == MaerSyncSession.standsKind ? try MaerSyncStandsWire.encode(["other": [2, 2_000]])
                                            : FakeTransport.document("other"), format: 1, version: 82)
        await session.refresh(by: "witness")
        #expect(page.isEmpty, "the document reads again and the line stands")
    }

    @Test("the line names what is held, in one order, and is no line where nothing is")
    func theHeldLineNamesTheKinds() throws {
        #expect(MaerSyncSession.heldLine(for: []) == nil)
        #expect(MaerSyncSession.heldLine(for: [MaerSyncSession.claimKind]) == nil, "a kind without a name of its own")
        var lines: Set<String> = []
        for kind in [MaerSyncSession.standsKind, MaerSyncSession.playlistsKind, MaerSyncSession.choicesKind] {
            lines.insert(try #require(MaerSyncSession.heldLine(for: [kind])))
        }
        #expect(lines.count == 3, "two kinds share one name")
        let all = try #require(MaerSyncSession.heldLine(for: MaerSyncSession.allKinds))
        let names = [String(localized: "listening progress"), String(localized: "playlists"), String(localized: "favorites and settings")]
        #expect(all.contains(names.joined(separator: ", ")), "\(all)")
    }

    @Test("broken bytes an earlier build took for its copy are no copy: they are set aside, and nothing goes over the document",
          arguments: whole)
    func aBrokenCopyIsNoCopy(kind: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let cut = Data(#"{"entries":{"favorite":{"t"#.utf8)
        let isChoices = kind == MaerSyncSession.choicesKind
        CarrierDocumentRows.matching(defaults)
            .setBody(isChoices ? MaerSyncSession.choicesMirrorKey : MaerSyncSession.playlistsMirrorKey, cut)
        defaults.set("81", forKey: isChoices ? MaerSyncSession.choicesVersionKey : MaerSyncSession.playlistsVersionKey)
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: cut, format: 1, version: 81)
        let session = session(transport, defaults)
        #expect(aside(kind, defaults) == cut)
        write(session, kind, "own")
        await session.refresh(by: "witness")
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.version == 81, "a device put what it holds by itself over the account's document")
    }

    @Test("the own pot of the statistics that does not read is kept before this device writes over it")
    func theOwnPotIsKept() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.statsKind, "dev-a")] = .init(body: Self.broken, format: 1, version: 3)
        await session(transport, defaults).refresh(by: "witness")
        #expect(aside(MaerSyncSession.statsKind, defaults) == Self.broken)
    }

    // MARK: - Another device writes in between

    enum Fault: CaseIterable, Sendable { case lost, unreadable }

    /// A device that read the document, and then the fault at the service.
    private func faulted(_ fault: Fault, _ kind: String, _ transport: FakeTransport, _ defaults: UserDefaults) async -> MaerSyncSession {
        let key = FakeTransport.key(kind, "")
        transport.documents[key] = .init(body: Self.held(kind), format: 1, version: 40)
        let session = session(transport, defaults)
        await session.refresh(by: "witness")
        transport.documents[key] = fault == .lost ? nil : .init(body: Self.broken, format: 1, version: 41)
        return session
    }

    /// Another device is faster than each of the next writes: it puts one of
    /// `bodies` over whatever stands there, as an older app does.
    private func fasterWrites(_ transport: FakeTransport, _ kind: String, _ bodies: [Data], atTheLast: @escaping () -> Void = {}) {
        guard let body = bodies.first else { return }
        transport.duringWrite = { [self] in
            transport.foreignWrite(kind: kind, scope: "", body: body)
            if bodies.count == 1 { atTheLast() }
            fasterWrites(transport, kind, Array(bodies.dropFirst()), atTheLast: atTheLast)
        }
    }

    @Test("another device writes twice before the copy lands, also over a restart: the document names everything of both, and then nothing more is sent",
          arguments: whole, Fault.allCases)
    func aCopyIsOwedUntilItLands(kind: String, fault: Fault) async throws {
        for restarts in [false, true] {
            let (defaults, name) = suite()
            defer { defaults.removePersistentDomain(forName: name) }
            let transport = FakeTransport(), key = FakeTransport.key(kind, "")
            var session = await faulted(fault, kind, transport, defaults)
            // With a restart the line dies at the second one, so the first
            // process ends with the copy still on its way.
            fasterWrites(transport, kind, [FakeTransport.document("one"), FakeTransport.document("two")],
                         atTheLast: { transport.offline = restarts })
            await session.refresh(by: "witness")
            let isArmed = transport.duringWrite != nil
            #expect(!isArmed, "the precondition: the other device wrote twice")
            if restarts {
                #expect(transport.documents[key]?.body == FakeTransport.document("two"), "the precondition: the copy did not land yet")
                transport.offline = false
                session = self.session(transport, defaults)
                await session.refresh(by: "witness")
            }
            let stored = try names(transport.documents[key]?.body)
            #expect(stored.isSuperset(of: Self.keys(kind).union(["one", "two"])), "restarts=\(restarts): the document holds only \(stored.sorted())")
            #expect(body(session, kind) == transport.documents[key]?.body)
            let writes = transport.writes.count
            await session.refresh(by: "witness")
            #expect(transport.writes.count == writes, "restarts=\(restarts): it is sent again without a reason")
        }
    }

    @Test("two devices with copies of different age: the older one is faster, and what was removed since stays removed", arguments: whole)
    func theNewerCopyStillCounts(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = await faulted(.unreadable, kind, transport, defaults)
        let isChoices = kind == MaerSyncSession.choicesKind
        let older = isChoices
            ? Data(#"{"entries":{"feed.gone":{"t":3,"v":{"s":"https://gone.test"}}}}"#.utf8)
            : Data(#"{"lists":{"gone":{"items":["jam:9"],"name":"gone","updatedAt":3}},"tombstones":{}}"#.utf8)
        fasterWrites(transport, kind, [older])
        await session.refresh(by: "witness")
        let stored = try #require(transport.documents[key]).body
        #expect(try names(stored).isSuperset(of: Self.keys(kind)))
        if isChoices {
            let entry = try #require(MaerSyncChoiceWire.decode(stored)?["feed.gone"])
            #expect(UserChoiceEntry.from(plist: entry)?.t == 5 && UserChoiceEntry.from(plist: entry)?.value == nil,
                    "a show unsubscribed since comes back")
        } else {
            #expect(MaerSyncPlaylistWire.decode(stored)?.lists["gone"] == nil, "a list deleted since comes back")
        }
    }

    @Test("two devices whose bodies waited end with one document, and neither writes again", arguments: whole)
    func twoDevicesComeToRest(kind: String) async throws {
        let (ofA, nameA) = suite(), (ofB, nameB) = suite()
        defer {
            ofA.removePersistentDomain(forName: nameA)
            ofB.removePersistentDomain(forName: nameB)
        }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let a = session(transport, ofA), b = session(transport, ofB)
        transport.offline = true
        write(a, kind, "a")
        write(b, kind, "b")
        await a.refresh(by: "witness")
        await b.refresh(by: "witness")
        transport.offline = false
        for _ in 0..<2 {
            await a.refresh(by: "witness")
            await b.refresh(by: "witness")
        }
        #expect(try names(transport.documents[key]?.body).isSuperset(of: ["a", "b"]))
        #expect(body(a, kind) == body(b, kind))
        let writes = transport.writes.count
        for _ in 0..<2 {
            await a.refresh(by: "witness")
            await b.refresh(by: "witness")
        }
        #expect(transport.writes.count == writes, "the two answer each other without end")
    }

    @Test("a refused body stays owed, whether or not the question after the refusal is answered, also over a restart", arguments: whole, [nil, 502] as [Int?])
    func aRefusedBodyStaysOwed(kind: String, answer: Int?) async throws {
        for restarts in [false, true] {
            let (defaults, name) = suite()
            defer { defaults.removePersistentDomain(forName: name) }
            let transport = FakeTransport(), key = FakeTransport.key(kind, "")
            transport.documents[key] = .init(body: FakeTransport.document("cloud"), format: 1, version: 3)
            var session = self.session(transport, defaults)
            await session.refresh(by: "witness")
            transport.refuseEveryWrite = "refused"
            transport.failFetchAfterRefusal = answer
            write(session, kind, "own")
            await session.refresh(by: "witness")
            #expect(session.lastRefusal?.kind == kind, "the precondition: the write was refused")
            let refused = transport.writes.count
            await session.refresh(by: "witness")
            #expect(transport.writes.count == refused + 1, "restarts=\(restarts): a round asks with one write")
            transport.refuseEveryWrite = nil
            transport.failFetchAfterRefusal = nil
            if restarts { session = self.session(transport, defaults) }
            await session.refresh(by: "witness")
            #expect(try names(transport.documents[key]?.body).contains("own"), "restarts=\(restarts): the refused body was dropped")
            #expect(session.lastRefusal == nil, "restarts=\(restarts): the refusal stands after the write landed")
        }
    }

    @Test("a body that waited sends nothing once the document holds all of it", arguments: whole)
    func aDocumentThatHoldsAllIsLeftAlone(kind: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(kind, "")
        let session = session(transport, defaults)
        transport.offline = true
        write(session, kind, "a")
        await session.refresh(by: "witness")
        transport.offline = false
        let all = Data(#"{"entries":{"a":{"t":1},"b":{"t":1}},"tombstones":{"a":1,"b":1}}"#.utf8)
        transport.documents[key] = .init(body: all, format: 1, version: 7)
        await session.refresh(by: "witness")
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.version == 7, "a document that lacked nothing was written again")
        #expect(body(session, kind) == all)
    }

    @Test("an unsubscribe that waited while the document did not read stands at the service once it reads again")
    func aRemovalThatWaitedGoesOut() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), key = FakeTransport.key(MaerSyncSession.choicesKind, "")
        transport.documents[key] = .init(body: Self.broken, format: 1, version: 81)
        let session = session(transport, defaults)
        session.writeChoices(Data(#"{"entries":{"feed.left":{"t":5}}}"#.utf8), by: "runner")
        await session.refresh(by: "witness")
        #expect(transport.documents[key]?.version == 81, "the precondition: the device is held")
        transport.documents[key] = .init(body: Data(#"{"entries":{"feed.left":{"t":4,"v":{"s":"https://left.test"}},"other":{"t":1}}}"#.utf8),
                                         format: 1, version: 82)
        await session.refresh(by: "witness")
        let document = try #require(transport.documents[key])
        let stored = try #require(MaerSyncChoiceWire.decode(document.body))
        #expect(stored["other"] != nil)
        let left = try #require(UserChoiceEntry.from(plist: stored["feed.left"]))
        #expect(left.t == 5 && left.value == nil, "the unsubscribe never reaches the other devices")
    }

    // MARK: - One entry

    @Test("an entry that does not read goes back as it came with the next write; the device's own word about it stands")
    func oneUnreadableEntryStays() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        for kind in Self.whole { transport.documents[FakeTransport.key(kind, "")] = .init(body: Self.held(kind), format: 1, version: 1) }
        let session = session(transport, defaults)
        await session.refresh(by: "witness")

        let ofLists = MaerSyncPlaylistCarrier(session: session), ofChoices = MaerSyncChoiceCarrier(session: session)
        var lists = ofLists.held()
        lists.lists["new"] = .init(name: "new", updatedAt: 9, itemIds: [])
        ofLists.store(lists)
        var blob = ofChoices.loadBlob()
        blob["new"] = UserChoiceEntry(value: .bool(true), t: 9).plist
        ofChoices.storeBlob(blob)
        await session.refresh(by: "witness")
        for kind in Self.whole {
            let stored = try names(transport.documents[FakeTransport.key(kind, "")]?.body)
            #expect(stored == Self.keys(kind).union(["new"]), "\(kind): \(stored.sorted())")
        }

        lists.lists["odd"] = .init(name: "whole again", updatedAt: 10, itemIds: ["jam:2"])
        ofLists.store(lists)
        #expect(ofLists.held().lists["odd"]?.itemIds == ["jam:2"], "the damaged list stands over the readable one")
    }
}
#endif
