// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A huge finite number from outside (a chapter JSON, archive.org, a
/// server's chapter end) reaches no conversion to whole seconds: `Int(_:)`
/// on 1e300 stops the app.
struct ForeignNumbersTests {
    /// What stands behind the address of the chapters.
    nonisolated enum Chapters: CaseIterable, Sendable { case sound, tooLong, neverComes, aFile }

    @Test("an episode waits for its chapters only a moment, and takes no file of any size or of the device",
          .timeLimit(.minutes(1)), arguments: Chapters.allCases)
    @MainActor
    func chaptersAreBounded(_ kind: Chapters) async throws {
        let url = try #require(URL(string: kind == .aFile ? "file:///chapters.json" : "https://chapters.example/c.json"))
        let (never, held) = AsyncThrowingStream<Data, Error>.makeStream()
        defer { held.finish() }
        let sound = Data(#"{"chapters":[{"startTime":0,"title":"One"}]}"#.utf8)
        var asked = 0
        let found = await RSSProvider.loadChapters(url: url, duration: 60, budget: kind == .neverComes ? 0.05 : 30) { _ in
            asked += 1
            let body = switch kind {
            case .neverComes: never
            case .tooLong:
                AsyncThrowingStream<Data, Error> { out in
                    out.yield(sound)
                    out.yield(Data(repeating: 0x20, count: PodcastTranscript.maxBytes))
                    out.finish()
                }
            case .sound, .aFile: AsyncThrowingStream<Data, Error> { out in out.yield(sound); out.finish() }
            }
            return (nil, body)
        }
        #expect(found?.map(\.title) == (kind == .sound ? ["One"] : nil))
        #expect(asked == (kind == .aFile ? 0 : 1))
    }

    @Test("the chapters of an address are asked once: a late answer stands for the next opening, a failure waits out its holdback",
          .timeLimit(.minutes(1)))
    @MainActor
    func theWaitForChaptersIsPaidOnce() async throws {
        let url = try #require(URL(string: "https://chapters.example/late.json"))
        let shelf = FeedChapterShelf()
        let (body, held) = AsyncThrowingStream<Data, Error>.makeStream()
        var asked = 0
        func open(_ url: URL, budget: Double = 30, _ body: AsyncThrowingStream<Data, Error>?) async -> [String]? {
            await RSSProvider.loadChapters(url: url, duration: 60, shelf: shelf, budget: budget) { _ in
                asked += 1
                guard let body else { throw URLError(.cannotFindHost) }
                return (nil, body)
            }?.map(\.title)
        }
        #expect(await open(url, budget: 0.05, body) == nil, "the precondition: the answer is late")
        held.yield(Data(#"{"chapters":[{"startTime":0,"title":"One"}]}"#.utf8))
        held.finish()
        await eventually("the late answer stands on the shelf") { shelf.held(url, duration: 60) != nil }
        #expect(await open(url, nil) == ["One"] && asked == 1, "the late chapters are lost, the wait is paid again")

        let dead = try #require(URL(string: "https://chapters.example/dead.json"))
        #expect(await open(dead, nil) == nil && asked == 2)
        #expect(await open(dead, nil) == nil && asked == 2, "a failed address is asked at every opening")
        #expect(shelf.mayAsk(dead, now: Date().addingTimeInterval(FetchHoldback.seconds + 1)), "a failure stands for the session")
    }

    @Test("Foreign numbers: a chapter mark 1e300 drops out, the ordinary ones stay")
    func aHugeChapterMarkIsLeftOut() throws {
        let json = #"{"chapters":[{"startTime":0,"title":"A"},{"startTime":1e300,"title":"B"},{"startTime":-5,"title":"C"},{"startTime":60,"title":"D"}]}"#
        let chapters = try #require(RSSProvider.chapters(from: Data(json.utf8), duration: 120))
        #expect(chapters.map(\.title) == ["A", "D"], "a mark that is no length stayed: \(chapters.map(\.title))")
        #expect(chapters.map(\.end) == [60, 120])
        let none = #"{"chapters":[{"startTime":1e300}]}"#
        #expect(RSSProvider.chapters(from: Data(none.utf8), duration: 120) == nil)
    }

    @Test("Foreign numbers: whole seconds, minutes and remainders from huge or non-finite lengths are 0")
    func theSinksTakeNoHugeNumber() {
        for raw in [1e300, -1e300, .infinity, -.infinity, .nan] {
            #expect(PodcastDuration.wholeSeconds(raw) == 0, "\(raw)")
            #expect(ProgressMark.minutesLeft(raw) == 0, "\(raw)")
            #expect(DurationText.length(seconds: raw) == DurationText.length(minutes: 0), "\(raw)")
        }
        #expect(PodcastDuration.wholeSeconds(3_725.9) == 3_725)
        #expect(ProgressMark.minutesLeft(61) == 2)
        #expect(DurationText.length(seconds: 3_600) == DurationText.length(minutes: 60))
    }

    @Test("Foreign numbers: a length from archive.org that is none counts as unknown")
    func anArchiveLengthThatIsNoLength() {
        #expect(FreeCatalog.fileLength("1e300") == nil)
        #expect(FreeCatalog.fileLength("99999999999999999999:00:00") == nil)
        #expect(FreeCatalog.fileLength("640.61") == 640.61)
        #expect(FreeCatalog.fileLength("10:40") == 640)
    }
}
#endif
