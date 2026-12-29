// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Calls that reach their rule only inside a view, a request or a
    /// callback of the system, where no case of the app's tests can pull
    /// them. What the called rule answers has its own cases.
    @Suite struct KeptWireFenceTests {
        struct Wire: Sendable, CustomTestStringConvertible {
            let path: String
            /// The call, its white space as one space.
            let form: String
            /// How often it stands: a further place is a finding too.
            let times: Int
            let promise: String

            init(_ path: String, _ form: String, times: Int = 1, _ promise: String) {
                self.path = path
                self.form = form
                self.times = times
                self.promise = promise
            }

            var testDescription: String { "\(path): \(promise)" }
        }

        static let wires: [Wire] = [
            // The stream and its plan
            Wire("Sources/ViewModels/PlayerViewModel.swift", #"if ServerHeaders.needsPlan(url) || SignInReach.rides(in: url) { return true } return provider.streamAuthHeaders(forItemId: self.item?.id ?? "", to: url)?.isEmpty == false"#,
                 "a stream with server headers or a sign-in, also one in its address, is planned before it is built"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "guard let sourceHeaders = await signIn(url) else { return .waiting }",
                 "a plan waits for a sign-in that cannot be read yet"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "guard byServer == .plain, !sourceHeaders.isEmpty || SignInReach.rides(in: url) else { return byServer } return await SignInStream.plan(for: url, sourceHeaders: sourceHeaders, signIn: signIn)",
                 "a sign-in asks for the end of its stream, too"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "currentTrackIndex = startIndex planWindow(from: startIndex)",
                 "the built queue asks the tracks it needs soon"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "let urls = StreamPlanner.window(from: index, count: tracks.count)",
                 "what is asked ahead is the window, never all tracks"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "if index > startIndex, let url = resolveTrackURL(index: index) { streamPlanner?.askAgainIfUnplanned(url) } if let url = resolveTrackURL(index: index), awaitsPlan(url) { queueAppendIndex = index break }",
                 "the queue ends before a track whose plan is still asked"),
            Wire("Sources/ViewModels/TrackRequest.swift", "let needsPlan = serverNeedsPlan || headers?.isEmpty == false || SignInReach.rides(in: url)",
                 "no track with a sign-in is built at an address whose end was not asked"),
            Wire("Sources/ViewModels/TrackRequest.swift", "guard needsPlan else { return headers.map { .stream(url, headers: $0) } ?? .waitsForSignIn }",
                 "a stream that needs no plan is built from its address"),
            Wire("Sources/ViewModels/TrackRequest.swift", "case nil: return .planNotAsked(signInReadable: readable)",
                 "a stream that needs a plan is not built without one"),
            // Server headers and sign-ins
            Wire("Sources/Networking/Retry.swift", "redirects ?? RedirectGuard.following(carriesServerHeaders: carriesServerHeaders)",
                 "a socket without a guard of its own takes the redirect rule"),
            Wire("Sources/Networking/Retry.swift", "completionHandler(ServerHeaders.redirected(",
                 "the guard passes the rule of the headers on"),
            Wire("Sources/Networking/ServerHeaders.swift", "guard let end = try await self.end(of: ServerHeaderRule.applied(request, entries: entries), server: server) else { return .unanswered",
                 "a plan whose end was not answered says so"),
            Wire("Sources/Networking/FileDownloader.swift", "if server != nil || rides { guard let end = try await endUnderTime(of: identified, server: server) else { throw URLError(.cannotConnectToHost, userInfo: [Self.neverAsked: true])",
                 "a download whose end is unknown is not sent with the headers or a sign-in in its address"),
            Wire("Sources/ViewModels/AuthViewModel.swift", "let trial = Self.makeClient(baseURL: url, token: nil)",
                 "a sign-in is tried on a client of its own"),
            Wire("Sources/ViewModels/AuthViewModel.swift", "_ = try await trial.fetchLibraries()",
                 "the tried client answers before the shared one changes"),
            Wire("Sources/Providers/JellyfinProvider.swift", "keep(signed.userName) guard !ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.jellyfinServerURLValue, fromUser: AppStorageKeys.jellyfinUsernameValue, toAddress: client.serverURL, toUser: signed.userName) else { return FormSecret.jellyfin.notStoredSentence ?? ErrorSentence.notStored(status: nil) } storeToken(signed.token)",
                 "a sign-in keeps its user with its token"),
            Wire("Sources/Views/JellyfinSourceView.swift", "password = JellyfinProvider.passwordAfterAddress(address, user: newUser, typed: password, isTyped: passwordTyped) guard !Self.secret.outlives(",
                 "a password of the former address is not sent to another one"),
            Wire("Sources/Views/SubsonicSourceView.swift", "password = SubsonicProvider.passwordAfterAddress(address, user: newUser, typed: password, isTyped: passwordTyped) guard !Self.secret.outlives(",
                 "a password of the former address is not sent to another one"),
            Wire("Sources/Views/JellyfinSourceView.swift", "JellyfinProvider.forgetAccessOnDrop(to: address) JellyfinProvider.forgetAccessOnSwitch(to: address, user: newUser) if !trimmedURL.isEmpty { AppStorageKeys.jellyfinServerURLValue = trimmedURL }",
                 "another address forgets the access of the former one before it is stored"),
            Wire("Sources/Views/SubsonicSourceView.swift", "SubsonicProvider.forgetKeyChoiceOnDrop(to: address) SubsonicProvider.forgetAccessOnSwitch(to: address, user: newUser) if !trimmedURL.isEmpty { AppStorageKeys.subsonicServerURLValue = trimmedURL }",
                 "another address forgets the access of the former one before it is stored"),
            Wire("Sources/ViewModels/AuthViewModel.swift", "if another { await leaveFormerAccount(keepsMarks: !switched || goesOn) }",
                 "only another person's sign-in forgets the former account"),
            Wire("Sources/Views/PodcastSourceView.swift", "if !AppStorageKeys.setPodcastIndexSecret(newValue)",
                 "a secret that was not stored is said"),
            Wire("Sources/Networking/PodcastServerSave.swift", "feed: feed, account: AccountStamp.now(of: showId))",
                 "a save to the server remembers the account from the tap on"),
            Wire("Sources/Networking/PodcastServerSave.swift", "guard let serverId = appeared, !Self.isLeft(info.account, of: info.showId) else { return }",
                 "a save asks the account again after the server was awaited"),
            Wire("Sources/Networking/PodcastServerSave.swift", "duration: info.feed.duration, account: info.account)",
                 "the hand over carries the account of the save"),
            Wire("Sources/Networking/PodcastFeedAuth.swift", "access(feedKey: feedKey)", times: 2,
                 "the sign-in of a feed is read at its one place"),
            Wire("Sources/ViewModels/AuthViewModel.swift", "ServerLeaving.forgetConsent(",
                 "signing out forgets the consent to an open address: Audiobookshelf"),
            Wire("Sources/Networking/GPodderSync.swift", "ServerLeaving.forgetConsent(AppStorageKeys.gpodderServerURLValue)",
                 "signing out forgets the consent to an open address: gpodder"),
            Wire("Sources/Networking/PinchflatClient.swift", "ServerLeaving.forgetConsent(address)",
                 "signing out forgets the consent to an open address: Pinchflat"),
            Wire("Sources/Networking/PinchflatClient.swift", "ServerLeaving.forgetConsent(former, for:",
                 "a new address forgets the consent to the one left: Pinchflat"),
            Wire("Sources/Networking/GPodderSync.swift", "ServerLeaving.forgetConsent(AppStorageKeys.gpodderServerURLValue, for:",
                 "a new address forgets the consent to the one left: gpodder"),
            Wire("Sources/Providers/SubsonicProvider.swift", "ServerLeaving.forgetConsent(former, for:",
                 "a new address forgets the consent to the one left: Subsonic"),
            Wire("Sources/Providers/JellyfinProvider.swift", "ServerLeaving.forgetConsent(former, for:",
                 "a new address forgets the consent to the one left: Jellyfin"),
            Wire("Sources/Providers/NamedMove.swift", "ServerLeaving.forgetConsent(account.server, for:",
                 "a new address forgets the consent to the one left: the named address"),
            Wire("Sources/Models/CleartextAddress.swift", "LocalNetworkAccess.isLocal(host:",
                 "the private ranges come from the one rule"),
            Wire("Sources/Networking/FeedKeyStore.swift", "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly",
                 "the key of the feeds stays on this device"),
            Wire("Sources/Networking/OutwardServerTag.swift", "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly",
                 "the salt of the tags stays on this device"),
            // The sync
            Wire("Sources/Networking/MaerPlaylistCloudSync.swift", "startCarrier(by: caller)",
                 "a runner starts its new carrier after the change: playlists"),
            Wire("Sources/Networking/PlaybackClaimSync.swift", "startCarrier(by: caller)",
                 "a runner starts its new carrier after the change: claims"),
            Wire("Sources/Networking/UserChoiceCloudSync.swift", "startCarrier(by: caller)",
                 "a runner starts its new carrier after the change: choices"),
            Wire("Sources/Networking/PodcastCloudSync.swift", "startCarrier(by: caller)",
                 "a runner starts its new carrier after the change: podcasts"),
            Wire("Sources/Models/ListeningStats.swift", "startCarrier(by: caller)",
                 "a runner starts its new carrier after the change: statistics"),
            Wire("Sources/Networking/MaerSyncCarriers.swift", "failing.record(MaerSyncFailing.outcome(of: error), on: what, at: Date(timeIntervalSince1970: clock()))",
                 "every way to the service records its answer"),
            Wire("Sources/Networking/UserChoiceCloudSync.swift", "UserChoiceMerge.recentElements(",
                 "the recent choices are merged by the rule"),
            Wire("Sources/Networking/GPodderSync.swift", "noteReconciled(batched: outcome.pulledGuids, before: outcome.before)",
                 "a pull hands on what stood before it"),
            // Player and resume
            Wire("Sources/ViewModels/PlayerViewModel.swift", "var titleStep: RemoteCommandRule.AppStep { RemoteCommandRule.appStep(for: RemoteCommandRule.kind(forItem: item?.id, markedForm: playingForm)) }",
                 "what a step turns is asked of the rule of the remote commands"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "switch titleStep { case .title: Haptics.tap() jumpToAdjacentTrack(forward: forward)",
                 "the step of the app turns a title where the rule says so"),
            Wire("Sources/ViewModels/PlayerViewModel.swift", "PlaybackRateRule.kept(rate)",
                 "a speed is kept inside the range"),
            Wire("Sources/ViewModels/PlayerCoordinator.swift", "guard Self.jumpStands(opened: item.id, active: activeItem?.id, loaded: viewModel?.item?.id), let model = viewModel else {",
                 "a jump after an open stands only at its own title"),
            Wire("Sources/ViewModels/PlayerCoordinator+Resume.swift", "sayOpenFailure(String(localized: missing.sentence), cause: missing.cause, title: nil)",
                 "a missing title is said with the sentence of the rule"),
            Wire("Sources/CarPlay/CarPlaySceneDelegate.swift", "await session.playerCoordinator.restoreAtColdStart(library: session.libraryViewModel)",
                 "a cold start in the car restores like the app"),
            Wire("Sources/ViewModels/PlaybackNotices.swift", "NoticeRule.answer(notice.kind).pillExpires",
                 "whether a pill leaves by itself is asked of the rule"),
            Wire("Sources/ViewModels/PlaybackNotices.swift", "if held != next.held { held = next.held }",
                 "a held error is published only when it changes"),
            // Rows, widget and downloads
            Wire("Sources/Providers/ContinueRowsWriter.swift", "if WidgetRows.passMovesTitle(oldPassAtMs: previous?.passAtMs, newPassAtMs: passAtMs, snapshot: WidgetSnapshot.load()) { reload() }",
                 "the widget reloads where a pass moves its title"),
            Wire("Sources/Providers/ContinueRowsWriter.swift", "ContinueBySource.sourceStands(available: source.isAvailable, accessUnknown: source.accessUnknown)",
                 "a source whose access is unknown keeps its rows"),
            Wire("Sources/Providers/ContinueRowsWriter.swift", "dropSnapshot(ifOwnedBy: owns) guard !allRows else { await write([],",
                 "a server that left takes its snapshot and its rows along"),
            Wire("Sources/Views/HomeView.swift", "lateMusic.beginPass()",
                 "a pass of the start page begins before its late answers"),
            Wire("Sources/ViewModels/SharedRows.swift", "RecentlyPlayedRow.ownListTimes(",
                 "the row and the car order the own lists by one rule"),
            Wire("Sources/ViewModels/SharedRows.swift", "RadioStore.recentTimes(",
                 "the row and the car order the stations by one rule"),
            Wire("Sources/Providers/AudiobookPreloader.swift", "if AudiobookPreload.mayLoad(enabled: enabled, onWiFi: onWiFi) {",
                 "books are loaded ahead only where the rule allows it"),
            Wire("Sources/Providers/AudiobookPreloader.swift", "AudiobookPreload.plan(",
                 "what is loaded ahead is the plan of the rule"),
            Wire("Sources/Views/Podcasts/PodcastHelpers.swift", "PodcastAutoDownloadRules.takes(", times: 2,
                 "the run leaves a download that a person paused"),
            Wire("Sources/Networking/FileDownloader.swift", "session.getAllTasks",
                 "the start clears what no task of the system carries"),
            Wire("Sources/Networking/FreeCatalogClients.swift", "metadataFlights.value(for: identifier)",
                 "two asks for the same metadata are one"),
            Wire("Sources/ViewModels/FreeCatalogLoader.swift", "rows.classical = await Self.picks(",
                 "the classical row takes probed picks"),
            Wire("Sources/ViewModels/CatalogStockService.swift", "CatalogStockRules.lastUpdatedLine(kept(surface)?.stock,",
                 "the date of the last update comes from the kept stock"),
            Wire("Sources/Providers/PodcastSubscriptions.swift", "mirroredGuidSet = Self.mirroredGuids(shows)",
                 "the mirrored episodes are counted once per stock"),
            Wire("Sources/Providers/ABSPodcastProvider.swift", "AppStorageKeys.set(Array(archivedShowIds), for: Self.archiveKey) changeToken += 1 if #available(iOS 27, *) { SpotlightIndex.showsChanged() }",
                 "an archived show leaves the search of the system"),
            Wire("Sources/Views/Podcasts/PodcastComponents.swift", "case .subscribed, .heldOnServer: PodcastRecommendationsStore.shared.remove",
                 "a recommendation leaves only once its show is held"),
            Wire("Sources/Providers/RoutinePlayback.swift", "return !start.items.isEmpty",
                 "the start of a routine answers whether something plays"),
            Wire("Sources/AppShortcuts.swift", "show = PodcastShowEntity(id: offer.showId, title: offer.showTitle)",
                 "an episode names its show as the offer does"),
            // What a surface shows
            Wire("Sources/Views/ABSSourceView.swift", "pendingSyncCount = SyncQueue.shared.sendableCount(where: ItemNamespace.isAudiobookshelf) + authViewModel.waitingBesideStands", times: 2,
                 "the page counts the marks and bookmarks that wait beside the stands"),
            Wire("Sources/Views/ABSSourceView.swift", "await AppHousekeeping.flushQueues(provider: coordinator.provider) let podcasts = AppSession.shared.absPodcastProvider if podcasts.showsRead { await podcasts.flushPendingPlayedWrites() } else { await podcasts.refresh() }",
                 "the page's button runs the pass that asks who signed in, and sends the marks, after a read of the shows where none came yet"),
            Wire("Sources/Providers/ServerLeaving.swift", "Artwork.forgetServerCovers(of: covers) (downloads ?? DownloadManager.shared).forgetHeld(ownedBy: owns) (player ?? AppSession.shared.playerCoordinator).endPlayback(ownedBy: owns, replaced: replaced) await ContinueRowsWriter.forgetServer(owns, allRows: allRows)",
                 "a server that leaves takes its covers and held downloads before the first wait, and its player ends before the rows forget"),
            Wire("Sources/Views/BookDetailScreen.swift", ".contextMenu { coverDownloadMenu }", times: 4,
                 "every layout of the book page downloads on the long press of its cover"),
            Wire("Sources/Views/CoverBadge.swift", #"Image(systemName: Self.symbol) .font(.system(size: diameter)) .frame(width: diameter, height: diameter) .symbolRenderingMode(.palette) .foregroundStyle(.white, .clear) .glyphDisc() .accessibilityElement() .accessibilityLabel(Text("Downloaded")) } }"#,
                 "the downloaded mark is white on the disc of the tone and never grey: its whole drawing stands here"),
            Wire("Sources/Views/GPodderConflictResolutionView.swift", "private func displayName(feed: String, raw: String?, titles: [String: String]) -> String { Self.shownName(feed: feed, raw: raw, title: titles[feed]) }",
                 "a row of the conflict reads the table of titles and searches no subscription: its whole body stands here"),
            Wire("Sources/Views/Music/MusicLibraryPages.swift", #"Button(role: .destructive) { deleting = true } label: { Label("Delete", systemImage: "trash") }"#,
                 "the menu of a playlist asks before it deletes"),
            Wire("Sources/Views/Music/MusicLibraryPages.swift", ".asksBeforeDeletingPlaylist(isPresented: $deleting) { store.delete(playlistId: playlistId)",
                 "the answer deletes the playlist of the page"),
            Wire("Sources/Views/GPodderSettingsView.swift", #"Button("Continue with this account…") { confirmsContinue = true }"#,
                 "the button asks before it takes the account"),
            Wire("Sources/Views/GPodderSettingsView.swift", #"Button("Disconnect gpodder", role: .destructive) { confirmsDisconnect = true }"#,
                 "the button asks before it disconnects"),
            Wire("Sources/Views/Podcasts/PodcastShowView.swift", "if let show = routineShow { Menu { ForEach(RoutineRule.offered(feedKey:",
                 "the page of a show offers its routines in one menu"),
            Wire("Sources/Views/Podcasts/PodcastShowView.swift", "if PodcastExplicit.marks(show: s.explicit) { ExplicitMark()",
                 "the page of a show carries the mark of the rule"),
            Wire("Sources/Views/Music/MusicView.swift", "StandardCoverMarks(kind: kind, availability: unavailable ? .offline : nil, coverSide: coverSide)",
                 "the marks of an album stand in one stack"),
            Wire("Sources/Views/Radio/RadioComponents.swift", "StandardCoverMarks(kind: kind, favourite: isFavorite, coverSide: width, cornerSide: cornerSide)",
                 "the marks of a station stand in one stack"),
            Wire("Sources/Views/Music/MusicView.swift", "musicDownload: item.id",
                 "the menu of a catalogue tile carries the download"),
            Wire("Sources/Views/Radio/RadioView.swift", "CategoryDeckGrid(entries: RadioCatalog.genres",
                 "the genres of the radio take the one deck"),
            Wire("Sources/Views/Radio/RadioArtwork.swift", "homepage: address.homepage, stream: address.stream)",
                 "the picture of a station is asked with its stream"),
            Wire("Sources/Models/RadioModels.swift", "station.variantList.contains(where: { $0.streamURL == selectedURL })",
                 "a chosen variant is known by its address"),
            Wire("Sources/Views/Music/ArchiveMusicPages.swift", "Text(area.headerNote) .font(.caption) .foregroundStyle(.secondary) .padding(.horizontal) .foldLeadingHalf()",
                 "the introduction of a music area keeps left of the fold"),
            Wire("Sources/Views/CatalogSourcePage.swift", "Text(note) .font(.caption) .foregroundStyle(.secondary) .padding(.horizontal) .foldLeadingHalf()",
                 "the introduction of a source keeps left of the fold"),
            Wire("Sources/Views/TabContentLayout.swift", ".accessibilityElement(children: .combine) .foldLeadingHalf() } }",
                 "the note on the rights keeps left of the fold"),
            Wire("Sources/Views/LibraryView.swift", "DriveModeView(coordinator: playerCoordinator, libraryViewModel: viewModel) .noScrollBars()",
                 "the drive mode takes the rule of the scroll bars"),
            Wire("Sources/Views/SearchScreen.swift", #"RetryPill(identifier: "search-drill-retry")"#,
                 "a failed level of the search offers the one retry"),
        ]

        @Test("the call stands where its rule needs it", arguments: wires)
        func theCallStands(_ wire: Wire) throws {
            let file = try Tree.shared.file(wire.path)
            let cut = TreeFile(path: wire.path, text: file.squeezed.replacingOccurrences(of: wire.form, with: "fixed"))
            Fence.eachFile([file], offenders: [cut]) { file in
                let found = file.squeezed.components(separatedBy: wire.form).count - 1
                return found == wire.times ? [] : ["\(wire.form) stands \(found) times: \(wire.promise)"]
            }
        }

        /// Ways past a rule that were taken out, each with what stands in
        /// its place.
        static let gone: [(form: String, instead: String)] = [
            ("await endAddress(of: request) ?? url", "a download whose end is unknown ends, it does not take its own address"),
            ("albumTimes: RecentlyPlayedRow.albumTimes(", "the times of the albums come from the shared rows"),
            ("albumTimes: RecentlyPlayedRow.deviceTimes(", "the times of the albums come from the shared rows"),
            ("await SpotlightIndex.forget()", "a server leaves without waiting for the search of the system"),
            ("OfflineUnavailableBadge().padding(5)", "the marks of a cover stand in their one stack"),
            (".offlineUnavailableBadge(", "the marks of a cover stand in their one stack"),
            (".overlay(alignment: .topTrailing) { PremiumLockBadge(", "the marks of a cover stand in their one stack"),
            ("playerCoordinator.shufflePlay(", "a page shuffles through the one button"),
            ("seedShow?.id ?? feedURL", "the page of a show has one id"),
            ("AlbumDownloadButton", "the download of an album stands in the menu of its page"),
            ("episode-row-download", "the row of an episode downloads by its menu"),
        ]

        @Test("a way that was taken out does not come back", arguments: gone.indices)
        func theWayIsGone(_ index: Int) throws {
            let way = Self.gone[index]
            let planted = TreeFile(path: "Sources/Views/Planted.swift", text: "let x = \(way.form)")
            try Fence.eachFile(try Tree.shared.shipped(), offenders: [planted]) { file in
                file.squeezed.contains(way.form) ? ["\(way.form) is back: \(way.instead)"] : []
            }
        }
    }
}
