// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every catalogue area page carries "Play something at random" in its
/// menu, with the draw of its catalogue; no row grows a button of its own.
struct CatalogAreaShuffleTests {
    @Test("the book shuffle asks the one base of the source, in the languages where the source has several")
    func theBookDrawAsksTheSourcesBase() throws {
        let librivox = try #require(CatalogShuffle.bookQuery(for: .librivox, languageCodes: ["de"]))
        #expect(librivox.hasPrefix(try #require(ArchiveOrgClient.archiveBaseQuery(for: .librivox)) + " AND ("))
        #expect(librivox.contains("language:"))
        #expect(CatalogShuffle.bookQuery(for: .archiveBooks, languageCodes: [])
                == ArchiveOrgClient.archiveBaseQuery(for: .archiveBooks))
        // Old Time Radio is drawn whole, like its rows.
        #expect(CatalogShuffle.bookQuery(for: .oldTimeRadio, languageCodes: ["de"])
                == ArchiveOrgClient.archiveBaseQuery(for: .oldTimeRadio))
        #expect(CatalogShuffle.bookQuery(for: .gutenberg, languageCodes: ["de"]) == nil)
        #expect(CatalogShuffle.bookQuery(for: .oerr, languageCodes: ["de"]) == nil)
    }

    /// That menu and row button run this one draw, with the app's own key,
    /// holds `CatalogPassageFenceTests/theJamendoDrawTakesTheAppsKey`.
    @Test("without a Jamendo key the shuffle names the cause")
    @MainActor func aJamendoDrawWithoutKeyNamesTheCause() async throws {
        let sentence = try #require(CatalogShuffle.jamendoMissing(clientId: nil))
        #expect(sentence.contains("Jamendo"))
        #expect(sentence != String(localized: "Shuffle found nothing to play this time. Please try again."))
        #expect(CatalogShuffle.jamendoMissing(clientId: "key") == nil)
        let own = try OwnFolder()
        defer { own.remove() }
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: PlaybackNotices(ablage: Ablage(directory: own.url)))
        await CatalogShuffle.playJamendo(clientId: nil, coordinator: coordinator)
        #expect(coordinator.loadError == sentence, "the draw asks Jamendo without a key and says it found nothing")
    }

    /// The page stays open while the switch of its source goes off; the
    /// question of the draw is then refused at the network door.
    @Test("a shuffle its source refused says that the source is off; one called off with the source on says nothing",
          .ownStores, arguments: ["music", "jamendo", "book"], [true, false])
    @MainActor func aRefusedDrawSaysWhy(draw: String, isOn: Bool) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let source = switch draw {
        case "music": ExternalSources.internetArchive
        case "jamendo": ExternalSources.jamendo
        default: ExternalSources.gutenberg
        }
        AppStorageKeys.store.set(isOn, forKey: source.storageKey)
        let coordinator = CoordinatorRig.make(provider: MockProvider(), notices: PlaybackNotices(ablage: Ablage(directory: own.url)))
        var ends = CatalogShuffle.Ends()
        ends.context = PlaybackContext()
        ends.archive = { _, _, _ in throw CancellationError() }
        ends.heldTracks = { _ in nil }
        ends.jamendo = { _, _, _ in throw CancellationError() }
        switch draw {
        case "music": await CatalogShuffle.play(area: ArchiveMusicCatalog.netlabels, coordinator: coordinator, ends: ends)
        case "jamendo": await CatalogShuffle.drawJamendo(tags: [], coordinator: coordinator, ends: ends)
        default: await CatalogShuffle.playBook(source: .gutenberg, coordinator: coordinator, draw: { throw CancellationError() })
        }
        #expect(coordinator.loadError == (isOn ? nil : FreeCatalog.SourceSwitchedOff().errorDescription))
    }

    /// What the ends of a book draw were asked.
    @MainActor private final class Ends {
        var opened: [String] = []
        var failures: [String] = []
    }

    /// An answer already on its way: it does not end when its task is
    /// cancelled, only when the test lets it arrive.
    @MainActor private final class Arriving {
        private var waiting: CheckedContinuation<Void, Never>?
        private var arrived = false
        func wait() async {
            if arrived { return }
            await withCheckedContinuation { waiting = $0 }
        }
        func arrive() {
            arrived = true
            waiting?.resume()
            waiting = nil
        }
    }

    @Test("a book shuffle whose page was left starts nothing and says nothing, even if the answer still came")
    @MainActor func aLeftDrawStartsNothing() async {
        let ends = Ends()
        let book = LibraryItem(id: "gut:1342", media: nil, addedAt: nil)
        // Each draw says when it began; the page is left after that, never
        // after a time.
        let (began, beginning) = AsyncStream.makeStream(of: Void.self)
        var drawBegan = began.makeAsyncIterator()
        let answer = Arriving()
        let draw = Task { @MainActor in
            await CatalogShuffle.playBook(
                source: .gutenberg,
                draw: { beginning.yield(()); await answer.wait(); return [book] },
                open: { ends.opened.append($0.id) },
                fail: { ends.failures.append($0) })
        }
        _ = await drawBegan.next()
        draw.cancel()
        answer.arrive()
        await draw.value
        #expect(ends.opened.isEmpty && ends.failures.isEmpty, "\(ends.opened) \(ends.failures)")

        // Cancelled inside the request: the same silence.
        let thrown = Task { @MainActor in
            await CatalogShuffle.playBook(
                source: .gutenberg,
                draw: { beginning.yield(()); try await Task.sleep(for: .seconds(5)); return [book] },
                open: { ends.opened.append($0.id) },
                fail: { ends.failures.append($0) })
        }
        _ = await drawBegan.next()
        thrown.cancel()
        await thrown.value
        #expect(ends.opened.isEmpty && ends.failures.isEmpty, "\(ends.opened) \(ends.failures)")

        // A draw that keeps its page opens the title it drew.
        await CatalogShuffle.playBook(source: .gutenberg, draw: { [book] },
                                      open: { ends.opened.append($0.id) }, fail: { ends.failures.append($0) })
        #expect(ends.opened == ["gut:1342"] && ends.failures.isEmpty)
        await CatalogShuffle.playBook(source: .gutenberg, draw: { [] },
                                      open: { ends.opened.append($0.id) }, fail: { ends.failures.append($0) })
        #expect(ends.failures.count == 1, "an empty draw says nothing")
    }
}
#endif
