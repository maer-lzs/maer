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
    @AppStorage(AppStorageKeys.radioEnabled) private var sourceOn = true

    var body: some View {
        RadioView(playerCoordinator: playerCoordinator, isActive: isActive,
                  settings: RadioTabSettings(catalogRowVisible: catalogRowVisible, sourceOn: sourceOn))
    }
}

// The readers of the same keys with the same defaults, for the witnesses. They
// live in extensions so the memberwise initialisers stay for the shells.

private nonisolated extension UserDefaults {
    func flag(_ key: String, else fallback: Bool) -> Bool {
        object(forKey: key) as? Bool ?? fallback
    }
}

nonisolated extension HomeTabSettings {
    init(defaults: UserDefaults) {
        self.init(colourfulStart: defaults.flag(ColourPreview.colourfulStartKey, else: false),
                  recommendationsEnabled: defaults.flag(AppStorageKeys.homeRecommendations, else: true),
                  discoverMusicRowVisible: defaults.flag(AppStorageKeys.rowHomeDiscoverMusicVisible, else: true),
                  discoverBooksRowVisible: defaults.flag(AppStorageKeys.rowHomeDiscoverBooksVisible, else: true),
                  rediscoverRowVisible: defaults.flag(AppStorageKeys.rowHomeRediscoverVisible, else: true),
                  recentlyAddedRowVisible: defaults.flag(AppStorageKeys.rowHomeRecentlyAddedVisible, else: true))
    }
}

nonisolated extension PodcastsTabSettings {
    init(defaults: UserDefaults) {
        self.init(radioPlaysRowVisible: defaults.flag(AppStorageKeys.rowPodcastsRadioPlaysVisible, else: true),
                  recommendedRowVisible: defaults.flag(AppStorageKeys.rowPodcastsRecommendedVisible, else: true),
                  pinchflatFolded: defaults.flag(AppStorageKeys.podcastsPinchflatInSubscriptions, else: false),
                  premiumFolded: defaults.flag(AppStorageKeys.podcastsPremiumInSubscriptions, else: false),
                  subscriptionSort: defaults.string(forKey: AppStorageKeys.podcastSortOption)
                    .flatMap(PodcastSortOption.init(rawValue:)) ?? .zuletztAktualisiert)
    }
}

nonisolated extension MusicTabSettings {
    init(defaults: UserDefaults) {
        self.init(musicSort: defaults.string(forKey: AppStorageKeys.musicSortOption)
                    .flatMap(MusicSortOption.init(rawValue:)) ?? .nameAZ,
                  jamendoRowIsVisible: defaults.flag(AppStorageKeys.jamendoRowVisible, else: true))
    }
}

nonisolated extension RadioTabSettings {
    init(defaults: UserDefaults) {
        self.init(catalogRowVisible: defaults.flag(AppStorageKeys.rowRadioCatalogVisible, else: true),
                  sourceOn: defaults.flag(AppStorageKeys.radioEnabled, else: true))
    }
}
