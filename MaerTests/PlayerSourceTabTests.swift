// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The tab a source target opens in follows from the target. It was set by
/// hand in eight branches next to each push; now it is one pure mapping,
/// and the handler sets it once.
struct PlayerSourceTabTests {
    static let item = LibraryItem(id: "sub:album:1", media: nil, addedAt: nil)
    static let artist = MusicArtist(id: "sub:artist:1", itemId: "sub:artist:1", name: "A", albumCount: nil)
    static let station = RadioStation(id: "radio:rb:1", name: "R", streamURL: "https://s/r")

    @Test("a book opens at the audiobooks")
    func book() { #expect(PlayerSourceTarget.book(itemId: "li_1").tab == .audiobooks) }

    @Test("a show opens at the podcasts")
    func podcastShow() { #expect(PlayerSourceTarget.podcastShow(feedURL: "https://f").tab == .podcasts) }

    @Test("an episode opens at the podcasts")
    func podcastEpisode() { #expect(PlayerSourceTarget.podcastEpisode(itemId: "rss:f:1").tab == .podcasts) }

    @Test("the latest episodes open at the podcasts")
    func podcastLatest() { #expect(PlayerSourceTarget.podcastLatest.tab == .podcasts) }

    @Test("an album opens at the music")
    func musicAlbum() { #expect(PlayerSourceTarget.musicAlbum(Self.item).tab == .music) }

    @Test("an artist opens at the music")
    func musicArtist() { #expect(PlayerSourceTarget.musicArtist(Self.artist).tab == .music) }

    @Test("a catalog album opens at the music")
    func catalogAlbum() { #expect(PlayerSourceTarget.catalogAlbum(itemId: "cat:1").tab == .music) }

    @Test("a station opens at the radio")
    func radioStation() { #expect(PlayerSourceTarget.radioStation(Self.station).tab == .radio) }

    @Test("a link to a station the catalog did not give opens at the radio, a catalog book at the audiobooks")
    func linkAndCatalogBook() {
        #expect(PlayerSourceTarget.radioStationLink(uuid: "u", .notLoaded).tab == .radio)
        #expect(PlayerSourceTarget.catalogBook(itemId: "lv:1").tab == .audiobooks)
    }
}
#endif
