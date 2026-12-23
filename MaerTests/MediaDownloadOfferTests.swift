// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// „Darf hier ueberhaupt geladen werden?" had no place, and the whole
/// tree asked „liegt es schon hier?" instead. In the normal case the two read
/// the same, and differently in exactly the cases that matter.
///
/// The trigger was a regression of mine: the delete gate learned to ask
/// whether WE fetched something, and so an imported local audiobook
/// no longer offered „Download loeschen" (correct) but „Save for Offline"
/// (wrong, and with the library provider for a file it does not
/// know). A dead offer traded for a pointless one.
struct MediaDownloadOfferTests {
    @Test("Only a source that CAN download gets the offer")
    func onlyADownloadableSourceIsOffered() {
        #expect(MediaDownloadOffer.isPossible([.downloadable]))
        #expect(MediaDownloadOffer.isPossible([.progressSync, .downloadable, .bookmarks]))
        // Imported local files: they are there, cannot be downloaded.
        #expect(!MediaDownloadOffer.isPossible([.alwaysLocal]))
        // Free catalogs and radio carry none at all.
        #expect(!MediaDownloadOffer.isPossible([]))
        #expect(!MediaDownloadOffer.isPossible([.remoteSearch]))
    }

    /// The providers themselves, so that the truth table above does not hang on
    /// invented sets: what the tree really carries.
    @MainActor
    @Test("The real providers answer as expected")
    func therealProvidersAnswerAsExpected() {
        #expect(!MediaDownloadOffer.isPossible(LocalProvider.shared.capabilities),
                "eine importierte Datei darf kein Download-Angebot bekommen")
        // The catalog downloads title by title; its rights answer per title
        // (`CatalogOfflineTests`).
        #expect(MediaDownloadOffer.isPossible(FreeCatalogProvider.shared.capabilities))
        #expect(!MediaDownloadOffer.isPossible(FreeCatalogProvider.shared.capabilities,
                                               mayKeep: FreeCatalogProvider.shared.mayKeep(itemId: "jam:1")))
        #expect(!MediaDownloadOffer.isPossible(RadioProvider.shared.capabilities))
        #expect(MediaDownloadOffer.isPossible(RSSProvider.shared.capabilities))
        #expect(MediaDownloadOffer.isPossible(SubsonicProvider.shared.capabilities))
        #expect(MediaDownloadOffer.isPossible(JellyfinProvider.shared.capabilities))
    }
}
#endif
