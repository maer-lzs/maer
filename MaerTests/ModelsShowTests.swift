// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Models that show or hand out the
/// wrong thing, and an answer that fails whole for one field.
struct ModelsShowTests {
    @Test("point 10: the log of a cover names no access in its path")
    func aCoverLineNamesNoAccess() throws {
        let raw = "https://supercast.com/feeds/8a7b6c5d4e3f"
        #expect(PodcastFeedAddress.carriesAccess(raw), "the precondition: the address carries access")
        let line = CoverTrace.address(try #require(URL(string: raw)))
        #expect(!line.contains("8a7b6c5d4e3f"), "the access in the path stands in the log in clear: \(line)")
        // Also where no word says so: the path is never written.
        let unnamed = CoverTrace.address(try #require(URL(string: "https://img.example/rss/8a7b6c5d4e3f.jpg")))
        #expect(unnamed.hasPrefix("https://img.example/… addr=") && !unnamed.contains("8a7b6c5d4e3f"), "\(unnamed)")
    }

    @Test("point 12: a block bound to one service by its id or platform blocks nothing in general")
    func aBoundBlockIsNoGeneralBlock() {
        #expect(!PodcastFeedBlock.isBlocked(feedHead: #"<channel><podcast:block id="spotify">yes</podcast:block></channel>"#),
                "a block for one service made the feed private")
        #expect(!PodcastFeedBlock.isBlocked(feedHead: #"<channel><podcast:block platform="spotify">yes</podcast:block></channel>"#))
        #expect(PodcastFeedBlock.isBlocked(feedHead: "<channel><podcast:block>yes</podcast:block></channel>"),
                "the precondition: a general block still blocks")
    }

    @Test("point 13: a year below 1000 is no year, never public domain")
    func yearZeroIsNoYear() {
        #expect(FreeCatalog.rightsNote(year: "0000", currentYear: 2026) == .unknown, "year 0000 counts as public domain")
        #expect(FreeCatalog.rightsNote(year: "0999", currentYear: 2026) == .unknown)
        #expect(FreeCatalog.rightsNote(year: "1900", currentYear: 2026) == .publicDomain, "the precondition: 1900 still is")
    }

    @Test("point 14: audio/mp3 and audio/mpeg are one type")
    func sameMeaningTypesAreOne() throws {
        let claim = try #require(TrackFileSize.claim(size: 1000, contentType: "audio/mpeg"))
        let answer = TrackFileSize.statedByAnswer(claim, answerLength: 1000, answerType: "audio/mp3")
        #expect(answer.stated == 1000 && answer.unheld == nil, "the same type under its other name counts as transcoded: \(answer)")
        let other = TrackFileSize.statedByAnswer(claim, answerLength: 1000, answerType: "audio/ogg")
        #expect(other.stated == nil, "the precondition: another type still is one")
    }

    @Test("point 15: the stock of LibriVox runs only with LibriVox on")
    func theLibriVoxStockAsksLibriVox() {
        let librivoxOff: (ExternalSource) -> Bool = { $0.key != ExternalSources.librivox.key }
        #expect(!CatalogStockSurfaces.mayRun(surface: "librivox", allowed: librivoxOff),
                "the start loads the stock of LibriVox while LibriVox is off")
        #expect(CatalogStockSurfaces.mayRun(surface: "librivox", allowed: { _ in true }))
        let archiveOff: (ExternalSource) -> Bool = { $0.key != ExternalSources.internetArchive.key }
        #expect(!CatalogStockSurfaces.mayRun(surface: "librivox", allowed: archiveOff),
                "the run speaks to archive.org, so the archive's switch still counts")
    }

    @Test("point 16: a chapter that does not end is never kept, also without a duration")
    func aChapterWithoutEndIsDropped() {
        let chapters = [ABSChapter(id: 0, start: 0, end: 600, title: "One"),
                        ABSChapter(id: 1, start: 600, end: .infinity, title: "Endless")]
        for duration in [0, .nan, .infinity] as [Double] {
            let kept = ChapterModel.validated(chapters, duration: duration)
            #expect(kept.map(\.id) == [0], "duration \(duration): a chapter without an end was kept: \(kept.map(\.id))")
        }
    }

    @Test("point 17: a lyrics line with a number does not fail the whole Subsonic answer")
    func aNumberLineKeepsTheLyrics() throws {
        let lyrics = #"{"subsonic-response":{"status":"ok","version":"1.16.1","lyricsList":{"structuredLyrics":[{"synced":true,"line":[{"start":0,"value":"Hello"},{"start":1000,"value":7}]}]}}}"#
        let lines = try JSONDecoder().decode(SubsonicEnvelope.self, from: Data(lyrics.utf8))
            .subsonicResponse.lyricsList?.structuredLyrics?.first?.line ?? []
        #expect(lines.map(\.value).first == "Hello", "a line with a number failed the whole answer")
    }

    @Test("point 17: an extension with a text version does not fail the whole Subsonic answer")
    func aTextVersionKeepsTheExtensions() throws {
        let extensions = #"{"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonicExtensions":[{"name":"apiKeyAuthentication","versions":[1]},{"name":"odd","versions":["1"]}]}}"#
        let named = try JSONDecoder().decode(SubsonicEnvelope.self, from: Data(extensions.utf8))
            .subsonicResponse.openSubsonicExtensions?.map(\.name) ?? []
        #expect(named.contains("apiKeyAuthentication"), "an extension with a text version failed the whole answer")
    }

    @Test("point 17: an error code as text does not fail the whole Subsonic answer")
    func aTextCodeKeepsTheError() throws {
        let failed = #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":"40","message":"Wrong"}}}"#
        let error = try JSONDecoder().decode(SubsonicEnvelope.self, from: Data(failed.utf8)).subsonicResponse.error
        #expect(error?.message == "Wrong", "an error code as text failed the whole answer")
    }
}
#endif
