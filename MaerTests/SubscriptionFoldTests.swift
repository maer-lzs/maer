// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The subscriptions row and its two folds: the mirror's shows and the
/// premium feeds stand in the subscriptions when their switch is on, and
/// only in their own row when it is off; the preview follows the page's
/// sort; the mirror's shows carry their glyph.
struct SubscriptionFoldTests {
    private func show(_ id: String, origin: String? = nil, newest: Double) -> PodcastShow {
        var show = PodcastShow(id: id, title: "Show \(id)", author: nil, artworkURL: nil,
                               description: nil, feedURL: "https://example.com/\(id)",
                               episodes: [PodcastEpisode(guid: "\(id)-1", title: "Ep", audioURL: "https://example.com/\(id).mp3",
                                                         pubDate: newest, duration: 600, description: nil,
                                                         imageURL: nil, chaptersURL: nil)])
        show.origin = origin
        return show
    }

    private func sections(_ fold: SubscriptionFold) -> PodcastSectionsResult {
        let shows = [show("a", newest: 3), show("m", origin: "pinchflat", newest: 2), show("p", newest: 1)]
        return PodcastSections.compute(
            shows: shows, downloadedIds: [], inboxOff: { _ in false },
            playState: { _ in .unplayed }, lastPlayed: { _ in 0 },
            isPremium: { $0.id == "p" }, fold: fold)
    }

    @Test("the rule: a show stands in the subscriptions when each of its brands is folded in")
    func theFoldRule() {
        let none = SubscriptionFold()
        #expect(none.admits(mirrored: false, premium: false))
        #expect(!none.admits(mirrored: true, premium: false))
        #expect(!none.admits(mirrored: false, premium: true))
        let both = SubscriptionFold(pinchflat: true, premium: true)
        #expect(both.admits(mirrored: true, premium: false) && both.admits(mirrored: false, premium: true))
        #expect(!SubscriptionFold(pinchflat: true).admits(mirrored: false, premium: true))
    }

    @Test("unfolded, Pinchflat and Premium stand only in their row, folded in the subscriptions and count along")
    func foldedShowsStandInTheSubscriptions() {
        let off = sections(SubscriptionFold())
        #expect(off.recentShows.map(\.show.id) == ["a"])
        #expect(off.mirroredShows.map(\.show.id) == ["m"])
        let pinchflat = sections(SubscriptionFold(pinchflat: true))
        #expect(pinchflat.recentShows.map(\.show.id) == ["a", "m"])
        #expect(pinchflat.mirroredShows.isEmpty, "the mirror's own row stands beside the folded shows")
        let premium = sections(SubscriptionFold(premium: true))
        #expect(premium.recentShows.map(\.show.id) == ["a", "p"])
        #expect(premium.mirroredShows.map(\.show.id) == ["m"])
    }

    @Test("the live computation follows the two switches", .ownStores)
    @MainActor
    func theLiveComputationFollowsTheSwitches() async throws {
        try await OwnPodcastStore.run { _ in
            let shows = [show("a", newest: 3), show("m", origin: "pinchflat", newest: 2)]
            #expect(PodcastSections.snapshot(shows: shows).fold == SubscriptionFold(), "folded in without a switch")
            for (key, fold) in [(AppStorageKeys.podcastsPinchflatInSubscriptions, SubscriptionFold(pinchflat: true)),
                                (AppStorageKeys.podcastsPremiumInSubscriptions, SubscriptionFold(premium: true))] {
                AppStorageKeys.set(true, for: key)
                let snapshot = PodcastSections.snapshot(shows: shows)
                #expect(snapshot.fold == fold, "\(key)")
                let live = await PodcastSections.computeDetached(shows: shows, snapshot: snapshot)
                #expect(live.recentShows.map(\.show.id) == (fold.pinchflat ? ["a", "m"] : ["a"]), "\(key)")
                AppStorageKeys.set(false, for: key)
            }
        }
    }

    @Test("folded in, the premium shows have no row of their own; a flipped switch or another sort computes the tab again")
    func theRowAndTheKeyFollowTheSwitches() {
        let premium = [show("p", newest: 1)]
        #expect(PremiumShows.row(premium, folded: true).isEmpty, "the premium row stands beside the folded premium shows")
        #expect(PremiumShows.row(premium, folded: false).map(\.id) == ["p"])
        func key(pinchflat: Bool = false, premium: Bool = false, sort: PodcastSortOption = .zuletztAktualisiert) -> String {
            PodcastsTabKeys.content(hiddenRevision: 0, pinchflatFolded: pinchflat, premiumFolded: premium, sort: sort.rawValue, locks: "")
        }
        #expect(Set([key(), key(pinchflat: true), key(premium: true), key(sort: .nameAZ)]).count == 4)
    }
}
#endif
