// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A media-type pill can only be the complete entry point of its type if it
/// can NAME its sources. And it must name them exactly as the register does,
/// so one account under two types is recognisably the SAME account.
struct MediaTypeSourcesTests {

    @Test("every area names its sources, none is empty")
    func everyAreaNamesItsSources() {
        for area in SourceMapArea.allCases {
            #expect(!MediaTypeSources.all(for: area).isEmpty,
                    "\(area.rawValue) nennt keine Quelle — die Pille kann den Typ nicht beantworten")
        }
    }

    @Test("ONE account, ONE name, ONE symbol, under every type")
    func oneAccountLooksTheSameEverywhere() {
        // The whole point of point 1: ABS under Audiobooks and under Podcasts
        // must be recognisable as the same account, not as two copies.
        let underBooks = MediaTypeSources.all(for: .audiobooks).first { $0.id == "abs" }
        let underPodcasts = MediaTypeSources.all(for: .podcasts).first { $0.id == "abs" }
        #expect(underBooks != nil)
        #expect(underBooks == underPodcasts,
                "dasselbe Konto sieht unter zwei Typen verschieden aus")
        #expect(MediaTypeSources.areas(servedBy: "abs") == [.audiobooks, .podcasts])
    }

    @Test("accountless sources fit in and come last")
    func accountLessSourcesComeLast() {
        // Point 3: catalogues and Radio Browser belong in their type's pill.
        // And they never need attention, so they do not lead the list.
        for area in SourceMapArea.allCases {
            let sources = MediaTypeSources.all(for: area)
            let firstFree = sources.firstIndex { !$0.needsAccount }
            let lastAccount = sources.lastIndex { $0.needsAccount }
            if let firstFree, let lastAccount {
                #expect(firstFree > lastAccount,
                        "\(area.rawValue): eine kontolose Quelle steht vor einer Konto-Quelle")
            }
        }
        #expect(MediaTypeSources.all(for: .radio).allSatisfy { !$0.needsAccount })
        #expect(MediaTypeSources.all(for: .freeCatalogs).allSatisfy { !$0.needsAccount })
    }

    @Test("identifiers are unique and addressable independent of language")
    func identifiersAreUniqueAndStable() {
        for area in SourceMapArea.allCases {
            let ids = MediaTypeSources.all(for: area).map(\.id)
            #expect(Set(ids).count == ids.count, "\(area.rawValue) hat doppelte Kennungen")
        }
        #expect(MediaTypeSources.all(for: .podcasts).first?.accessibilityId == "media-source-abs")
    }
}
#endif

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The switch that forgot itself: "subscribe on server" decided whether a new
/// subscription is created ON the Audiobookshelf server, and it was `@State`.
/// Switching it off lasted until the page closed. The next visit had server
/// subscriptions again, silently.
struct PodcastSubscribeToServerTests {

    @Test("on without an entry; switched off it stays off for the next visit and after a restart", .ownStores)
    func offStaysOff() throws {
        let own = try #require(OwnStores.current)
        let key = AppStorageKeys.podcastSubscribeToServer
        #expect(AppStorageKeys.boolValue(key), "without an entry a subscription goes to the server")
        for choice in [false, true] {
            AppStorageKeys.set(choice, for: key)
            #expect(AppStorageKeys.boolValue(key) == choice)
            #expect(AppStorageKeys.boolValue(key, in: own.reopened) == choice, "the choice is gone after a restart")
        }
    }
}
#endif
