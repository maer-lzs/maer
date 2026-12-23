// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

struct PlayerView: View {
    /// The colour of what plays, for the view of the type colours.
    @Environment(\.playingTint) private var playingTint
    @Environment(\.catalogFacts) private var catalogFacts
    @Environment(\.itemRouter) private var router
    @ObservedObject var viewModel: PlayerViewModel
    /// The coordinator, handed in by `PlayerScreen` and NOT observed: the
    /// page only acts on it (queue, radio, mark finished) and pulls the up
    /// next preview in its own task.
    let coordinator: PlayerCoordinator
    /// The entry's cover.
    let coverURL: URL?
    /// The cover on screen: the playing song's where it has its own (a song
    /// inside a playlist), else the entry's.
    private var shownCoverURL: URL? { viewModel.songCoverURL ?? coverURL }
    /// Progress of the drag-down gesture (0…1) from the overlay presentation.
    /// Fades out the opaque background while dragging so the library shows
    /// through behind it. 0 = at rest (immersive, unchanged).
    var dragProgress: CGFloat = 0
    /// Corner radius of the overlay sheet (from the presentation). Clips the
    /// full-screen background to the rounded glass shape so no square corners
    /// stick out past the glass. 0 = no rounding.
    var cornerRadius: CGFloat = 0
    /// Explizite Safe-Area-Insets (Overlay-Root ignoriert Safe Areas).
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0

    @StateObject private var colorLoader = CoverColorLoader()
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showChapters = false
    @State private var showBookmarks = false
    /// Up-Next home at the player: the global queue opens as a sheet from here.
    @State private var showQueue = false
    /// Lyrics of the CURRENT song (nil = none/still loading) + panel state.
    @State private var songLyrics: SongLyrics?
    @AppStorage(AppStorageKeys.musicLyricsOnlineLookup) private var lyricsOnline = true
    @State private var showLyrics = false
    /// Transcript of the CURRENT episode (nil = no tag/unparseable).
    @State private var transcript: SongLyrics?
    @State private var showTranscript = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// At accessibility sizes spacing shrinks, the row's symbols stop at the
    /// first accessibility step, and the time line keeps only the time left.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    /// The ground's colour: in the dark appearance the cover's own average,
    /// in the light one lifted to show its tone (`PlayerGround`).
    private var groundColor: Color { Self.groundColour(colorLoader.accent, dark: colorScheme == .dark) }
    /// The controls' colour: white, or the colour of what plays in its dark
    /// tone as the view's variant takes it against the ground
    /// (`SurfaceTint.playerTone`).
    private var playerTint: Color {
        guard let playingTint else { return .white }
        let tone = Self.components(UIColor(playingTint).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        guard let shown = SurfaceTint.playerTone(tone, ground: Self.components(UIColor(groundColor)),
                                                 variant: ColourPreview.playerVariant) else { return .white }
        return Color(red: shown[0], green: shown[1], blue: shown[2])
    }
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }
    /// The tabs stand at the side (`FullPlayerOverlay` hands it in): the
    /// glyph tools, the sleep timer and AirPlay stand in the player's own
    /// side column (`sideColumn`), placed where the library's stands.
    @Environment(\.playerToolsAtSide) private var toolsAtSide
    @Environment(\.sideColumnPlacement) private var columnPlacement
    /// The display's fold, where there is one (`FullPlayerOverlay` hands it in).
    @Environment(\.foldLine) private var foldLine
    @Environment(\.closePlayer) private var closePlayer
    /// The room between the sheet's top and the cover.
    static let topRoom: CGFloat = 12
    /// The controls column's height, measured, for the line that reports
    /// controls taller than the view (`PlayerFit.controlsOverflow`).
    @State private var controlsHeight: CGFloat = 0
    /// The upright cover's side, which the progress bar takes too
    /// (`PlayerFit.uprightBar`): where the height leaves the cover narrower
    /// than the bar's room, the bar is as narrow as the cover. Nil in every
    /// other form.
    @State private var uprightCoverSide: CGFloat?
    /// The readable column in portrait, less its padding.
    private static let portraitColumn: CGFloat = 500 - 32


    var body: some View {
        GeometryReader { geo in
        ZStack {
            // Cover color as background (Audible style). As a FILLED rounded
            // shape (not gradient + clipShape). Reason: clipShape computed the
            // rounding against the safe-area-sized area and ignoresSafeArea then
            // stretched it to full screen. That stretch is geometry-dependent,
            // so the top could "jump" minimally on the first drag frame (offset).
            // As a filled shape the rounding is computed directly against the
            // full-screen geometry: identical top coverage (status bar) at rest
            // AND on the first drag frame, same rounded corners as the glassEffect.
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Self.ground(groundColor, blackAt: Self.groundBlack(dark: colorScheme == .dark)))
                // At rest almost opaque, fading out quickly while dragging → glass dominates.
                .opacity(Self.groundFade(dragProgress: dragProgress))
                // Beside a side column the content keeps to the free area,
                // the ground still reaches every edge.
                .ignoresSafeArea()
            // The corners the rounded sheet leaves open: at rest the ground
            // reaches every corner of the display, also a square one (the
            // hinge side of a foldable, an iPad). Gone as soon as the drag
            // starts, so the moving sheet keeps its rounded corners.
            SheetCorners(radius: cornerRadius)
                .fill(Self.ground(groundColor, blackAt: Self.groundBlack(dark: colorScheme == .dark)), style: FillStyle(eoFill: true))
                .opacity(SheetCorners.opacity(dragProgress: dragProgress))
                .ignoresSafeArea()

            // Landscape (iPhone AND iPad): cover to the left of the controls.
            // Height guard: on the first layout pass geo can report 0. Otherwise
            // the branch tips over mid opening-animation (gets stuck). AnyLayout
            // instead of if/else: stable identity on orientation change.
            let sideBySide = verticalSizeClass == .compact
                || (geo.size.height > 0 && geo.size.width > geo.size.height)
            let layout = sideBySide
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 32))
                : AnyLayout(VStackLayout(spacing: 16))
            let viewportHeight = max(0, geo.size.height - topInset - bottomInset)
            Group {
                // Side by side on a display with a fold (the Duo open or
                // half open): divided at the fold, the cover in the leading
                // column, the controls in the trailing one (`FoldColumns`).
                if sideBySide, foldLine.fold != nil {
                    FoldColumns { column in
                        // As large as its half allows, less the page margin
                        // and the top room above and below it.
                        cover(maxSide: max(0, min(column.width - 32,
                                                  column.height - 32 - 2 * Self.topRoom)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // Equally far from the outer edge and the
                            // visible fold (`FoldSplit.shiftToFoldMiddle`).
                            .offset(x: foldLine.fold.map(FoldSplit.shiftToFoldMiddle) ?? 0)
                    } trailing: { _ in
                        controlsBlock
                            .padding(.vertical)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    // One view, never scrolled (`PlayerFit`): the cover takes
                    // what the controls leave, down to nothing.
                    layout {
                        if sideBySide {
                            cover(maxSide: PlayerFit.sideBySideCover(fixed: Self.coverSide,
                                                                     viewportHeight: viewportHeight, margin: 16))
                        } else {
                            // Upright the controls take their height first and
                            // the cover the area left above them: as wide as
                            // the progress bar under it, never taller than the
                            // area (`PlayerFit.uprightCover`).
                            GeometryReader { area in
                                let side = PlayerFit.uprightCover(
                                    barWidth: area.size.width - 2 * PlayerDismissZones.scrubberInset,
                                    areaHeight: area.size.height)
                                cover(maxSide: side)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .onChange(of: side, initial: true) { _, side in uprightCoverSide = side }
                                    .onDisappear { uprightCoverSide = nil }
                            }
                        }
                        controlsBlock
                    }
                    .padding([.horizontal, .bottom])
                    // Where the drag handle stands (upright, without the side
                    // column) the cover begins its clearance below it, else
                    // at the page margin (`PlayerGrabHandle`).
                    .padding(.top, sideBySide || columnPlacement != nil
                             ? 16 : PlayerGrabHandle.coverTop(topInset: topInset) - topInset)
                    // Readable column in portrait, wider side by side.
                    .frame(maxWidth: sideBySide ? 900 : 500)
                    // Upright from the top, side by side centred in the view.
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: sideBySide ? .center : .top)
                }
            }
            // Explicit insets (root ignores safe areas) → layout as before.
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            // Beside the side column the content keeps to the free area.
            .padding(columnPlacement?.edge ?? [], columnPlacement?.strip ?? 0)
            // Never larger than the window: content that does not fit cannot
            // grow the stack and move the side column off its place.
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay {
            if toolsAtSide, let columnPlacement {
                sideColumn
                    .placedInSideColumn(columnPlacement, bottom: bottomInset + 8)
            }
        }
        // The kept controls height only grows; a new window starts it again
        // (`DetailCoverSide.settled`).
        .onChange(of: geo.size) { _, _ in controlsHeight = 0 }
        // Controls that alone exceed the view (large type) are reported; the
        // player never scrolls (`PlayerFit`).
        .onChange(of: controlsHeight) { _, height in
            let viewport = max(0, geo.size.height - topInset - bottomInset)
            if PlayerFit.controlsOverflow(controls: height, viewportHeight: viewport, margin: 16) {
                Logger.player.notice("PLAYER controls exceed the view controls=\(Int(height)) view=\(Int(viewport))")
            }
        }
        .foregroundStyle(.white)
        // White on the dark surface, or the colour of what plays when the
        // screen names it, as the view's variant takes it (`SurfaceTint`).
        .tint(playerTint)
        // The question names both places and where each choice goes
        // (`ServerConflictWords`); only a conflict of the title on screen.
        .alert(
            Text(conflictWords?.title ?? ""),
            isPresented: Binding(
                get: { conflictWords != nil },
                set: { if !$0 { viewModel.dismissLowerProgressConflict() } }
            ),
            presenting: conflictWords
        ) { words in
            // The safe choice is the preferred one: back to the saved place.
            // iOS 27 draws a cancel button plain and sets apart only the
            // default action, filled blue, its text in the tint below.
            Button(words.keep, role: .cancel) {
                viewModel.cancelAndRestoreServerPosition()
            }
            .keyboardShortcut(.defaultAction)
            Button(words.setBack, role: .destructive) {
                Task { await viewModel.confirmLowerProgress() }
            }
        } message: { words in
            Text(words.message)
        }
        // The text on the fill, not the app's grey accent: white on the dark
        // blue of the light appearance, black on the light blue of the dark
        // one (measured 4.78:1 and 2.24:1 for white). Only this question,
        // the sheets below keep the accent.
        .tint(Self.decisionText(dark: colorScheme == .dark))
        .task(id: shownCoverURL) { await colorLoader.load(from: shownCoverURL) }
        // Fetch lyrics per song change (cached; nil hides the button).
        // The task id carries the opt-out. A flip re-evaluates
        // IMMEDIATELY (off drops cached web lyrics, no app restart).
        .task(id: "\(viewModel.currentMusicSong?.id ?? "-")-\(lyricsOnline)") {
            guard let song = viewModel.currentMusicSong else { songLyrics = nil; return }
            let lyrics = await LyricsService.shared.lyrics(
                songId: song.id, itemId: song.itemId, artist: song.artist, title: song.title,
                duration: song.duration)
            guard !Task.isCancelled else { return }
            songLyrics = lyrics
        }
        .sheet(isPresented: $showLyrics) {
            Group {
                if let songLyrics, let song = viewModel.currentMusicSong {
                    LyricsPanel(lyrics: songLyrics, songStart: song.start, viewModel: viewModel)
                }
            }
            .followsAppearanceChoice()
        }
        // The transcript panel IS the lyrics panel (episode times are
        // absolute → songStart 0); entry exists only with a parsed transcript.
        .sheet(isPresented: $showTranscript) {
            Group {
                if let transcript {
                    LyricsPanel(lyrics: transcript, title: "Transcript",
                                songStart: 0, viewModel: viewModel)
                }
            }
            .followsAppearanceChoice()
        }
        .task(id: viewModel.item?.id) {
            // The full player says which title it holds, on notice so a
            // device archive carries it: a control that does nothing on
            // one title and works on every other is a question about the
            // title's identity, and that is answered here, not guessed.
            Logger.library.notice("PLAYER open item=\(viewModel.item?.id ?? "nil", privacy: .public) tools=\(tools.count)")
            transcript = nil
            guard let id = viewModel.item?.id, PlayerSourceTargets.isPodcast(id),
                  let url = PodcastSubscriptions.shared.episode(guid: id)?.episode.transcriptURL,
                  !url.isEmpty else { return }
            let read = await PodcastTranscriptService.shared.transcript(for: url)
            guard !Task.isCancelled else { return }
            transcript = read
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksSheet(viewModel: viewModel)
                .followsAppearanceChoice()
        }
        .sheet(isPresented: $showQueue) {
            // The coordinator the page was handed, the same instance the
            // library observes.
            PlayQueueSheet(playerCoordinator: coordinator)
                .followsAppearanceChoice()
        }
        .sheet(isPresented: $showChapters) {
            ChapterListView(
                chapters: viewModel.chapters,
                currentChapter: viewModel.currentChapter,
                isFallback: viewModel.chaptersAreFallback,
                isMusic: viewModel.isMusicItem,
                itemId: viewModel.item?.id
            ) { chapter in
                viewModel.jumpToChapter(chapter)
                showChapters = false
            }
            .followsAppearanceChoice()
        }
        .alert(
            "Multiple rapid skips detected",
            isPresented: Binding(
                get: { viewModel.suspiciousLockscreenJump != nil },
                set: { if !$0 { viewModel.dismissLockscreenJump() } }
            ),
            presenting: viewModel.suspiciousLockscreenJump
        ) { _ in
            Button("Yes, that was me") {
                Task { await viewModel.confirmLockscreenJump() }
            }
            Button("Back to \(format(viewModel.suspiciousLockscreenJump?.beforeTime ?? 0))", role: .cancel) {
                viewModel.cancelLockscreenJump()
            }
        } message: { jump in
            Text("Several rapid skips came in via the lock screen. This can easily happen from pocket contact. From \(format(jump.beforeTime)) to \(format(jump.afterTime)). Did you really skip that far?")
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                Task { await viewModel.syncProgress(.background) }
            } else if newPhase == .active {
                Task { await viewModel.reconcileWithServer() }
            }
        }
        } // GeometryReader
    }

    /// The cached answer of the what-plays-next line. CACHED on purpose:
    /// computing the cascade in the body would put a subscription scan on
    /// the main actor every time the body runs, on the surface the hitch
    /// probes measure. The truth changes only when the lists, the progress
    /// store or the title change, and exactly those recompute it.
    @State private var upNextItem: LibraryItem?

    /// The TRUTH of the cascade, readable without a tap: what actually
    /// plays when this title ends. Same computation as the jump itself
    /// (`resolveAdvance`); if nothing would play, the line shows nothing,
    /// never an invented continuation.
    @ViewBuilder
    private var upNextLine: some View {
        Group {
            if let next = upNextItem {
                Text("Up Next: \(next.title)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .padding(.horizontal)
                    .accessibilityIdentifier("player-up-next-line")
            }
        }
        .task(id: viewModel.item?.id) { recomputeUpNext() }
        .onReceive(PlayQueue.shared.objectWillChange) { _ in recomputeUpNext() }
        .onReceive(PlaybackContext.shared.objectWillChange) { _ in recomputeUpNext() }
        // The binge answer turns with progress (an episode marked played
        // moves the next-unheard pointer); the tick computation used to
        // cover that by accident, the cached form names its trigger.
        .onReceive(PodcastProgressStore.shared.objectWillChange) { _ in recomputeUpNext() }
    }

    private func recomputeUpNext() {
        upNextItem = coordinator.upNextPreview()
    }

    // MARK: - Building blocks

    /// All controls below/beside the cover (shared portrait/landscape).
    @ViewBuilder
    private var controlsColumn: some View {
        chapterHeader
        if viewModel.isLiveStream {
            liveRow
        } else {
            scrubber
        }
        transportControls
        secondaryControls
        tertiaryControls
        upNextLine
        ControlsNoticeLines(notices: coordinator.notices, error: viewModel.errorMessage)
    }

    /// The cover's side beside the controls on a display without a fold
    /// (iPhone and iPad across).
    private static let coverSide: CGFloat = 300

    /// The cover as a square of `maxSide`: beside the side column and at the
    /// fold the caller gives the room it has. A picture of any aspect ratio
    /// fits inside on its blurred self (`CoverFitting`, as on the book page),
    /// so the square's height is the one the controls below are sized by.
    private func cover(maxSide: CGFloat) -> some View {
        Group {
            if viewModel.isLiveStream {
                if let songCover = viewModel.icySongArtwork {
                    // A resolved now-playing cover (MusicBrainz → Cover
                    // Art Archive) is real album art. Show it full size.
                    Image(uiImage: songCover)
                        .resizable().aspectRatio(1, contentMode: .fit)
                        .transition(.opacity)
                } else {
                    // Radio. Never upscale a low-res favicon fullscreen. A
                    // station-color field carries a small, sharp logo (or the SF
                    // symbol). Shared with the station rows via `RadioArtwork`.
                    RadioArtwork(stationID: viewModel.item?.id ?? "",
                                 faviconURL: coverURL,
                                 name: viewModel.item?.media.metadata?.title ?? "",
                                 isHero: true)
                        .aspectRatio(1, contentMode: .fit)
                }
            } else {
                CachedAsyncImage(url: shownCoverURL) { image, pixels in
                    CoverFitting(image: image, pixelSize: pixels, backdrop: .blurredSelf)
                } placeholder: {
                    // A Musopen recording's drawn cover comes by its address
                    // like every cover (`DrawnCover`).
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.white.opacity(0.1))
                        .aspectRatio(1, contentMode: .fit)
                        // The item's own symbol; it said "book" for music too.
                        .overlay(Image(systemName: MediaFamily.placeholderSymbol(
                            for: viewModel.item?.id ?? "",
                            markedForm: viewModel.item.flatMap { ListeningStore.startedForm($0.id) }))
                            .font(.largeTitle))
                }
            }
        }
        .frame(width: maxSide, height: maxSide)
        .clipped()
        .coverCard()
        // Horizontal swipe on the cover = previous/next chapter. For music
        // each song is a chapter, so this is prev/next track. `simultaneous` so
        // it never blocks vertical scroll or the drag-to-dismiss; only a clearly
        // horizontal fling acts. No-op when the item has no chapters (guarded in
        // previous/nextChapter). Same behaviour as the chapter buttons.
        .simultaneousGesture(chapterSwipeGesture)
        .overlay {
            if viewModel.isBuffering {
                ZStack {
                    Color.black.opacity(0.35)
                    // Not the working line: white on the dark veil over the
                    // cover, where its grey would not read.
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("Loading…").font(.caption)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    /// Cover swipe → chapter/track navigation. Only a clearly horizontal
    /// fling (dominant x, past a threshold) acts, so vertical scroll and the
    /// drag-to-dismiss stay untouched. Left = next, right = previous.
    private var chapterSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > abs(dy), abs(dx) > 50 else { return }
                viewModel.stepTitle(forward: dx < 0)
            }
    }

    private var chapterHeader: some View {
        VStack(spacing: 4) {
            if viewModel.isLiveStream {
                // Radio shows the STATION as the big title, with the
                // current ICY song underneath (in-app arrangement; the lock
                // screen stays song-first per Apple's convention).
                // This live branch used to render the station as PLAIN text
                // while the tappable title only lived in the else branch
                // radio never reaches. Same wrapper now. Plain again when
                // the station cannot be resolved.
                sourceTappable(target: titleTarget, a11yId: "player-source-title") {
                    // Pipe-junk trimmed for display everywhere.
                    Text(RadioMapping.displayName(viewModel.stationName))
                        .font(.title3).bold()
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if let nowPlaying = viewModel.icyDisplayLine {
                    Text(nowPlaying)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            } else {
            // The WORK is the large title (shared derivation. Book/episode
            // title, the song title for music). The chapter names do not carry
            // the work title, so without this line only the cleaned chapter
            // ("Teil 12") would be left.
            // Title/subtitle navigate to the source page (Apple-
            // Media convention). Book title → book detail, podcast subtitle
            // → show page, music subtitle → album page. Plain text when no
            // target resolves (radio, unresolvable ids).
            sourceTappable(target: titleTarget, a11yId: "player-source-title") {
                Text(viewModel.nowPlayingTitle)
                    .font(.title3).bold()
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            // Chapter / part line: a real chapter · author, the fallback
            // marker ("Teil 12 von 39" / "ab 3:15"), or the artist for music.
            if let subtitle = chapterSubtitle {
                // A fallback book's line names its part: it opens the
                // parts. Any other line leads to its source.
                if PlayerHeaderRule.subtitleOpensParts(isFallback: viewModel.chaptersAreFallback, hasParts: hasChapterEntry) {
                    partsLine {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                } else {
                    sourceTappable(target: subtitleTarget, a11yId: "player-source-subtitle") {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                }
            }
            // "N of M" only for REAL chapters. A fallback marker already carries
            // its position in the line above. It opens the chapters.
            if PlayerHeaderRule.showsCounter(isFallback: viewModel.chaptersAreFallback, hasParts: hasChapterEntry) {
                partsLine {
                    Text(chapterCounterText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            if let chapter = viewModel.currentChapter {
                // Chapter remaining + when the whole title ends at the current
                // speed, named by what the whole is (`RemainingLine`).
                // The one line here that moves with the time: its own leaf.
                let form = remainingLineForm
                // At the accessibility sizes the line keeps only the time
                // left in the part, in one line; VoiceOver still hears all of it.
                // With estimated durations no end of the whole is known.
                let shortLine = PlayerHeaderRule.keepsOnlyTimeLeft(accessibilitySize: isAccessibilitySize, durationsEstimated: viewModel.durationsEstimated)
                PlaybackTimeReader(clock: viewModel.clock) { time in
                    let left = DurationText.remaining(minutes: chapterRemainingMinutes(chapter, at: time))
                    let whole = RemainingLine.whole(estimated: viewModel.durationsEstimated, left: Text(verbatim: left), line: remainingLine(form, left: left, end: estimatedFinishTime(at: time)))
                    (shortLine ? Text(verbatim: left) : whole)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                        .lineLimit(shortLine ? 1 : nil)
                        .accessibilityLabel(whole)
                }
            }
            }
        }
        .padding(.horizontal)
    }

    /// The line that names the part: a button that opens the parts, named
    /// for VoiceOver by what it opens.
    private func partsLine<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Button { showChapters = true } label: { content() }
            .buttonStyle(.plain)
            .accessibilityHint(Text(ChapterModel.selectorLabel(isMusic: viewModel.isMusicItem,
                                                               isFallback: viewModel.chaptersAreFallback)))
            .accessibilityIdentifier("player-parts-line")
    }

    /// The line under the work title in the full player. For music the
    /// artist (the song is the title); for a fallback book the part/time marker
    /// (which the lock screen deliberately hides); otherwise "chapter · author".
    // MARK: - Source navigation

    /// Gate 2: taps go through the ONE central router (environment wiring
    /// was fragile across presentation contexts. Silent no-op on device).
    /// Log-first: the tap log fires BEFORE routing, so a dead device tap is
    /// distinguishable (tap logged + no route = handler lost; nothing logged
    /// = the tap never reaches the button).
    private func openPlayerSource(_ target: PlayerSourceTarget) {
        Logger.player.notice("PLAYERSOURCE tap target=\(target.logged, privacy: .public)")
        PlayerSourceRouter.shared.open(target)
    }

    /// Wraps a line in a Button when a source target exists; ONE context menu
    /// on the tappable line carries the further destinations (music: artist ·
    /// podcast: episode) plus the queue entry. No parallel mechanics.
    @ViewBuilder
    private func sourceTappable(target: PlayerSourceTarget?, a11yId: String,
                                @ViewBuilder content: () -> some View) -> some View {
        // Only offer the tap affordance when a route can actually be
        // taken. No target OR no registered router handler renders PLAIN.
        // A subtle chevron marks the navigable line; it exists ONLY together
        // with the resolvable target, in the same branch as the tap.
        if let target, PlayerSourceRouter.shared.canRoute {
            Button {
                openPlayerSource(target)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    content()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
                .buttonStyle(.plain)
                .accessibilityIdentifier(a11yId)
                .contextMenu { sourceMenu }
        } else {
            content()
        }
    }

    /// The primary tap target of the TITLE line: the book detail
    /// (audiobooks). Or the STATION detail for a live radio stream
    /// (the title IS the station there).
    private var titleTarget: PlayerSourceTarget? {
        guard let id = viewModel.item?.id else { return nil }
        if viewModel.isLiveStream {
            guard PlayerSourceTargets.isRadio(id),
                  let station = RadioProvider.shared.station(forId: id) else { return nil }
            return .radioStation(station)
        }
        guard PlayerSourceTargets.isBook(id) else { return nil }
        return .book(itemId: id)
    }

    /// The primary tap target of the SUBTITLE line: show page (podcast) or
    /// album page (music).
    private var subtitleTarget: PlayerSourceTarget? {
        guard let id = viewModel.item?.id, !viewModel.isLiveStream else { return nil }
        if PlayerSourceTargets.isPodcast(id) {
            guard let feed = PodcastSubscriptions.shared.feedURL(forEpisodeId: id) else { return nil }
            return .podcastShow(feedURL: feed)
        }
        if PlayerSourceTargets.isMusic(id) {
            if let item = router.item(id) { return .musicAlbum(item) }
            if let detail = viewModel.item {
                return .musicAlbum(LibraryItem(id: detail.id, media: detail.media, addedAt: nil))
            }
        }
        // A catalogue item has its own page, chosen by its form.
        if PlayerSourceTargets.isCatalog(id) {
            return PlayerSourceTargets.catalogPage(id, markedForm: ListeningStore.startedForm(id))
        }
        // No target means no menu entry. And the reason is logged rather
        // than swallowed, so an unknown namespace surfaces instead of hiding.
        if MediaFamily.of(id) == .unknown {
            Logger.library.error("PLAYERSOURCE no target for unknown id family: \(id, privacy: .public)")
        }
        return nil
    }

    @ViewBuilder
    private var sourceMenu: some View {
        if let id = viewModel.item?.id {
            if let subtitleTarget {
                Button {
                    openPlayerSource(subtitleTarget)
                } label: {
                    PlayerSourceTargets.isPodcast(id)
                        ? Label("Go to Show", systemImage: "mic")
                        : Label("Go to Album", systemImage: "square.stack")
                }
            }
            if PlayerSourceTargets.isPodcast(id) {
                Button {
                    openPlayerSource(.podcastEpisode(itemId: id))
                } label: { Label("Go to Episode", systemImage: "doc.text") }
            }
            if PlayerSourceTargets.isMusic(id), let artistName = viewModel.musicArtist {
                Button {
                    Task {
                        // Best-effort name match. The playing detail carries no
                        // artist id; a failed list or an unknown name says so.
                        do {
                            let artists = try await AppSession.shared.musicProvider(for: id).allArtists()
                            if let artist = artists.first(where: { $0.name == artistName }) {
                                openPlayerSource(.musicArtist(artist))
                            } else {
                                Logger.player.notice("GO TO ARTIST no artist of that name among \(artists.count)")
                                coordinator.sayOpenFailure(String(localized: "Artist not found on this server."),
                                                           cause: .unknown, title: artistName)
                            }
                        } catch {
                            Logger.player.notice("GO TO ARTIST artists failed reason=\(FailureReason.of(error), privacy: .public)")
                            coordinator.sayOpenFailure(String(localized: "Artists could not be loaded."),
                                                       cause: NoticeCause.of(error, online: await Reachability.isConnected()),
                                                       title: artistName)
                        }
                    }
                } label: { Label("Go to Artist", systemImage: "music.mic") }
            }
            Button {
                showQueue = true
            } label: { Label("Up Next", systemImage: "list.triangle") }
        }
    }

    private var chapterSubtitle: String? {
        if viewModel.isMusicItem { return viewModel.nowPlayingSubtitle }
        if viewModel.chaptersAreFallback { return viewModel.currentChapter?.title }
        return viewModel.nowPlayingSubtitle
    }

    /// What the playing title is, for the line under it.
    private var remainingLineForm: RemainingLine.Form {
        let id = viewModel.item?.id ?? ""
        return RemainingLine.form(isMusic: viewModel.isMusicItem,
                                  isPodcast: MediaFamily.of(id) == .podcast,
                                  hasParts: catalogFacts.route(id) == .series(itemId: id),
                                  chapterCount: viewModel.chapters.count,
                                  partsAreFallback: viewModel.chaptersAreFallback)
    }

    private func remainingLine(_ form: RemainingLine.Form, left: String, end: String) -> Text {
        switch form {
        case .book: Text("\(left) in chapter · book ends \(end)")
        case .bookInParts: Text("\(left) in part · book ends \(end)")
        case .episode: Text("\(left) in chapter · episode ends \(end)")
        case .collection: Text("\(left) in part · collection ends \(end)")
        case .album: Text("\(left) · album ends \(end)")
        case .song: Text(verbatim: left)
        }
    }

    private func chapterRemainingMinutes(_ chapter: ABSChapter, at time: Double) -> Int {
        max(1, ProgressMark.minutesLeft(chapter.end - time))
    }

    /// Wall-clock time the BOOK finishes if playback continues at the
    /// current speed. The number night listeners actually care about.
    private func estimatedFinishTime(at time: Double) -> String {
        let rate = max(Double(viewModel.playbackRate), 0.1)
        let remaining = max(viewModel.duration - time, 0) / rate
        return Date().addingTimeInterval(remaining).formatted(date: .omitted, time: .shortened)
    }

    /// The active radio station (with its variants). Resolved from the
    /// store/session so the live quality menu can offer the codec/bitrate
    /// variants. nil for non-radio or a single-variant station (→ no menu).
    private var liveStation: RadioStation? {
        guard viewModel.isLiveStream, let id = viewModel.item?.id,
              let station = RadioProvider.shared.station(forId: id),
              station.variantList.count > 1 else { return nil }
        return station
    }

    /// Live radio. No scrubber, no duration; a LIVE mark plus the
    /// elapsed listening time (the only honest number for a stream). A
    /// quality menu appears when the station ships codec/bitrate variants.
    private var liveRow: some View {
        HStack(spacing: 8) {
            LiveBadge()
            Spacer()
            if let station = liveStation { qualityMenu(for: station) }
            PlaybackTimeReader(clock: viewModel.clock) { time in
                Text(format(time))
                    .monospacedDigit()
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        // The row stands where the scrubber stands, with the quality menu at
        // its edge: the same inset keeps it clear of the side strips.
        .padding(.horizontal, PlayerDismissZones.scrubberInset)
        .frame(minHeight: 44)
    }

    /// Switch the live stream to another codec/bitrate variant. Good
    /// when the current one stutters. The choice persists per station and the
    /// station re-opens at the chosen stream (the play path picks it up).
    private func qualityMenu(for station: RadioStation) -> some View {
        let selected = RadioStore.selectedVariantURL(for: station) ?? station.streamURL
        return Menu {
            // Keyed by address, like the folding and the choice: two
            // answers can give one id two addresses.
            ForEach(station.variantList, id: \.streamURL) { variant in
                Button {
                    RadioStore.setSelectedVariant(variant.streamURL, for: station)
                    RadioPlay.play(station, playerCoordinator: coordinator)
                } label: {
                    if variant.streamURL == selected {
                        Label(variant.qualityLabel, systemImage: "checkmark")
                    } else {
                        Text(variant.qualityLabel)
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
        }
        .accessibilityLabel(Text("Stream Quality"))
    }

    /// What the bar spans: the work for spoken word, the SONG for music
    /// (the convention of every music player). The player's one answer,
    /// which the mini player and the lock screen read too.
    private var scrubberSpan: ScrubberSpan { viewModel.playbackSpan }

    /// The slider and its two times move every second: the leaf that
    /// observes the clock, so the player around it is not drawn again.
    private var scrubber: some View {
        PlaybackTimeReader(clock: viewModel.clock) { time in
            scrubber(at: time)
        }
    }

    private func scrubber(at time: Double) -> some View {
        VStack(spacing: 8) {
            // The ONE progress bar of the app, the same on every device
            // (`PlatformScrubber`); the parts stand behind "Parts" only.
            PlatformScrubber(
                value: Binding(
                    get: { isScrubbing ? scrubValue : scrubberSpan.position(absolute: time) },
                    set: { scrubValue = $0 }
                ),
                range: 0...scrubberSpan.length,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if editing {
                        scrubValue = scrubberSpan.position(absolute: viewModel.currentTime)
                    } else {
                        let target = scrubberSpan.absolute(position: scrubValue)
                        Task { await viewModel.seek(to: target) }
                    }
                },
                // White, or the colour of what plays (`SurfaceTint`).
                color: playerTint
            )
            // A new item starts the bar afresh, its range with it, so no
            // drag carries the previous title's duration into the next.
            .id(viewModel.item?.id)
            HStack {
                Text(format(scrubberSpan.elapsed(absolute: time)))
                Spacer()
                Text("-" + format(scrubberSpan.remaining(absolute: time)))
            }
            .monospacedDigit()
            .font(.caption)
            // Long durations ("-4:50:22") clipped at the right edge at
            // accessibility sizes. Scale down instead of overflowing.
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(.white.opacity(0.8))
        }
        // Upright as wide as the cover above it, one width for both
        // (`PlayerFit.uprightBar`).
        .frame(maxWidth: uprightCoverSide.flatMap(PlayerFit.uprightBar) ?? .infinity)
        // Extra horizontal inset (16 → 24, on top of the content's 16) so
        // the slider track, and the thumb at position 0/1, sits clear of the
        // 20pt full-height edge dismiss strips. The transport/chapter buttons are
        // centered and already well inside; only the full-width slider needed it.
        .padding(.horizontal, PlayerDismissZones.scrubberInset)
    }

    @ViewBuilder
    private var transportControls: some View {
        if viewModel.isLiveStream {
            // Live. Play/pause is the whole transport.
            Button { viewModel.togglePlayPause() } label: {
                Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 68))
            }
            .accessibilityLabel(viewModel.isPlaying ? Text("Pause") : Text("Play"))
        } else {
            fullTransportControls
        }
    }

    private var fullTransportControls: some View {
        let skip = Int(viewModel.skipInterval)
        // `.title`-scaled icons at AX sizes push the row past the screen
        // edge. Tighter spacing and a capped type size keep all five controls
        // on screen (375pt worst case); the play glyph is fixed-size anyway.
        // The gaps give way down to 12 where the column is narrower than the
        // row (the folded Duo beside the side column), so the row never
        // widens the column and moves it off its axis.
        let gap = Self.transportGap(tight: isAccessibilitySize)
        return HStack(spacing: 0) {
            // Previous chapter, or for songs the title way (see stepTitle).
            Button { viewModel.stepTitle(forward: false) } label: {
                Image(systemName: "backward.end.fill").font(.title3)
            }
            .disabled(viewModel.chapters.isEmpty)
            .opacity(viewModel.chapters.isEmpty ? 0.3 : 1)
            .accessibilityLabel(Text(RemoteCommandRule.keyLabels(for: viewModel.titleStep).back))
            gap
            Button { viewModel.skip(by: -viewModel.skipInterval) } label: {
                Image(systemName: "gobackward.\(skip)").font(.title)
            }
            .accessibilityLabel(Text("Skip back \(skip) seconds"))
            gap
            Button { viewModel.togglePlayPause() } label: {
                Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 68))
            }
            .accessibilityLabel(viewModel.isPlaying ? Text("Pause") : Text("Play"))
            gap
            Button { viewModel.skip(by: viewModel.skipInterval) } label: {
                Image(systemName: "goforward.\(skip)").font(.title)
            }
            .accessibilityLabel(Text("Skip forward \(skip) seconds"))
            gap
            // Next chapter, or for songs the title way (see stepTitle).
            Button { viewModel.stepTitle(forward: true) } label: {
                Image(systemName: "forward.end.fill").font(.title3)
            }
            .disabled(viewModel.chapters.isEmpty)
            .opacity(viewModel.chapters.isEmpty ? 0.3 : 1)
            .accessibilityLabel(Text(RemoteCommandRule.keyLabels(for: viewModel.titleStep).forward))
        }
        // Cap the icon growth at the first accessibility step. The buttons
        // stay large, but five of them still fit a 375pt screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Row 2: four buttons, each in an equal share of the width. Speed (for
    /// music the queue instead), the sleep timer, the sound and "…" with
    /// every other tool. The skip interval is a setting, not a button: its
    /// symbol was the same as the skip forward above it. On an iPhone the
    /// four are symbols, on the iPad symbol and word; every one keeps its
    /// word for VoiceOver. Symbols grow no further than the first
    /// accessibility step, as the transport row's. A live stream keeps the
    /// sleep timer and the menu. With the tabs at the side the sleep timer
    /// and the tools stand in the column.
    private var secondaryControls: some View {
        let buttons = PlayerToolRule.rowButtons(isLiveStream: viewModel.isLiveStream, isMusic: viewModel.isMusicItem,
                                                toolsAtSide: toolsAtSide)
        return HStack(spacing: 0) {
            if buttons.contains(.speed) {
                SpeedMenu(viewModel: viewModel, valueOnly: toolsAsSymbols)
                    .frame(maxWidth: .infinity)
            }
            if buttons.contains(.queue) {
                queueControl
                    .frame(maxWidth: .infinity)
            }
            if buttons.contains(.repeats) {
                RepeatButton(iconOnly: toolsAsSymbols)
                    .frame(maxWidth: .infinity)
            }
            if buttons.contains(.sleepTimer) {
                SleepTimerMenu(viewModel: viewModel, columnCell: toolsAsSymbols, onPlayer: true)
                    .frame(maxWidth: .infinity)
            }
            if buttons.contains(.sound) {
                EffectsButton(viewModel: viewModel, iconOnly: toolsAsSymbols)
                    .frame(maxWidth: .infinity)
            }
            if buttons.contains(.more) {
                moreMenu
                    .frame(maxWidth: .infinity)
            }
        }
        .labelStyle(PlayerRowLabelStyle(symbolsOnly: toolsAsSymbols))
        .font(toolsAsSymbols ? .title3 : .footnote)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.top, 4)
    }

    /// On an iPhone the row's buttons are symbols, on the iPad symbol and word.
    private var toolsAsSymbols: Bool { horizontalSizeClass == .compact }

    /// Whether the title has parts to choose from: the line that names the
    /// part opens them, and the menu offers them.
    private var hasChapterEntry: Bool { !viewModel.chapters.isEmpty }

    /// "…": every tool that is not one of the four, each a line with symbol
    /// and word, in the order of `PlayerToolRule` (`moreTools`).
    private var moreMenu: some View {
        Menu {
            if hasChapterEntry {
                Button { showChapters = true } label: {
                    Label(ChapterModel.selectorLabel(isMusic: viewModel.isMusicItem,
                                                     isFallback: viewModel.chaptersAreFallback),
                          systemImage: "list.bullet")
                }
                .accessibilityIdentifier("player-more-chapters")
            }
            moreTools
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("player-more")
    }

    /// Under the two rows, for all media types: a catalogue title's source
    /// line and AirPlay alone, centred. The tools stand in "…" (`moreMenu`).
    /// Absent when the column carries every tool: an empty stack would still
    /// take its spacing in the controls and leave the cover smaller.
    @ViewBuilder
    private var tertiaryControls: some View {
        // With the tabs at the side AirPlay stands in the player's own column
        // (`sideColumn`); the source block is text (licence and link), a line
        // of its own in both forms.
        let parts = PlayerParts.foot(toolsAtSide: toolsAtSide, hasSource: tools.contains(.source))
        if !parts.isEmpty {
            VStack(spacing: 18) {
                if parts.contains(.source) { catalogSourceControl }
                if parts.contains(.airPlay) { airPlayControl }
            }
            .padding(.top, 4)
        }
    }

    /// ONE decision for the whole row: every tool appears because the
    /// running title's kind or source knows it (`PlayerToolRule`), and
    /// no button decides for itself.
    private var tools: Set<PlayerToolRule.Tool> {
        let id = viewModel.item?.id ?? ""
        let content: PlayerToolRule.Content
        if viewModel.isLiveStream {
            content = .liveStream
        } else if viewModel.isMusicItem {
            content = .music
        } else {
            content = .spokenWord
        }
        return PlayerToolRule.tools(for: .init(
            content: content,
            providerKeepsBookmarks: viewModel.provider.capabilities.contains(.bookmarks),
            hasLyrics: songLyrics != nil,
            hasTranscript: transcript != nil,
            isCatalogue: ItemNamespace.isCatalog(id)))
    }

    /// The tools of "…": the queue (for music it is a button of the row),
    /// then the rest of the glyph tools.
    private var moreTools: some View {
        ForEach(PlayerToolRule.menuTools(isMusic: viewModel.isMusicItem, tools: tools), id: \.self) { control(for: $0) }
    }

    /// The tools that are one glyph each: in the side column the capsule's cells.
    private var glyphTools: some View {
        ForEach(PlayerToolRule.glyphTools(tools), id: \.self) { control(for: $0) }
    }

    /// The control of a tool; the `switch` has no default, so a new tool
    /// asks for its line here.
    @ViewBuilder
    private func control(for tool: PlayerToolRule.Tool) -> some View {
        switch tool {
        case .queue: queueControl
        case .bookmarks: bookmarksControl
        case .lyrics: lyricsControl
        case .transcript: transcriptControl
        case .driveMode: driveModeControl
        case .markFinished: markFinishedControl
        case .playlist: playlistControl
        case .source: catalogSourceControl
        }
    }

    /// The player is the surface with the strongest reason to put a running
    /// title into a playlist and had the weakest equipment for it: neither a
    /// queue nor a playlist action. Both come from the SAME shared component
    /// as everywhere else.
    @ViewBuilder
    private var playlistControl: some View {
        if let id = viewModel.item?.id {
            Menu {
                CatalogQueueButtons(itemId: id)
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
            .accessibilityIdentifier("player-add-to-playlist")
        }
    }

    private var driveModeControl: some View {
        Button { DriveModeController.shared.enter() } label: {
            Label("Drive Mode", systemImage: "car.fill")
        }
        .accessibilityIdentifier("player-drive-mode")
    }

    /// Since the music catalog tiles PLAY on tap, the path skips the detail
    /// sheet, and that is where the ToS-mandated attribution stood (artist,
    /// provider, backlink). The player carries it itself now: licence and
    /// source visible, with a link to the source page. No catalog title means
    /// no line.
    @ViewBuilder
    private var catalogSourceControl: some View {
        if let id = viewModel.item?.id, ItemNamespace.isCatalog(id) {
            let source = catalogFacts.sourceURL(id)
            VStack(alignment: .leading, spacing: 4) {
                // The rights as the book page names them.
                CatalogRightsSection(itemId: id, year: viewModel.item?.media.metadata?.publishedYear?.value,
                                     licence: catalogFacts.licence(id), font: .footnote,
                                     alignment: .leading, linksSource: false)
                if let source = OpenableLink.url(source) {
                    Link(destination: source) {
                        Label("View source", systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                    .accessibilityIdentifier("player-zur-quellseite")
                }
            }
        }
    }

    private var markFinishedControl: some View {
        // In the player the marked item is by definition the running one,
        // so marking it as heard stops it. `toggleFinished` alone only flips
        // the mark. Read the direction FIRST, because afterwards it has
        // already turned; the opposite direction stays without effect and
        // leaves position and playback untouched.
        // The player's flag is the true end already (the tail never sets
        // it); the toggle still asks the one rule like every other.
        let gesture = ProgressMark.markGesture(atTrueEnd: viewModel.isFinished)
        return Button {
            Task {
                // A book (by the one positive assignment of an id) takes the
                // door of the tile menu and the detail page; it ends the
                // title itself when the mark is written.
                if let active = coordinator.activeItem, active.id == viewModel.item?.id,
                   MediaFamily.kind(for: active.id) == .audiobooks {
                    if let refusal = await viewModel.markWithTheBookDoor(
                        active, coordinator: coordinator, libraryViewModel: AppSession.shared.libraryViewModel) {
                        viewModel.errorMessage = refusal
                    }
                    return
                }
                let wasFinished = viewModel.isFinished
                await viewModel.toggleFinished()
                if !wasFinished, let id = viewModel.item?.id {
                    coordinator.markPlayedAndAdvance(itemId: id)
                }
            }
        } label: {
            Label(gesture.marksPlayed ? String(localized: "Mark Finished") : String(localized: "Mark Unfinished"),
                  systemImage: gesture.marksPlayed ? "checkmark.circle" : "checkmark.circle.fill")
        }
        .accessibilityIdentifier("player-mark-finished")
    }

    /// Transcript. Podcast episodes only, and only when the feed's
    /// `podcast:transcript` actually parsed (no tag → no entry, silently).
    /// Shown only when `tools` says so; the decision is not repeated here.
    private var transcriptControl: some View {
        Button { showTranscript = true } label: {
            Label("Transcript", systemImage: "text.quote")
        }
        .accessibilityIdentifier("player-transcript")
    }

    /// Up-Next home at the player: opens the global queue (sheet). The queue is
    /// a player concept, so its entry lives HERE, not on the library tabs.
    private var queueControl: some View {
        Button { showQueue = true } label: {
            Label("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        .accessibilityIdentifier("player-queue")
    }

    /// The controls under or beside the cover, measured: their frame caps the
    /// overlay's dismiss zones so the chapter buttons and the scrubber stay
    /// tappable. They keep their own height; the cover gives way (`PlayerFit`).
    private var controlsBlock: some View {
        VStack(spacing: 20) { controlsColumn }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                controlsHeight = DetailCoverSide.settled(controlsHeight, measured: $0)
            }
            .background(GeometryReader { controls in
                Color.clear.preference(
                    key: PlayerControlsFramePreferenceKey.self,
                    value: controls.frame(in: .named(CoordinateSpace.fullPlayerOverlayName))
                )
            })
    }

    /// The player's side column: the library's column with the player's
    /// parts in it. The glyph tools and the sleep timer are the capsule's
    /// cells, AirPlay is the round button at its foot, where the search
    /// stands in the library. The player is a dark page: dark glass.
    private var sideColumn: some View {
        VStack(spacing: SideColumnStyle.gap) {
            // Where the system stands a page's back button in the column,
            // with the system's sign for closing a sheet.
            SideRoundButton(systemImage: "xmark", label: "Close") { closePlayer() }
                .accessibilityIdentifier("player-close")
            Spacer(minLength: 16)
            SideCapsule {
                Group {
                    glyphTools
                    SleepTimerMenu(viewModel: viewModel, columnCell: true)
                }
                .modifier(SideCapsuleToolCell())
            }
            SideRound {
                AirPlayButton(tintColor: .white)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var airPlayControl: some View {
        AirPlayButton(tintColor: .white)
            .frame(width: 44, height: 44)
    }

    /// Shown only when `tools` says so (lyrics found for the current
    /// song, server-first with the LRCLIB fallback); the decision is not
    /// repeated here.
    private var lyricsControl: some View {
        Button { showLyrics = true } label: {
            Label("Lyrics", systemImage: "quote.bubble")
        }
    }

    /// Shown only when `tools` says so (a source that keeps bookmarks);
    /// the decision is not repeated here.
    private var bookmarksControl: some View {
        Button { showBookmarks = true } label: {
            Label("Bookmarks", systemImage: "bookmark")
        }
    }

    // MARK: - Helfer

    private var chapterCounterText: String {
        guard let current = viewModel.currentChapter,
              let idx = viewModel.chapters.firstIndex(of: current) else { return "" }
        let count = viewModel.chapters.count
        // Music counts tracks, not chapters.
        return viewModel.isMusicItem
            ? String(localized: "Track \(idx + 1) of \(count)")
            : String(localized: "Chapter \(idx + 1) of \(count)")
    }

    private func format(_ seconds: Double) -> String { ClockText.position(seconds) }

    /// The words of the lower progress question, for a conflict of the
    /// title on screen only; a conflict of another title shows nothing here.
    private var conflictWords: ServerConflictWords? {
        guard ServerConflictWords.asks(conflictItemId: viewModel.pendingServerConflict?.itemId, shownItemId: viewModel.item?.id),
              let conflict = viewModel.pendingServerConflict else { return nil }
        return ServerConflictWords.of(saved: conflict.serverTime, current: conflict.localTime, clock: { ClockText.position($0) })
    }

}

extension PlayerView {
    /// The player's ground: the cover's colour holds undimmed through the
    /// upper part (`groundHold`) and only then runs into black. The sheet
    /// and its open corners both fill with it.
    static let groundHold: Double = 0.45
    nonisolated static let groundOpacity: Double = 0.95

    /// Red, green and blue of a colour, 0 to 1.
    static func components(_ color: UIColor) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }

    /// The cover's colour as the ground takes it (`PlayerGround.lifted`).
    static func lifted(_ accent: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(accent).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lifted = PlayerGround.lifted([r, g, b, a].map(Double.init))
        return Color(red: lifted[0], green: lifted[1], blue: lifted[2], opacity: lifted[3])
    }

    /// The gap between two controls of the transport row: 24, at the
    /// accessibility sizes 12, and down to 12 where the column is narrow.
    static func transportGap(tight: Bool) -> some View {
        let maxGap: CGFloat = tight ? 12 : 24
        return Spacer(minLength: 12).frame(maxWidth: maxGap)
    }

    /// The dark appearance keeps the cover's own colour, the light one lifts it.
    static func groundColour(_ accent: Color, dark: Bool) -> Color { dark ? accent : lifted(accent) }

    /// Almost opaque at rest, gone at the end of the drag.
    nonisolated static func groundFade(dragProgress: CGFloat) -> Double {
        max(0.0, groundOpacity - Double(dragProgress) * groundOpacity)
    }

    /// Where the ground is black: at the foot in the dark appearance, a
    /// little higher in the light one, under the lifted colour.
    static func groundBlack(dark: Bool) -> Double { dark ? 1 : 0.9 }

    /// The text on the filled answer of a question: the system fills it dark
    /// blue in the light appearance and light blue in the dark one.
    static func decisionText(dark: Bool) -> Color { dark ? .black : .white }

    static func ground(_ accent: Color, blackAt: Double = 1) -> LinearGradient {
        LinearGradient(stops: [.init(color: accent, location: 0), .init(color: accent, location: groundHold),
                               .init(color: .black, location: blackAt)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The player's row: the symbol alone on the iPhone, symbol and word on the
/// iPad. Either way the word stays the button's name for VoiceOver.
struct PlayerRowLabelStyle: LabelStyle {
    let symbolsOnly: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if symbolsOnly {
            Label(configuration).labelStyle(.iconOnly)
        } else {
            Label(configuration).labelStyle(.titleAndIcon)
        }
    }
}

/// The four corners a rounded sheet leaves open in its full-screen rect:
/// the rect with the rounded rect cut out (even-odd). The glass keeps its one
/// constant radius (a changing glass shape re-renders on every drag frame);
/// this shape fills what it leaves open while the sheet rests.
/// `nonisolated`: `Shape` is not main-actor bound, and the path is pure geometry.
nonisolated struct SheetCorners: Shape {
    var radius: CGFloat

    /// The sheet's reveal at rest (`FullPlayerOverlay`): the drag progress
    /// never goes below it, so it is the zero point of the corners' fade.
    static let restReveal: CGFloat = 0.15
    /// How much drag progress past rest fades the corners out completely.
    static let fadeSpan: CGFloat = 0.1

    /// The sheet's reveal over the drag's progress (0 at rest, 1 past the
    /// dismiss threshold): from `restReveal` up to 1.
    static func reveal(progress: CGFloat) -> CGFloat {
        restReveal + (1 - restReveal) * CGFloat(pow(Double(progress), 1.6))
    }

    /// Full at rest, gone a short way into the drag.
    static func opacity(dragProgress: CGFloat) -> Double {
        Double(min(1, max(0, 1 - (dragProgress - restReveal) / fadeSpan)))
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}

extension EnvironmentValues {
    /// The tabs stand at the side: the full player stands its own side
    /// column with its tools in it. Set by the library.
    @Entry var playerToolsAtSide = false
    /// Closes the full player the one way it closes (`FullPlayerOverlay`).
    /// A value keyed by its one closer, so a new overlay body does not
    /// make the player draw again (`KeyedAction`).
    @Entry var closePlayer: KeyedAction<Void> = .none
}
