// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What of a feed's episode and show leaves the app toward Siri, Shortcuts
/// and the device's search: an id or a title that holds a feed or enclosure
/// address with access leaves without it, every other one as before.
struct OutwardPodcastTests {
    /// An enclosure address with a token, the id an episode without a GUID gets.
    static let privateAudio = "https://cdn.example/e1.mp3?token=geheim7"
    static let privateFeed = "https://user:pw@www.feeds.example/private/rss?token=geheim8"
    static let secrets = ["geheim7", "geheim8", "token", "user:pw", "https://", "cdn.example/e1"]

    static func show(_ id: String, title: String, feedURL: String = "https://feeds.example.org/f",
                     guids: [String]) -> PodcastShow {
        PodcastShow(id: id, title: title, feedURL: feedURL,
                    episodes: guids.enumerated().map { index, guid in
                        PodcastEpisode(guid: guid, title: "Folge \(index)", audioURL: "https://x.example/a.mp3",
                                       pubDate: Double(index + 1) * 1000, duration: 60)
                    })
    }

    static func leaks(_ text: String) -> [String] { secrets.filter { text.contains($0) } }

    @Test("an episode id with access leaves as a hash, the same on every launch and device")
    func anEpisodeIdWithAccessLeavesAsAHash() {
        let inner = "rss:k1:\(Self.privateAudio)"
        let outward = OutwardEpisodeId.of(inner)
        #expect(outward == "rss:k1:h:737101e710292eeb", "fester Wert aus FNV-1a, kein hashValue")
        #expect(Self.leaks(outward).isEmpty, "\(Self.leaks(outward))")
        #expect(OutwardEpisodeId.of(inner) == outward, "zweimal gefragt dieselbe Kennung")
        #expect(PodcastIdentity.stableHash(Self.privateAudio) == "737101e710292eeb")
    }

    @Test("a plain episode id stays sign for sign")
    func aPlainEpisodeIdStays() {
        for inner in ["rss:k1:urn:uuid:1b2c", "rss:k1:https://cdn.example/plain.mp3", "rss:k1:Folge ohne alles",
                      "abspod:lib:item", "sub:song:7"] {
            #expect(OutwardEpisodeId.of(inner) == inner, "\(inner)")
        }
    }

    @Test("the outward id finds its episode, and the play starts the inner one")
    func theOutwardIdFindsItsEpisode() {
        let inner = "rss:k1:\(Self.privateAudio)"
        let shows = [Self.show("feed:k1", title: "Privat", guids: [inner, "rss:k1:urn:2"])]
        let outward = OutwardEpisodeId.of(inner)
        let found = EpisodeOffer.offers(for: [outward, "rss:k1:urn:2"], in: shows)
        #expect(found.map(\.itemId) == [inner, "rss:k1:urn:2"], "in der Reihenfolge der Frage")
        #expect(found.first?.outwardId == outward)
        #expect(EpisodeOffer.inner(of: outward, in: shows) == inner, "der Befehl startet die innere Kennung")
        #expect(EpisodeOffer.inner(of: "rss:k1:urn:2", in: shows) == "rss:k1:urn:2")
    }

    @Test("a show titled with its address leaves under its host; an own title stays")
    @available(iOS 27, *)
    @MainActor
    func aShowTitleThatIsItsAddressLeavesAsItsHost() throws {
        #expect(OutwardShowTitle.of(title: Self.privateFeed, feedURL: Self.privateFeed) == "feeds.example")
        #expect(OutwardShowTitle.of(title: "Zeitfragen", feedURL: Self.privateFeed) == "Zeitfragen")
        let bare = Self.show("feed:k2", title: Self.privateFeed, feedURL: Self.privateFeed, guids: ["rss:k2:urn:1"])
        #expect(PodcastShowQuery.offer([bare]).map(\.title) == ["feeds.example"])
        let offer = EpisodeOffer.episodes(from: [bare])
        #expect(offer.map(\.showTitle) == ["feeds.example"])
        let entity = PodcastEpisodeEntity(try #require(offer.first))
        #expect(entity.showName == "feeds.example" && entity.show?.title == "feeds.example")
    }

    @Test("every field of the shows for the search and the episodes for Siri carries no access")
    @available(iOS 27, *)
    @MainActor
    func theSpotlightShowsCarryNoAccess() {
        let bare = Self.show("feed:k2", title: Self.privateFeed, feedURL: Self.privateFeed,
                             guids: ["rss:k2:\(Self.privateAudio)"])
        for print in PodcastShowQuery.offer([bare]).map(SpotlightIndex.fingerprint) {
            #expect(Self.leaks(print).isEmpty, "Sendung: \(Self.leaks(print))")
        }
        for print in EpisodeOffer.episodes(from: [bare]).map({ SpotlightIndex.fingerprint(PodcastEpisodeEntity($0)) }) {
            #expect(Self.leaks(print).isEmpty, "Folge: \(Self.leaks(print))")
        }
    }

    @Test("Audiobookshelf episodes stay off the offer as before")
    func audiobookshelfEpisodesAreUntouched() {
        let shows = [Self.show("abs", title: "Server", guids: ["abspod:lib:\(Self.privateAudio)"])]
        #expect(EpisodeOffer.episodes(from: shows).isEmpty)
        #expect(OutwardEpisodeId.of("abspod:lib:x") == "abspod:lib:x")
    }

    @Test("every place that builds an outward episode or show goes through the rules", .needsTheSources)
    func noEntityWithoutTheOutwardRule() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/AppShortcuts.swift")
        for needle in ["var outwardId: String { OutwardEpisodeId.of(itemId) }",
                       "let showTitle = OutwardShowTitle.of(title: show.title, feedURL: show.feedURL)",
                       "showTitle: showTitle,",
                       "PodcastShowEntity(id: $0.id, title: OutwardShowTitle.of(title: $0.title, feedURL: $0.feedURL))",
                       "id = offer.outwardId",
                       "case .episode(let episode): .episode(episode.id)",
                       "EpisodeOffer.inner(of: id, in: $0)",
                       "EpisodeOffer.offers(for: identifiers, in: $0)"] {
            #expect(text.contains(needle), "\(needle)")
        }
        #expect(text.components(separatedBy: "PodcastShowEntity(id:").count - 1 == 2,
                "zwei Stellen bauen eine Sendung: die Abfrage und die Sendung einer Folge")
        #expect(text.contains("show = PodcastShowEntity(id: offer.showId, title: offer.showTitle)"),
                "die Sendung einer Folge nimmt den Titel des Angebots, der schon durch die Regel ging")
        #expect(!text.contains("id = offer.itemId"), "die innere Kennung geht nicht hinaus")
    }

    @Test("an old inner id still finds its episode, but never leaves again")
    @available(iOS 27, *)
    func anOldInnerIdStillFindsItsEpisode() {
        let inner = "rss:k1:\(Self.privateAudio)"
        let shows = [Self.show("feed:k1", title: "Privat", guids: [inner])]
        let found = EpisodeOffer.offers(for: [inner], in: shows)
        #expect(found.map(\.itemId) == [inner], "ein gespeicherter Kurzbefehl findet die Folge weiter")
        let entity = found.first.map(PodcastEpisodeEntity.init)
        #expect(entity?.id == OutwardEpisodeId.of(inner))
        #expect(entity.map { Self.leaks(SpotlightIndex.fingerprint($0)) } == [], "die alte Kennung geht nicht mehr hinaus")
        #expect(EpisodeOffer.inner(of: inner, in: shows) == inner)
    }

    /// Every field the entities carry out, measured: a new field fails here
    /// until it is looked at.
    @Test("the outward entities carry exactly the measured fields")
    @available(iOS 27, *)
    func everyOutwardFieldIsMeasured() {
        let offer = EpisodeOffer(itemId: "rss:k:g", title: "T", showId: "feed:k", showTitle: "S", released: nil, duration: nil)
        // The entity macro keeps a field as `_name`; the name is what counts.
        func fields(_ value: Any) -> Set<String> {
            Set(Mirror(reflecting: value).children.compactMap(\.label).map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 })
        }
        let episode = fields(PodcastEpisodeEntity(offer))
        let show = fields(PodcastShowEntity(id: "feed:k", title: "S"))
        #expect(episode == ["id", "title", "show", "showName", "releaseDate", "duration"], "\(episode.sorted())")
        #expect(show == ["id", "title", "showDescription"], "\(show.sorted())")
    }
}
#endif
