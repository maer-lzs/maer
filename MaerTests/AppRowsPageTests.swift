// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The rows page: every switchable row says what it draws from or shows,
/// one class carries one name, the second lines stand beside the switch,
/// and the logo diagnosis is no control for the person.
struct AppRowsPageTests {
    @Test("every switchable row has a subline")
    func everySwitchableRowHasASecondLine() {
        for configured in [false, true] {
            let without = AppRows.all.filter {
                $0.toggleable && (AppRows.subline($0, podcastIndexConfigured: configured) ?? "").isEmpty
            }.map(\.key)
            #expect(without.isEmpty, "rows without a second line: \(without)")
        }
    }

    @Test("the catalog of audiobooks and radio plays has the same name on Start and in the tab")
    func theCatalogCarriesOneName() throws {
        let home = try #require(AppRows.row(key: "home.discoverBooks"))
        let books = try #require(AppRows.row(key: "books.catalog"))
        #expect(home.title.hasSuffix(books.title), "\(home.title) and \(books.title) name one class twice")
    }

    @Test("the sublines sit in the label of the switch, in a gray", .needsTheSources)
    func theSecondLinesStandBesideTheSwitch() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/RowsSettingsView.swift"), encoding: .utf8))
        // The switch, then its label with the lines, then the modifier on
        // the switch: the lines are inside the switch's label.
        let toggle = try #require(code.range(of: "AppSwitch(isOn: Binding("), "the switch moved")
        let lines = try #require(code.range(of: "lines", range: toggle.upperBound..<code.endIndex))
        let identifier = try #require(code.range(of: ".accessibilityIdentifier(\"row-toggle-"))
        #expect(lines.upperBound <= identifier.lowerBound, "the second lines left the switch's label")
        #expect(!code.contains(".tertiary"), "a second line in the grey that measured 1.7 to 1")
    }

    @Test("one switch, one value: no key switches two rows")
    func oneSwitchOneValue() {
        let keys = AppRows.all.compactMap(\.storageKey)
        let shared = Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        #expect(shared.isEmpty, "one key switches several rows: \(shared)")
        #expect(AppRows.row(key: "home.rediscover")?.storageKey == AppStorageKeys.rowHomeRediscoverVisible,
                "Rediscover hangs on another row's switch")
    }

    @Test("a new row key starts once with the old choice")
    func aNewRowKeyStartsFromTheOldChoice() throws {
        let suite = "rows-carry-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: AppStorageKeys.freeAudiobooksEnabled)
        AppRows.carryOldChoices(defaults: defaults)
        #expect(defaults.object(forKey: AppStorageKeys.rowHomeDiscoverBooksVisible) as? Bool == false, "the old off was lost")
        #expect(defaults.object(forKey: AppStorageKeys.rowHomeRediscoverVisible) == nil, "a key whose old one was never set stays unset")
        defaults.set(true, forKey: AppStorageKeys.rowHomeDiscoverBooksVisible)
        AppRows.carryOldChoices(defaults: defaults)
        #expect(defaults.object(forKey: AppStorageKeys.rowHomeDiscoverBooksVisible) as? Bool == true, "a set key was overwritten")
    }

    @Test("the classical half of Start follows its own row and the archive, not the music tab's old records")
    func theClassicalHalfFollowsItsRow() throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let row = try #require(AppRows.row(key: "home.discoverMusic")?.storageKey)
        #expect(AppStorageKeys.freeClassicalActive(in: own.defaults))
        own.defaults.set(false, forKey: AppStorageKeys.shellacRowsEnabled)
        #expect(AppStorageKeys.freeClassicalActive(in: own.defaults), "it hangs on the music tab's old records")
        own.defaults.set(false, forKey: row)
        #expect(!AppStorageKeys.freeClassicalActive(in: own.defaults), "it stands past its own row")
        own.defaults.set(true, forKey: row)
        own.defaults.set(false, forKey: ExternalSources.internetArchive.storageKey)
        #expect(!AppStorageKeys.freeClassicalActive(in: own.defaults), "it asks a source that is off")
    }

    @Test("both Recommended name every source that their stock can ask")
    func bothRecommendedRowsNameEveryDirectory() throws {
        for key in ["home.recommendations", "podcasts.recommended"] {
            let row = try #require(AppRows.row(key: key))
            #expect(Set(row.sourceKeys) == ["appleCatalog", "podcastIndex"], "\(key) declares \(row.sourceKeys)")
        }
        let row = try #require(AppRows.row(key: "podcasts.recommended"))
        // Without a key PodcastIndex is never asked, so the lines leave it out.
        let without = try #require(AppRows.subline(row, podcastIndexConfigured: false))
        let with = try #require(AppRows.subline(row, podcastIndexConfigured: true))
        #expect(without.contains("Apple Podcasts") && !without.contains("Podcast Index"), "\(without)")
        #expect(with.contains("Apple Podcasts") && with.contains("Podcast Index"), "\(with)")
        #expect(AppRows.unsourcedTitles(row, podcastIndexConfigured: false, isAllowed: { $0 == "podcastIndex" })
                == ["Apple Podcasts"], "a source without a key carried the row")
        #expect(AppRows.unsourcedTitles(row, podcastIndexConfigured: true, isAllowed: { $0 == "podcastIndex" }) == nil)
    }

    @Test("the switch of the catalog row holds the tab's offer in both forms; only the one row hides with its last source")
    func theEmbeddedCatalogFollowsTheRowSwitch() {
        for form in [TabBrowse.Form.row, .sections] {
            #expect(TabBrowse.showsBooksOffer(form, rowVisible: true, anySourceActive: true))
            #expect(!TabBrowse.showsBooksOffer(form, rowVisible: false, anySourceActive: true), "\(form) stands past the row switch")
        }
        #expect(!TabBrowse.showsBooksOffer(.row, rowVisible: true, anySourceActive: false))
        #expect(TabBrowse.showsBooksOffer(.sections, rowVisible: true, anySourceActive: false))
    }

    @Test("the chart row has its own source and its own switch, hidden it does not ask")
    func theChartRowStandsUnderItsOwnSwitch() throws {
        let row = try #require(AppRows.row(key: "books.charts"))
        #expect(row.sourceKeys == ["appleCatalog"])
        #expect(row.storageKey == AppStorageKeys.rowBooksChartsVisible)
        let catalog = try #require(AppRows.row(key: "books.catalog"))
        #expect(!catalog.sourceKeys.contains("appleCatalog"), "the catalog row counts as carried by Apple alone")
        #expect(ChartsLoad.stands(appleActive: true, rowVisible: true))
        #expect(!ChartsLoad.stands(appleActive: false, rowVisible: true), "the row asks a catalog that is off")
        #expect(!ChartsLoad.stands(appleActive: true, rowVisible: false), "a hidden row is drawn and asks")
        // The load hangs on both, so a row shown again loads its charts.
        #expect(ChartsLoad(chip: "de", visible: true) != ChartsLoad(chip: "de", visible: false))
        #expect(ChartsLoad(chip: "de", visible: true) != ChartsLoad(chip: "en", visible: true))
    }
}
#endif
