// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The radio's two stores of its own keep what they are given; a comment
/// says what the code does, not which answer it waits for; a list without a
/// name is not stored.
@MainActor
struct RowSixBundleTests {
    private static let station = RadioStation(id: "radio:rb:witness", name: "Witness", streamURL: "https://witness.example/s")

    @Test("the discovery rows are kept with their day")
    func theDiscoveryRowsAreKept() {
        let own = OwnDefaults()
        defer { own.remove() }
        RadioStore.saveDiscovery(popular: [Self.station], regional: [], asked: RadioDiscoveryAsk(country: "DE"), day: 7, defaults: own.defaults)
        let kept = RadioStore.cachedDiscovery(defaults: own.reopened)
        #expect(kept?.popular.map(\.id) == ["radio:rb:witness"] && kept?.day == 7)
    }

    @Test("a play is counted and kept")
    func thePlaysAreCounted() {
        let own = OwnDefaults()
        defer { own.remove() }
        RadioStore.recordPlay(Self.station, defaults: own.defaults)
        RadioStore.recordPlay(Self.station, defaults: own.defaults)
        #expect(RadioStore.playCounts(defaults: own.reopened) == ["radio:rb:witness": 2])
    }

    @Test("a name of only blanks is not stored, the list keeps its name")
    func aBlankNameIsNotStored() throws {
        let folder = try OwnFolder(), own = OwnDefaults()
        defer { folder.remove(); own.remove() }
        let store = MaerPlaylists(database: folder.database("maer.sqlite"), defaults: own.defaults)
        let list = store.create(name: "Evening", itemIds: ["jam:1"])
        store.rename(playlistId: list.id, to: "   \n")
        #expect(store.playlist(id: list.id)?.name == "Evening")
    }
}
#endif
