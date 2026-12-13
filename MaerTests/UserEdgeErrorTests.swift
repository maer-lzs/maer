// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// At the edge where a person acts, an error has its line and a visible
/// action an outcome; a tap that is turned away changes nothing.
struct UserEdgeErrorTests {
    private func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    /// "Retry" is one pill everywhere: a text button that asks again does
    /// not come back. The stock holds the places still waiting for their
    /// slice, each with its reason; it only shrinks.
    static let textRetryStock: [String: (count: Int, reason: String)] = [
        "NotFollowedRow.swift": (1, "beside its two sibling buttons, which keep their look"),
    ]

    @Test("Retry is the pill everywhere, no text button comes back", .needsTheSources)
    func retryIsThePillEverywhere() throws {
        var found: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) {
            let text = SyncContractFenceTests.stripped(file.text)
            let n = text.components(separatedBy: "Button(\"Retry\"").count - 1
                + text.components(separatedBy: "Button(\"Try Again\"").count - 1
            if n > 0 { found[file.name] = n }
        }
        #expect(Self.textRetryStock.mapValues(\.count) == found,
                "text retry buttons differ from the stock: \(found)")
        // The pages of slices A and B ask through the one view; B's with a
        // sentence of their own.
        for path in ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/Music/ArchiveMusicPages.swift",
                     "Sources/Views/Music/MusicLibraryPages.swift", "Sources/Views/ShelvesFailedLine.swift",
                     "Sources/Views/LibraryView.swift", "Sources/Views/Music/MusicAlbumView.swift",
                     "Sources/Views/Music/MusicPageBody.swift"] {
            #expect(try code(path).contains("LoadFailedView("), "\(path) lost its failed view")
        }
        #expect(try code("Sources/Views/SearchScreen.swift").contains("RetryPill(identifier: \"search-drill-retry\")"))
        // Slice C: no failure, the same pill all the same (offline, no
        // tracks, empty, no music server here, a failed import).
        let pills = ["Sources/Views/Music/MusicAlbumView.swift": 2, "Sources/Views/Music/MusicPageBody.swift": 1,
                     "Sources/Views/Music/MusicView.swift": 1,
                     // A failed import, and the server's libraries that could not be listed.
                     "Sources/Views/CatalogDetailExtras.swift": 2]
        for (path, count) in pills {
            #expect(try code(path).components(separatedBy: "RetryPill").count - 1 == count, "\(path) lost a pill")
        }
        // Slice D: no sentence asks to be tapped; the pill beside it asks.
        // The player's notice keeps "Tap play", because its retry is the play
        // button itself.
        let tapping = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
            .filter { $0.text.contains("Tap to try again") }.map(\.name)
        #expect(tapping.isEmpty, "a sentence asks to be tapped again: \(tapping)")
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        #expect(!catalog.contains("Tap to try again"), "the catalog still holds a tap sentence")
        for path in ["Sources/Views/FreeAudiobooksPage.swift", "Sources/Views/CatalogSourcePage.swift"] {
            #expect(!(try code(path).contains(".onTapGesture { Task { await")), "\(path) retries on a tapped sentence again")
        }
    }

    /// A tap offline on a title that is not downloaded is turned away
    /// before it touches the lists: the context stays and the title stays
    /// in Up Next. Only the shortcut for the title already open takes the
    /// lists over before that check, because it does play.
    @Test("a turned-away tap leaves context and Up Next alone: the lists are taken over only after the offline rejection", .needsTheSources)
    func aRefusedTapLeavesTheLists() throws {
        let coordinator = try code("Sources/ViewModels/PlayerCoordinator.swift")
        let open = try #require(coordinator.range(of: "func open(item: LibraryItem"), "the open is gone")
        let refusal = try #require(coordinator.range(of: "MediaAvailability.offlineUnavailable(", range: open.upperBound..<coordinator.endIndex),
                                   "the offline refusal is gone")
        let before = String(coordinator[open.upperBound..<refusal.lowerBound])
        #expect(!before.contains("PlaybackContext.shared.clear()") && !before.contains("leaveBothLists("),
                "the lists are touched before the refusal")
        let shortcut = try #require(before.range(of: "activeItem?.id == item.id"), "the shortcut is gone")
        #expect(before.components(separatedBy: "takeOver(item.id").count == 2
                && before[shortcut.upperBound...].contains("takeOver(item.id"),
                "a take over stands before the refusal outside the shortcut")
        // After the shortcut the lists are taken over at ONE point: in
        // `start`, behind the check that the open is still the current one.
        #expect(coordinator.components(separatedBy: "takeOver(item.id").count == 3, "a take over stands outside the shortcut and the start")
        let start = try #require(coordinator.range(of: "private func start(detail:"), "the start is gone")
        let body = coordinator[start.upperBound...].prefix(2500)
        let guardLine = try #require(body.range(of: "guard generation == openGeneration else { newViewModel.stop(); return }"))
        let take = try #require(body.range(of: "takeOver(item.id, preservesContext: preservesContext)"), "the start does not take the lists over")
        #expect(guardLine.upperBound <= take.lowerBound, "the start takes the lists over before it knows the open stands")
    }

    /// The real open, online, of a title whose detail cannot be fetched and
    /// that has no stored detail: it ends in the sentence, and the context
    /// and Up Next stand as they were. The late refusal, after the offline
    /// check, used to empty the context and take the title out of Up Next.
    @MainActor
    @Test("an open whose detail does not arrive leaves context and Up Next alone")
    func aFailedFetchLeavesTheLists() async {
        let id = "jf:album:w4010-\(UUID().uuidString)"
        let other = "jf:album:w4010-other-\(UUID().uuidString)"
        let context = PlaybackContext.shared
        let before = (ids: context.ids, title: context.sourceTitle)
        defer {
            context.replace(ids: before.ids, source: before.title)
            PlayQueue.shared.remove(id)
        }
        context.replace(ids: [other, id], source: "witness")
        PlayQueue.shared.playLast(id)
        let coordinator = PlayerCoordinator(provider: MockProvider())
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: LibraryItem(id: id, media: media, addedAt: nil))
        }
        #expect(coordinator.viewModel == nil && coordinator.loadError != nil, "the precondition: the open failed at the fetch")
        #expect(PlayQueue.shared.contains(id), "a failed open took the title out of Up Next")
        #expect(context.ids == [other, id], "a failed open changed the context: \(context.ids)")
    }

    /// The silent spots of the order: each now has its line, and the visible
    /// ones an outcome.
    @Test("the silent spots at the user edge have their line and their outcome", .needsTheSources)
    func theSilentSpotsSpeak() throws {
        let sync = try code("Sources/ViewModels/PlayerViewModel+Sync.swift")
        let reconcile = try #require(sync.range(of: "func reconcileWithServer()"), "the reconcile is gone")
        #expect(sync[reconcile.upperBound...].contains("RECONCILE item=") && sync[reconcile.upperBound...].contains("failed reason="),
                "the reconcile swallows its error")
        let book = try code("Sources/Views/BookDetailScreen.swift")
        #expect(!book.contains("try? await detailProvider.fetchItemDetail"), "the book page swallows a failed detail")
        #expect(book.contains("LoadFailedView(form: .line) { Task { await loadDetail() } }"), "the book page offers no retry")
        let player = try code("Sources/Views/PlayerView.swift")
        #expect(!player.contains("(try? await AppSession.shared.musicProvider(for: id).allArtists())"), "Go to Artist swallows a failed list")
        #expect(player.components(separatedBy: "coordinator.sayOpenFailure(").count == 3, "Go to Artist does not say both failures")
        #expect(player.contains("String(localized: \"Artist not found on this server.\")"),
                "an unknown artist name does not say its own sentence")
        let show = try code("Sources/Views/Podcasts/PodcastShowView.swift")
        #expect(!show.contains("_ = await absPodcast.deleteShowOnServer"), "the delete drops its answer")
        #expect(show.contains("deleteError = ErrorSentence.of(error)"), "a refused delete does not say why")
        #expect(show.contains("guard let id = liveShow?.id else {"),
                "a show gone before the confirm is not deleted, and the page closes as if it were")
        let radio = try code("Sources/Views/Radio/RadioView.swift")
        #expect(radio.contains("RadioStore.discoveryStep(failed: regionFailed, standing: !regional.isEmpty)"),
                "the region does not go through the discovery step")
        #expect(radio.contains("discoveryLoaded = regionStep == .replace"), "a failed region counts as loaded")
        #expect(radio.contains("if regionalFailed {"), "the region section has no failed state")
        // Each region list keeps the reason it failed for the log line.
        #expect(!radio.contains("try? await RadioBrowserClient.byState"), "a region list swallows its reason")
        #expect(radio.contains("RadioRegionList.fetch { try await RadioBrowserClient.byState(state: name) }")
                && radio.contains("RadioRegionList.fetch { try await RadioBrowserClient.byStateClicktrend(state: name) }"),
                "a region list is fetched past the one that keeps its reason")
        #expect(radio.contains("votes=\\(v.logged, privacy: .public) trend=\\(c.logged, privacy: .public)"),
                "the log line of a variant does not carry the reason")
    }

    /// The part of a region list in the log line: a failure names its
    /// reason, an answer its count (an empty answer is an answer).
    @Test("a failed list of the region says failed with its reason in the log line, an answered one its count")
    func aRegionListLogsItsReason() async {
        let failure = URLError(.timedOut)
        let failed = await RadioRegionList.fetch { throw failure }
        #expect(failed.stations == nil)
        #expect(failed.logged == "failed(\(FailureReason.of(failure)))", "the log line lost the reason: \(failed.logged)")
        let station = RadioStation(id: "radio:manual:probe", name: "Probe", streamURL: "https://probe.example/stream")
        let answered = await RadioRegionList.fetch { [station, station] }
        #expect(answered.logged == "2")
        let empty = await RadioRegionList.fetch { [] }
        #expect(empty.logged == "0", "an empty answer reads as a failure")
    }

    /// A handed sentence is said by the one alert (`sentenceAlert`), not by
    /// a hand-built alert beside it.
    @Test("a handed-over sentence comes through the one alert, no hand-built one beside it", .needsTheSources)
    func aSentenceIsSaidByTheOneAlert() throws {
        var handBuilt: [String] = []
        var users = 0
        for (name, text) in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) where name != "ActionFailedAlert.swift" {
            let squeezed = StockDriftTests.squeezed(SyncContractFenceTests.stripped(text))
            if squeezed.range(of: #"\.alert\(Text\((verbatim:)?\w+\?\?""\),isPresented:Binding\("#, options: .regularExpression) != nil {
                handBuilt.append(name)
            }
            users += squeezed.components(separatedBy: ".sentenceAlert($").count - 1
        }
        #expect(handBuilt.isEmpty, "a sentence alert is built by hand: \(handBuilt)")
        // 4: the show's page says a merged link through it too.
        #expect(users == 4, "the surfaces that say a handed sentence are not the four measured: \(users)")
        #expect(StockDriftTests.squeezed(SyncContractFenceTests.stripped(try code("Sources/Views/Podcasts/PodcastShowView.swift"))).contains(".sentenceAlert($deleteError)"))
    }

    @Test("the region has failed if every name variant failed; an empty success is none, a single answer is enough")
    func aRegionFailsOnlyWhenEveryVariantFailed() {
        #expect(!RadioStore.regionFailed(variantAnswered: []), "no variant asked counts as failed")
        #expect(RadioStore.regionFailed(variantAnswered: [false]))
        #expect(RadioStore.regionFailed(variantAnswered: [false, false, false]))
        #expect(!RadioStore.regionFailed(variantAnswered: [false, true]), "one answer was not enough")
        #expect(!RadioStore.regionFailed(variantAnswered: [true]))
    }

    /// In a list section the failure reads like the empty text beside it
    /// ("No playlists yet."): body size, leading, Retry at the end. The small
    /// centred line stays for the places below rows already read.
    @Test("in a list section a load error stands in the form of the empty line beside it, not as a small line in the middle", .needsTheSources)
    func aFailureInAListReadsLikeItsEmptyText() throws {
        let view = try code("Sources/Views/LoadFailedView.swift")
        let row = try #require(view.range(of: "case .row:"), "the failure has no row form")
        let rowBody = view[row.upperBound...]
        #expect(LoadFailedView.rowStacks(accessibilitySize: true) && !LoadFailedView.rowStacks(accessibilitySize: false),
                "Retry does not move under the sentence at an accessibility size")
        #expect(rowBody.contains("if Self.rowStacks(accessibilitySize: typeSize.isAccessibilitySize)"), "the row does not ask the rule")
        // Retry is one pill in all three forms, recognisable as a control.
        #expect(view.components(separatedBy: "retryPill").count - 1 == 4, "a form builds its own Retry")
        #expect(!view.contains("Button(\"Retry\""), "a plain text Retry came back")
        #expect(view.contains("PillLabel(systemImage: \"arrow.clockwise\""), "Retry is not the card pill")
        #expect(try code("Sources/Views/CardPillControls.swift").contains("Capsule().fill(fill)"), "the pill lost its capsule")
        #expect(rowBody.contains(".frame(maxWidth: .infinity, alignment: .leading)"), "the row is not leading")
        #expect(!rowBody.contains(".font(.footnote)"), "the row is smaller than the empty text beside it")
        let users = ["Sources/Views/Music/AddToPlaylistSheet.swift": "LoadFailedView(form: .row, sentence: \"Playlists could not be loaded.\")",
                     "Sources/Views/PodcastSourceView.swift": "LoadFailedView(form: .row) {",
                     "Sources/Views/ABSSourceView.swift": "LoadFailedView(form: .row) { Task { await loadLibraries() } }"]
        for (path, call) in users {
            let source = try code(path)
            #expect(source.contains(call), "\(path) shows its failure in another form than its empty text")
            #expect(!source.contains("LoadFailedView(form: .line"), "\(path) still has a small centred line in a list")
        }
    }

    /// A playlist the source answers with no song is empty, not broken: its
    /// page says "No tracks" with a sentence of its own and offers no retry.
    /// The failure stays for a load that threw: the page reaches it only
    /// from the catch.
    @Test("an empty playlist says No tracks without an error tone, the error appears only after a failed load", .needsTheSources)
    func anEmptyPlaylistIsNotAFailure() throws {
        let playlist = MusicAlbumView.emptyWording(isPlaylist: true)
        #expect(playlist.sentence.key == "This playlist has no tracks yet.")
        #expect(!playlist.offersRetry)
        let album = MusicAlbumView.emptyWording(isPlaylist: false)
        #expect(album.sentence.key == "The source answered without any audio track for this item.")
        #expect(album.offersRetry)
        let source = try code("Sources/Views/Music/MusicAlbumView.swift")
        let body = try #require(source.range(of: "private func loadDetail() async {")).upperBound
        let load = String(source[body...])
        let catchAt = try #require(load.range(of: "} catch {")).lowerBound
        let transportAt = try #require(load.range(of: ".transport(reason:")).lowerBound
        #expect(transportAt > catchAt, "the failure is set outside the catch")
        #expect(load.components(separatedBy: ".transport(reason:").count - 1 == 1)
    }
}
#endif
