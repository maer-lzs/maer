// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Surfaces that ask a rule and cannot be run in a test (a view, the
    /// app's start, a delegate of the system). The rule itself is proven
    /// where it is run; here stands that the surface still asks it, by the
    /// name of the rule alone.
    @Suite struct RuleCallersFenceTests {
        struct Wire: Sendable {
            let rule: String
            /// How often each surface asks at least.
            let surfaces: [String: Int]
            let without: String
        }

        static let wires: [Wire] = [
            Wire(rule: "RadioPopularTitle.text(", surfaces: ["Sources/Views/Radio/RadioView.swift": 1],
                 without: "the national row names its country with a preposition"),
            Wire(rule: "stopWidgetPlayback()", surfaces: ["Sources/MaerApp.swift": 3],
                 without: "the start or the end of the app leaves the widget playing (the function and its two calls)"),
            Wire(rule: ".viewModel?.keepWaitingJump()", surfaces: ["Sources/MaerApp.swift": 1],
                 without: "the end of the app loses the place of a jump that still waits"),
            Wire(rule: "subscriptions.twinEpisode(of: lastId, showTitle: PodcastShowSources.knownTitle(",
                 surfaces: ["Sources/ViewModels/PlayerCoordinator.swift": 1],
                 without: "an episode another device plays is not found in the other feed of its show"),
            Wire(rule: "pushResult(asked:", surfaces: ["Sources/MaerApp.swift": 2],
                 without: "a silent push answers new data whatever it fetched (the function and its call)"),
            Wire(rule: "DownloadDestinations.pruned(", surfaces: ["Sources/Networking/FileDownloader.swift": 1],
                 without: "the start of the downloader writes a map it could not read"),
            Wire(rule: "ContinueRowsWriter.keepStanding(provider: { self.provider(for: $0) })", surfaces: ["Sources/AppSession.swift": 1],
                 without: "a switch of the sources leaves its titles in the rows of the widget"),
            Wire(rule: "ContinueBySource.sourceStands(", surfaces: ["Sources/Providers/ContinueRowsWriter.swift": 1],
                 without: "a switch of the sources drops the titles of a source not read yet"),
            Wire(rule: "handlePendingPodcastRequest()", surfaces: ["Sources/Views/LibraryView.swift": 3],
                 without: "a tap on a new episode before the library listens is never read"),
            Wire(rule: "BookPageRequest.take()", surfaces: ["Sources/Views/LibraryView.swift": 1],
                 without: "a book tapped in the device's search does not open"),
            Wire(rule: "SpotlightIndex.showsChanged()",
                 surfaces: ["Sources/AppSession.swift": 1, "Sources/Providers/ABSPodcastProvider.swift": 2,
                            "Sources/Providers/PodcastSubscriptions.swift": 1],
                 without: "a writer of the shows on offer leaves the device's search as it was"),
            Wire(rule: "LocalAddress.discardExport(", surfaces: ["Sources/Views/PodcastSourceView.swift": 1],
                 without: "a shared export stays on the device"),
            Wire(rule: "await LocalAddress.clearExportsAtStart()", surfaces: ["Sources/ViewModels/AppHousekeeping.swift": 1],
                 without: "the exports of an earlier run stay on the device"),
            Wire(rule: "chainAddress(name: name, homepage: homepage, stream: stream, known: known)",
                 surfaces: ["Sources/Views/Radio/RadioArtwork.swift": 1],
                 without: "a surface with a name alone asks the chain without homepage and stream"),
            Wire(rule: "SharedLink.content(trackId: itemId, title: title, artist: metadata.authorName, audioURL: nil)",
                 surfaces: ["Sources/Views/CatalogSourcePage.swift": 1],
                 without: "the stream address of a Jamendo track reaches a link"),
            Wire(rule: "await SharedLinkOpener.lookUpStation($0)", surfaces: ["Sources/Views/Radio/SharedStationLinkPage.swift": 1],
                 without: "Retry asks the catalog past its switch"),
            Wire(rule: "resolveStation: { await lookUpStation($0) }", surfaces: ["Sources/ViewModels/SharedLinkOpener.swift": 1],
                 without: "a link asks the catalog past its switch"),
            Wire(rule: "{ ExternalSources.isAllowed(ExternalSources.radioBrowser) }", surfaces: ["Sources/ViewModels/SharedLinkOpener.swift": 1],
                 without: "the lookup of a station asks no switch, or another one"),
            Wire(rule: "@ObservedObject private var held = DownloadManager.progress.held", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "the row that deletes everything does not hear that a download begins or ends"),
            Wire(rule: "Self.path(usesWiFi: path.usesInterfaceType(.wifi), isExpensive: path.isExpensive)",
                 surfaces: ["Sources/Networking/NetworkStatus.swift": 1],
                 without: "the hotspot of a phone counts as Wi-Fi again"),
            Wire(rule: "guard await onWiFi() else {", surfaces: ["Sources/Networking/DownloadManager.swift": 1],
                 without: "the missing tracks of a download load over cellular"),
            Wire(rule: "resolveCatalog: { await lookUpTitle($0) }", surfaces: ["Sources/ViewModels/SharedLinkOpener.swift": 1],
                 without: "a link to a title asks a catalog past its switch"),
            Wire(rule: "isAllowed: (ExternalSource) -> Bool = { ExternalSources.isAllowed($0) }", surfaces: ["Sources/ViewModels/SharedLinkOpener.swift": 1],
                 without: "the lookup of a title asks no switch"),
            Wire(rule: "allProviders.filter { asks($0) }", surfaces: ["Sources/ViewModels/GlobalSearchModel.swift": 1],
                 without: "the search decides past its rule which sources it asks"),
            Wire(rule: "Self.seedCleartextConsents()", surfaces: ["Sources/MaerApp.swift": 2],
                 without: "the start or the return to the app does not run the step of the update"),
            Wire(rule: "if phase == .active { Self.seedCleartextConsents() }", surfaces: ["Sources/MaerApp.swift": 1],
                 without: "a start before the first unlock never gets its step"),
            Wire(rule: "selection: $appearance.travelling(as: AppStorageKeys.appearance)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed appearance loses to an older one of another device"),
            Wire(rule: "AppStorageKeys.noteChoice(newValue, key: AppStorageKeys.skipInterval)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed skip width loses to an older one of another device"),
            Wire(rule: "AppStorageKeys.noteChoice(newValue, key: AppStorageKeys.musicSkipInterval)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed skip width of music loses to an older one of another device"),
            Wire(rule: "AppStorageKeys.noteChoice(Float(newValue), key: AppStorageKeys.defaultPlaybackRate)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed speed loses to an older one of another device"),
            Wire(rule: "AppStorageKeys.noteChoice(newValue, key: AppStorageKeys.smartRewind)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed rewind after a pause loses to an older one of another device"),
            Wire(rule: "AppStorageKeys.noteChoice(newValue, key: AppStorageKeys.autoPlayNextInSeries)", surfaces: ["Sources/Views/SettingsView.swift": 1],
                 without: "a changed choice to play the series on loses to an older one of another device"),
            Wire(rule: "RadioProvider.searchScope", surfaces: ["Sources/ViewModels/SearchDoor.swift": 1, "Sources/ViewModels/GlobalSearchModel.swift": 1],
                 without: "a search decides by itself what of radio it asks"),
            Wire(rule: "RadioSearchRule.scope(", surfaces: ["Sources/Providers/RadioProvider.swift": 1],
                 without: "the scope of a search is decided past the rule"),
            Wire(rule: "sourceToggle(\"Radio Catalog\", isOn: $radioOn.travelling(as: AppStorageKeys.radioEnabled))", surfaces: ["Sources/Views/SourceMapCard.swift": 1],
                 without: "the card of the sources has no switch for the station catalog"),
            Wire(rule: "Text(\"Your Own Stations\")", surfaces: ["Sources/Views/RadioSourceView.swift": 1],
                 without: "the radio page names its list otherwise"),
            Wire(rule: "CarPlayLayout.storesRead(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "before the first unlock the audiobooks count as read and empty"),
            Wire(rule: "CarPlayLayout.audiobooksSetUp(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "before the first unlock the audiobooks count as signed out"),
            Wire(rule: "CarPlayLayout.tabs(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "the car chooses its tabs itself"),
            Wire(rule: "CarPlayLayout.playerExtras(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "the car decides by itself who has a speed"),
            Wire(rule: "CarPlayLayout.upNext(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "each section of up next takes the whole limit of the list"),
            Wire(rule: "SharedRows.continueIds(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2, "Sources/Views/DriveModeView.swift": 1],
                 without: "the car or the drive mode has a Continue of its own"),
            Wire(rule: "SharedRows.playlists(at:", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2, "Sources/Views/HomeView.swift": 1, "Sources/Views/Music/PlaylistNameList.swift": 1],
                 without: "the car or the app has its own list of playlists"),
            Wire(rule: "SharedRows.newEpisodeIds(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 3, "Sources/Views/HomeView.swift": 1, "Sources/Views/PodcastsView.swift": 1],
                 without: "a surface has its own newest episodes"),
            Wire(rule: "SharedRows.showEpisodes(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "the car orders a show by itself"),
            Wire(rule: "SharedRows.musicRecentlyPlayed(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1, "Sources/Views/Music/MusicView.swift": 1],
                 without: "a surface has its own Recently Played"),
            Wire(rule: "SharedRows.musicPlaylists(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2, "Sources/Views/Music/MusicView.swift": 1],
                 without: "a surface has its own playlists"),
            Wire(rule: "SharedRows.playAlbum(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2, "Sources/Views/Music/MusicAlbumView.swift": 1],
                 without: "a surface starts an album by itself"),
            Wire(rule: "restoreAtColdStart(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1, "Sources/Views/LibraryView.swift": 1],
                 without: "a start by the car or the app has a path of its own"),
            Wire(rule: "playlistStore.$playlists", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a changed list does not reach the car"),
            Wire(rule: "libraryViewModel.$continueListening", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a changed Continue does not reach the car"),
            Wire(rule: "session.$sourcesVersion", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a changed source does not reach the car"),
            Wire(rule: "publisher(for: .radioStationsChanged)", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1, "Sources/Views/HomeView.swift": 1, "Sources/Views/MixedMediaPage.swift": 1],
                 without: "a changed station does not reach the car, Start or the page behind Listen Again"),
            Wire(rule: "publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)",
                 surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2],
                 without: "the first unlock does not reach the car"),
            Wire(rule: "queue.shownChanges", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 2],
                 without: "the running chapter of the queue does not reach the car"),
            Wire(rule: "ListeningRevision.shared.objectWillChange", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a changed stand does not reach the car"),
            Wire(rule: "subscriptions.objectWillChange", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a changed subscription does not reach the car"),
            Wire(rule: "downloads.stock.objectWillChange", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "the downloads pages of the car do not come and go"),
            Wire(rule: "template.updateSections(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a rebuilt list does not reach its page in the car"),
            Wire(rule: "tabBar.updateTemplates(", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "a rebuilt tab does not reach the car"),
            Wire(rule: "await library.sortedEntriesOffMain()", surfaces: ["Sources/CarPlay/CarPlaySceneDelegate.swift": 1],
                 without: "All Books in the car sorts on the main thread"),
            Wire(rule: "try await ResumeListeningIntent.run(itemId: itemId, bringsAppToFront: front)", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "Siri continues a title by a way of its own"),
            Wire(rule: "on: SiriDoors.coordinator, shuffled: shuffled)", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "a list started by Siri drops the shuffle"),
            Wire(rule: "shuffled: playbackAttributes.contains(.shuffle)", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "Siri ignores the word shuffle"),
            Wire(rule: "{ RadioStore.onHand() }", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "Siri finds no station"),
            Wire(rule: "{ PodcastShowSources.active() }", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "Siri finds no show"),
            Wire(rule: "{ RoutineQuery.lists() }", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "Siri finds no list"),
            Wire(rule: "Self.run(itemId: itemId) { try await Self.opensApp(self) }", surfaces: ["Sources/Models/WidgetShared.swift": 1],
                 without: "the widget's button starts by a way of its own"),
            Wire(rule: "{ PlayerSourceRouter.shared.open($0) }", surfaces: ["Sources/ViewModels/SharedLinkOpener.swift": 1],
                 without: "a link opens nothing"),
            Wire(rule: "Task { await SpotlightIndex.reconcile() }", surfaces: ["Sources/ViewModels/LibraryViewModel.swift": 1],
                 without: "a full list leaves the books of the device's search as they were"),
            Wire(rule: "await Self.prints(of: offer)", surfaces: ["Sources/AppShortcuts.swift": 1],
                 without: "a pass works its prints out by a second way"),
            Wire(rule: "var accessUnknown: Bool { client.accessUnknown }", surfaces: ["Sources/Providers/ABSPodcastProvider.swift": 1],
                 without: "an access not read yet counts as signed out for the server's podcasts"),
            Wire(rule: "@concurrent nonisolated static func clearExportsAtStart() async", surfaces: ["Sources/Views/LocalAddress.swift": 1],
                 without: "the start clears the exports on the main thread"),
            Wire(rule: "homepage: station.homepage, stream: station.streamURL",
                 surfaces: ["Sources/Views/Radio/RadioComponents.swift": 3, "Sources/Views/Radio/RadioArtwork.swift": 1,
                            "Sources/Views/Radio/RadioStationDetailView.swift": 1],
                 without: "a surface that holds the station gives the logo chain no address"),
            Wire(rule: "homepage: $0.homepage, stream: Optional($0.streamURL))",
                 surfaces: ["Sources/Views/Radio/RadioView.swift": 1, "Sources/Views/Radio/RadioGenreView.swift": 1],
                 without: "a page warms its logos without the stream"),
            Wire(rule: "name: name, homepage: homepage, stream: stream)", surfaces: ["Sources/Views/Radio/RadioArtwork.swift": 1],
                 without: "the tile gives the logo chain no stream"),
        ]

        static func findings(_ wire: Wire, in files: [TreeFile]) -> [String] {
            wire.surfaces.sorted { $0.key < $1.key }.compactMap { path, asked in
                let found = (files.first { $0.path == path }?.code ?? "").components(separatedBy: wire.rule).count - 1
                return found < asked ? "\(path) asks \(wire.rule) \(found) times, not \(asked): \(wire.without)" : nil
            }
        }

        @Test("each surface asks its rule", arguments: Self.wires)
        func theSurfaceAsks(_ wire: Wire) throws {
            let files = try Tree.shared.files(wire.surfaces.keys.sorted())
            Fence.wholeSet(files, offenders: files.map { $0.replacing(wire.rule, with: "fixedValue(") }) {
                Self.findings(wire, in: $0)
            }
        }

        /// What the start of the app runs for the person who waits, the
        /// closure of `AppHousekeeping.start(content:)`.
        private static func startContent(_ code: String) -> String? {
            guard let start = code.range(of: "AppHousekeeping.start(content: {") else { return nil }
            let rest = Array(code[code.index(before: start.upperBound)...].utf8)
            return SwiftBrackets.closing(rest, from: 0).map { String(decoding: rest[...$0], as: UTF8.self) }
        }

        /// A request made before the app ran finds no listener: nothing but
        /// the start itself carries it out, and only once the library is read.
        @Test("a continue asked by Siri, the quick action or the widget before the app ran is carried out in its start, after the library")
        func theColdStartCarriesTheRequest() throws {
            let library = try Tree.shared.files(["Sources/Views/LibraryView.swift"])
            let steps = ["await playerCoordinator.restoreAtColdStart(library: viewModel)", "await handlePendingResumeRequest()",
                         "await handlePendingPodcastRequest()"]
            func start(_ steps: [String]) -> TreeFile {
                .planted("AppHousekeeping.start(content: { \(steps.joined(separator: " ")) }, queues: { await handlePendingResumeRequest() })",
                         at: "Sources/Views/LibraryView.swift")
            }
            Fence.eachFile(library, offenders: [start([steps[0], steps[2]]), start([steps[1], steps[0], steps[2]]), start([])]) { file in
                guard let content = Self.startContent(file.squeezed) else { return ["no start of the app found"] }
                let places = steps.map { content.ranges(of: $0).first?.lowerBound }
                let missing = zip(steps, places).filter { $0.1 == nil }.map { "the start does not run \($0.0)" }
                let known = places.compactMap { $0 }
                return missing + (known == known.sorted() ? [] : ["the start runs a request before the library is read"])
            }
        }
    }
}
