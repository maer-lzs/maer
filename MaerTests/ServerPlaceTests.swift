// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Which source says that its server keeps the place of a title, and so is
/// asked before this device writes (`ServerPlace`). Nothing is asked here.
@MainActor
struct ServerPlaceTests {
    private static let address = "https://places.example.invalid"

    @Test("each source answers for itself, a music server for each kind of title")
    func everySourceAnswers() throws {
        let abs = APIClient(baseURL: try #require(URL(string: Self.address)), token: nil)
        let subsonic = SubsonicProvider(client: try #require(SubsonicClient(serverURL: Self.address, username: "hoerer", password: "geheim-42")))
        let jellyfin = JellyfinProvider(client: JellyfinClient(serverURL: Self.address, username: "hoerer", password: nil,
                                                               deviceId: "device-places", accessToken: "token-1", userId: "u"))
        let both = MusicUnion(sources: [subsonic, jellyfin])
        let answers: [(source: any AudioProvider, itemId: String, place: ServerPlace)] = [
            (abs, "li_book", .kept),
            (ABSPodcastProvider.shared, "abspod:show:ep", .kept),
            (jellyfin, "jf:book:b1", .kept),
            (jellyfin, "jf:album:a1", .notKept), (jellyfin, "jf:playlist:p1", .notKept), (jellyfin, "jf:song:s1", .notKept),
            (subsonic, "sub:album:a1", .unknown), (subsonic, "sub:playlist:p1", .unknown), (subsonic, "sub:song:s1", .notKept),
            (both, "jf:book:b1", .kept), (both, "sub:album:a1", .unknown), (both, "jf:album:a1", .notKept),
            (LocalProvider.shared, "local:f", .notKept),
            (RSSProvider.shared, "rss:feed:e1", .notKept),
            (RadioProvider.shared, "radio:s1", .notKept),
            (FreeCatalogProvider.shared, "gut:1", .notKept),
            (UnknownSourceProvider.shared, "gone:1", .unknown),
        ]
        for answer in answers {
            #expect(answer.source.serverPlace(itemId: answer.itemId) == answer.place, "\(answer.source.providerId) \(answer.itemId)")
        }
    }

    @Test("a place nobody can speak for is asked like a kept one")
    func theUnknownIsAsked() {
        #expect(ServerPlace.allCases.filter(\.isAsked) == [.kept, .unknown])
    }
}
#endif
