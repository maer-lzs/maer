// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The Radio Browser directory has one switch, on the radio card of the
/// sources, named Radio Catalog after what it turns on. The radio page
/// carries the stations entered by hand under Your Own Stations. With the
/// catalog off, the search still finds saved and own stations; only the
/// directory is not asked.
@MainActor
@Suite(.serialized)
struct RadioCatalogSwitchTests {
    @Test("the search of radio: off without the tab, own and saved stations with the tab, the directory only with the catalog")
    func searchScope() {
        #expect(RadioSearchRule.scope(tabOn: false, catalogOn: true) == .off)
        #expect(RadioSearchRule.scope(tabOn: false, catalogOn: false) == .off)
        #expect(RadioSearchRule.scope(tabOn: true, catalogOn: false) == .ownStations)
        #expect(RadioSearchRule.scope(tabOn: true, catalogOn: true) == .withCatalog)
    }

    @Test("with the catalog off a search finds an own station and a favourite, and asks no directory; without the radio tab it finds none")
    func ownStationWithCatalogOff() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let station = try #require(RadioMapping.manualStation(name: "Hofsender", urlString: "https://stream.example/hof"))
        RadioStore.addManual(station, defaults: own.defaults)
        RadioStore.replaceFavorites([RadioStation(id: "radio:rb:hof", name: "Radio Hof", streamURL: "https://stream.example/b"),
                                     RadioStation(id: "radio:rb:other", name: "Andere", streamURL: "https://stream.example/c")],
                                    defaults: own.defaults)
        let provider = RadioProvider(defaults: own.defaults)
        #expect(try await provider.searchStations(query: "hof", scope: .ownStations).map(\.id) == ["radio:rb:hof", station.id])
        #expect(provider.sessionStations.isEmpty, "the directory was asked")
        #expect(try await provider.searchStations(query: "hof", scope: .off).isEmpty)
    }

    /// The app's provider is made once and lives as long as the app: it
    /// asks for the settings at every read and keeps none.
    @Test("a provider without settings of its own reads the stations from the app's one door", .ownStores)
    func theProviderAsksTheDoor() async throws {
        let provider = RadioProvider()
        let station = try #require(RadioMapping.manualStation(name: "Hofsender", urlString: "https://stream.example/hof"))
        #expect(try await provider.fetchLibraryItems(libraryId: "radio").isEmpty, "stations from other settings")
        RadioStore.addManual(station, defaults: AppStorageKeys.store)
        #expect(try await provider.fetchLibraryItems(libraryId: "radio").map(\.id) == [station.id], "the station written through the door is not found")
    }
}
#endif
