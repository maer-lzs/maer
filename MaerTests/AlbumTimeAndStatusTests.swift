// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The points of two reviews: the row and the mark of an album read one time,
/// the sheet of a show offers only a speed the player takes, the short form of
/// a failed download is for a status of the transfer, and the start by hand
/// has one place.
struct AlbumTimeAndStatusTests {
    private let t = 1_800_000_000.0

    @Test("an album removed and heard here again comes back, though the server still names an older listen")
    func theRowReadsTheNewestListen() {
        let server = ["a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: t * 1000)]
        let mark = RecentlyPlayedRow.albumMomentMs(server: server["a"], position: [10, (t + 60) * 1000], album: nil)
        #expect(mark == (t + 60) * 1000, "the precondition: the mark is the newer listen of this device")
        let hidden = ["a": mark / 1000]
        let times = RecentlyPlayedRow.albumMoments(["a"], server: server, positions: ["a": [20, (t + 120) * 1000]])
        #expect(times["a"] == t + 120, "the row takes the server's older time")
        #expect(RecentlyPlayedRow.shelfAlbums(["a"], times: times, hidden: hidden) == ["a"], "the album stays out")
    }

    @Test("the row's time of an album is the newest of the server's and this device's")
    func theRowTakesTheNewest() {
        let server = ["a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: (t + 90) * 1000),
                      "b": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: t * 1000)]
        let positions: [String: [Double]] = ["a": [1, (t + 30) * 1000], "b": [1, (t + 30) * 1000]]
        let times = RecentlyPlayedRow.albumMoments(["a", "b"], server: server, positions: positions)
        #expect(times["a"] == t + 90)
        #expect(times["b"] == t + 30)
    }

    @Test("the sheet of a show adds a saved speed only when the player may take it")
    func theSheetAddsOnlyAKeptSpeed() {
        let rates: [Float] = [0.8, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
        #expect(PodcastShowSettingsSheet.shownRates(rates, saved: 0) == rates)
        #expect(PodcastShowSettingsSheet.shownRates(rates, saved: 50) == rates)
        #expect(PodcastShowSettingsSheet.shownRates(rates, saved: 1.2) == [0.8, 1.0, 1.1, 1.2, 1.25, 1.5, 1.75, 2.0])
    }

    @Test("the picker shows the speed the player plays for a broken saved one; a speed in range and none stay")
    func thePickerShowsTheKeptSpeed() {
        #expect(PodcastShowSettingsSheet.shownSelection(0) == 1.0, "0 plays at 1.0")
        #expect(PodcastShowSettingsSheet.shownSelection(50) == 2.0, "50 plays at 2.0")
        #expect(PodcastShowSettingsSheet.shownSelection(1.2) == 1.2)
        #expect(PodcastShowSettingsSheet.shownSelection(nil) == nil, "no own speed: the default")
    }

    /// Opening the sheet writes nothing: the stored value stays, and only
    /// the picker shows the kept one, so no change fires.
    @Test("the picker shows the kept speed and leaves the stored one as it is; only a pick writes")
    func openingWritesNothing() {
        var stored: Float? = 50
        var writes = 0
        let selection = PodcastShowSettingsSheet.selection(of: Binding(get: { stored }, set: { stored = $0; writes += 1 }))
        #expect(selection.wrappedValue == 2.0, "the picker has no step chosen for a speed out of the range")
        #expect(stored == 50 && writes == 0, "showing the speed wrote it")
        selection.wrappedValue = 1.5
        #expect(stored == 1.5 && writes == 1)
        selection.wrappedValue = nil
        #expect(stored == nil, "the way back to the default does not reach the store")
    }

    @Test("the short form is for a status of the transfer; a number of Subsonic's answer keeps its sentence")
    func theShortFormIsForAStatus() {
        let api = SubsonicClient.SubsonicError.api(code: 40, message: "Wrong username or password.")
        #expect(DownloadManager.failureSentence(for: api) == String(localized: "Download failed: \(ErrorSentence.of(api))"))
        #expect(DownloadManager.failureSentence(for: SubsonicClient.SubsonicError.http(401))
                == ErrorSentence.with(String(localized: "Download failed."), code: 401))
        #expect(DownloadManager.failureSentence(for: APIError.http(404, ""))
                == ErrorSentence.with(String(localized: "Download failed."), code: 404))
    }

    @Test("every error that reports a status of the transfer reports a code too")
    func aStatusIsACode() {
        let statuses: [Any] = [DownloadStatusError(status: 404), APIError.http(404, ""),
                               JellyfinClient.JellyfinError.http(404), SubsonicClient.SubsonicError.http(404),
                               GPodderError.status(404)]
        for error in statuses {
            #expect(error is ReportedStatus, "\(error) reports no status")
            #expect(error is ReportedCode, "\(error) reports no code")
        }
    }

    /// A source that notes, when it is asked for the details, whether the
    /// title still stands as paused by hand. It has no details to give.
    private final class PauseWitness: AudioProvider {
        private(set) var pausedWhenAsked: [Bool] = []
        var providerId: String { "pause-witness" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        var isAvailable: Bool { true }
        var accessUnknown: Bool { false }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            pausedWhenAsked.append(DownloadManager.pausedByHand.contains(itemId))
            throw URLError(.notConnectedToInternet)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("the button ends the pause before it asks the source for the title")
    func theButtonEndsThePauseFirst() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let manager = DownloadManager(documents: folder.url, database: folder.database())
        await manager.ensureScanned()
        let id = "paused-first-\(UUID().uuidString)"
        DownloadManager.pausedByHand.insert(id)
        defer {
            DownloadManager.pausedByHand.remove(id)
            DownloadManager.failedByHand.remove(id)
        }
        let source = PauseWitness()
        await manager.startDownload(itemId: id, kind: .podcasts, provider: source)
        #expect(source.pausedWhenAsked == [false], "the pause still stood while the source was asked")
        #expect(!DownloadManager.pausedByHand.contains(id))
    }
}
#endif
