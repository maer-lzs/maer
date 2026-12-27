// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The edge where a person acts: one row for a song, one pill that asks
    /// again, one alert that says a sentence, and no action without an
    /// outcome.
    @Suite struct EdgeFenceTests {
        static let decisions: [OneDecision] = [
            OneDecision("TrackPlaying.isCurrent(", in: "Sources/Models/TrackPlaying.swift",
                        askedIn: ["Sources/Views/Music/PopularityBars.swift": ["TrackPlaying.isCurrent(row, playingId: playingId, playingChapterStart: viewModel.currentChapter?.start)"]]),
            OneDecision("TrackRowArtist.inAlbum(", in: "Sources/Models/TrackPlaying.swift",
                        askedIn: ["Sources/Views/Music/MusicAlbumView.swift": ["TrackRowArtist.inAlbum(song: song, album: detail?.media.metadata?.authorName ?? item.author)"]]),
            OneDecision("RadioStore.regionFailed(", in: "Sources/Models/RadioModels.swift",
                        askedIn: ["Sources/Views/Radio/RadioView.swift": ["RadioStore.regionFailed(variantAnswered: answered)"]]),
            OneDecision("RadioStore.discoveryStep(", in: "Sources/Models/RadioModels.swift",
                        askedIn: ["Sources/Views/Radio/RadioView.swift": [
                            "RadioStore.discoveryStep(failed: topFailed, standing: !popular.isEmpty)",
                            "RadioStore.discoveryStep(failed: regionFailed, standing: !regional.isEmpty)",
                        ]]),
            OneDecision("RoutinePlayback.offerDirection(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: ["Sources/Views/Music/AddToPlaylistSheet.swift": ["RoutinePlayback.offerDirection(for: expanded.ids)"]]),
        ]

        @Test("a row, a region and an offer ask their one rule", arguments: decisions.indices)
        func theDecisions(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }

        // STOCK WITHOUT SINGLE REASONS: each form stands where the surface it
        // names is built, once per site; a comment says so where it is not plain.
        static let places: [String: [String: Int]] = [
            // Album, server playlist, device playlist and a routine's rule
            // draw the one row.
            "TrackRowLabel(": ["Sources/Views/Music/MusicAlbumView.swift": 1, "Sources/Views/Music/MusicLibraryPages.swift": 1,
                               "Sources/Views/Music/RoutineRuleRow.swift": 1],
            "TrackRowLabel(lead: isPlaylist ? .cover(songCoverURL(index), placeholder: \"music.note\") : .number(index + 1)": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            "artist: rowArtist(index)": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            "if isPlaylist { return song } return TrackRowArtist.inAlbum(song: song, album: detail?.media.metadata?.authorName ?? item.author)": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            "TrackRowLabel(lead: .cover(playlist.flatMap { PlaylistCardSource.deviceCover(of: id, in: $0, router: router) }": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "playing: TrackPlaying.Row(entryId: item.id, start: track.start, ownId: songItemId(index))": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            "playing: TrackPlaying.Row(ownId: id)": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "PlayingBars(moving: viewModel.isPlaying)": ["Sources/Views/Music/PopularityBars.swift": 1],
            // Only a rule's row lifts the limit of the second line.
            "secondLines:": ["Sources/Views/Music/PopularityBars.swift": 1, "Sources/Views/Music/RoutineRuleRow.swift": 1],
            "unavailable: plays ? nil : said, secondLines: nil)": ["Sources/Views/Music/RoutineRuleRow.swift": 1],
            // Asking again is one pill. The text button stands beside its
            // two sibling buttons, which keep their look.
            "Button(\"Retry\"": ["Sources/Views/Podcasts/NotFollowedRow.swift": 1],
            // Read without a parenthesis: some calls take a closure alone.
            "RetryPill": ["Sources/Views/LoadFailedView.swift": 2, "Sources/Views/GPodderConflictResolutionView.swift": 1, "Sources/Views/SearchScreen.swift": 2, "Sources/Views/CatalogDetailExtras.swift": 2,
                          "Sources/Views/Music/MusicPageBody.swift": 1, "Sources/Views/Music/MusicView.swift": 1, "Sources/Views/Music/MusicAlbumView.swift": 2,
                          "Sources/Views/Podcasts/PodcastShowView.swift": 1],
            // The three forms of a failure draw the one pill.
            "retryPill": ["Sources/Views/LoadFailedView.swift": 4],
            // In a section of a list a failure is a row, and so is one whose
            // button has to go under the sentence at the largest text.
            "LoadFailedView(form: .row": ["Sources/Views/Radio/RadioComponents.swift": 1, "Sources/Views/PodcastSourceView.swift": 1, "Sources/Views/LibraryView.swift": 1, "Sources/Views/ABSSourceView.swift": 1,
                                          "Sources/Views/FreeAudiobooksPage.swift": 2, "Sources/Views/Music/ShellacSection.swift": 1, "Sources/Views/Music/AddToPlaylistSheet.swift": 1,
                                          "Sources/Views/BookmarksSheet.swift": 1, "Sources/Views/SearchScreen.swift": 2, "Sources/Views/Radio/RadioGenreView.swift": 1,
                                          "Sources/Views/AbsSessionStateBanner.swift": 1, "Sources/Views/Podcasts/PodcastGeneralSection.swift": 1],
            "if Self.rowStacks(accessibilitySize: typeSize.isAccessibilitySize)": ["Sources/Views/LoadFailedView.swift": 1],
            // Past the door of Up Next (`UpNextDoor`) go only episodes and the
            // songs of an album's page, which are no playlist.
            "PlayQueue.shared.playNext(": ["Sources/Views/Podcasts/PodcastHelpers.swift": 1, "Sources/Views/Podcasts/PodcastComponents.swift": 1],
            "PlayQueue.shared.playLast(": ["Sources/Views/Podcasts/PodcastHelpers.swift": 1, "Sources/Views/Podcasts/PodcastComponents.swift": 1],
            // A sentence handed over is said by the one alert.
            ".sentenceAlert($": ["Sources/Views/ListenHistoryScreen.swift": 1, "Sources/Views/BookGridComponents.swift": 1,
                                 "Sources/Views/LocalFilesView.swift": 1, "Sources/Views/Podcasts/PodcastShowView.swift": 2],
            ".sentenceAlert($deleteError)": ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
            // What a failure at the edge says.
            "LoadFailedView(form: .line) { Task { await loadDetail() } }": ["Sources/Views/BookDetailScreen.swift": 1],
            "coordinator.sayOpenFailure(": ["Sources/Views/PlayerView.swift": 2, "Sources/AppShortcuts.swift": 1,
                                            "Sources/Providers/RoutinePlayback.swift": 1,
                                            "Sources/Providers/CatalogShuffle.swift": 1, "Sources/Views/Music/ShufflePlayButton.swift": 1],
            "String(localized: \"Artist not found on this server.\")": ["Sources/Views/PlayerView.swift": 1],
            "deleteError = ErrorSentence.of(error)": ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
            "guard let id = liveShow?.id else {": ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
            "RadioStore.discoveryStep(failed: regionFailed, standing: !regional.isEmpty)": ["Sources/Views/Radio/RadioView.swift": 1],
            "discoveryLoaded = regionStep == .replace": ["Sources/Views/Radio/RadioView.swift": 1],
            "if regionalFailed {": ["Sources/Views/Radio/RadioView.swift": 1],
            "votes=\\(v.logged, privacy: .public) trend=\\(c.logged, privacy: .public)": ["Sources/Views/Radio/RadioView.swift": 1],
            "failed reason=\\(FailureReason.of(error), privacy: .public), local state kept": ["Sources/ViewModels/PlayerViewModel+Sync.swift": 1],
            "RadioRegionList.fetch { try await RadioBrowserClient.byState(state: name) }": ["Sources/Views/Radio/RadioView.swift": 1],
            "RadioRegionList.fetch { try await RadioBrowserClient.byStateClicktrend(state: name) }": ["Sources/Views/Radio/RadioView.swift": 1],
            // An album page fails only where its load threw.
            ".transport(reason:": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            "loadFailure = await ArchiveMetadataLoader.isWithdrawn(itemId: item.id) ? .gone : .transport(reason: reason)": ["Sources/Views/Music/MusicAlbumView.swift": 1],
            // The lists are taken over by the shortcut of the open title and
            // where the open is known to stand, never before that.
            "takeOver(item.id": ["Sources/ViewModels/PlayerCoordinator.swift": 2],
            "guard generation == openGeneration else { newViewModel.stop(); return } takeOver(item.id, preservesContext: preservesContext)": ["Sources/ViewModels/PlayerCoordinator.swift": 1],
            // A list with nothing to play carries its own sign.
            "say(sentence, cause(for: request, started: started))": ["Sources/AppShortcuts.swift": 1],
            "if let direction = presenter.offeringDirection { PodcastAutoDownload.setDirection(show.id, direction) }": ["Sources/Views/Music/AddToPlaylistSheet.swift": 1],
            "Text(\"Sign-in will be read once the iPhone is unlocked\")": ["Sources/Views/SourceMapCard.swift": 1, "Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 1],
            // Every form of the mini player's second line is readable on glass.
            "static let secondLine = Color.primary.opacity(0.82)": ["Sources/Views/MiniPlayerBar.swift": 1],
            ".foregroundStyle(Self.secondLine)": ["Sources/Views/MiniPlayerBar.swift": 5],
            // The band of the widget grows with the text.
            "WidgetRows.bandCoverFraction(accessibilitySize: dynamicTypeSize.isAccessibilitySize)": ["LiveActivityWidget/ContinueListeningWidget.swift": 1],
            "WidgetRows.bandTitleLines(accessibilitySize: dynamicTypeSize.isAccessibilitySize)": ["LiveActivityWidget/ContinueListeningWidget.swift": 1],
        ]

        @Test("what a person meets at the edge stands where it belongs", arguments: places.keys.sorted())
        func thePlaces(_ form: String) throws { try Fence.places(of: form, are: Self.places[form] ?? [:]) }

        /// The pages whose failed load says so in the one view.
        static let failingPages = ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/ShelvesFailedLine.swift", "Sources/Views/LibraryView.swift",
                                   "Sources/Views/Music/ArchiveMusicPages.swift", "Sources/Views/Music/MusicLibraryPages.swift",
                                   "Sources/Views/Music/MusicAlbumView.swift", "Sources/Views/Music/MusicPageBody.swift"]

        @Test("a page whose load can fail keeps its failed view", arguments: failingPages)
        func aFailedLoadHasItsView(_ path: String) throws {
            let page = try Tree.shared.file(path)
            try Fence.eachFile([page], offenders: [page.replacing("LoadFailedView(", with: "EmptyView(")]) { file in
                file.count(of: "LoadFailedView(") == 0 ? ["the failed view is gone"] : []
            }
        }

        @Test("a list whose empty text is a row has no small centred line for a failure", arguments: [
            "Sources/Views/Music/AddToPlaylistSheet.swift", "Sources/Views/PodcastSourceView.swift", "Sources/Views/ABSSourceView.swift",
        ])
        func aListFailsInARow(_ path: String) throws {
            let list = try Tree.shared.file(path)
            try Fence.eachFile([list], offenders: [list.replacing("LoadFailedView(form: .row", with: "LoadFailedView(form: .line")]) { file in
                file.count(of: "LoadFailedView(form: .line") > 0 ? ["a small centred line stands in the list"] : []
            }
        }

        @Test("the mini player has one grey sign, the placeholder of its cover, and no grey second line")
        func theMiniPlayerHasOneGreySign() throws {
            let bar = try Tree.shared.file("Sources/Views/MiniPlayerBar.swift")
            try Fence.eachFile([bar], offenders: [bar.appending("Text(a).foregroundStyle(.secondary)")]) { file in
                let count = file.count(of: ".foregroundStyle(.secondary)")
                return count == 1 ? [] : ["\(count) grey signs, not 1"]
            }
        }

        /// Forms that drop an outcome or ask again another way.
        static let forbidden = ["Button(\"Try Again\"", "Tap to try again", ".onTapGesture { Task { await",
                                "try? await detailProvider.fetchItemDetail", "_ = await absPodcast.deleteShowOnServer",
                                "try? await RadioBrowserClient.byState"]

        @Test("no surface asks to be tapped again and none drops what its action came to", arguments: forbidden)
        func noOutcomeIsDropped(_ form: String) throws {
            try Fence.eachFile(Tree.shared.shipped() + [Tree.shared.file("Sources/Localizable.xcstrings")],
                               offenders: [TreeFile(path: "Sources/Views/X.swift", text: form)]) { file in
                let text = file.path.hasSuffix(".swift") ? file.squeezed : file.text
                return text.contains(form) ? ["\(form) is back"] : []
            }
        }

        @Test("no alert for a handed sentence is built by hand")
        func aSentenceIsSaidByTheOneAlert() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: ".alert(Text(verbatim: note ?? \"\"),\n    isPresented: Binding(get: { true }, set: { _ in }))")
            let files = try Tree.shared.sources().filter { $0.name != "ActionFailedAlert.swift" }
            try Fence.eachFile(files, offenders: [offender]) { file in
                file.dense.contains(/\.alert\(Text\((verbatim:)?\w+\?\?""\),isPresented:Binding\(/) ? ["a sentence alert is built by hand"] : []
            }
        }
    }
}
