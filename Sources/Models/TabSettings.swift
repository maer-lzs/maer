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
// `init(defaults:)`, next to the shells, reads the same keys with the same defaults.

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
    /// The switch of the station catalog in the sources.
    var sourceOn = true
}
