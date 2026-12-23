// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The stored pair → BookProgress math behind the off-main
/// `fetchAllProgress` loop of local files: the one rule of every source
/// whose continue lives on the device, no copy of it in the provider.
struct LocalProviderTests {
    @Test("Stored [time, lastUpdate] pair maps to clamped progress")
    func pairMapsToProgress() {
        let p = BookmarkProgressMath.progress(fromStand: [300, 1_700_000_000], duration: 600)
        #expect(p?.fraction == 0.5)
        #expect(p?.isFinished == false)
        #expect(p?.currentTime == 300)
        #expect(p?.lastUpdate == 1_700_000_000)
        // Overshoot clamps, and the last second counts as finished.
        let end = BookmarkProgressMath.progress(fromStand: [650, 1], duration: 600)
        #expect(end?.fraction == 1)
        #expect(end?.isFinished == true)
    }

    @Test("Malformed shapes and zero duration yield nil")
    func malformedYieldsNil() {
        #expect(BookmarkProgressMath.progress(fromStand: nil, duration: 600) == nil)
        #expect(BookmarkProgressMath.progress(fromStand: [300], duration: 600) == nil)
        // Three values are valid: the third is the duration that applied
        // when the mark was written (ProgressMark).
        #expect(BookmarkProgressMath.progress(fromStand: [1, 2, 3], duration: 600) != nil)
        #expect(BookmarkProgressMath.progress(fromStand: [300, 1], duration: 0) == nil)
    }

    @MainActor
    @Test("the provider of local files answers its progress by the one rule, and none for a title without a stand")
    func theProviderAsksTheOneRule() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let stands = OwnDefaults()
        defer { stands.remove() }
        let entries = ["local:half", "local:done", "local:untouched"].map {
            LocalLibrary.Entry(id: $0, title: $0, author: nil, duration: 600, addedAt: 1,
                               trackFiles: ["a.m4a"], chapters: [], hasCover: false)
        }
        let rows = try await KeyedRowStore<LocalLibrary.Entry>(connection: try folder.database().connection(), table: .localLibrary)
        _ = try await rows.replaceAll(Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) }))
        let half = [300, 1_700_000_000_000.0, 600], done = [600, 1_700_000_100_000.0, 600]
        ListeningStore.store("local:half", entry: half, in: stands.defaults)
        ListeningStore.store("local:done", entry: done, in: stands.defaults)
        let provider = LocalProvider(library: LocalLibrary(database: folder.database(), audioDir: folder.file("LocalAudio")),
                                     stands: stands.defaults)
        let progress = try await provider.fetchAllProgress()
        #expect(Set(progress.keys) == ["local:half", "local:done"], "\(progress.keys.sorted())")
        for (id, stand) in [("local:half", half), ("local:done", done)] {
            let expected = try #require(BookmarkProgressMath.progress(fromStand: stand, duration: 600))
            let answered = try #require(progress[id])
            #expect(answered.fraction == expected.fraction && answered.isFinished == expected.isFinished
                    && answered.currentTime == expected.currentTime && answered.lastUpdate == expected.lastUpdate, "\(id)")
        }
    }
}
#endif
