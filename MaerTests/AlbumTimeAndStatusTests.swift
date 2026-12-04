// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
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

    /// Opening the sheet writes nothing: the state keeps the stored value, and
    /// only the picker's getter shows the kept one, so no change fires.
    @Test("the picker reads the kept speed through its getter, and opening the sheet leaves the store as it is", .needsTheSources)
    func openingWritesNothing() throws {
        let sheet = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/PodcastShowSettingsSheet.swift"))
        #expect(sheet.contains("Picker(\"Speed\", selection: speedSelection)")
                    && sheet.contains("Binding(get: { Self.shownSelection(rate) }, set: { rate = $0 })"),
                "the picker binds the stored value itself")
        #expect(sheet.contains("rate = AppStorageKeys.float(AppStorageKeys.podcastShowRate(showId))"),
                "the sheet does not load the stored value as it is")
        #expect(!sheet.contains("Picker(\"Speed\", selection: $rate)"), "the picker still binds the stored value")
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

    /// The body of a function in the source: from its signature to the first
    /// closing brace at its own indentation.
    private func body(of signature: String, in text: String) throws -> Substring {
        let start = try #require(text.range(of: signature))
        let end = try #require(text[start.upperBound...].range(of: "\n    }\n"))
        return text[start.upperBound..<end.lowerBound]
    }

    @Test("one place ends a pause for a start, the button calls it before the fetch, and the comments name what stands",
          .needsTheSources)
    func oneWayByHand() throws {
        let manager = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"))
        let start = try body(of: "    func startDownload(itemId: String, kind: DownloadKind, provider: (any AudioProvider)? = nil) async {",
                             in: manager)
        let ends = try #require(start.range(of: "endPauseByHand("), "the button's start does not end the pause")
        let fetch = try #require(start.range(of: "fetchItemDetail("))
        #expect(ends.lowerBound < fetch.lowerBound, "the button ends the pause only after the fetch")
        #expect(start.contains("downloadByHand(item:"), "the button's start does not go the way by hand")
        #expect(!start.contains("Self.pausedByHand.remove"), "the button's start clears the pause on its own")
        let byHand = try body(of: "    func downloadByHand(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {",
                              in: manager)
        #expect(byHand.contains("endPauseByHand("), "the way by hand does not end the pause")
        #expect(!byHand.contains("Self.pausedByHand.remove"), "the way by hand clears the pause on its own")
        let ending = try body(of: "    func endPauseByHand(_ itemId: String) {", in: manager)
        #expect(ending.contains("Self.pausedByHand.remove(itemId)"), "the one place does not end the pause")
        #expect(manager.components(separatedBy: "func endPauseByHand(").count == 2, "more than one place ends a pause")
        let sentence = try #require(manager.range(of: "    nonisolated static func failureSentence(for error: Error) -> String {"))
        let comment = manager[..<sentence.lowerBound].suffix(500)
        #expect(comment.contains("(`ReportedStatus`:"), "the comment of failureSentence does not name ReportedStatus")
        #expect(!comment.contains("ReportedCode"), "the comment of failureSentence names ReportedCode")
        let download = try #require(manager.range(of: "    func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {"))
        #expect(manager[..<download.lowerBound].suffix(900).contains("/// `kind` is the kind the surface that starts the download shows"),
                "the comment of kind does not stand at download(item:)")
    }
}
#endif
