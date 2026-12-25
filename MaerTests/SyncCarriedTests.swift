// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The one seam for sync behaviour per source: what travels, and what the
/// other device makes of it. One row per source, like the matrix.
struct SyncCarriedTests {
    private func item(_ id: String, title: String? = "A Title", author: String? = "Someone",
                      duration: Double? = 120) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: title, authorName: author, narratorName: nil,
                                          seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: duration, chapters: nil, tracks: nil), addedAt: nil)
    }

    @Test("The snapshot carries title, subtitle, duration and source; a placeholder never travels; a server cover never travels")
    func snapshotCarriesWhatNamesTheItem() {
        let cover = URL(string: "https://archive.org/services/img/x")!
        let catalog = SyncCarried.snapshot(forId: "lva:x#3", known: item("lva:x#3"), coverURL: cover)
        #expect(catalog == CarriedItem(id: "lva:x#3", title: "A Title", subtitle: "Someone", duration: 120,
                                       coverURL: cover.absoluteString, source: "lva:"))
        let server = SyncCarried.snapshot(forId: "sub:song:42", known: item("sub:song:42"),
                                          coverURL: URL(string: "https://music.example/cover?token=secret"))
        #expect(server?.coverURL == nil, "a server cover address carries a token and must not travel")
        #expect(server?.source == "sub:")
        #expect(SyncCarried.snapshot(forId: "lva:y", known: item("lva:y", title: "Unknown Title"), coverURL: nil) == nil)
        #expect(SyncCarried.snapshot(forId: "lva:y", known: item("lva:y", title: "lva:y"), coverURL: nil) == nil)
        #expect(SyncCarried.snapshot(forId: "lva:y", known: nil, coverURL: nil) == nil)
        #expect(SyncCarried.source(of: "abc123") == "library")
    }

    @Test("Resolution per source: known plays; catalogue plays from itself with a name; server, file, episode name their reason")
    func resolutionPerSource() {
        let carried = CarriedItem(id: "lva:album#2", title: "Track Two", subtitle: "Netlabel", duration: 200)
        // Known anywhere: plays.
        #expect(SyncCarried.resolve(itemId: "sub:song:1", carried: nil, known: item("sub:song:1"),
                                    sourceConfigured: true).item?.id == "sub:song:1")
        // Catalogue without stock: a stub that names itself from the snapshot.
        let stub = SyncCarried.resolve(itemId: "lva:album#2", carried: carried, known: nil, sourceConfigured: false).item
        #expect(stub?.id == "lva:album#2")
        #expect(stub?.title == "Track Two" && stub?.author == "Netlabel" && stub?.media?.duration == 200)
        // Catalogue without stock and without snapshot: still playable, unnamed.
        #expect(SyncCarried.resolve(itemId: "lv:12", carried: nil, known: nil, sourceConfigured: false).item?.media == nil)
        // Server music without the server; with the server it plays from its
        // id, since the cache only knows what this run listed.
        #expect(SyncCarried.resolve(itemId: "sub:song:9", carried: nil, known: nil, sourceConfigured: false).reason
                == .sourceNotConfigured(source: "sub:"))
        #expect(SyncCarried.resolve(itemId: "jf:9", carried: nil, known: nil, sourceConfigured: true).item?.id == "jf:9")
        // A bare audiobook id needs its library server.
        #expect(SyncCarried.resolve(itemId: "li_abc", carried: nil, known: nil, sourceConfigured: false).reason
                == .sourceNotConfigured(source: "library"))
        // Local file, podcast episode, unknown namespace.
        #expect(SyncCarried.resolve(itemId: "local:/x.mp3", carried: nil, known: nil, sourceConfigured: true).reason == .fileNotOnDevice)
        #expect(SyncCarried.resolve(itemId: "rss:feed:ep", carried: nil, known: nil, sourceConfigured: true).reason == .showNotFollowed)
        #expect(SyncCarried.resolve(itemId: "abspod:ep", carried: nil, known: nil, sourceConfigured: true).reason == .showNotFollowed)
        #expect(SyncCarried.resolve(itemId: "zz:1", carried: nil, known: nil, sourceConfigured: true).reason == .unknownSource)
    }

    /// The picture of a private feed's episode
    /// stays on this device; it no longer travels in a playlist's snapshot.
    @Test("an episode of a private feed travels without its cover, an open feed's with it")
    func aPrivateFeedsCoverStaysHome() {
        let cover = URL(string: "https://cdn.example/show.jpg")!
        let withAccess = URL(string: "https://cdn.example/show.jpg?token=secret")!
        func carried(_ url: URL, premium: Bool?) -> String? {
            SyncCarried.snapshot(forId: "rss:ep-1", known: item("rss:ep-1"), coverURL: url, premium: premium)?.coverURL
        }
        #expect(carried(cover, premium: true) == nil, "a private feed's cover travelled")
        #expect(carried(cover, premium: nil) == nil, "a feed whose paid state is unread let its cover travel")
        #expect(carried(withAccess, premium: false) == nil, "a cover address with access travelled")
        let ofServer = URL(string: "https://abs.example/api/items/li_1/cover?width=400")!
        #expect(carried(ofServer, premium: false) == nil, "the address of the person's server travelled")
        #expect(carried(cover, premium: false) == cover.absoluteString, "an open feed's cover stayed home")
        // Catalogue and radio covers are public as before.
        #expect(SyncCarried.snapshot(forId: "lva:x", known: item("lva:x"), coverURL: cover)?.coverURL == cover.absoluteString)
    }

    @Test("a cover whose address carries access travels for no source, and one kept or received with it loses it", arguments: ["lva:x", "radio:rb:x", "rss:ep-1"])
    func aCoverWithAccessNeverTravels(id: String) throws {
        let withAccess = "https://cdn.example/show.jpg?token=secret", plain = "https://cdn.example/show.jpg"
        let snapshot = SyncCarried.snapshot(forId: id, known: item(id), coverURL: URL(string: withAccess), premium: false)
        #expect(snapshot?.title == "A Title" && snapshot?.coverURL == nil, "\(snapshot?.coverURL ?? "no snapshot")")
        func kept(_ cover: String) throws -> String? {
            let row = Data(#"{"id":"\#(id)","title":"A Title","source":"x","coverURL":"\#(cover)"}"#.utf8)
            return try JSONDecoder().decode(CarriedItem.self, from: row).coverURL
        }
        #expect(try kept(withAccess) == nil)
        #expect(try kept(plain) == plain)
    }

    @Test("one rule for a feed's picture: the snapshot of a show and of an episode answer alike")
    func oneRuleForAFeedsPicture() {
        let cases: [(String, Bool?)] = [("https://cdn.example/a.jpg", true), ("https://cdn.example/a.jpg", nil),
                                        ("https://cdn.example/a.jpg", false), ("https://cdn.example/a.jpg?token=x", false)]
        for (cover, premium) in cases {
            let show = PodcastShow(id: "feed:x", title: "Morgen", author: nil, artworkURL: cover,
                                   description: nil, feedURL: "https://feed.example/x.xml", episodes: [])
            let travels = RoutinePlayback.snapshot("rule:x", show: show, premium: premium)?.coverURL != nil
            #expect(SyncCarried.coverStaysHome(cover: cover, premium: premium) == !travels, "\(cover) \(String(describing: premium))")
        }
    }
}
#endif
