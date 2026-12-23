// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Values for all shows: who follows, who has an own
/// setting, what a change affects and what it costs.
@MainActor
struct PodcastGeneralRuleTests {
    static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("without an own value the show follows, and a value equal to the general one is no own setting")
    func whoFollows() {
        #expect(PodcastGeneralRule.effective(stored: nil, general: "latest") == "latest")
        #expect(PodcastGeneralRule.effective(stored: "off", general: "latest") == "off")
        #expect(PodcastGeneralRule.own(stored: ["a": "latest", "b": "all", "c": "off"], general: "all") == ["a", "c"])
    }

    @Test("„Alle ueberschreiben“ takes every own setting, „Nur ohne eigene“ takes only the copies of the old value")
    func whatAChangeClears() {
        let stored = ["a": "latest", "b": "all"]
        #expect(PodcastGeneralRule.cleared(stored: stored, old: "all", answer: .overwriteAll) == ["a", "b"])
        #expect(PodcastGeneralRule.cleared(stored: stored, old: "all", answer: .keepOwn) == ["b"],
                "a keeps its own; b stored the old value and follows the new one")
    }

    @Test("The question names the shows with an own setting and the new value")
    func theQuestionNamesTheShows() {
        let show = PodcastShow(id: "rss:own", title: "Eigene", author: nil, artworkURL: nil,
                               description: nil, feedURL: "https://example.org/own.xml", episodes: [])
        let asked = PodcastGeneralSettings.Question(field: .newEpisodes, new: "off", own: [show])
        #expect(asked.message.contains("Eigene"), "the shows with their own setting are named")
        #expect(asked.message.contains(PodcastGeneralField.newEpisodes.label("off")), "\(asked.message)")
    }

    @Test("A user without a change notices nothing: without a general value the old defaults apply", .ownStores)
    func nothingChangesWithoutAChoice() {
        let showId = "rss:unchosen"
        #expect(AppStorageKeys.podcastInboxModeValue(showId) == "all")
        #expect(!PodcastAutoDownload.isEnabled(showId))
        #expect(UpNextAutoChoice.placement(showId) == .off, "new episodes go nowhere until the person chooses")
        #expect(PodcastGeneralField.allCases.map(\.general) == ["all", "off", "off", "newest", "3", "60"])
        #expect(PodcastGeneralField.allCases.allSatisfy { $0.stored(showId) == nil }, "nothing was written")
    }

    @Test("a value chosen for all shows holds for a show without its own, and stands under no show", .ownStores)
    func nothingChangesOverALeftoverGeneralValue() {
        let chosen: [(PodcastGeneralField, String)] = [(.newEpisodes, "off"), (.upNext, "top"), (.autoDownload, "on"),
                                                       (.direction, "inOrder"), (.keepDownloaded, "5"), (.playedTail, "120")]
        #expect(chosen.map(\.0) == PodcastGeneralField.allCases)
        for (field, value) in chosen {
            #expect(field.choices.contains(value), "\(field) offers no \(value)")
            field.setGeneral(value)
            #expect(field.general == value, "\(field)")
            #expect(field.stored("rss:follows") == nil, "\(field)")
        }
        #expect(AppStorageKeys.podcastInboxModeValue("rss:follows") == "off")
        #expect(PodcastAutoDownload.isEnabled("rss:follows") && PodcastAutoDownload.keep("rss:follows") == 5)
        #expect(UpNextAutoChoice.placement("rss:follows") == .top)
    }

    @Test("New episodes and the direction travel, on/off and count of the automation stay on the device", .ownStores)
    func whatTravels() {
        // What the setters of the app write, asked of the catalog that
        // decides what travels.
        let show = "rss:own"
        PodcastAutoDownload.setGeneralEnabled(true)
        PodcastAutoDownload.setGeneralDirection(.inOrder)
        PodcastAutoDownload.setGeneralKeep(5)
        PodcastAutoDownload.setEnabled(show, false)
        PodcastAutoDownload.setEnabled(show, true)
        PodcastAutoDownload.setDirection(show, .newest)
        PodcastAutoDownload.setKeep(show, 1)
        AppStorageKeys.setPodcastInboxModeGeneral("off")
        let written = (AppStorageKeys.store.persistentDomain(forName: OwnStores.current?.suite ?? "") ?? [:]).keys
            .filter { $0.hasPrefix("podcast") }.sorted()
        let travels = written.filter { key in
            UserChoiceCatalog.travelingScalars.contains(key) || UserChoiceCatalog.travelingPrefixes.contains { key.hasPrefix($0) }
        }
        #expect(travels == ["podcastAutoDownloadDirection.\(show)", "podcastAutoDownloadDirectionAll", AppStorageKeys.podcastInboxModeAll].sorted())
        let stays = written.filter { key in
            UserChoiceCatalog.statics[key] == .device || UserChoiceCatalog.prefixes.contains { $0.value == .device && key.hasPrefix($0.key) }
        }
        #expect(stays == ["podcastAutoDownload.\(show)", "podcastAutoDownloadKeep.\(show)", "podcastAutoDownloadKeepAll",
                          "podcastAutoDownloadOnAll", "podcastAutoDownloadSince.\(show)", "podcastAutoDownloadSinceAll"].sorted())
        #expect(UserChoiceCatalog.statics[AppStorageKeys.podcastInboxModeAll] == .travels)
        #expect(UserChoiceCatalog.travelingScalars.contains(AppStorageKeys.podcastInboxModeAll))
        #expect(UserChoiceCatalog.statics["podcastAutoDownloadDirectionAll"] == .travels)
        #expect(UserChoiceCatalog.travelingScalars.contains("podcastAutoDownloadDirectionAll"))
        #expect(UserChoiceCatalog.prefixes["podcastAutoDownloadDirection."] == .travels)
        #expect(UserChoiceCatalog.travelingPrefixes.contains("podcastAutoDownloadDirection."))
        // The value of the builds before is read, never written.
        #expect(UserChoiceCatalog.statics["podcastAutoDownloadModeAll"] == .device)
        #expect(UserChoiceCatalog.prefixes["podcastAutoDownloadMode."] == .device)
        AppStorageKeys.set("inOrder", for: "podcastAutoDownloadMode.rss:before")
        #expect(PodcastAutoDownload.storedDirection("rss:before") == .inOrder)
    }

    /// A field missing in the sheet would leave a show with its own value
    /// and no way back. When a title counts as played is the value of the
    /// audiobooks too; no show has its own.
    @Test("the sheet of a show offers every value for all shows but the one the audiobooks share, each once")
    func theSheetOffersEveryValue() {
        let offered = PodcastShowSettingsSheet.arrivals + PodcastShowSettingsSheet.downloads
        #expect(offered == PodcastGeneralField.allCases.filter { $0 != .playedTail })
    }
}
#endif
