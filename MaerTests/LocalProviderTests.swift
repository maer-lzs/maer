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

    /// A library with one title whose file is on the disk, behind a source
    /// with a player and a listener of its own.
    @MainActor
    private func makeSource(in folder: OwnFolder, id: String, player: PlayerCoordinator,
                        changed: @escaping () -> Void) async throws -> LocalProvider {
        let entry = LocalLibrary.Entry(id: id, title: "Book", author: nil, duration: 60, addedAt: 1,
                                       trackFiles: ["a.wav"], chapters: [], hasCover: false)
        let rows = try await KeyedRowStore<LocalLibrary.Entry>(connection: try folder.database().connection(), table: .localLibrary)
        _ = try await rows.replaceAll([id: entry])
        try folder.write(SilentAudio.wav(seconds: 60), to: "LocalAudio/\(id.dropFirst("local:".count))/a.wav")
        return LocalProvider(library: LocalLibrary(database: folder.database(), audioDir: folder.file("LocalAudio")),
                             stands: AppStorageKeys.store, player: { player }, titlesChanged: changed)
    }

    /// The shelf mixes a source anew only when what it serves changed and
    /// somebody says so; neither happened, so an imported book stood out
    /// and a deleted one stayed until the next start.
    @MainActor
    @Test("an import and a removal change what the source serves and are announced; other shelves keep theirs", .ownStores)
    func theShelfHearsOfTheTitles() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        var announced = 0
        let source = try await makeSource(in: folder, id: "local:one", player: CoordinatorRig.make(provider: MockProvider())) { announced += 1 }
        let before = source.servingSignature(for: .audiobooks), music = source.servingSignature(for: .music)
        let file = try folder.write(SilentAudio.wav(seconds: 1), to: "picked/new.wav")
        #expect(await source.importFiles([file]) == 0)
        let after = source.servingSignature(for: .audiobooks)
        #expect(announced == 1 && after != before, "the shelf does not learn of the imported book")
        source.remove(itemId: "local:one")
        #expect(announced == 2 && source.servingSignature(for: .audiobooks) != after, "the removed book stays on the shelf")
        #expect(source.servingSignature(for: .music) == music, "the music shelf would mix itself anew")
        await source.library.awaitPendingWrites()
    }

    @MainActor
    @Test("removing the title that plays closes the player, and its stand does not come back; another title plays on", .ownStores, .needsAudio)
    func removingThePlayingTitleEndsIt() async throws {
        for removed in ["local:playing", "local:other"] {
            let folder = try OwnFolder()
            defer { folder.remove() }
            let coordinator = CoordinatorRig.make(provider: MockProvider())
            let source = try await makeSource(in: folder, id: "local:playing", player: coordinator) {}
            let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            await model.load(item: try await source.fetchItemDetail(itemId: "local:playing"))
            model.player = nil
            model.isPlaying = true
            model.currentTime = 20
            coordinator._testAdopt(model)
            source.remove(itemId: removed)
            if removed == "local:playing" {
                #expect(coordinator.viewModel == nil, "the player goes on over files that are gone")
                if let round = model.stopRound { await round.value }
                #expect(ListeningStore.backup(removed) == nil, "the stop wrote the stand of the removed title anew")
            } else {
                #expect(coordinator.viewModel === model, "another title's removal ended the player")
                model.stop()
            }
            await source.library.awaitPendingWrites()
        }
    }
}
#endif
