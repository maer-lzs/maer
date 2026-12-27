// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// What the radio's lists and pages show: the rows of the question asked, the
/// stations a person listens to, the regions under their own names.
struct RadioRowsTests {
    nonisolated private static func station(_ id: String, languages: [String]? = nil) -> RadioStation {
        RadioStation(id: "radio:rb:\(id)", name: id, streamURL: "https://\(id).test/live", votes: 1, languageCodes: languages)
    }

    // MARK: Genre page

    @Test("the rows of one choice of countries never stand under another")
    func rowsStandUnderTheirOwnLabel() {
        var rows = RadioGenreRows()
        let run = rows.begin()
        rows.land([Self.station("ch")], for: "news|CH", partial: false, run: run)
        #expect(rows.face(online: true, key: "news|CH") == .rows)
        #expect(rows.face(online: false, key: "news|CH") == .offline)
        #expect(rows.face(online: true, key: "news|") == .loading, "the Swiss rows stand under Worldwide")
        #expect(rows.owes("news|") && !rows.owes("news|CH"))
    }

    @Test("a run that was overtaken neither lands nor fails")
    func anOvertakenRunWritesNothing() {
        var rows = RadioGenreRows()
        let first = rows.begin()
        let second = rows.begin()
        rows.fail("news|", cancelled: true, run: first)
        #expect(rows.face(online: true, key: "news|") == .loading, "the overtaken run ended the loading of the next one")
        rows.land([Self.station("new")], for: "news|", partial: false, run: second)
        rows.land([Self.station("old")], for: "news|", partial: false, run: first)
        #expect(rows.stations.map(\.name) == ["new"])
    }

    @Test("a failed load says so, a cancelled one leaves the rows, an empty answer is empty")
    func theEndsOfARun() {
        var rows = RadioGenreRows()
        var run = rows.begin()
        rows.fail("a", run: run)
        #expect(rows.face(online: true, key: "a") == .failed)
        run = rows.begin()
        rows.land([], for: "a", partial: false, run: run)
        #expect(rows.face(online: true, key: "a") == .empty)
        run = rows.begin()
        rows.land([Self.station("x")], for: "a", partial: false, run: run)
        run = rows.begin()
        rows.fail("a", cancelled: true, run: run)
        #expect(rows.face(online: true, key: "a") == .rows)
    }

    @Test("a country that did not answer is named, and the page asks again")
    func aMissingCountryIsNoWhole() async throws {
        let answer = try await RadioBrowserClient.union(countryCodes: ["CH", "DE"], limit: 40) { code, _ in
            guard code == "CH" else { throw URLError(.timedOut) }
            return [Self.station("ch")]
        }
        #expect(answer.stations.map(\.name) == ["ch"])
        #expect(answer.missing == ["DE"], "the rest is taken for the whole")
        var rows = RadioGenreRows()
        let run = rows.begin()
        rows.land(answer.stations, for: "a", partial: !answer.missing.isEmpty, run: run)
        #expect(rows.face(online: true, key: "a") == .rows)
        #expect(rows.owes("a"), "a list without Germany counts as loaded")
        #expect(rows.missesACountry("a") && !rows.missesACountry("b"), "the page does not say that a country is missing")
        let whole = rows.begin()
        rows.land(answer.stations, for: "a", partial: false, run: whole)
        #expect(!rows.missesACountry("a"), "every country answered and the line stands")
    }

    @Test("while the page asks again the line about a missing country is gone, and it stands anew when the country stays silent")
    func askingAgainIsSeen() {
        var rows = RadioGenreRows()
        let first = rows.begin()
        rows.land([Self.station("ch")], for: "a", partial: true, run: first)
        #expect(rows.missesACountry("a"), "the precondition: a country is missing")
        let silent = rows.begin()
        #expect(!rows.missesACountry("a"), "after Retry the page stands as if nobody had tapped")
        #expect(rows.face(online: true, key: "a") == .rows, "the rows go while the page asks again")
        rows.land([Self.station("ch")], for: "a", partial: true, run: silent)
        #expect(rows.missesACountry("a"), "the country stays silent and nothing says so")
        let left = rows.begin()
        rows.fail("a", cancelled: true, run: left)
        #expect(rows.missesACountry("a"), "a run that was called off leaves the page asking")
        let overtaken = rows.begin()
        let newest = rows.begin()
        rows.fail("a", cancelled: true, run: overtaken)
        #expect(!rows.missesACountry("a"), "the end of an overtaken run ends the newest one")
        rows.land([Self.station("ch"), Self.station("de")], for: "a", partial: false, run: newest)
        #expect(!rows.missesACountry("a"))
    }

    @Test("no country that answers is an error, a cancelled run is none")
    func noAnswerAtAll() async {
        await #expect(throws: URLError.self) {
            _ = try await RadioBrowserClient.union(countryCodes: ["CH", "DE"], limit: 40) { _, _ in throw URLError(.timedOut) }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await RadioBrowserClient.union(countryCodes: ["CH"], limit: 40) { _, _ in throw CancellationError() }
        }
    }

    @Test("the worldwide list holds each station once, the stations of the device's language included")
    func worldwideHoldsEachOnce() async throws {
        let answer = try await RadioBrowserClient.union(countryCodes: [], limit: 2, language: "de") { _, _ in
            [Self.station("a", languages: ["de"]), Self.station("b"), Self.station("c"), Self.station("d", languages: ["de"])]
        }
        #expect(answer.stations.map(\.name) == ["a", "b", "d"])
    }

    // MARK: The source

    @Test("with the station catalog switched off no catalog section stands")
    func theSourceHoldsTheSections() {
        #expect(!RadioCatalog.answers(isConnected: true, sourceOn: false), "the genres lead to pages nothing fills")
        #expect(!RadioCatalog.answers(isConnected: false, sourceOn: true))
        #expect(RadioCatalog.answers(isConnected: true, sourceOn: true))
    }

    @Test("the countries are asked again after a failure, and not once they stand")
    func theCountriesAreAskedAgain() async {
        var asked = 0
        let stock = RadioCountryStock {
            asked += 1
            if asked == 1 { throw URLError(.timedOut) }
            return [RadioBrowserClient.RBCountry(name: "Switzerland", iso_3166_1: "ch", stationcount: 9)]
        }
        await stock.load()
        #expect(stock.failed && stock.countries.isEmpty)
        await stock.load()
        #expect(!stock.failed && stock.countries.map(\.code) == ["CH"])
        await stock.load()
        #expect(asked == 2)
    }

    // MARK: Most played

    @Test("a station heard for hours stays in the store of the most played, however rarely it was started", .ownStores)
    func hoursOutrankStarts() {
        let own = OwnDefaults()
        defer { own.remove() }
        let long = Self.station("long")
        let heard = [long.id: 90_000]
        RadioStore.recordPlay(long, seconds: heard, defaults: own.defaults)
        for index in 1..<RadioStore.mostPlayedStoreCap {
            for _ in 0..<2 { RadioStore.recordPlay(Self.station("s\(index)"), seconds: heard, defaults: own.defaults) }
        }
        let provider = RadioProvider(defaults: own.defaults, listened: { heard })
        let last = Self.station("last")
        provider.remember([last])
        provider.notePlaybackStarted(itemId: last.id)
        #expect(RadioStore.mostPlayed(limit: 1, seconds: heard, defaults: own.defaults).map(\.id) == [long.id],
                "the store dropped the station the row would lead with")
    }

    // MARK: Regions

    private static func regions(_ names: [String], _ country: String) -> [String: [String]] {
        let curated = RadioRegionCanon.curated(names.map { RadioBrowseEntry(name: $0, stationCount: 2) },
                                               countryCode: country, otherLabel: "Other") ?? []
        return Dictionary(uniqueKeysWithValues: curated.map { ($0.display, $0.queryNames) })
    }

    @Test("the St. of a saint is not the short form of Sachsen-Anhalt")
    func theSaintIsNoState() {
        #expect(Self.regions(["St. Gallen", "ST"], "DE") == ["Other": ["St. Gallen"], "Sachsen-Anhalt": ["ST"]])
        #expect(Self.regions(["St. Gallen", "Sankt Gallen", "St.Gallen", "St Gallen"], "CH").keys.sorted() == ["St. Gallen"])
        #expect(Self.regions(["St. Pölten"], "AT").keys.sorted() == ["Niederösterreich"])
        #expect(RadioCoreResolve.regions(in: "Radio St. Pauli", countryCode: "DE").isEmpty)
        #expect(RadioCoreResolve.regions(in: "Radio ST", countryCode: "DE") == ["Sachsen-Anhalt"])
    }

    @Test("only the word national names the whole country, international does not")
    func internationalIsNotNational() {
        #expect(Self.regions(["International", "Deutschland (Germany)", "National"], "DE") == ["Other": ["International"]])
    }

    @Test("a cancelled lookup ends the lookups, a failed one goes on")
    func aCancelledLookupEnds() async {
        func asked(_ error: any Error) async -> Int {
            var count = 0
            _ = await RadioCoreResolve.resolveWithLookups(core: ["ENERGY Sachsen", "MDR Sachsen"], pool: [], countryCode: "DE") { _ in
                count += 1
                throw error
            }
            return count
        }
        #expect(await asked(CancellationError()) == 1)
        #expect(await asked(URLError(.timedOut)) > 1)
    }

    // MARK: Tiles

    private static func picture(_ color: UIColor, side: CGFloat = 32) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    @Test("a tile that changes its station lets the pictures of the one before go, and takes no late answer for it")
    func aTileKeepsNoStrangersPicture() {
        let (old, new) = (Self.picture(.red), Self.picture(.blue))
        var pictures = RadioTilePictures()
        pictures.begin("one")
        pictures.show(logo: old, for: "one")
        #expect(pictures.face(of: "one") === old)
        #expect(pictures.face(of: "two") == nil, "the next station wears the logo of the one before")
        pictures.begin("two")
        pictures.show(logo: old, for: "one")
        pictures.show(badge: old, for: "one")
        #expect(pictures.face(of: "two") == nil && pictures.badge(of: "two") == nil, "a late answer for the station before landed")
        pictures.show(icon: new, for: "two")
        #expect(pictures.face(of: "two") === new)
    }

    @Test("the logo takes the place of the icon and the badge, the icon never that of the logo")
    func theLogoWins() {
        let (icon, logo) = (Self.picture(.red), Self.picture(.blue))
        var pictures = RadioTilePictures()
        pictures.begin("one")
        pictures.show(badge: icon, for: "one")
        #expect(pictures.badge(of: "one") === icon)
        pictures.show(logo: logo, for: "one")
        pictures.show(icon: icon, for: "one")
        #expect(pictures.face(of: "one") === logo && pictures.badge(of: "one") == nil)
    }

    @Test("a half transparent logo of one colour is dominated by it")
    func transparencyIsNoOtherColour() throws {
        let image = Self.picture(UIColor(red: 0.8, green: 0, blue: 0, alpha: 0.5))
        let edge = try #require(RadioTileGround.bottomEdgeColor(of: image))
        #expect(RadioTileGround.dominance(of: image, edge: edge) == 1)
    }
}
#endif
