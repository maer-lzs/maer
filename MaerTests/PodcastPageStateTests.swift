// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// What the podcast pages say of a source not read yet and a
/// feed not fetched, and what a row and a page offer for an episode.
@MainActor
struct PodcastPageStateTests {
    @Test("without a show the tab says there are none only after the server answered")
    func theEmptyTabKnowsWhatWasRead() {
        func state(shows: Bool = false, downloads: Bool = false, read: Bool, asked: String?) -> PodcastsEmptyState {
            .of(hasShows: shows, hasDownloads: downloads, serverRead: read, asked: asked, now: "on")
        }
        #expect(state(read: false, asked: nil) == .reading, "a server not asked yet counts as empty")
        #expect(state(read: false, asked: "off") == .reading, "a source switched on since, or a sign-in, counts as failed")
        #expect(state(read: false, asked: "on") == .unread, "a server that did not answer counts as empty")
        #expect(state(read: true, asked: "on") == .empty)
        #expect(state(read: true, asked: nil) == .empty, "without a server nothing is waited for")
        #expect(state(shows: true, read: false, asked: "on") == .nothing)
        #expect(state(downloads: true, read: false, asked: "on") == .nothing)
    }

    private struct Row: Identifiable { let id: Int }

    @MainActor
    private final class Target { var row: Row? = Row(id: 2) }

    @Test("a sheet's target is seen by its own row alone, and closing it clears it")
    func theTargetBelongsToItsRow() {
        let target = Target()
        let all = Binding(get: { target.row }, set: { target.row = $0 })
        #expect(all.only(Row(id: 1)).wrappedValue == nil, "another row opens the sheet too")
        #expect(all.only(Row(id: 2)).wrappedValue?.id == 2)
        all.only(Row(id: 2)).wrappedValue = nil
        #expect(target.row == nil)
    }

    @Test("a new link that was not followed says why; an unread server and a changed account have notices of their own")
    func aNewLinkSaysWhy() {
        #expect(PodcastsView.newLinkFailure(.failed(sentence: "torn")) == "torn", "a new link that failed is not said")
        #expect(PodcastsView.newLinkFailure(.alreadyHeld(sentence: "held")) == "held", "a link of a followed show is not said")
        let quiet: [SubscribeTap?] = [.setOut, .subscribed, .heldOnServer, nil, .failed(sentence: PodcastSubscriptions.accountChangedSentence)]
        #expect(quiet.allSatisfy { PodcastsView.newLinkFailure($0) == nil })
    }

    @Test("the page of the subscriptions blames the filter only when a filter matched nothing")
    func theFilterIsBlamedOnlyForItsOwn() {
        func says(_ computed: Bool, _ matched: Int, _ filter: PodcastFilterOption) -> Bool {
            PodcastSubscriptionsPage.saysNoMatch(computed: computed, matched: matched, filter: filter)
        }
        #expect(says(true, 0, .mitDownloads))
        #expect(says(true, 0, .mitUngespielten))
        #expect(!says(false, 0, .mitDownloads), "the page says it before it computed")
        #expect(!says(true, 0, .alle), "without a filter the filter is blamed")
        #expect(!says(true, 2, .mitDownloads), "the matching shows stand in folders")
    }

    @Test("the page of the subscriptions names the folders only when every show stands in one")
    func theFoldersAreNamed() {
        #expect(PodcastSubscriptionsPage.saysAllInFolders(computed: true, every: 3, loose: 0))
        #expect(!PodcastSubscriptionsPage.saysAllInFolders(computed: true, every: 3, loose: 1), "a show outside is hidden for another reason")
        #expect(!PodcastSubscriptionsPage.saysAllInFolders(computed: true, every: 0, loose: 0), "there is no show at all")
        #expect(!PodcastSubscriptionsPage.saysAllInFolders(computed: false, every: 3, loose: 0), "the page says it before it computed")
    }

    @Test("a feed whose fetch was cancelled with its page did not fail")
    func aLeftPageDidNotFail() {
        #expect(BrowsedFeedLoad.withoutShow(cancelled: true) == .loading)
        #expect(BrowsedFeedLoad.withoutShow(cancelled: false) == .failed)
    }

    @Test("a text-only episode offers nothing by swiping, any other everything")
    func aTextOnlyEpisodeOffersNothing() {
        let text = EpisodeRowOffer(isTextOnly: true)
        #expect(!text.queues && !text.marksAndLoads, "an episode without sound offers to be marked and loaded")
        let sound = EpisodeRowOffer(isTextOnly: false)
        #expect(sound.queues && sound.marksAndLoads)
    }

    @Test("a paused and a failed download of an episode are shown, a stored one as before")
    func everyDownloadPhaseHasItsSign() {
        func sign(_ phase: DownloadManager.DownloadPhase?, downloaded: Bool = false, shows: Bool = true) -> EpisodeDownloadSign {
            .of(downloaded: downloaded, showsDownloaded: shows, phase: phase)
        }
        #expect(sign(.paused(0.4)) == .ring(0.4, paused: true), "a paused download is not shown")
        #expect(sign(.failed("no room")) == .failed("no room"), "a failed download is not shown")
        #expect(sign(.downloading(0.2)) == .ring(0.2, paused: false))
        #expect(sign(nil) == .nothing)
        #expect(sign(nil, downloaded: true) == .downloaded)
        #expect(sign(nil, downloaded: true, shows: false) == .nothing)
    }

    @Test("an episode of Audiobookshelf opens from the listening history, one nobody holds does not", .ownStores)
    func theHistoryOpensWhatASourceHolds() {
        let held = "abspod:show:episode"
        var router = ItemRouter.empty
        router.item = { id in
            guard id == held else { return nil }
            let episode = PodcastEpisode(guid: held, title: "Episode", audioURL: "https://abs.example/e.mp3", pubDate: 1, duration: 60)
            return podcastLibraryItem(show: PodcastShow(id: "abspod:show", title: "Show", author: nil, artworkURL: nil, description: nil,
                                                        feedURL: "https://abs.example/f.xml", episodes: [episode]), episode: episode)
        }
        #expect(PodcastHistoryView.opens(held, router: router))
        #expect(!PodcastHistoryView.opens("abspod:show:gone", router: router))
    }
}
#endif
