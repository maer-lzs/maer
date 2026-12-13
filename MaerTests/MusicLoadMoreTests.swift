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

    /// The old records ask only for the shelves still missing: a shelf that
    /// failed or that a cancel cut off comes at the next visit, and a failed
    /// shelf beside loaded ones is said with a way to try again.
    @Test("the old records load the missing shelves and say a failed one beside loaded ones", .needsTheSources)
    @MainActor func theOldRecordsLoadWhatIsMissing() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/Music/ArchiveMusicPages.swift")
        #expect(!page.contains("guard rows.isEmpty else { return }"), "one loaded shelf keeps the rest from ever loading")
        #expect(page.contains(".filter { rows[$0.key] == nil }"), "the shelves still missing are not asked again")
        #expect(page.contains("if loadFailed && !rows.values.allSatisfy(\\.isEmpty) { LoadFailedView(form: .line, sentence: \"Could not load more.\")"),
                "a failed shelf beside loaded ones says nothing")
    }
}
#endif
