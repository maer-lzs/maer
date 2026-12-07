// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A status the service answers again and again is a state the page and
/// the card say, per way: a family that always fails is not hidden by the
/// others that carry. The rounds keep running; one answer ends it.
@MainActor
struct MaerSyncFailingTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    private let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func suite() -> (UserDefaults, String) {
        let name = "failing-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func session(_ transport: FakeTransport, defaults: UserDefaults,
                         clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                        access: { access }, deviceId: { "dev-a" }, defaults: defaults, clock: clock)
    }

    /// The time of the witness, moved by hand.
    final class Time {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - The rule

    @Test("the rule: the same status three times in a row on a way fails, since the first of the three")
    func threeInARowFail() {
        var rule = MaerSyncFailing()
        rule.record(.status(502), on: "stands fetch", at: at(0))
        rule.record(.status(502), on: "stands fetch", at: at(30))
        #expect(rule.failing == nil, "two are not yet")
        rule.record(.status(502), on: "stands fetch", at: at(60))
        #expect(rule.failing?.status == 502)
        #expect(rule.failing?.since == at(0), "since the first of the three")
    }

    @Test("the rule: another status begins anew, an answer ends it, a failure without a status breaks nothing")
    func theRowBeginsAnewAndEnds() {
        var rule = MaerSyncFailing()
        rule.record(.status(502), on: "stands fetch", at: at(0))
        rule.record(.status(502), on: "stands fetch", at: at(30))
        rule.record(.status(503), on: "stands fetch", at: at(60))
        #expect(rule.failing == nil, "502, 502, 503 begins anew")
        rule.record(.other, on: "stands fetch", at: at(90))
        rule.record(.status(503), on: "stands fetch", at: at(120))
        rule.record(.status(503), on: "stands fetch", at: at(150))
        #expect(rule.failing?.status == 503, "a lost line between does not break the row")
        #expect(rule.failing?.since == at(60))
        rule.record(.answered, on: "stands fetch", at: at(180))
        #expect(rule.failing == nil, "an answer ends it")
    }

    @Test("the rule counts per way: one way failing is failing, every way only when each that asked fails")
    func perWay() {
        var rule = MaerSyncFailing()
        for second in [0.0, 30, 60] {
            rule.record(.status(404), on: "choices fetch", at: at(second))
            rule.record(.answered, on: "stands fetch", at: at(second))
        }
        #expect(rule.failing?.status == 404, "a family that always fails is not hidden by the others")
        #expect(!rule.everyWayFails, "the stands carry")
        for second in [90.0, 120, 150] { rule.record(.status(404), on: "stands fetch", at: at(second)) }
        #expect(rule.everyWayFails)
        #expect(rule.failing?.since == at(0), "the way failing longest names the time")
    }

    @Test("the rule forgets a way that was not asked: its row cannot stand for a way nobody asks any more")
    func aWayNotAskedIsForgotten() {
        var rule = MaerSyncFailing()
        for second in [0.0, 30, 60] {
            rule.record(.status(502), on: "stands fetch after refusal", at: at(second))
            rule.record(.answered, on: "stands fetch", at: at(second))
        }
        #expect(rule.failing?.status == 502, "the precondition")
        rule.keep(only: ["stands fetch"])
        #expect(rule.failing == nil, "the way nobody asked any more is forgotten")
        #expect(!rule.everyWayFails)
    }

    // MARK: - The session

    @Test("a new access begins with nothing failing: a sign-out, a sign-in or another service")
    func aNewAccessForgets() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let s = session(transport, defaults: defaults)
        transport.failStatus = 502
        for _ in 0..<3 { await s.refresh(by: "witness") }
        #expect(s.failing.failing?.status == 502, "the precondition")
        s.reloadAccess()
        #expect(s.failing.failing == nil, "the rows of the old access are gone")
    }

    @Test("every round keeps only the ways it asked, and a new access forgets every row", .needsTheSources)
    func theRoundForgetsWhatItDidNotAsk() throws {
        let carriers = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        #expect(carriers.contains("self.failing.keep(only: self.askedThisRound)"), "the round does not forget the ways it did not ask")
        let reload = try #require(carriers.range(of: "        serviceOlder = false\n        // A refusal belongs to the access it was given under"))
        #expect(carriers[..<reload.lowerBound].suffix(200).contains("failing = MaerSyncFailing()"), "a new access keeps the old rows")
    }

    @Test("the session: three rounds answered with 404 are failing, not an older service; one answer ends it")
    func theSessionFailsAndRecovers() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let time = Time(t0)
        let s = session(transport, defaults: defaults, clock: { time.now.timeIntervalSince1970 })
        transport.failStatus = 404
        for _ in 0..<3 {
            await s.refresh(by: "witness")
            time.now = time.now.addingTimeInterval(30)
        }
        #expect(!s.serviceOlder && !s.halted, "the rounds keep running")
        #expect(s.failing.failing?.status == 404)
        #expect(s.failing.failing?.since == t0)
        #expect(s.failing.everyWayFails)
        transport.failStatus = nil
        await s.refresh(by: "witness")
        #expect(s.failing.failing == nil, "an answer on every way ends it")
    }

    @Test("an open page hears when failing begins and ends")
    func theRingRings() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let s = session(transport, defaults: defaults)
        var rings = 0
        s.onRefusalChange = { rings += 1 }
        transport.failStatus = 502
        for _ in 0..<3 { await s.refresh(by: "witness") }
        let begun = rings
        #expect(begun > 0, "the beginning rang")
        transport.failStatus = nil
        await s.refresh(by: "witness")
        #expect(rings > begun, "the end rang")
    }

    @Test("a sign-in whose handshake answers 404 says that no Mär Sync service answers at this address")
    func aSignInWithAHandshake404() async throws {
        let base = URL(string: "https://\(UUID().uuidString.lowercased()).test")!
        let account = try #require(ServiceKeyPin.account(for: base))
        defer { KeychainStore.delete(forKey: account) }
        let service = MaerSyncTunnelTests.FakeService()
        await service.set(handshakeNotFound: true)
        let door = MaerSyncHTTP(tunnels: MaerSyncTunnels { try await service.answer($0) }) { try await service.answer($0) }
        let outcome = await MaerSyncSignIn.perform(address: base.absoluteString, owner: "owner-a",
                                                   password: "ein langes passwort", device: "dev-a", transport: door)
        #expect(outcome == .answeredWithError(status: 404))
    }

    @Test("every way that notes a failure records its answer under the same name, and a failure records its status", .needsTheSources)
    func everyWayRecordsItsAnswer() throws {
        let carriers = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let pattern = try NSRegularExpression(pattern: #"note\(error, on: (\"[^\"]*\")"#)
        let names = pattern.matches(in: carriers, range: NSRange(carriers.startIndex..., in: carriers)).compactMap {
            Range($0.range(at: 1), in: carriers).map { String(carriers[$0]) }
        }
        // Eight ways: the choices and the playlists go to the service as
        // whole documents on one path, so their write and fetch are one way
        // each (`"\(kind) write"`, `"\(kind) fetch"`) instead of two each.
        #expect(names.count == 8, "the eight ways: \(names)")
        for name in names {
            #expect(carriers.contains("answered(on: \(name))"), "\(name) records no answer")
        }
        #expect(carriers.contains("failing.record(MaerSyncFailing.outcome(of: error), on: what, at: Date(timeIntervalSince1970: clock()))"),
                "a failure does not record its status")
    }

    // MARK: - The standing, the page, the card

    @Test("the standing: failing after an open key change and before carrying; the footer says nothing travels only when every way fails")
    func theStandingOrdersFailing() {
        var oneWay = MaerSyncFailing()
        for second in [0.0, 30, 60] {
            oneWay.record(.status(502), on: "choices fetch", at: at(second))
            oneWay.record(.answered, on: "stands fetch", at: at(second))
        }
        let failing = MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, failing: oneWay)
        #expect(failing == .failing(status: 502, since: t0, everyWay: false))
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyChangeOpen: true, failing: oneWay) == .keyChangeOpen)
        #expect(MaerSyncStanding.footer(standing: failing, signedIn: true) == .travelsOverService, "the stands still travel")
        var everyWay = MaerSyncFailing()
        for second in [0.0, 30, 60] { everyWay.record(.status(502), on: "stands fetch", at: at(second)) }
        let all = MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, failing: everyWay)
        #expect(MaerSyncStanding.footer(standing: all, signedIn: true) == .serviceStands)
    }

    @Test("the card says the status without a tick")
    func theCardSaysIt() {
        let line = SourceMapSyncLine.of(.failing(status: 502, since: t0, everyWay: false), host: "sync.example.test")
        #expect(line.text == ErrorSentence.with(String(localized: "The service is not answering properly."), code: 502))
        #expect(!line.connected)
    }

    @Test("the page says since when and the status, and the reader and the page hand the session's failing in", .needsTheSources)
    func thePageSaysIt() throws {
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/MaerSyncSettingsView.swift"))
        #expect(page.contains("case .failing(let status, let since, _):"))
        #expect(page.contains("ErrorSentence.with(String(localized: \"The service has not answered properly since \\(since.formatted(date: .abbreviated, time: .shortened)).\"), code: status)"))
        #expect(page.contains("failing: failing)"), "the page hands no failing in")
        let reader = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncStandingReader.swift"))
        #expect(reader.contains("failing: session.failing"), "the reader hands no failing in")
    }

    @Test("both sentences are in German as chosen, and in Spanish, French and Italian", .needsTheSources)
    func theSentencesAreTranslated() throws {
        let german = ["The service has not answered properly since %@.": "Der Dienst antwortet seit %@ nicht richtig.",
                      "The service is not answering properly.": "Der Dienst antwortet nicht richtig."]
        let values = try CatalogValues.all().filter { $0.catalog == "Localizable" && $0.part.isEmpty }
        for (key, de) in german {
            #expect(values.first { $0.key == key && $0.language == "de" }?.text == de, "\(key)")
            for language in ["es", "fr", "it"] {
                let text = values.first { $0.key == key && $0.language == language }?.text ?? ""
                #expect(!text.isEmpty && text != key, "\(key) \(language): \(text)")
            }
        }
    }
}
#endif
