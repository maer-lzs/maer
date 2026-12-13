// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A page of the music tab whose next page failed says so under what it
/// shows, with a way to try again, as the albums do; the failure is no
/// longer the page's sentence only while the page is empty.
struct MusicLoadMoreTests {
    @Test("the songs, a genre and the Jamendo shelf say a failed next page under what they show", .needsTheSources)
    @MainActor func aFailedNextPageIsSaid() throws {
        let pages = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicLibraryPages.swift")
        #expect(pages.contains("if errorText != nil && !songs.isEmpty { LoadFailedView(form: .line, sentence: \"Could not load more.\")"),
                "the songs page says nothing when its next page fails")
        #expect(pages.contains("if failure != nil && !(albums.isEmpty && songs.isEmpty) { LoadFailedView(form: .line, sentence: \"Could not load more.\")"),
                "a genre page says nothing when its next page fails")
        #expect(pages.contains("} else if !items.isEmpty && loadFailed { LoadFailedView(form: .line, sentence: \"Could not load more.\")"),
                "the Jamendo shelf drops its trigger without a word")
    }
}
#endif
