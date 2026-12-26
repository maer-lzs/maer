// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A failed progress fetch replaces no known progress, on every load path.
@MainActor
struct ProgressAnswerTests {
    private func item(_ id: String) -> LibraryItem {
        LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "T", authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil,
                                              description: nil),
                duration: 100, chapters: nil, tracks: nil
            ),
            addedAt: 1
        )
    }

    @Test("the rule: a failed fetch replaces no known progress")
    func theRule() {
        let known = ["b1": BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)]
        let fetched = ["b1": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 2)]
        #expect(ProgressAnswer.of(nil, known: known) == known)
        #expect(ProgressAnswer.of(fetched, known: known) == fetched)
        #expect(ProgressAnswer.of([:], known: known).isEmpty, "an answered empty map is an answer")
    }

    @Test("a source that did not answer: this device's stands join what was known, the younger one holds, another failure adds nothing")
    func theStandsOfThisDeviceJoin() {
        func bar(_ fraction: Double, at stamp: Double) -> BookProgress { BookProgress(fraction: fraction, isFinished: false, lastUpdate: stamp) }
        let known = ["a": bar(0.1, at: 5), "b": bar(0.2, at: 5)]
        let unread = ProgressUnread(own: ["a": bar(0.3, at: 9), "b": bar(0.4, at: 1), "c": bar(0.5, at: 2)], cause: URLError(.timedOut))
        #expect(ProgressAnswer.after(unread, known: known) == ["a": bar(0.3, at: 9), "b": bar(0.2, at: 5), "c": bar(0.5, at: 2)])
        #expect(ProgressAnswer.after(URLError(.timedOut), known: known) == known)
        #expect(FailureReason.of(unread) == FailureReason.of(URLError(.timedOut)), "the log names the wrapper, not the cause")
    }

    @Test("the pages arrive, the progress fails: the bars stay")
    func theBarsStayWhenTheProgressFails() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("maer-progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = MockProvider()
        provider.items = [item("b1"), item("b2")]
        provider.progress = ["b1": BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)]
        let vm = LibraryViewModel(provider: provider,
                                  database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path))
        await vm.loadLibrary()
        #expect(vm.entries.first(where: { $0.id == "b1" })?.progress?.fraction == 0.4, "the precondition")

        provider.failProgress = true
        await vm.loadLibrary()
        #expect(vm.entries.map(\.id).sorted() == ["b1", "b2"], "the pages arrived")
        #expect(vm.entries.first(where: { $0.id == "b1" })?.progress?.fraction == 0.4,
                "a failed progress fetch wiped the bar")
    }

    @Test("a refresh whose progress fails keeps the bars, one that answers replaces them, an empty answer included")
    func theBarsStayWhenARefreshFails() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = MockProvider()
        provider.items = [item("b1"), item("b2")]
        provider.progress = ["b1": BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)]
        let vm = LibraryViewModel(provider: provider, database: own.database())
        await vm.loadLibrary()
        func bar() -> Double? { vm.entries.first { $0.id == "b1" }?.progress?.fraction }
        try #require(bar() == 0.4, "the precondition: the first load brought the bar")

        provider.failProgress = true
        await vm.refreshProgress()
        #expect(bar() == 0.4, "a failed refresh wiped the bar")

        provider.failProgress = false
        provider.progress = ["b1": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 2)]
        await vm.refreshProgress()
        #expect(bar() == 0.6, "an answered refresh did not reach the bar")

        provider.progress = [:]
        await vm.refreshProgress()
        #expect(bar() == nil, "an empty answer was taken for a failure")
    }
}
#endif
