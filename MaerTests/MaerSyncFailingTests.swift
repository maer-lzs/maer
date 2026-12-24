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

    /// The document is asked for again only after a refused write; once the
    /// writes land nobody asks that way any more.
    @Test("a way the round no longer asks is forgotten with its row")
    func theRoundForgetsWhatItDidNotAsk() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        transport.refuseEveryWrite = "shrank below the floor"
        transport.failFetchAfterRefusal = 502
        for round in 0..<3 {
            carrier.write(upserts: ["rss:a:\(round)": [Double(round), 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
        }
        #expect(s.failing.failing?.status == 502, "the precondition: the fetch after a refusal fails")
        transport.refuseEveryWrite = nil
        carrier.write(upserts: ["rss:a:last": [9, 2_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.failing.failing == nil, "a way nobody asks any more still fails")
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

    @Test("the rule: three times no answer on a way is silence, any answer on any way ends it; an unread answer is none")
    func noAnswerIsSilence() {
        var rule = MaerSyncFailing()
        for second in [0.0, 30] {
            for way in ["stands fetch", "choices fetch", "stats listing"] { rule.record(.silent, on: way, at: at(second)) }
        }
        #expect(!rule.isSilent, "two rounds are not yet, however many ways they asked")
        rule.record(.other, on: "stands fetch", at: at(60))
        #expect(!rule.isSilent, "an answer that did not read counts as silence")
        rule.record(.silent, on: "stands fetch", at: at(90))
        #expect(rule.isSilent)
        #expect(rule.failing == nil, "silence has no status")
        rule.record(.answered, on: "choices fetch", at: at(120))
        #expect(!rule.isSilent, "the service answered")
        for second in [150.0, 180, 210] { rule.record(.silent, on: "stands fetch", at: at(second)) }
        rule.record(.status(502), on: "stands fetch", at: at(240))
        #expect(!rule.isSilent, "a status is an answer")
    }

    @Test("a service that does not answer: the standing, the page's ring and the card say so, until it answers", .ownStores)
    func theStandingHearsTheSilentService() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        try #require(AppStorageKeys.setMaerSyncToken("token-of-a"))
        try #require(AppStorageKeys.setMaerSyncAccess(MaerSyncStoredAccess(url: "https://sync.example.test", owner: "owner-a", token: "token-of-a")))
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let transport = FakeTransport()
        let s = session(transport, defaults: defaults)
        var rings = 0
        s.onRefusalChange = { rings += 1 }
        transport.noAnswer = true
        for _ in 0..<3 { await s.refresh(by: "witness") }
        let standing = MaerSyncStandingReader.current(session: s).standing
        #expect(standing == .silent, "the page says that it carries")
        #expect(MaerSyncStanding.footer(standing: standing, signedIn: true) == .serviceStands)
        let line = SourceMapSyncLine.of(standing, host: "sync.example.test")
        #expect(line.text == String(localized: "The service did not answer.") && !line.connected)
        let begun = rings
        #expect(begun > 0, "an open page does not hear it")
        transport.noAnswer = false
        await s.refresh(by: "witness")
        #expect(MaerSyncStandingReader.current(session: s).standing == .carrying)
        #expect(rings > begun, "the end rang")
    }

    /// The settings row and the sources card both read here.
    @Test("the standing the settings and the sources card read says that the service fails, since when, and that it answers again", .ownStores)
    func theStandingHearsTheFailingService() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        try #require(AppStorageKeys.setMaerSyncToken("token-of-a"))
        try #require(AppStorageKeys.setMaerSyncAccess(MaerSyncStoredAccess(url: "https://sync.example.test", owner: "owner-a", token: "token-of-a")))
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let transport = FakeTransport()
        let s = session(transport, defaults: defaults, clock: { t0.timeIntervalSince1970 })
        await s.refresh(by: "witness")
        #expect(MaerSyncStandingReader.current(session: s) == .init(standing: .carrying, host: "sync.example.test"))
        transport.failStatus = 502
        for _ in 0..<3 { await s.refresh(by: "witness") }
        #expect(MaerSyncStandingReader.current(session: s).standing == .failing(status: 502, since: t0, everyWay: s.failing.everyWayFails))
        transport.failStatus = nil
        await s.refresh(by: "witness")
        #expect(MaerSyncStandingReader.current(session: s).standing == .carrying)
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        #expect(MaerSyncStandingReader.current(session: s).standing == .switchedOff, "the switch stands above everything")
    }

    @Test("a sign-in whose handshake answers 404 says that no Mär Sync service answers at this address", .ownStores)
    func aSignInWithAHandshake404() async throws {
        let base = URL(string: "https://\(UUID().uuidString.lowercased()).test")!
        let service = MaerSyncTunnelTests.FakeService()
        await service.set(handshakeNotFound: true)
        let door = MaerSyncHTTP(tunnels: MaerSyncTunnels { try await service.answer($0) }) { try await service.answer($0) }
        let outcome = await MaerSyncSignIn.perform(address: base.absoluteString, owner: "owner-a",
                                                   password: "ein langes passwort", device: "dev-a", transport: door)
        #expect(outcome == .answeredWithError(status: 404))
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

    @Test("the line of the page says since when, and the status only if there is one")
    func thePageSaysIt() {
        let line = String(localized: "The service has not answered properly since \(t0.formatted(date: .abbreviated, time: .shortened)).")
        #expect(MaerSyncSignIn.sentence(failingWith: 502, since: t0) == line + " (502)")
        #expect(MaerSyncSignIn.sentence(failingWith: nil, since: t0) == line)
        #expect(line.contains(t0.formatted(date: .abbreviated, time: .shortened)))
    }
}
#endif
