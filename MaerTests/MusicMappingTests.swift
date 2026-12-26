// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// Stage 1½: the wire→domain mapping at the Subsonic boundary.
struct MusicMappingTests {
    @Test("Playlist mapping parses the ISO changed stamp to epoch ms")
    func playlistMapping() {
        let wire = SubsonicPlaylist(id: "pl-1", name: "Roadtrip", songCount: 12,
                                    duration: 3600, coverArt: nil, owner: nil,
                                    changed: "2026-07-01T10:00:00Z", entry: nil)
        let domain = SubsonicProvider.domainPlaylist(wire)
        #expect(domain.name == "Roadtrip")
        #expect(domain.duration == 3600)
        #expect(domain.changedAt == 1_782_900_000_000)  // 2026-07-01T10:00:00Z in epoch ms
        let unstamped = SubsonicProvider.domainPlaylist(
            SubsonicPlaylist(id: "pl-2", name: nil, songCount: nil, duration: nil,
                             coverArt: nil, owner: nil, changed: "not-a-date", entry: nil))
        #expect(unstamped.changedAt == nil)
    }

    @Test("Artist info picks the largest image and flattens similar names")
    func artistInfoMapping() {
        let wire = SubsonicArtistInfo(
            biography: "bio", musicBrainzId: nil,
            smallImageUrl: "https://img/s", mediumImageUrl: "https://img/m",
            largeImageUrl: "https://img/l",
            similarArtist: [
                SubsonicArtist(id: "a1", name: "Alpha", coverArt: nil, albumCount: nil, album: nil),
                SubsonicArtist(id: "a2", name: nil, coverArt: nil, albumCount: nil, album: nil),
            ])
        let domain = SubsonicProvider.domainArtistInfo(wire)
        #expect(domain.imageURL?.absoluteString == "https://img/l")
        #expect(domain.similarArtistNames == ["Alpha"])
        let small = SubsonicProvider.domainArtistInfo(SubsonicArtistInfo(
            biography: nil, musicBrainzId: nil, smallImageUrl: "https://img/s",
            mediumImageUrl: nil, largeImageUrl: nil, similarArtist: nil))
        #expect(small.imageURL?.absoluteString == "https://img/s")
        #expect(small.similarArtistNames.isEmpty)
    }
}

/// Portrait chain (pure): conservative MB search, Wikidata relation, P18.
struct ArtistPortraitLookupTests {
    @Test("the portrait chain asks MusicBrainz and Wikidata, so it runs only with both sources on")
    func theChainNeedsBothSources() {
        #expect(ArtistPortraitLookup.chainAllowed(musicBrainzOn: true, wikimediaOn: true))
        #expect(!ArtistPortraitLookup.chainAllowed(musicBrainzOn: true, wikimediaOn: false), "Wikimedia off, and Wikidata was asked")
        #expect(!ArtistPortraitLookup.chainAllowed(musicBrainzOn: false, wikimediaOn: true))
    }

    @Test("only a JSON object counts as an answer: the page of a hotel's network says nothing about an artist")
    func aForeignPageIsNoAnswer() {
        #expect(ArtistPortraitLookup.isAnswer(Data(#"{"artists": []}"#.utf8)))
        for body in ["<html><body>Wi-Fi sign-in</body></html>", "", "[]", #"{"artists": ["#] {
            #expect(!ArtistPortraitLookup.isAnswer(Data(body.utf8)), "\(body) was remembered as: no portrait")
        }
    }

    /// A picture the service already keeps is the witness, so nothing is
    /// asked: with either switch off it neither shows nor loads it, the
    /// server's own image passes always.
    @Test("a kept web portrait shows only with both switches on, the server's own image always", .ownStores, arguments: [
        (musicBrainz: true, wikimedia: true), (musicBrainz: false, wikimedia: true),
        (musicBrainz: true, wikimedia: false), (musicBrainz: false, wikimedia: false),
    ])
    @MainActor func theServiceAsksTheRule(_ on: (musicBrainz: Bool, wikimedia: Bool)) async throws {
        let key = "sub:artist:\(UUID().uuidString)"
        let picture = try #require(URL(string: "https://music.example/ar-1.jpg"))
        AppStorageKeys.store.set(on.musicBrainz, forKey: AppStorageKeys.musicArtistImagesOnline)
        AppStorageKeys.store.set(on.wikimedia, forKey: AppStorageKeys.radioLogoChainEnabled)
        let service = ArtistPortraitService.shared
        #expect(await service.portraitURL(artistKey: key, name: nil, serverImageURL: picture, musicBrainzId: nil) == picture)
        #expect(await service.portraitURL(artistKey: key, name: nil, serverImageURL: nil, musicBrainzId: nil)
                == (on.musicBrainz && on.wikimedia ? picture : nil))
    }

    @Test("Unique strong hit only — ambiguity yields nil")
    func conservativeSearch() {
        let hit = MBArtistHit(id: "mb-1", name: "Kraftwerk", score: 100)
        #expect(ArtistPortraitLookup.uniqueSearchHit(
            MBArtistSearchResponse(artists: [hit]), name: "kraftwerk") == "mb-1")
        let twin = MBArtistHit(id: "mb-2", name: "Kraftwerk", score: 97)
        #expect(ArtistPortraitLookup.uniqueSearchHit(
            MBArtistSearchResponse(artists: [hit, twin]), name: "Kraftwerk") == nil)
        let weak = MBArtistHit(id: "mb-3", name: "Kraftwerk", score: 80)
        #expect(ArtistPortraitLookup.uniqueSearchHit(
            MBArtistSearchResponse(artists: [weak]), name: "Kraftwerk") == nil)
        let wrongName = MBArtistHit(id: "mb-4", name: "Kraftclub", score: 100)
        #expect(ArtistPortraitLookup.uniqueSearchHit(
            MBArtistSearchResponse(artists: [wrongName]), name: "Kraftwerk") == nil)
    }

    @Test("Wikidata relation and P18 parse")
    func wikidataChain() throws {
        let mb = MBArtistResponse(relations: [
            MBRelation(type: "official homepage", url: MBRelationURL(resource: "https://x.example")),
            MBRelation(type: "wikidata", url: MBRelationURL(resource: "https://www.wikidata.org/wiki/Q11036")),
        ])
        #expect(ArtistPortraitLookup.wikidataEntity(mb) == "Q11036")
        let entityJSON = """
        {"entities":{"Q11036":{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"Kraftwerk.jpg"}}}]}}}}
        """.data(using: .utf8)!
        #expect(ArtistPortraitLookup.p18FileName(fromEntityData: entityJSON, entity: "Q11036") == "Kraftwerk.jpg")
        let thumb = try #require(ArtistPortraitLookup.commonsThumbURL(fileName: "Kraftwerk.jpg"))
        #expect(thumb.absoluteString.contains("Special:FilePath/Kraftwerk.jpg"))
    }

    @Test("a question mark stays part of the file name")
    func aQuestionMarkStaysInTheName() throws {
        let thumb = try #require(ArtistPortraitLookup.commonsThumbURL(fileName: "Was ist?.svg"))
        #expect(thumb.absoluteString == "https://commons.wikimedia.org/wiki/Special:FilePath/Was%20ist%3F.svg?width=400")
    }

    @Test("spaces and umlauts read as before")
    func spacesAndUmlautsStay() {
        #expect(ArtistPortraitLookup.commonsThumbURL(fileName: "A B.svg")?.absoluteString
                == "https://commons.wikimedia.org/wiki/Special:FilePath/A%20B.svg?width=400")
        #expect(ArtistPortraitLookup.commonsThumbURL(fileName: "Ünïcode Logo.png")?.absoluteString
                == "https://commons.wikimedia.org/wiki/Special:FilePath/%C3%9Cn%C3%AFcode%20Logo.png?width=400")
    }
}

/// Play-count bars beside each track (pure).
struct MusicPopularityTests {
    @Test("three bars from two thirds, two from one third, one below, none at zero, the limits included")
    func barsByThirds() {
        #expect(MusicPopularity.bars(playCounts: [9, 6, 5, 3, 2, 1, 0, nil]) == [3, 3, 2, 2, 1, 1, 0, 0],
                "6 of 9 is exactly two thirds, 3 of 9 exactly one third")
        #expect(MusicPopularity.bars(playCounts: [4]) == [3], "the most played has three")
    }

    @Test("without numbers from the server no bars, and every title keeps its place")
    func noCountsNoBars() {
        #expect(MusicPopularity.bars(playCounts: [nil, nil, 0]) == [0, 0, 0])
        #expect(MusicPopularity.bars(playCounts: []) == [])
    }

    @Test("VoiceOver says each number of bars in words of its own")
    func theLevelIsSaidInWords() {
        #expect(Set((1...3).map { PopularityBars.label($0) }).count == 3)
    }

    /// Laid out at a phone's width. Beside the bars and the duration a title
    /// kept four letters at AX3, so there its room does not depend on them.
    @Test("with large type the title stands on its own line and wraps, bars and duration below")
    @MainActor func theRowGivesTheTitleItsLine() {
        func height(_ title: String, bars: Int, duration: String?, _ size: DynamicTypeSize) -> CGFloat {
            let row = TrackRowLabel(lead: .number(1), title: title, duration: duration, bars: bars)
            return UIHostingController(rootView: row.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let short = "Lied", long = "Ein Lied mit einem sehr langen Namen in vielen Worten"
        #expect(height(long, bars: 3, duration: "3:20", .large) == height(short, bars: 3, duration: "3:20", .large), "one line at the usual size")
        let grown = height(long, bars: 3, duration: "3:20", .accessibility3) - height(short, bars: 3, duration: "3:20", .accessibility3)
        #expect(grown > 0, "the title is cut instead of wrapping")
        let alone = height(long, bars: 0, duration: nil, .accessibility3) - height(short, bars: 0, duration: nil, .accessibility3)
        #expect(abs(grown - alone) < 1, "bars and duration take the title's room")
        #expect(height(short, bars: 3, duration: "3:20", .accessibility3) > height(short, bars: 0, duration: nil, .accessibility3),
                "bars and duration do not stand below the title")
    }
}

/// Which artist image a surface renders. ONE pure decision
/// (the opt-out governs the WEB chain, never the library server's own image).
struct ArtistImagePolicyTests {
    private let server = URL(string: "https://navidrome.example/rest/getCoverArt?id=ar-1")!
    private let web = URL(string: "https://upload.wikimedia.org/portrait.jpg")!

    @Test("server image always wins and is never gated by the web opt-out")
    func serverWins() {
        for enabled in [true, false] {
            #expect(ArtistImagePolicy.source(serverImageURL: server, webImageURL: web,
                                             webEnabled: enabled) == .server)
            #expect(ArtistImagePolicy.rendered(serverImageURL: server, webImageURL: web,
                                               webEnabled: enabled) == server)
        }
    }

    @Test("web image renders only with the opt-in; off means NOT shown, not just not loaded")
    func webGated() {
        #expect(ArtistImagePolicy.rendered(serverImageURL: nil, webImageURL: web,
                                           webEnabled: true) == web)
        // A cached web portrait must not render while off.
        #expect(ArtistImagePolicy.rendered(serverImageURL: nil, webImageURL: web,
                                           webEnabled: false) == nil)
        #expect(ArtistImagePolicy.source(serverImageURL: nil, webImageURL: web,
                                         webEnabled: false) == .none)
    }

    @Test("nothing anywhere → none (the color circle case)")
    func nothing() {
        #expect(ArtistImagePolicy.source(serverImageURL: nil, webImageURL: nil,
                                         webEnabled: true) == .none)
        #expect(ArtistImagePolicy.rendered(serverImageURL: nil, webImageURL: nil,
                                           webEnabled: true) == nil)
    }
}
#endif
