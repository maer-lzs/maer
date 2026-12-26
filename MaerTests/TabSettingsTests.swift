// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The settings of the four tabs come in as one value per tab, read by a
/// thin shell that holds them as `@AppStorage`, the second cause of the
/// redrawn tabs: a tab with `@AppStorage` of its own drew again at every switch.
struct TabSettingsTests {
    /// One setting: its key, the value without an entry, the other value
    /// as stored, and how each tab's value reads it.
    struct Setting: CustomTestStringConvertible, Sendable {
        let tab: String
        let name: String
        let key: String
        let stored: @Sendable (UserDefaults) -> Void
        let read: @Sendable (UserDefaults) -> String
        let unset: String
        let changed: String
        var testDescription: String { "\(tab).\(name)" }
    }

    nonisolated static func bool(_ tab: String, _ name: String, _ key: String, unset: Bool,
                     _ read: @escaping @Sendable (UserDefaults) -> Bool) -> Setting {
        Setting(tab: tab, name: name, key: key, stored: { $0.set(!unset, forKey: key) },
                read: { "\(read($0))" }, unset: "\(unset)", changed: "\(!unset)")
    }

    nonisolated static let all: [Setting] = [
        bool("home", "colourfulStart", "colourPreviewColourfulStart", unset: false) { HomeTabSettings(defaults: $0).colourfulStart },
        bool("home", "recommendationsEnabled", "homeRecommendations", unset: true) { HomeTabSettings(defaults: $0).recommendationsEnabled },
        bool("home", "discoverMusicRowVisible", "rowHomeDiscoverMusicVisible", unset: true) { HomeTabSettings(defaults: $0).discoverMusicRowVisible },
        bool("home", "discoverBooksRowVisible", "rowHomeDiscoverBooksVisible", unset: true) { HomeTabSettings(defaults: $0).discoverBooksRowVisible },
        bool("home", "rediscoverRowVisible", "rowHomeRediscoverVisible", unset: true) { HomeTabSettings(defaults: $0).rediscoverRowVisible },
        bool("home", "recentlyAddedRowVisible", "rowHomeRecentlyAddedVisible", unset: true) { HomeTabSettings(defaults: $0).recentlyAddedRowVisible },
        bool("podcasts", "radioPlaysRowVisible", "rowPodcastsRadioPlaysVisible", unset: true) { PodcastsTabSettings(defaults: $0).radioPlaysRowVisible },
        bool("podcasts", "recommendedRowVisible", "rowPodcastsRecommendedVisible", unset: true) { PodcastsTabSettings(defaults: $0).recommendedRowVisible },
        bool("podcasts", "pinchflatFolded", "podcastsPinchflatInSubscriptions", unset: false) { PodcastsTabSettings(defaults: $0).pinchflatFolded },
        bool("podcasts", "premiumFolded", "podcastsPremiumInSubscriptions", unset: false) { PodcastsTabSettings(defaults: $0).premiumFolded },
        Setting(tab: "podcasts", name: "subscriptionSort", key: "podcastSortOption",
                stored: { $0.set(PodcastSortOption.nameAZ.rawValue, forKey: "podcastSortOption") },
                read: { PodcastsTabSettings(defaults: $0).subscriptionSort.rawValue },
                unset: PodcastSortOption.zuletztAktualisiert.rawValue, changed: PodcastSortOption.nameAZ.rawValue),
        Setting(tab: "music", name: "musicSort", key: "musicSortOption",
                stored: { $0.set(MusicSortOption.neu.rawValue, forKey: "musicSortOption") },
                read: { MusicTabSettings(defaults: $0).musicSort.rawValue },
                unset: MusicSortOption.nameAZ.rawValue, changed: MusicSortOption.neu.rawValue),
        bool("music", "jamendoRowIsVisible", "jamendoRowVisible", unset: true) { MusicTabSettings(defaults: $0).jamendoRowIsVisible },
        bool("radio", "catalogRowVisible", "rowRadioCatalogVisible", unset: true) { RadioTabSettings(defaults: $0).catalogRowVisible },
        bool("radio", "sourceOn", "radioEnabled", unset: true) { RadioTabSettings(defaults: $0).sourceOn },
    ]

    @Test("a changed setting changes its tab's value, so the tab draws it; without an entry the old default holds",
          arguments: Self.all)
    func aChangedSettingReachesItsTab(_ setting: Setting) throws {
        let suite = "tab-settings-\(setting.testDescription)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        #expect(setting.read(defaults) == setting.unset, "without an entry the tab shows another default than before")
        setting.stored(defaults)
        #expect(setting.read(defaults) == setting.changed, "the changed setting does not reach the tab's value")
    }

    @Test("the keys of the list are the app's keys") @MainActor
    func theKeysAreTheAppsKeys() {
        let app = [ColourPreview.colourfulStartKey, AppStorageKeys.homeRecommendations, AppStorageKeys.rowHomeDiscoverMusicVisible,
                   AppStorageKeys.rowHomeDiscoverBooksVisible, AppStorageKeys.rowHomeRediscoverVisible,
                   AppStorageKeys.rowHomeRecentlyAddedVisible, AppStorageKeys.rowPodcastsRadioPlaysVisible,
                   AppStorageKeys.rowPodcastsRecommendedVisible, AppStorageKeys.podcastsPinchflatInSubscriptions,
                   AppStorageKeys.podcastsPremiumInSubscriptions, AppStorageKeys.podcastSortOption,
                   AppStorageKeys.musicSortOption, AppStorageKeys.jamendoRowVisible, AppStorageKeys.rowRadioCatalogVisible,
                   AppStorageKeys.radioEnabled]
        #expect(Self.all.map(\.key) == app)
    }

    @Test("the list holds every setting the shells keep, each once")
    func theListIsComplete() {
        #expect(Self.all.count == 15)
        #expect(Set(Self.all.map(\.key)).count == Self.all.count)
    }

    @Test("two values with the same settings are equal, one changed setting makes them unequal")
    func valuesCompareBySettings() {
        #expect(HomeTabSettings() == HomeTabSettings())
        var home = HomeTabSettings()
        home.rediscoverRowVisible = false
        #expect(home != HomeTabSettings())
        var music = MusicTabSettings()
        music.musicSort = .neu
        #expect(music != MusicTabSettings())
    }

    // MARK: - Fence

    /// The declaration of a type from `struct <name>` to its closing brace
    /// at the start of a line.
    static func type(_ name: String, in text: String) -> String {
        guard let begin = text.range(of: "struct \(name): View {") else { return "" }
        let rest = text[begin.lowerBound...]
        guard let end = rest.range(of: "\n}\n") else { return String(rest) }
        return String(rest[..<end.upperBound])
    }

}
#endif
