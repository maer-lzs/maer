// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// An open show page, its settings sheet and the sheet of the episode page
/// read a show's values again when another device changed one of them
/// (the sheet always shows the stored state, also while open).
/// They show it without reopening, reading again writes and stamps
/// nothing, and an adoption for another show reads nothing.
struct PodcastShowAdoptionTests {

    @Test("The rule: an adoption touches exactly the nine travelling values of its show")
    func theRule() {
        let show = "feed:adopt-a"
        let keys = PodcastShowPreferences.travellingKeys(showId: show)
        #expect(keys.count == 9)
        for key in keys {
            #expect(PodcastShowPreferences.adoptionTouches([key], showId: show), "\(key) is this show's")
            #expect(!PodcastShowPreferences.adoptionTouches([key], showId: "feed:adopt-b"), "I3: another show reads nothing")
        }
        #expect(!PodcastShowPreferences.adoptionTouches([AppStorageKeys.playbackRate("rss:adopt-a:1")], showId: show),
                "a title's speed is not the show's")
        #expect(!PodcastShowPreferences.adoptionTouches(["radioFavorites", "recentSearches"], showId: show))
        #expect(!PodcastShowPreferences.adoptionTouches([], showId: show))
        #expect(PodcastShowPreferences.adoptedKeys(nil).isEmpty)
        #expect(PodcastShowPreferences.adoptedKeys(["keys": ["a", "b"]]) == ["a", "b"])
    }

    @Test("The keys of a show are exactly the travelling families per show of the catalog")
    func theKeysAreTheCatalogsFamilies() {
        let show = "feed:adopt-a"
        // The podcast families, and "counts as played", which a show shares
        // with a book (one family for both).
        let perShow = Set(UserChoiceCatalog.travelingPrefixes
            .filter { $0.hasPrefix("podcast") || $0 == PlayedTail.prefix }.map { $0 + show })
        #expect(!perShow.isEmpty, "the catalog names families per show, or the case measures nothing")
        #expect(PodcastShowPreferences.travellingKeys(showId: show) == perShow,
                "a family that starts to travel is read again on an open page, and none is read that does not travel")
    }
}
#endif
