// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

// The settings each tab reads, as one value per tab. A thin shell around the
// tab (`TabShells.swift`) holds them as `@AppStorage` and hands this value in:
// a view with `@AppStorage` compares unequal whenever its parent makes it
// anew, and the library makes every tab anew at every switch, so every tab
// drew again (counted on the simulator: Start once per switch between two
// other tabs, none without its `@AppStorage`). The value compares equal while
// nothing changed; a changed setting makes it unequal, so the tab draws it.
// `init(defaults:)` reads the same keys with the same defaults as the shell.

nonisolated struct HomeTabSettings: Equatable {
    var colourfulStart = false
    var recommendationsEnabled = true
    var discoverMusicRowVisible = true
    var discoverBooksRowVisible = true
    var rediscoverRowVisible = true
    var recentlyAddedRowVisible = true
}

nonisolated struct PodcastsTabSettings: Equatable {
    var radioPlaysRowVisible = true
    var recommendedRowVisible = true
    var pinchflatFolded = false
    var premiumFolded = false
    var subscriptionSort = PodcastSortOption.zuletztAktualisiert
}

nonisolated struct MusicTabSettings: Equatable {
    var musicSort = MusicSortOption.nameAZ
    var jamendoRowIsVisible = true
}

nonisolated struct RadioTabSettings: Equatable {
    var catalogRowVisible = true
}

// The readers live in extensions so the memberwise initialisers stay for the shells.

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
        self.init(catalogRowVisible: defaults.flag(AppStorageKeys.rowRadioCatalogVisible, else: true))
    }
}
