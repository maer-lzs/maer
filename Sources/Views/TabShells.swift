// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

// One thin shell per tab: it holds the tab's settings as `@AppStorage` and
// hands them in as one value (`TabSettings.swift`). The shell draws again at
// every switch and at every change of one of its keys; that costs only this
// body. The tab behind it compares equal while its inputs are the same and
// stays as it is. The objects are handed on, not observed: the tab observes
// them itself.

struct HomeTab: View {
    let playerCoordinator: PlayerCoordinator
    var isActive: Bool = true
    let libraryViewModel: LibraryViewModel
    @AppStorage(ColourPreview.colourfulStartKey) private var colourfulStart = false
    @AppStorage(AppStorageKeys.homeRecommendations) private var recommendationsEnabled = true
    @AppStorage(AppStorageKeys.rowHomeDiscoverMusicVisible) private var discoverMusicRowVisible = true
    @AppStorage(AppStorageKeys.rowHomeDiscoverBooksVisible) private var discoverBooksRowVisible = true
    @AppStorage(AppStorageKeys.rowHomeRediscoverVisible) private var rediscoverRowVisible = true
    @AppStorage(AppStorageKeys.rowHomeRecentlyAddedVisible) private var recentlyAddedRowVisible = true

    var body: some View {
        HomeView(playerCoordinator: playerCoordinator, isActive: isActive, libraryViewModel: libraryViewModel,
                 settings: HomeTabSettings(colourfulStart: colourfulStart,
                                           recommendationsEnabled: recommendationsEnabled,
                                           discoverMusicRowVisible: discoverMusicRowVisible,
                                           discoverBooksRowVisible: discoverBooksRowVisible,
                                           rediscoverRowVisible: rediscoverRowVisible,
                                           recentlyAddedRowVisible: recentlyAddedRowVisible))
    }
}

struct PodcastsTab: View {
    let playerCoordinator: PlayerCoordinator
    var isActive: Bool = true
    var absSignedIn: Bool = false
    @AppStorage(AppStorageKeys.rowPodcastsRadioPlaysVisible) private var radioPlaysRowVisible = true
    @AppStorage(AppStorageKeys.rowPodcastsRecommendedVisible) private var recommendedRowVisible = true
    @AppStorage(AppStorageKeys.podcastsPinchflatInSubscriptions) private var pinchflatFolded = false
    @AppStorage(AppStorageKeys.podcastsPremiumInSubscriptions) private var premiumFolded = false
    @AppStorage(AppStorageKeys.podcastSortOption) private var subscriptionSort = PodcastSortOption.zuletztAktualisiert
    /// Set once on this device after its podcast playlists became folders;
    /// the notice clears it, so it stays with its binding here.
    @AppStorage(AppStorageKeys.podcastFoldersNoticePending) private var foldersNoticePending = false

    var body: some View {
        PodcastsView(playerCoordinator: playerCoordinator, isActive: isActive, absSignedIn: absSignedIn,
                     settings: PodcastsTabSettings(radioPlaysRowVisible: radioPlaysRowVisible,
                                                   recommendedRowVisible: recommendedRowVisible,
                                                   pinchflatFolded: pinchflatFolded,
                                                   premiumFolded: premiumFolded,
                                                   subscriptionSort: subscriptionSort))
            // Once on this device, after its podcast playlists became folders.
            .alert("Podcast playlists are now folders", isPresented: $foldersNoticePending) {
                Button("OK") {}
            } message: {
                Text("Each folder holds the shows of a playlist. Episodes you had not heard yet are in Up Next.")
            }
    }
}

struct MusicTab: View {
    let playerCoordinator: PlayerCoordinator
    var isActive: Bool = true
    @AppStorage(AppStorageKeys.musicSortOption) private var musicSort = MusicSortOption.nameAZ
    @AppStorage(AppStorageKeys.jamendoRowVisible) private var jamendoRowIsVisible = true

    var body: some View {
        MusicView(playerCoordinator: playerCoordinator, isActive: isActive,
                  settings: MusicTabSettings(musicSort: musicSort, jamendoRowIsVisible: jamendoRowIsVisible))
    }
}

struct RadioTab: View {
    let playerCoordinator: PlayerCoordinator
    var isActive: Bool = true
    @AppStorage(AppStorageKeys.rowRadioCatalogVisible) private var catalogRowVisible = true

    var body: some View {
        RadioView(playerCoordinator: playerCoordinator, isActive: isActive,
                  settings: RadioTabSettings(catalogRowVisible: catalogRowVisible))
    }
}
