// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
@testable import Maer

/// The sibling stage of the logo chain. The same station appears
/// several times in the catalog, and the strongest entry is not always the one
/// with a picture.
@Suite struct RadioSiblingLogoTests {

    private func wire(_ entries: [(name: String, favicon: String, homepage: String, votes: Int)]) -> Data {
        let items = entries.map {
            """
            {"stationuuid":"\(UUID().uuidString)","name":"\($0.name)","url":"https://s.test/x",\
            "favicon":"\($0.favicon)","homepage":"\($0.homepage)","votes":\($0.votes)}
            """
        }
        return Data("[\(items.joined(separator: ","))]".utf8)
    }

    /// The measured case, with its numbers.
    @Test func theWeakerEntryWithAPictureRescuesTheStrongerOne() throws {
        let data = wire([
            (name: "bigFM Deutschland", favicon: "", homepage: "https://www.bigfm.de/", votes: 497),
            (name: "bigFM Deutschland", favicon: "https://image.atsw.de/600x600_px.jpg",
             homepage: "https://www.bigfm.de/", votes: 88),
        ])
        let url = try RadioLogoLookup.siblingFaviconURL(fromSearchData: data,
                                                    stationName: "bigFM Deutschland",
                                                    homepage: "https://www.bigfm.de/")
        #expect(url?.absoluteString == "https://image.atsw.de/600x600_px.jpg")
    }

    /// The measured trap: a HOSTING PLATFORM shares its domain with hundreds
    /// of unrelated stations. Domain alone would have handed "Deutschrap" the
    /// logo of "Laut.FM Chillharmonie". And a wrong logo is worse than a
    /// colour tile.
    @Test func aPlatformNeighbourIsNotASibling() throws {
        let data = wire([(name: "Laut.FM Chillharmonie", favicon: "https://laut.fm/chill.png",
                          homepage: "https://laut.fm/", votes: 568)])
        #expect(try RadioLogoLookup.siblingFaviconURL(fromSearchData: data,
                                                  stationName: "Deutschrap",
                                                  homepage: "https://laut.fm/") == nil)
    }

    /// The families the rule exists for: sub-channels and language variants.
    @Test func aFamilyMemberCountsAsKin() {
        #expect(RadioLogoLookup.namesAreKin("Sunshine Live - Techno", "Sunshine Live"))
        #expect(RadioLogoLookup.namesAreKin("Radio Swiss Classic Italian", "Radio Swiss Classic"))
        #expect(RadioLogoLookup.namesAreKin("ROCK ANTENNE Soft Rock", "Rock Antenne"))
        #expect(!RadioLogoLookup.namesAreKin("Deutschrap", "Laut.FM Chillharmonie"))
        #expect(!RadioLogoLookup.namesAreKin("BR24", "Bayern 1"))
    }

    /// Kinship must not degenerate to "any two short names match".
    @Test func veryShortNamesAreNotKin() {
        #expect(!RadioLogoLookup.namesAreKin("BR", "B"))
        #expect(!RadioLogoLookup.namesAreKin("", "Rock Antenne"))
    }

    @Test func aDifferentDomainIsNeverASibling() throws {
        let data = wire([(name: "bigFM Deutschland", favicon: "https://other.test/a.png",
                          homepage: "https://not-bigfm.test/", votes: 900)])
        #expect(try RadioLogoLookup.siblingFaviconURL(fromSearchData: data,
                                                  stationName: "bigFM Deutschland",
                                                  homepage: "https://www.bigfm.de/") == nil)
    }

    /// The strongest QUALIFYING sibling wins. Votes still rank, they just no
    /// longer decide whether there is a picture at all.
    @Test func theStrongestQualifyingSiblingWins() throws {
        let data = wire([
            (name: "Sunshine Live - Techno", favicon: "", homepage: "https://sunshine-live.de/", votes: 900),
            (name: "Sunshine Live", favicon: "https://sunshine-live.de/small.png",
             homepage: "https://sunshine-live.de/", votes: 100),
            (name: "Sunshine Live", favicon: "https://sunshine-live.de/big.png",
             homepage: "https://sunshine-live.de/", votes: 800),
        ])
        let url = try RadioLogoLookup.siblingFaviconURL(fromSearchData: data,
                                                    stationName: "Sunshine Live - Techno",
                                                    homepage: "https://sunshine-live.de/")
        #expect(url?.absoluteString == "https://sunshine-live.de/big.png")
    }

    /// The search asks for the BRAND, not the sub-channel. "Sunshine Live -
    /// Techno" would find no siblings under its full name.
    @Test func theSearchAsksForTheBrandStem() {
        #expect(RadioLogoLookup.brandStem(of: "Sunshine Live - Techno") == "Sunshine Live")
        #expect(RadioLogoLookup.brandStem(of: "bigFM Deutschland") == "bigFM Deutschland")
        let url = RadioLogoLookup.siblingSearchURL(name: "Hit Radio FFH - 80er",
                                                   mirror: "https://de1.api.radio-browser.info")
        #expect(url?.query?.contains("name=Hit%20Radio%20FFH") == true
                || url?.query?.contains("name=Hit+Radio+FFH") == true)
    }

    /// Members without a declared separator get a SECOND, family-stem
    /// search. The brand-like first token. Generic first words never widen
    /// the search; acceptance stays domain+kinship guarded either way.
    @Test func familyStemWidensOnlyForBrandLikeHeads() {
        #expect(RadioLogoLookup.familyStem(of: "bigFM Deutsch Rap") == "bigFM")
        #expect(RadioLogoLookup.familyStem(of: "Radio Basilisk") == nil)      // generic head
        #expect(RadioLogoLookup.familyStem(of: "bigFM") == nil)               // is its own head
        #expect(RadioLogoLookup.familyStem(of: "Die Neue 107.7") == nil)      // generic article
        #expect(RadioLogoLookup.familyStem(of: "1LIVE DIGGI") == "1LIVE")     // brand-like head
        #expect(RadioLogoLookup.familyStem(of: "NRJ Bern") == nil)            // < 4 chars
        #expect(RadioLogoLookup.familyStem(of: "Sunshine Live - Techno") == "Sunshine")
    }

    /// Measured against the REAL page: bigFM's icon sits on a foreign CDN
    /// (`file.atsw.de`), not on the station's own domain. The suspicion was the
    /// absolute foreign address as the reason the homepage stage broke off.
    /// This fence holds the answer that it does not.
    @Test func anAbsoluteForeignIconAddressIsAccepted() {
        let html = """
        <html><head>\
        <link data-n-head="ssr" rel="shortcut icon" href="https://file.atsw.de/icons/icon_64.png">\
        <link data-n-head="ssr" rel="apple-touch-icon" href="https://file.atsw.de/icons/icon_512.png" sizes="512x512">\
        </head></html>
        """
        let icon = RadioLogoLookup.extractTouchIcon(html: html,
                                                    baseURL: URL(string: "https://www.bigfm.de/")!)
        #expect(icon?.absoluteString == "https://file.atsw.de/icons/icon_512.png")
    }

    /// The catalog's homepage is often `http://` (measured: 101 of the top
    /// 200 German stations). The funnel raises to https; no http fallback.
    @Test("the homepage stage upgrades to https, no fallback")
    func homepageIsRaisedToHTTPS() {
        #expect(RadioLogoLookup.httpsPageURL("http://www.bigfm.de/webradio/deutschrap")?
            .absoluteString == "https://www.bigfm.de/webradio/deutschrap")
        #expect(RadioLogoLookup.httpsPageURL("https://www.rockantenne.de/")?
            .absoluteString == "https://www.rockantenne.de/")
        // Scheme-less catalog entries are assumed https (same as the feeds).
        #expect(RadioLogoLookup.httpsPageURL("80s80s.de")?.absoluteString == "https://80s80s.de")
        // Host and path stay untouched. Only the scheme changes.
        #expect(RadioLogoLookup.httpsPageURL("http://sender.example/pfad?x=1")?
            .absoluteString == "https://sender.example/pfad?x=1")
        // Nothing usable stays nothing (no invented URL).
        #expect(RadioLogoLookup.httpsPageURL(nil) == nil)
        #expect(RadioLogoLookup.httpsPageURL("   ") == nil)
        #expect(RadioLogoLookup.httpsPageURL("ftp://sender.example") == nil)
    }

    /// The catalog carries family members without a homepage whose stream
    /// runs on the family's site; a kin entry with a homepage on that site
    /// lends it, and the chain reaches the site's own icon.
    @Test("a station without a homepage takes the homepage of a kin entry whose site carries its stream")
    func aStreamOnTheSiteBorrowsItsHomepage() throws {
        let data = wire([(name: "bigFM Oldschool Rap & Hip-Hop", favicon: "",
                          homepage: "https://www.bigfm.de/", votes: 40)])
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: data, stationName: "bigFM Oldschool Rap",
                                                stream: "https://streams.bigfm.de/bigfm-oldschool-128-mp3")
                == "https://www.bigfm.de/")
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: data, stationName: "bigFM Oldschool Rap",
                                                stream: "https://bigfm.de/live") == "https://www.bigfm.de/",
                "a stream on the site host itself")
    }

    @Test("of two kin entries on the stream's site the one with more votes lends its homepage")
    func theStrongerKinLends() throws {
        let data = wire([(name: "bigFM", favicon: "", homepage: "https://bigfm.de/", votes: 10),
                         (name: "bigFM Niedersachsen", favicon: "",
                          homepage: "https://www.bigfm.de/niedersachsen", votes: 12)])
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: data, stationName: "bigFM Niedersachsen",
                                                stream: "https://stream.bigfm.de/niedersachsen/mp3-128/")
                == "https://www.bigfm.de/niedersachsen")
    }

    /// A house of the same name elsewhere keeps its own face: the name
    /// alone lends nothing.
    @Test("no homepage is lent by a name alone: a stream elsewhere, a look-alike host, no stream, an entry without a homepage, a neighbour that is not kin")
    func noHomepageByNameAlone() throws {
        let kin = wire([(name: "bigFM Deutschland", favicon: "", homepage: "https://www.bigfm.de/", votes: 100)])
        for stream in ["http://82.208.143.10:8000/;", "https://sc2.flamebox.org/bigfm-hd",
                       "https://notbigfm.de/live", ""] {
            #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: kin, stationName: "bigFM",
                                                    stream: stream) == nil, "\(stream) lent a homepage")
        }
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: kin, stationName: "bigFM", stream: nil) == nil)
        let bare = wire([(name: "bigFM Deutschland", favicon: "", homepage: "", votes: 100)])
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: bare, stationName: "bigFM",
                                                stream: "https://stream.bigfm.de/x") == nil)
        let neighbour = wire([(name: "Laut.FM Chillharmonie", favicon: "", homepage: "https://laut.fm/", votes: 568)])
        #expect(try RadioLogoLookup.siblingHomepage(fromSearchData: neighbour, stationName: "Deutschrap",
                                                stream: "https://stream.laut.fm/deutschrap") == nil)
    }

    /// An answer that is no list of stations says nothing about the station:
    /// both rules throw instead of answering that nothing qualifies.
    @Test("an unreadable search answer throws in both rules instead of finding nothing")
    func anUnreadableAnswerThrows() {
        let broken = Data("<html>busy</html>".utf8)
        #expect(throws: (any Error).self, "the favicon of a sibling answers none") {
            try RadioLogoLookup.siblingFaviconURL(fromSearchData: broken, stationName: "bigFM",
                                                  homepage: "https://www.bigfm.de/")
        }
        #expect(throws: (any Error).self, "the lent homepage answers none") {
            try RadioLogoLookup.siblingHomepage(fromSearchData: broken, stationName: "bigFM",
                                                stream: "https://stream.bigfm.de/x")
        }
    }

    @Test("Fence: every surface that holds the station hands its stream to the logo chain", .needsTheSources)
    @MainActor func everySurfaceHandsTheStream() throws {
        let components = try FetchAnswerTests.squeezedSource("Sources/Views/Radio/RadioComponents.swift")
        #expect(components.components(separatedBy: "homepage: station.homepage, stream: station.streamURL").count - 1 == 4,
                "a surface of the components gives the chain no stream")
        #expect(!components.contains("homepage: station.homepage)"), "a surface gives the chain no stream")
        let detail = try FetchAnswerTests.squeezedSource("Sources/Views/Radio/RadioStationDetailView.swift")
        #expect(detail.contains("homepage: station.homepage, stream: station.streamURL"))
        for file in ["Sources/Views/Radio/RadioView.swift", "Sources/Views/Radio/RadioGenreView.swift"] {
            let text = try FetchAnswerTests.squeezedSource(file)
            #expect(text.contains("homepage: $0.homepage, stream: Optional($0.streamURL))"), "\(file) warms without the stream")
        }
        let artwork = try FetchAnswerTests.squeezedSource("Sources/Views/Radio/RadioArtwork.swift")
        #expect(artwork.contains("chainAddress(name: name, homepage: homepage, stream: stream, known: known)")
                && artwork.contains("homepage: address.homepage, stream: address.stream)"),
                "the chain is not asked with the addresses the rule gives")
        #expect(artwork.contains("name: name, homepage: homepage, stream: stream)"), "the tile gives the chain no stream")
    }

    /// The player, the mini player, drive mode and a search result hold a
    /// name only; the station the provider knows gives what they lack, so
    /// their chain runs with the addresses the tile would run with.
    @Test("a surface with a name alone asks the chain with the addresses of the known station")
    func aNameAloneTakesTheKnownAddresses() {
        let known = RadioStation(id: "radio:rb:old", name: "bigFM Oldschool Rap",
                                 streamURL: "https://streams.bigfm.de/x", homepage: "https://www.bigfm.de/")
        let named = RadioArtwork.chainAddress(name: "bigFM Oldschool Rap", homepage: nil, stream: nil, known: known)
        #expect(named?.homepage == "https://www.bigfm.de/", "a name alone keeps the chain without the homepage")
        #expect(named?.stream == "https://streams.bigfm.de/x", "a name alone keeps the chain without the stream")
        let full = RadioArtwork.chainAddress(name: "Tile", homepage: "https://tile.test/", stream: "https://s.test/t",
                                             known: known)
        #expect(full?.name == "Tile" && full?.homepage == "https://tile.test/" && full?.stream == "https://s.test/t",
                "what the caller holds gives way to the provider")
        let empty = RadioArtwork.chainAddress(name: "", homepage: nil, stream: nil, known: known)
        #expect(empty?.name == "bigFM Oldschool Rap" && empty?.stream == "https://streams.bigfm.de/x")
        #expect(RadioArtwork.chainAddress(name: "", homepage: nil, stream: nil, known: nil) == nil)
        let unknown = RadioArtwork.chainAddress(name: "Search", homepage: nil, stream: nil, known: nil)
        #expect(unknown?.name == "Search" && unknown?.homepage == nil && unknown?.stream == nil)
    }
}
