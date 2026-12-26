// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The popular stations of one country never stand under the name of
/// another one: neither when a load for the new country fails nor from the
/// rows kept for the next start.
struct RadioDiscoveryCountryTests {
    private static let german = RadioStation(id: "radio:rb:de", name: "Deutsch", streamURL: "https://s.example/de", countryCode: "DE")
    private static let bavarian = RadioStation(id: "radio:rb:by", name: "Bayerisch", streamURL: "https://s.example/by", countryCode: "DE")
    private static let asked = RadioDiscoveryAsk(country: "DE", region: "Bayern", regionCountry: "DE")

    /// The rows a start reads for `ask`, after a run for `asked` was kept.
    private func afterRestart(kept asked: RadioDiscoveryAsk = asked, for ask: RadioDiscoveryAsk) throws -> (popular: [String], regional: [String]) {
        let own = OwnDefaults()
        defer { own.remove() }
        RadioStore.saveDiscovery(popular: [Self.german], regional: [Self.bavarian], asked: asked, day: 7, defaults: own.defaults)
        let kept = try #require(RadioStore.cachedDiscovery(defaults: own.reopened), "the precondition: a run was kept")
        let rows = kept.rows(for: ask)
        return (rows.popular.map(\.id), rows.regional.map(\.id))
    }

    @Test("after a restart the kept stations of a country do not stand for another one")
    func theKeptRowsBelongToTheirCountry() throws {
        let rows = try afterRestart(for: RadioDiscoveryAsk(country: "CH", region: "Bayern", regionCountry: "DE"))
        #expect(rows.popular.isEmpty, "the stations of Germany under Switzerland")
        #expect(rows.regional == ["radio:rb:by"], "the region did not change and lost its stations")
    }

    @Test("after a restart the kept stations of a region do not stand for another one",
          arguments: [RadioDiscoveryAsk(country: "DE", region: "Hessen", regionCountry: "DE"),
                      RadioDiscoveryAsk(country: "DE", region: "Bayern", regionCountry: "AT"),
                      RadioDiscoveryAsk(country: "DE", region: nil, regionCountry: "DE")])
    func theKeptRowsBelongToTheirRegion(ask: RadioDiscoveryAsk) throws {
        let rows = try afterRestart(for: ask)
        #expect(rows.regional.isEmpty, "the stations of one region under another")
        #expect(rows.popular == ["radio:rb:de"], "the country did not change and lost its stations")
    }

    @Test("a start that asks for the same shows all kept stations at once, also those of the world")
    func theSameQuestionFindsItsRows() throws {
        let same = try afterRestart(for: Self.asked)
        #expect(same.popular == ["radio:rb:de"] && same.regional == ["radio:rb:by"])
        let world = RadioDiscoveryAsk(country: nil, region: nil, regionCountry: nil)
        let kept = try afterRestart(kept: world, for: world)
        #expect(kept.popular == ["radio:rb:de"])
        let other = try afterRestart(kept: world, for: Self.asked)
        #expect(other.popular.isEmpty, "the stations of the world under a country")
    }

    /// The form the app wrote before the rows named what they were fetched for.
    @Test("a cache that does not name its country is read, and its stations stand under none")
    func anOlderCacheIsRead() throws {
        let station = #"{"id":"radio:rb:de","name":"Deutsch","streamURL":"https:\/\/s.example\/de","countryCode":"DE","tags":[]}"#
        let old = #"{"popular":[\#(station)],"regional":[\#(station)],"day":20260803}"#
        let own = OwnDefaults([RadioStore.discoveryCacheKey: Data(old.utf8)])
        defer { own.remove() }
        let kept = try #require(RadioStore.cachedDiscovery(defaults: own.defaults), "the older form is not read")
        #expect(kept.popular.map(\.id) == ["radio:rb:de"] && kept.day == 20_260_803)
        let rows = kept.rows(for: Self.asked)
        #expect(rows.popular.isEmpty && rows.regional.isEmpty, "stations of an unknown country under a named one")
    }

    @Test("another country chosen while its load fails: the row says so, the stations of the former do not stay; the former finds them again")
    func aFailedChangeOfCountry() {
        let rows = RadioCountryRows(stations: [Self.german], country: "DE")
        #expect(rows.under("CH").isEmpty, "the stations of Germany under Switzerland")
        #expect(RadioStore.discoveryStep(failed: true, standing: !rows.under("CH").isEmpty) == .failed)
        #expect(rows.under(nil).isEmpty, "the stations of Germany as those of the world")
        // The same country keeps what stands when a later load fails.
        #expect(rows.under("DE").map(\.id) == ["radio:rb:de"])
        #expect(RadioStore.discoveryStep(failed: true, standing: !rows.under("DE").isEmpty) == .keep)
    }

    @Test("the row says that it loads or failed when it has no station of its country, and only then")
    func whenTheRowOwesItsStations() {
        let german = RadioCountryRows(stations: [Self.german], country: "DE")
        func owes(_ rows: RadioCountryRows, _ country: String?, online: Bool = true, failed: Bool = false) -> Bool {
            RadioCatalog.owesPopular(isConnected: online, rows: rows, country: country, lastRunFailed: failed)
        }
        #expect(owes(german, "CH"), "the row vanishes while the new country loads")
        #expect(owes(german, "CH", failed: true), "the row vanishes when the new country failed")
        #expect(owes(RadioCountryRows(), "CH", failed: true), "a first load that failed says nothing")
        #expect(!owes(german, "DE") && !owes(german, "DE", failed: true), "stations stand")
        #expect(!owes(german, "CH", online: false, failed: true), "offline the row stays away")
        #expect(!owes(RadioCountryRows(), "CH"), "a first load shows no empty row")
        #expect(!owes(RadioCountryRows(stations: [], country: "CH"), "CH"), "an answer without a station is an answer")
    }

    @Test("another country chosen while no connection stood is loaded once one does; what is loaded stays loaded")
    func anotherCountryIsDue() {
        let german = RadioCountryRows(stations: [Self.german], country: "DE")
        #expect(RadioCatalog.passIsDue(loaded: true, rows: german, country: "CH"), "the row says that it loads and nothing does")
        #expect(!RadioCatalog.passIsDue(loaded: true, rows: german, country: "DE"))
        #expect(!RadioCatalog.passIsDue(loaded: true, rows: RadioCountryRows(stations: [], country: "CH"), country: "CH"),
                "an answer without a station is asked again and again")
        for country in ["DE", "CH"] {
            #expect(RadioCatalog.passIsDue(loaded: false, rows: german, country: country))
        }
    }
}
#endif
