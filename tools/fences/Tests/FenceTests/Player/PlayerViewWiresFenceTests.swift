// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The decisions of the player that a view, the system or a log asks for
    /// where no test can see them ask: each falls in its one function, and
    /// exactly the places named here ask it. A place that stops asking, and a
    /// new one that asks beside them, are both findings.
    @Suite struct PlayerViewWiresFenceTests {
        struct Wire: Sendable, CustomTestStringConvertible {
            /// How the decision is asked, in code without line breaks.
            let ask: String
            /// The files that ask it, and how often each does.
            let places: [String: Int]
            var testDescription: String { ask }
        }

        static let wires: [Wire] = [
            Wire(ask: "PlaybackBarControls.titleWidth(", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: "PlaybackBarControls.groupGap", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: "PlaybackBarControls.wide(", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: "NowPlayingPresentation.miniLead(", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: "NoticePlacement.heldOutsidePill(shown: notices.shown, held: notices.held)", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: ".barWords", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: "NoticePlacement.linesUnderControls(shown: notices.shown, held: notices.held, pillHasRoom: pillHasRoom, error: error)",
                 places: ["ResumeMessageBanner.swift": 1]),
            Wire(ask: "ControlsNoticeLines(notices: coordinator.notices, error: viewModel.errorMessage)", places: ["PlayerView.swift": 1]),
            // The pill takes only its own capsule; its tap opens the question,
            // the switches of the sources or the log, and the log hangs on what stays when the pill goes.
            Wire(ask: ".contentShape(shape) .onTapGesture { if Self.opensQuestion(hint, canDecide: onDecision != nil) { onDecision?() } else if hint.leadsToSources { SourcesLink.open() } else { showsLog = true } }",
                 places: ["ResumeMessageBanner.swift": 1]),
            Wire(ask: ".animation(.easeInOut(duration: 0.5), value: notices.shown) .sheet(isPresented: $showsLog)", places: ["ResumeMessageBanner.swift": 1]),
            // In the full player the pill takes the height of its sentence and
            // is measured without a slot too, unseen and out of reach.
            Wire(ask: "ResumeMessageBanner(notices: coordinator.notices) .fixedSize(horizontal: false, vertical: true) .onGeometryChange(",
                 places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: "let unseen = slot == nil", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: ".opacity(unseen ? 0 : 1) .takesInput(!unseen)", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: "NoticeLogView(", places: ["ResumeMessageBanner.swift": 1, "SettingsView.swift": 1]),
            Wire(ask: "if PlayerGrabHandle.shows(besideColumn: columnPlacement != nil) { grabHandle }", places: ["FullPlayerOverlay.swift": 1]),
            // Closing the player: by the pull, by the handle, by VoiceOver.
            Wire(ask: "PlayerDismiss.closes(", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: ".highPriorityGesture(dismissGesture(minimumDistance: 0, onHandle: true))", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: ".accessibilityAction(.escape) { slideOutAndDismiss() }", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: "Self.height(held: hold.held)", places: ["PlatformScrubber.swift": 1]),
            Wire(ask: "ScrubberMath.stepped(", places: ["PlatformScrubber.swift": 1]),
            // What the player and the bar show while a title changes, and
            // that a held one takes no input of any kind.
            Wire(ask: "coordinator.screenContent(holdsShown: shown != nil)", places: ["PlayerScreen.swift": 1]),
            Wire(ask: "isLoading: isChangingTitle, loadError: loadError, holdsShown: holdsShown", places: ["PlayerScreen.swift": 1]),
            Wire(ask: "case .player, .held: if let session = displayed {", places: ["PlayerScreen.swift": 1]),
            Wire(ask: ".takesInput(content == .player)", places: ["PlayerScreen.swift": 1]),
            Wire(ask: "allowsHitTesting(takes) .accessibilityHidden(!takes)", places: ["LibraryView.swift": 1]),
            Wire(ask: "playerCoordinator.screenContent(holdsShown: miniShown != nil)", places: ["LibraryView.swift": 1]),
            Wire(ask: "controlsLive: miniContent == .player", places: ["LibraryView.swift": 1]),
            Wire(ask: "if let session = miniDisplayed { MiniPlayerBar(", places: ["LibraryView.swift": 1]),
            Wire(ask: "onOpenQueue: onOpenQueue) .takesInput(controlsLive)", places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: ".onChange(of: coordinator.screenContent == .nothing, initial: true)", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: "if isEmpty { slideOutAndDismiss() }", places: ["FullPlayerOverlay.swift": 1]),
            // The words of the song before go before the next one's are asked.
            Wire(ask: "await songWords.show(viewModel.currentMusicSong.map { song in", places: ["PlayerView.swift": 1]),
            // What moves the line of what plays next hangs on the controls,
            // which always stand; a tap on repeat changes the answer too.
            Wire(ask: "{ controlsColumn } .task(id: \"\\(viewModel.item?.id ?? \"-\")-\\(repeatMode)\") { upNext.follow {", places: ["PlayerView.swift": 1]),
            Wire(ask: "scrubberSpan.landing(position: scrubValue, held: scrubGrip, now: scrubberGrip)", places: ["PlayerView.swift": 1]),
            // VoiceOver hears the lines of the bars, also of the folded one.
            Wire(ask: "coverWithProgressRing .accessibilityHidden(true)", places: ["MiniPlayerBar.swift": 1]),
            // The time left of the sleep timer is named, a second time beside
            // the title's own; only the moon tells them apart for the eye.
            Wire(ask: ".accessibilityLabel(Text(verbatim: \"\\(String(localized: \"Sleep\")), \\(DurationText.remaining(seconds: sleep))\"))",
                 places: ["MiniPlayerBar.swift": 1]),
            Wire(ask: ".accessibilityLabel(Text(verbatim: Self.spoken(title: title, fill: fill).label))", places: ["IdleMiniBar.swift": 1]),
            Wire(ask: ".accessibilityValue(Self.spoken(title: title, fill: fill).value", places: ["IdleMiniBar.swift": 1]),
            Wire(ask: "BookmarkSheetState.empty(answered: answered, kept: kept)", places: ["BookmarksSheet.swift": 1]),
            Wire(ask: "watchForSoundWithoutBar(newViewModel)", places: ["PlayerCoordinator.swift": 1]),
            // The one channel of notices, drawn over the library and the player.
            Wire(ask: "ResumeMessageBanner(notices: playerCoordinator.notices, onDecision: openFullPlayer)", places: ["LibraryView.swift": 1]),
            Wire(ask: "ResumeMessageBanner(notices: coordinator.notices)", places: ["FullPlayerOverlay.swift": 1]),
            Wire(ask: "PlayerDismissZones.noticeSlot(", places: ["FullPlayerOverlay.swift": 1]),
            // Up Next shows every entry, also one no source resolves.
            Wire(ask: "guard SyncCarried.resolvesOnDemand(", places: ["PlayQueueView.swift": 1]),
            Wire(ask: "} else if let reason = router.resolve(id, nil).reason {", places: ["PlayQueueView.swift": 1]),
            // The title keys: named and stepped by one rule, each key by its
            // own side of it.
            Wire(ask: "RemoteCommandRule.keyLabels(for: viewModel.titleStep)", places: ["PlayerView.swift": 2, "MiniPlayerBar.swift": 1]),
            Wire(ask: "Image(systemName: \"backward.end.fill\").font(.title3) } .disabled(viewModel.chapters.isEmpty) .opacity(viewModel.chapters.isEmpty ? 0.3 : 1) .accessibilityLabel(Text(RemoteCommandRule.keyLabels(for: viewModel.titleStep).back))",
                 places: ["PlayerView.swift": 1]),
            Wire(ask: "Image(systemName: \"forward.end.fill\").font(.title3) } .disabled(viewModel.chapters.isEmpty) .opacity(viewModel.chapters.isEmpty ? 0.3 : 1) .accessibilityLabel(Text(RemoteCommandRule.keyLabels(for: viewModel.titleStep).forward))",
                 places: ["PlayerView.swift": 1]),
            Wire(ask: ".stepTitle(forward:", places: ["FullPlayerOverlay.swift": 1, "PlayerView.swift": 3, "MiniPlayerBar.swift": 2]),
            // Repeat: in the player, in the car, at the system, at the end.
            Wire(ask: "RepeatButton(", places: ["PlayerView.swift": 1]),
            Wire(ask: "CPNowPlayingRepeatButton", places: ["CarPlaySceneDelegate.swift": 1]),
            Wire(ask: "changeRepeatModeCommand", places: ["PlayerViewModel+NowPlaying.swift": 2]),
            Wire(ask: "RepeatRule.step(", places: ["PlayerCoordinator.swift": 1]),
            // Continue from outside: every way through the one door, with
            // one answer when nothing is found.
            Wire(ask: "ResumeLinkCheck.ask(in:", places: ["LibraryView.swift": 1]),
            Wire(ask: "if case .title(let id) = ask { ResumeRequest.pendingItemId = id } else { ResumeRequest.askContinue() }",
                 places: ["LibraryView.swift": 1]),
            Wire(ask: "guard ResumeAsk.stillStands(askedAt: ResumeRequest.askedAt, now: Date()) else {", places: ["LibraryView.swift": 1]),
            Wire(ask: "playerCoordinator.resume(namedItemId: named, by: .view, library: viewModel)", places: ["LibraryView.swift": 1]),
            Wire(ask: "if target.findsNothing { playerCoordinator.sayNothingToResume() }", places: ["LibraryView.swift": 1]),
            Wire(ask: "ResumeListeningIntent.handler = { itemId in let target = await AppSession.shared.playerCoordinator.resume(namedItemId: itemId, by: .command) return !target.findsNothing }",
                 places: ["MaerApp.swift": 1]),
            Wire(ask: "ResumeListeningIntent.saysNothing = { AppSession.shared.playerCoordinator.sayNothingToResume() }", places: ["MaerApp.swift": 1]),
            Wire(ask: "if AppSession.shared.playerCoordinator.findsNothingToContinue {", places: ["AppShortcuts.swift": 1]),
            Wire(ask: "throw ResumeAsk.Refusal(ResumeTarget.Missing.noLastPlayed.sentence)", places: ["AppShortcuts.swift": 1]),
            Wire(ask: "ResumeRequest.pendingItemId = book.itemId", places: ["AppShortcuts.swift": 1]),
            Wire(ask: "allowsShowNewest: true", places: ["PlayerCoordinator.swift": 1]),
            // The question about a lower progress: its words, its safe
            // choice as the default, its tint between the player and the sheets.
            Wire(ask: "ServerConflictWords.asks(conflictItemId: viewModel.shownConflict?.itemId, shownItemId: viewModel.item?.id)",
                 places: ["PlayerView.swift": 1]),
            Wire(ask: "ServerConflictWords.of(saved: conflict.serverTime, current: conflict.localTime", places: ["PlayerView.swift": 1]),
            Wire(ask: "Button(words.keep, role: .cancel) { viewModel.cancelAndRestoreServerPosition(of: asked) } .keyboardShortcut(.defaultAction) Button(words.setBack, role: .destructive)",
                 places: ["PlayerView.swift": 1]),
            Wire(ask: ".tint(playerTint) .alert(", places: ["PlayerView.swift": 1]),
            Wire(ask: ".tint(Self.decisionText(dark: colorScheme == .dark)) .task(id: shownCoverURL)", places: ["PlayerView.swift": 1]),
            // The sound: one choice for the player, the device and the default.
            Wire(ask: "SoundChoiceSections(setting:", places: ["SoundViews.swift": 3]),
            Wire(ask: "SoundCurveView(setting: shownSetting)", places: ["SoundViews.swift": 1]),
            Wire(ask: "SoundCurve.curve(setting, count: Self.samples)", places: ["SoundViews.swift": 1]),
            Wire(ask: ".accessibilityValue(Text(verbatim: Self.words(SoundCurve.changes(setting))))", places: ["SoundViews.swift": 1]),
            Wire(ask: "SoundSettingsWrite.save(", places: ["SoundViews.swift": 4]),
            Wire(ask: "coordinator.viewModel?.followSoundRoute(notingRoute: false)", places: ["SoundViews.swift": 1]),
            Wire(ask: "SoundSurface.choosing(preset: preset.id, in: setting)", places: ["SoundViews.swift": 1]),
            Wire(ask: "AppStorageKeys.soundBookValue = ", places: ["PlayerViewModel+Sound.swift": 2, "SoundViews.swift": 1]),
            Wire(ask: "guard SoundReach.shouldTry(isRadio: isRadio, setting: state.setting)", places: ["PlayerViewModel+Sound.swift": 1]),
            Wire(ask: "hangSound(on: item, isRadio: isRadio)", places: ["PlayerViewModel.swift": 1]),
            Wire(ask: "followSoundRoute(notingRoute: self.isPlaying)", places: ["PlayerViewModel.swift": 1]),
            Wire(ask: "followSoundRoute(notingRoute: true, hangsQueued: false)", places: ["PlayerViewModel.swift": 1]),
            // The sheet's own colours: it hangs inside the player, whose
            // words are white, and would be white on the light sheet.
            Wire(ask: ".foregroundStyle(Color.primary, Color.secondary, Color(uiColor: .tertiaryLabel))", places: ["SoundViews.swift": 1]),
            Wire(ask: "color: Color.primary)", places: ["SoundViews.swift": 1]),
            // The player's row at the accessibility sizes: symbols that keep
            // their words for VoiceOver, and grow no further than one step.
            Wire(ask: "if iconOnly || dynamicTypeSize.isAccessibilitySize { Image(systemName: \"slider.vertical.3\") .accessibilityLabel(Text(\"Effects\"))",
                 places: ["SoundViews.swift": 1]),
            Wire(ask: "} else if dynamicTypeSize.isAccessibilitySize { Image(systemName: symbol) .accessibilityLabel(Text(label))",
                 places: ["PlaybackMenus.swift": 1]),
            Wire(ask: ".accessibilityLabel(Text(\"Speed \\(text)\"))", places: ["PlaybackMenus.swift": 2]),
            // The end of the chapter is offered while one runs, by the player's own answer.
            Wire(ask: "if viewModel.canSleepUntilChapterEnd { Button(\"Until End of Chapter\")", places: ["PlaybackMenus.swift": 1]),
            Wire(ask: ".font(toolsAsSymbols ? .title3 : .footnote) .dynamicTypeSize(...DynamicTypeSize.accessibility1)", places: ["PlayerView.swift": 1]),
            // The rest each in one place.
            Wire(ask: "if !Self.keepsStationArtwork(of: stationArtworkItemId, for: item?.id) { stationArtwork = nil }", places: ["PlayerViewModel.swift": 1]),
            Wire(ask: "PlaybackTimeReader(clock: vm.clock)", places: ["DriveModeView.swift": 2]),
            Wire(ask: "AppSession.shared.musicProvider(for: itemId).lyrics(songId: songId)", places: ["Lyrics.swift": 1]),
            Wire(ask: "playerCoordinator.activeItem.map({ CatalogSongID.album(of: $0.id) }) == itemId", places: ["CatalogSourcePage.swift": 1]),
            Wire(ask: "ActiveAlbumPlayButton(viewModel: vm)", places: ["CatalogSourcePage.swift": 1, "MusicAlbumView.swift": 1]),
            Wire(ask: "let shown = self.isStopped ? WidgetSnapshot.load()?.itemId : self.item?.id guard Self.coverStillWanted(loaded: shown, requested: itemId) else { return }", places: ["PlayerViewModel+Widget.swift": 1]),
            Wire(ask: "publishProgress(itemId: itemId, fraction: completedFraction, trackEnd: true)", places: ["DownloadManager.swift": 1]),
            // The place another device takes over at. The app's one claim is
            // silent under a test, so no running case can read it.
            Wire(ask: "PlaybackClaimSync.shared.release( itemId: item.id, position: PlaybackClaimRules.releasePosition(wasPlaying: leavesAStand && namesAPlace, currentTime: currentTime),",
                 places: ["PlayerViewModel.swift": 1]),
            // The person did not press this pause: a play nobody heard leaves
            // the place of the device that takes over alone. No case reaches it,
            // the coordinator listens to the app's one claim.
            Wire(ask: "target.pause(caller: \"takeover\", byThePerson: false)", places: ["PlayerCoordinator.swift": 1]),
            // A title that starts over unheard, or goes to another device's
            // place, names none to the others.
            Wire(ask: "position: namesAPlace ? currentTime : nil,", places: ["PlayerViewModel.swift": 2]),
            Wire(ask: "private var namesAPlace: Bool { !startsOverUnheard && adoptionOnTheWay == nil && !holdsAnothersPlace }", places: ["PlayerViewModel.swift": 1]),
            // A round that lands after another sync account took the stock
            // tells neither it nor gpodder.
            Wire(ask: "position: written.position, duration: length, epoch: standEpoch)", places: ["PlayerViewModel+Sync.swift": 1]),
            // The clock counts what is heard after a missed place. The cases
            // hand the clock in and do not run through the tick.
            Wire(ask: "self.missedPlaceSounds(to: newTime)", places: ["PlayerViewModel.swift": 1]),
            Wire(ask: ".description(\"The last thing you played, one tap away.\")", places: ["ContinueListeningWidget.swift": 1]),
            // Lines a report from a device is read by, and nothing else shows.
            Wire(ask: "Logger.player.notice(\"OPEN unresolved", places: ["PlayerCoordinator.swift": 1]),
            Wire(ask: "if !error.isCancellation { Logger.player.notice(\"RESOLVE detail failed", places: ["AppSession.swift": 1]),
            Wire(ask: "noteHeld(origin, item.id, because: \"", places: ["PlayerViewModel+Sync.swift": 9]),
            Wire(ask: "Logger.player.notice(\"SYNC held origin=\\(origin.rawValue, privacy: .public) item=\\(itemId, privacy: .private(mask: .hash)): \\(reason, privacy: .public)\")",
                 places: ["PlayerViewModel+Sync.swift": 1]),
            Wire(ask: "self.noteRemoteCommand(\"skipForward\")", places: ["PlayerViewModel+NowPlaying.swift": 1]),
            Wire(ask: "self.noteRemoteCommand(\"skipBackward\")", places: ["PlayerViewModel+NowPlaying.swift": 1]),
            Wire(ask: "noteRemoteCommand(forward ? \"nextTrack\" : \"previousTrack\")", places: ["PlayerViewModel+NowPlaying.swift": 1]),
        ]

        @Test("each decision of the player's views falls in its function, asked by exactly the views named", arguments: wires)
        func theViewsAsk(wire: Wire) throws {
            let files = try Tree.shared.shipped()
            let first = try #require(wire.places.keys.sorted().first)
            let asking = try #require(files.first { $0.name == first }, "\(first) is gone")
            let deaf = TreeFile(path: asking.path, text: asking.squeezed.replacingOccurrences(of: wire.ask, with: "fixed("))
            let beside = TreeFile(path: "Sources/Views/Beside.swift", text: "let x = \(wire.ask)next")
            try Fence.wholeSet(files, offenders: [deaf, beside]) { files in
                var found: [String: Int] = [:]
                for file in files {
                    let count = file.squeezed.components(separatedBy: wire.ask).count - 1
                    if count > 0 { found[file.name, default: 0] += count }
                }
                return StockDrift.findings(counts: found, stock: wire.places)
            }
        }
    }
}
