// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog
import UIKit

/// Detail page of a book: cover, title, author, description and a play button
/// that starts playback in the coordinator and navigates to the full player.
/// Shown when tapping a book in the library.
///
/// Three layouts depending on available space:
/// - iPhone portrait: large cover across the full width with fade-out
/// - iPhone landscape and iPad: cover on the left, title/info/buttons to the
///   right (the extra width used sensibly instead of just scaling down)
struct BookDetailScreen: View {
    @Environment(\.itemRouter) private var router
    @Environment(\.catalogFacts) private var catalogFacts
    let entry: LibraryEntry
    @ObservedObject var coordinator: PlayerCoordinator
    /// Every listening event, so the progress this page reads from the
    /// device's marks follows it, not only the session's changes.
    @ObservedObject private var revision = ListeningRevision.shared
    /// Absent on the catalog entry path: a catalog title has no library
    /// list to refresh and no sibling entries. Every use is guarded, and
    /// the SERVER path keeps passing it exactly as before.
    var libraryViewModel: LibraryViewModel?
    /// Held, not observed: the page only CALLS the manager (start a download,
    /// read once for the diagnosis report). What shows the download state is
    /// `BookDownloadCapsule`, so a progress publish re-runs that capsule and
    /// not this page with its chapter list.
    private let downloadManager = DownloadManager.shared

    /// The same move that unified the show page, one page up: the server
    /// page is the FORM, and a catalog title enters through a second door
    /// instead of getting a smaller page of its own. The id decides per render what differs
    /// (progress home, provider, secondary buttons); the page is the same.
    init(entry: LibraryEntry, coordinator: PlayerCoordinator,
         libraryViewModel: LibraryViewModel) {
        self.entry = entry
        self.coordinator = coordinator
        self.libraryViewModel = libraryViewModel
    }

    init(catalogItem: LibraryItem, coordinator: PlayerCoordinator) {
        self.entry = LibraryEntry(item: catalogItem, progress: nil)
        self.coordinator = coordinator
        self.libraryViewModel = nil
    }

    /// Resolved from the ID per render, never stored: the same rule that
    /// kept the subscribed show page honest during a cold start.
    private var isCatalogTitle: Bool { FreeCatalog.isCatalogId(entry.id) }

    /// The provider that answers for THIS title, resolved from its id.
    ///
    /// It used to route only a catalog title and hand everything else to the
    /// coordinator's provider. That one is fixed at construction and is the
    /// MAIN library provider, not whatever plays: `PlayerCoordinator.provider`
    /// is a `let` from its `init`, and `AppSession` builds it with the main
    /// one. So the answer was the same wrong answer every time, which is the
    /// wrong question for a BROWSED title whose id names its source: a
    /// Jellyfin book asked the library server, which has never heard of it,
    /// so the page stayed without tracks and the player without chapters.
    /// The router answers with the main provider for an id that carries no
    /// namespace, so the server path is unchanged.
    private var detailProvider: any AudioProvider { router.provider(entry.id) }

    @State private var detail: LibraryItemDetail?
    /// The link on maer.fm for a catalog book; nil for any other title.
    @State private var shareOffer: SharedLinkOffer?
    /// The item the page names (`BookPageItem`): the entry's, else the
    /// loaded detail's when the entry carries no title.
    private var shownItem: LibraryItem { BookPageItem.shown(entry: entry.item, detail: detail) }
    @State private var isLoading = true
    /// The detail could not be fetched: the page says so and offers the
    /// retry, instead of an empty description and a silent download button.
    @State private var detailFailed = false
    /// The title's source is switched off: the page says that, without a retry.
    @State private var sourceIsOff = false
    @Environment(\.holdDownload) private var holdDownload
    @State private var ownMark: BookFinishMark.OnPage?
    @State private var errorMessage: String?
    /// The last check of the download found every file.
    @State private var downloadIsWhole = false
    @StateObject private var colorLoader = CoverColorLoader()
    /// Label column scales with Dynamic Type. 90pt fixed broke
    /// the longer labels mid-word at AX sizes.
    @ScaledMetric(relativeTo: .caption) private var infoLabelWidth: CGFloat = 90
    /// What the two buttons under the main one take side by side, at the
    /// current type size (`DetailButtonRow`).
    @ScaledMetric(relativeTo: .body) private var buttonPairWidth: CGFloat = DetailButtonRow.sideBySideMinWidth
    /// The same in their compact form.
    @ScaledMetric(relativeTo: .body) private var compactPairWidth: CGFloat = DetailButtonRow.compactMinWidth

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.isOnline) private var isOnline

    private var buttonShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }


    /// The cover's long press downloads or deletes the book, with the same
    /// entries as the book cells' menu. The labelled capsule below stays;
    /// the long press is the way every detail page shares.
    @ViewBuilder
    private var coverDownloadMenu: some View {
        if BookPageItem.offersDownload(entry.id) {
            BookDownloadMenuItems(itemId: entry.id)
        }
    }

    /// The cover as a card across the page's own width: the width the
    /// window gives this page, not the screen's, so a split window and an
    /// unfolded iPhone Duo get a cover that fits (`DetailCoverCard`).
    private func heroCover(side: CGFloat) -> some View {
        VStack(spacing: CoverProgressBar.gap) {
            coverImageContent
                .frame(width: side, height: side)
                .clipped()
                .contextMenu { coverDownloadMenu }
                .coverCard()
                // The author portrait floats on the SEAM between cover and
                // gradient (avatar-over-banner pattern), trailing side. Mostly
                // above the edge, dipping slightly below it.
                .overlay(alignment: .bottomTrailing) {
                    authorPortrait
                        .padding(.trailing, 20)
                        .offset(y: Self.portraitSize / 2 - 16)
                }
            // The bar under the card, as under every book cover.
            CoverProgressBar(fraction: currentProgress.flatMap { $0.isStarted && !isFinished ? $0.fraction : nil },
                             width: side)
        }
        .frame(maxWidth: .infinity)
    }

    /// LibriVox hi-res cover once resolved (thumb first, soft upgrade):
    /// the affordance the old catalog sheet carried, kept on the page.
    @State private var hiresCover: URL?

    private var coverImageContent: some View {
        CachedAsyncImage(url: hiresCover ?? router.largeCoverURL(entry.id)) { image, pixels in
            // A large cover stands alone on its page, so it can afford
            // the blurred enlargement behind a fitted picture.
            CoverFitting(image: image, pixelSize: pixels, backdrop: .blurredSelf)
        } placeholder: {
            Rectangle()
                .fill(Color.secondary.opacity(0.15))
                .overlay(Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary))
        }
        .animation(.easeInOut(duration: 0.25), value: hiresCover)
        .task {
            if entry.id.hasPrefix(FreeCatalog.librivoxPrefix) {
                hiresCover = await LibriVoxCoverLoader.hiresCover(forItemId: entry.id)
            }
        }
    }

    /// Author and progress under the title (`DetailHeader`). White for the
    /// hero view (it sits on the colored gradient background, where
    /// `.secondary` would not read), normal adaptive colors for the wide
    /// layouts (there the background is the normal system background).
    @ViewBuilder
    private func headLines(isHero: Bool) -> some View {
        if let author = shownItem.author {
            // Round author portrait next to the author line. ONLY when
            // the server ships an image (no placeholder, no initials; the
            // row looks like before otherwise, same rule as music artists
            // without a picture). Tapping filters the library to this
            // author (the image is function, not decoration) and is only
            // active when the author has MORE than one work here.
            // In the hero the portrait FLOATS on the cover edge (see
            // heroCover overlay). The author line stays pure text. The
            // wide layouts keep the inline row.
            if isHero {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(AnyShapeStyle(.white.opacity(0.75)))
            } else {
                HStack(spacing: 12) {
                    authorPortrait
                    Text(author)
                        .font(.subheadline)
                        .foregroundStyle(AnyShapeStyle(.secondary))
                }
            }
        }
        let status = bookStatusText(currentProgress, duration: entry.item.media?.duration, finished: isFinished)
        if !status.isEmpty {
            Text(verbatim: status)
                .font(.caption)
                .foregroundStyle(isHero ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(.secondary))
        }
    }

    /// Portrait URL. Only for ABS books whose expanded payload carries an
    /// author id; the request itself only renders when the image loads.
    private var authorImageURL: URL? {
        guard let authorId = detail?.media.metadata?.authors?.first?.id else { return nil }
        return (detailProvider as? APIClient)?.authorImageURL(authorId: authorId)
    }

    /// The author's works in the library. The tap filter is only active
    /// for more than one work (pure rule, tested).
    private var authorWorks: [LibraryEntry] {
        guard let author = shownItem.author else { return [] }
        return (libraryViewModel?.entries ?? []).filter { $0.item.author == author }
    }

    /// Portrait diameter. Floats on the cover/gradient seam.
    private static let portraitSize: CGFloat = 72

    @ViewBuilder
    private var authorPortrait: some View {
        if let url = authorImageURL {
            let works = authorWorks
            // Frame INSIDE the success branch: while loading (and when the
            // server has no image) nothing renders and nothing reserves space.
            // The row looks exactly like today.
            let portrait = CachedAsyncImage(url: url, useThumbnail: true) { image in
                // A clean round portrait in the established form language.
                // The show-cover corner badge's look (crisp image + thin white
                // rim), only ROUND. No smear, no dissolve, no grayscale.
                image.resizable().aspectRatio(contentMode: .fill)
                    .frame(width: Self.portraitSize, height: Self.portraitSize)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
            } placeholder: {
                // An `EmptyView` placeholder never "appears",
                // so CachedAsyncImage's `.task(id:)` never fired and the load
                // never STARTED. Server 200s notwithstanding. A zero-sized
                // real view participates in the lifecycle while still
                // reserving no visible space without an image.
                Color.clear.frame(width: 0, height: 0)
            }
            if let libraryViewModel,
               LibraryViewModel.authorFilterEnabled(workCount: works.count),
               let author = shownItem.author {
                NavigationLink {
                    BrowseBooksScreen(title: author, entries: works,
                                      playerCoordinator: coordinator,
                                      libraryViewModel: libraryViewModel)
                } label: { portrait }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("All books by \(author)"))
            } else {
                portrait
            }
        }
    }

    /// Side-by-side layout (landscape): cover column pinned to the edges on
    /// the left, scrollable info column on the right. A short page fills the
    /// full height with the SHARP cover; a tall one would need a far larger
    /// source, so a heavily BLURRED ambient panel (blur hides any resolution)
    /// carries the height with the sharp cover floating on top
    /// (`BookDetailCover`, by the page's height, not the device).
    private var sideBySideLayoutView: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if BookDetailCover.sharpFills(height: geo.size.height) {
                    coverImageContent
                        .frame(width: geo.size.height, height: geo.size.height)
                        .clipped()
                        .contextMenu { coverDownloadMenu }
                } else {
                    ZStack {
                        coverImageContent
                            .frame(width: 420, height: geo.size.height)
                            .clipped()
                            .blur(radius: 45)
                            .overlay(Color.black.opacity(systemColorScheme == .dark ? 0.3 : 0.1))
                        BookCoverView(
                            url: router.coverURL(entry.id),
                            progress: currentProgress,
                            itemId: entry.id,
                            size: 320,
                            asCard: true
                        )
                        .contextMenu { coverDownloadMenu }
                    }
                    .frame(width: 420, height: geo.size.height)
                    .clipped()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        DetailHeader(title: shownItem.title) { _ in
                            EmptyView()
                        } lines: {
                            headLines(isHero: false)
                        } facts: {
                            infoSection(withPadding: false)
                        } actions: {
                            VStack(spacing: 14) {
                                playArea(withPadding: false)
                                buttonRow(width: geo.size.width - 420 - 48)
                            }
                        }
                        trailingSections(isHero: false)
                    }
                    // Room for the back button at the top, mini-player at the bottom.
                    .padding(.top, 60)
                    .padding(.bottom, 20)
                    .bottomBarClearance()
                    .padding(.horizontal, 24)
                }
                .scrollContentBackground(.hidden)
                .reportsBottomBarScroll()
            }
        }
        // Cover column all the way to the screen edges.
        .ignoresSafeArea()
    }

    /// A wide window (the open iPhone Duo, an iPad in landscape): cover and
    /// facts in the left column, the chapters as their own list in the
    /// right one. Each column scrolls on its own.
    private var twoColumnLayoutView: some View {
        FoldColumns { column in
            let content = column.width - 24 - FoldSplit.pageGutter
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DetailHeader(title: shownItem.title) { _ in
                        // In its half, sized once from the column's room
                        // (`DetailCoverSide`).
                        BookCoverView(
                            url: router.coverURL(entry.id),
                            progress: currentProgress,
                            itemId: entry.id,
                            size: DetailCoverSide.side(columnWidth: content, height: column.height, top: 60),
                            asCard: true
                        )
                        .contextMenu { coverDownloadMenu }
                    } lines: {
                        headLines(isHero: false)
                    } facts: {
                        infoSection(withPadding: false)
                    } actions: {
                        VStack(spacing: 14) {
                            playArea(withPadding: false)
                            buttonRow(width: content)
                        }
                    }
                    trailingSections(isHero: false, showsChapterLink: false)
                }
                .padding(.top, 60)
                .padding(.bottom, 20)
                .bottomBarClearance()
                // At the fold the gutter the frame counts on (`FoldColumns`).
                .padding(.leading, 24)
                .padding(.trailing, FoldSplit.pageGutter)
            }
            .scrollContentBackground(.hidden)
            .reportsBottomBarScroll()
        } trailing: { _ in
            chapterColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// The download and mark buttons: side by side where both fit whole,
    /// else side by side with glyph and short word, else one under the
    /// other (`DetailButtonRow`).
    private func buttonRow(width: CGFloat) -> some View {
        let form = DetailButtonRow.form(width: width, needs: buttonPairWidth, compactNeeds: compactPairWidth)
        let layout = form == .stacked
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            downloadSection(compact: form == .compact)
            markAsFinishedButton(compact: form == .compact)
        }
    }

    /// The right column of the wide page: the chapter list itself, not a
    /// link to it.
    @ViewBuilder
    private var chapterColumn: some View {
        if let resolved = resolvedChapters, !resolved.chapters.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(ChapterModel.selectorLabel(isMusic: false, isFallback: resolved.isFallback))
                    .font(.headline)
                    .padding(.leading, FoldSplit.pageGutter)
                    .padding(.trailing, 20)
                    .padding(.top, 60)
                    .padding(.bottom, 8)
                DetailChapterList(bookTitle: shownItem.title, chapters: resolved.chapters,
                                  coordinator: coordinator, entry: entry, embedded: true)
            }
        } else if isLoading {
            ProgressView().padding(.top, 80)
        }
    }

    /// The SAME validated/resolved chapter list the player uses, never the
    /// raw server chapters. Otherwise a coverage-fallback book shows a
    /// different (broken) chapter list here than in the player.
    private var resolvedChapters: (chapters: [ABSChapter], isFallback: Bool)? {
        guard let detail else { return nil }
        let resolved = ChapterModel.resolved(detail: detail)
        return (resolved.chapters, resolved.isFallback)
    }

    /// Chapter link, error text and description. Shared between the portrait and
    /// landscape layouts; the wide page shows the chapters in their own column.
    @ViewBuilder
    private func trailingSections(isHero: Bool, showsChapterLink: Bool = true) -> some View {
        if showsChapterLink, let resolved = resolvedChapters, !resolved.chapters.isEmpty {
            chapterLink(resolved.chapters, isFallback: resolved.isFallback, isHero: isHero)
        }

        if let errorMessage {
            Text(errorMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .padding(.horizontal)
        }

        if downloadIsWhole { DownloadWholeLine(itemId: entry.id) }

        if let description = detail?.media.metadata?.description, !description.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Description")
                    .font(.headline)
                Text(htmlPlainText(description))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
        } else if isLoading {
            ProgressView().padding()
        } else if detailFailed {
            TitleProblem(itemId: entry.id, sourceIsOff: sourceIsOff,
                         failure: LoadFailedView(form: .line) { Task { await loadDetail() } })
                .padding(.horizontal)
        }

        // The catalog title's rights and takeover, exactly what the old
        // sheet carried: the licence capsule (or the computed note), the
        // source backlink, and for LibriVox books the take-into-library
        // menu. Server titles never show these.
        if isCatalogTitle {
            // Read here, where the page draws again once its detail (and
            // with it the source's rights) has loaded.
            CatalogRightsSection(item: entry.item, licence: catalogFacts.licence(entry.id))
                .padding(.horizontal)
            if entry.id.hasPrefix(FreeCatalog.librivoxPrefix) {
                LibriVoxTakeoverSection(item: entry.item)
                    .padding(.horizontal)
            }
        }

        // How close to the end this book counts as finished (credits).
        PlayedTailBookRow(itemId: entry.id)
            .padding(.horizontal)
    }

    var body: some View {
        // Side-by-side only in LANDSCAPE (iPhone via compact height, iPad via
        // geometry. Its size classes don't change on rotation). Portrait
        // always uses the single-column hero layout, on iPad too.
        GeometryReader { geo in
        let layout = BookDetailLayout.of(width: geo.size.width, height: geo.size.height,
                                         compactHeight: verticalSizeClass == .compact)
        let useSideBySideLayout = layout != .hero
        ZStack {
            if !useSideBySideLayout {
                // Gradient as the BACKGROUND for the whole upper area, like the
                // large player. Cover and title sit freely on top.
                // No more black at the very top (starts directly with the cover
                // color), fades softly to black just below the buttons and stays
                // black after that.
                LinearGradient(
                    stops: [
                        .init(color: colorLoader.topAccent, location: 0.00),
                        .init(color: colorLoader.topAccent.opacity(0.85), location: 0.45),
                        .init(color: .black.opacity(0.75), location: 0.85)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            } else {
                // Carry the cover color theme into the side-by-side layout.
                // Fading into the SYSTEM tone: black in dark mode, white in
                // light mode (adaptive text stays readable on the pastel top).
                LinearGradient(
                    stops: [
                        .init(color: colorLoader.topAccent.opacity(systemColorScheme == .dark ? 0.7 : 0.45), location: 0.0),
                        .init(color: systemColorScheme == .dark ? .black : .white, location: 0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            if layout == .twoColumns {
                twoColumnLayoutView
            } else if useSideBySideLayout {
                sideBySideLayoutView
            } else {
                ScrollView {
                    VStack(spacing: 20) {
                        DetailHeader(title: shownItem.title, textInset: 16) { _ in
                            // A card, sized once from the window's room
                            // (`DetailCoverCard`).
                            let coverForm = DetailCoverCard.form(
                                width: geo.size.width,
                                height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                                safeTop: geo.safeAreaInsets.top)
                            heroCover(side: coverForm.side)
                                .padding(.top, coverForm.top)
                        } lines: {
                            headLines(isHero: true)
                        } facts: {
                            infoSection(withPadding: true)
                        } actions: {
                            VStack(spacing: 14) {
                                playArea(withPadding: true)
                                buttonRow(width: min(geo.size.width, 600) - 32)
                                    .padding(.horizontal)
                            }
                        }

                        trailingSections(isHero: true)
                    }
                    // Free space at the page end: mini-player + search button
                    // otherwise cover the last lines.
                    .padding(.bottom, 20)
                    .bottomBarClearance()
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
                // Without this the ScrollView itself has an opaque default fill
                // that sits over the gradient in the background.
                .scrollContentBackground(.hidden)
                .reportsBottomBarScroll()
                // Must sit on the ScrollView itself (a child cannot break through
                // the safe area).
                .ignoresSafeArea(edges: .top)
                // Portrait/hero layout is ALWAYS dark (cover gradient):
                // pin the scheme so .primary text and glass stay light-on-dark.
                .environment(\.colorScheme, .dark)
                .darkPageBesideSideColumn()
            }
        }
        } // GeometryReader
        .untitledDetailPage()
        .pageActions("book-actions", shown: shareOffer != nil) {
            if let shareOffer { SharedLinkButton(offer: shareOffer, title: shownItem.title) }
        }
        .sharedLink(SharedLink.content(bookId: entry.id, title: shownItem.title, author: shownItem.author,
                                       audioURL: nil),
                    cover: router.coverURL(entry.id), to: $shareOffer)
        .task { await loadDetail() }
        .task(id: entry.id) {
            await colorLoader.load(from: router.coverURL(entry.id))
        }
    }

    // MARK: - Play/Pause

    /// Play button + optional "Start from beginning" link below it.
    @ViewBuilder
    private func playArea(withPadding: Bool) -> some View {
        VStack(spacing: 8) {
            playButton(withPadding: withPadding)
            if currentProgress?.isStarted == true || isFinished {
                Button("Start from Beginning") {
                    Task { await restartFromBeginning() }
                }
                .font(.footnote)
                .foregroundStyle(withPadding ? AnyShapeStyle(.white.opacity(0.7)) : AnyShapeStyle(.secondary))
            }
        }
    }

    /// The detail of the book (description, chapters, the download's
    /// tracks). A downloaded book shows the detail kept with it at once, and
    /// keeps it while the server does not answer (`BookPageDetail`). A
    /// failure has its line and, without a kept detail, turns the page's
    /// empty description into the retry; a cancellation is no failure.
    private func loadDetail() async {
        isLoading = true
        detailFailed = false
        await downloadManager.ensureScanned()
        let kept = detail ?? downloadManager.loadCachedDetail(forItemId: entry.id)
        detail = kept
        do {
            detail = try await detailProvider.fetchItemDetail(itemId: entry.id)
        } catch {
            detailFailed = BookPageDetail.of(fetched: nil, kept: kept, wasCancelled: error.isCancellation).failed
            if !error.isCancellation {
                Logger.library.notice("BOOK detail failed item=\(entry.id, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
                sourceIsOff = error is FreeCatalog.SourceSwitchedOff
            }
        }
        isLoading = false
    }

    /// Deliberate restart: a jump to 0 counts as a user action and is synced
    /// immediately (no conflict dialog).
    private func restartFromBeginning() async {
        if coordinator.activeItem?.id == entry.id, let vm = coordinator.viewModel {
            let before = vm.waitWindow
            guard await vm.startOver(), WaitWindow.stillStands(before, vm.waitWindow) else { return }
            vm.play()
        } else {
            await coordinator.startOver(entry.item)
        }
    }

    // MARK: - Chapters

    private func chapterLink(_ chapters: [ABSChapter], isFallback: Bool, isHero: Bool) -> some View {
        NavigationLink {
            DetailChapterList(
                bookTitle: shownItem.title,
                chapters: chapters,
                coordinator: coordinator,
                entry: entry
            )
        } label: {
            HStack {
                // A fallback book navigates PARTS. The row must not
                // promise chapters the selector then calls "Teil N".
                Label(ChapterModel.selectorLabel(isMusic: false, isFallback: isFallback),
                      systemImage: "list.bullet")
                    .font(.subheadline)
                    .foregroundStyle(isHero ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                Spacer()
                Text("\(chapters.count)")
                    .font(.subheadline)
                    .foregroundStyle(isHero ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(.secondary))
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(isHero ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(.secondary))
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
        }
        .modifier(AdaptiveGlassBackground(shape: buttonShape))
        .padding(.horizontal)
    }

    /// If THIS book is currently the active session, a dedicated, truly
    /// observing subview is used (see `ActivePlayButton`). Otherwise the button
    /// does not reliably react to play/pause changes, for the same reason as the
    /// mini-player: `coordinator` itself only notifies when `viewModel` is
    /// re-SET, not when values WITHIN it (like `isPlaying`) change.
    @ViewBuilder
    private func playButton(withPadding: Bool) -> some View {
        Group {
            if let vm = coordinator.viewModel, coordinator.activeItem?.id == entry.id {
                ActivePlayButton(viewModel: vm)
            } else {
                DetailMainButton(title: isThisBookLoading ? String(localized: "Starting…") : playButtonLabel,
                                 systemImage: "play.fill", isBusy: isThisBookLoading) {
                    Task { await coordinator.open(item: entry.item) }
                }
                .disabled(isThisBookLoading)
                .accessibilityIdentifier("book-play")
            }
        }
        .padding(.horizontal, withPadding ? 16 : 0)
    }

    // MARK: - Zusatzinfos

    @ViewBuilder
    func infoSection(withPadding: Bool) -> some View {
        let facts = DetailFacts.media(entry: entry.item, detail: detail)
        let narrator = facts?.metadata?.narratorName
        let series = facts?.metadata?.seriesName
        let genres = facts?.metadata?.genres
        let year = facts?.metadata?.publishedYear?.value
        let duration = facts?.duration

        let hasAnyInfo = [narrator, series, year].contains { $0?.isEmpty == false }
            || (genres?.isEmpty == false)
            || (duration ?? 0) > 0

        // `withPadding` also reveals whether this is the hero view (sits on the
        // colored gradient background, so needs white text) or the side-by-side
        // layout (normal system background, normal adaptive colors suffice).
        if hasAnyInfo {
            VStack(alignment: .leading, spacing: 6) {
                if let series, !series.isEmpty {
                    infoRow(label: "Series", value: series, isHero: withPadding)
                }
                if let narrator, !narrator.isEmpty {
                    infoRow(label: "Narrator", value: narrator, isHero: withPadding)
                }
                if let genres, !genres.isEmpty {
                    infoRow(label: "Genre", value: genres.joined(separator: ", "), isHero: withPadding)
                }
                if let year, !year.isEmpty {
                    infoRow(label: "Released", value: year, isHero: withPadding)
                }
                if let duration, duration > 0 {
                    infoRow(label: "Total Duration", value: formattedDuration(duration), isHero: withPadding)
                }
                // The card's words for the same moment (`ListeningMoment`):
                // the newer of the local and the server stand, or playing now.
                if let heard = CardStatusLine.lastHeard(itemId: entry.id,
                                                        server: currentProgress?.lastUpdate ?? 0) {
                    infoRow(label: "Last Listened", value: heard, isHero: withPadding)
                }
            }
            .padding(.horizontal, withPadding ? 16 : 0)
        }
    }

    private func infoRow(label: LocalizedStringKey, value: String, isHero: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(isHero ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(.secondary))
                .frame(width: infoLabelWidth, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(isHero ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            Spacer()
        }
    }

    private func formattedDuration(_ seconds: Double) -> String {
        DurationText.length(seconds: seconds)
    }

    // MARK: - Mark as played

    /// Read the CURRENT library entry, not the navigation-time snapshot, so
    /// a restart that cleared the finished flag (markUnfinishedLocally) is
    /// reflected here immediately. Otherwise the page kept showing the book as finished.
    private var currentProgress: BookProgress? {
        // A catalog title's progress lives on the DEVICE (localPosition),
        // not in any library list. Same witness the continue rows read.
        if isCatalogTitle {
            guard let mark = ListeningStore.mark(entry.id) else { return nil }
            return BookProgress.fromDeviceMark(position: mark.position, updatedAtMs: mark.updatedAtMs,
                                               markedDuration: mark.duration,
                                               itemDuration: entry.item.media?.duration,
                                               tail: PlayedTail.seconds(forItemId: entry.id))
        }
        // The same source as the route that opened the page: grid and shelves.
        return libraryViewModel?.shelvedEntry(id: entry.id)?.progress
            ?? entry.progress
    }

    private var isFinished: Bool {
        let progress = currentProgress
        return ownMark?.holds(for: progress) ?? progress?.countsAsFinished ?? false
    }

    /// The finished toggle: the true end, or this page's own last mark.
    private var finishGesture: ProgressMark.MarkGesture {
        let progress = currentProgress
        return ProgressMark.markGesture(atTrueEnd: ownMark?.holds(for: progress) ?? progress?.atTrueEnd ?? false)
    }

    /// `compact`: the short word, so both buttons share one row.
    private func markAsFinishedButton(compact: Bool) -> some View {
        let gesture = finishGesture
        let title = switch (gesture.marksPlayed, compact) {
        case (true, false): String(localized: "Mark as Finished")
        case (false, false): String(localized: "Mark as Unfinished")
        case (true, true): String(localized: "Mark Finished")
        case (false, true): String(localized: "Mark Unfinished")
        }
        return Button {
            Task { await toggleFinishedMark() }
        } label: {
            Label(title, systemImage: gesture.marksPlayed ? "checkmark.circle" : "checkmark.circle.fill")
                .lineLimit(1)
            .font(.subheadline)
            .foregroundStyle(.primary)
            // Same height source as the download capsule next to it.
            .frame(maxWidth: .infinity, minHeight: CoverBadge.detailControl)
            .padding(.vertical, 2)
        }
        .modifier(AdaptiveGlassBackground(shape: Capsule()))
    }

    private func toggleFinishedMark() async {
        errorMessage = nil
        let target = finishGesture.marksPlayed
        let outcome = await BookFinishMark.apply(entry, target: target, progress: currentProgress,
                                                 provider: detailProvider, coordinator: coordinator,
                                                 libraryViewModel: libraryViewModel)
        if let reason = outcome.reason {
            errorMessage = reason
        } else {
            ownMark = BookFinishMark.OnPage(finished: target, over: currentProgress)
        }
    }

    // MARK: - Download

    /// `compact`: the short word, so both buttons share one row.
    @ViewBuilder
    private func downloadSection(compact: Bool) -> some View {
        // The secondary buttons follow the RIGHTS. A catalog title has no
        // download path today (the copy stays gated on a stated licence,
        // and the shellac records never state one); a download button here
        // would OPEN a way every other surface keeps closed.
        // Marking as finished stays: that is the listener's own statement.
        if BookPageItem.offersDownload(entry.id) {
            BookDownloadCapsule(itemId: entry.id, canStart: detail != nil && isOnline, compact: compact) {
                await askAndDownload()
            }
        }
    }

    private func askAndDownload() async {
        // Without its detail nothing can be checked: it is asked first, and
        // the page says when that fails.
        if detail == nil { await loadDetail() }
        guard let detail else { return }
        // The provider that PRODUCED this detail, not the one that happens to
        // play. `detailProvider` already routes a catalog title by its id for
        // exactly that reason; the download used to ignore it.
        let provider = detailProvider
        downloadIsWhole = false
        await CellularDownload.start(hold: holdDownload) {
            let began = await downloadManager.downloadByHand(item: detail, provider: provider, kind: .audiobooks)
            downloadIsWhole = BookDownloadShown.isWhole(
                began: began, trackCount: detail.media.tracks?.count ?? 0,
                present: Set(downloadManager.localTrackMap(forItemId: detail.id).keys))
        }
    }

    private var playButtonLabel: String {
        if let p = currentProgress, p.isStarted { return String(localized: "Continue Listening") }
        return String(localized: "Play")
    }

    /// True while the coordinator is loading exactly this book. So the spinner
    /// spins only on the right button, not when another book happens to load.
    private var isThisBookLoading: Bool {
        coordinator.isLoading && coordinator.activeItem?.id == entry.id
    }
}

/// The answer of a check that found every file, while the download stands:
/// deleted, it takes the line with it.
private struct DownloadWholeLine: View {
    let itemId: String
    @ObservedObject private var downloadStock = DownloadManager.stock

    var body: some View {
        if downloadStock.downloadedItemIds.contains(itemId) {
            Text("The download is complete.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .accessibilityIdentifier("book-download-whole")
        }
    }
}

/// The download capsule of the detail page: done with size, running with
/// progress, paused, failed, or the offer to save. It is the only part of the
/// page that reads the download state, so it is the part that observes the
/// manager; a progress publish re-runs this capsule, never the page with its
/// chapter list. Starting stays with the page, which owns the Wi-Fi question.
private struct BookDownloadCapsule: View {
    @Environment(\.itemRouter) private var router
    private let downloadManager = DownloadManager.shared
    @ObservedObject private var downloadStock = DownloadManager.stock
    @ObservedObject private var downloadProgress: ItemDownloadProgress
    let itemId: String
    /// The page knows whether a start can work: the detail must be loaded and
    /// the device online.
    let canStart: Bool
    /// The short word at the start, so the capsule shares one row with
    /// the mark button.
    let compact: Bool
    let start: () async -> Void

    /// The room for "100 %" beside the running bar, grown with the text.
    @ScaledMetric(relativeTo: .caption) private var percentWidth: CGFloat = 36

    private var deleteButton: some View {
        Button {
            downloadManager.deleteDownload(itemId: itemId)
        } label: {
            Image(systemName: "trash")
                .foregroundStyle(.secondary)
                .frame(width: CoverBadge.detailControl, height: CoverBadge.detailControl)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Delete Download"))
    }

    init(itemId: String, canStart: Bool, compact: Bool, start: @escaping () async -> Void) {
        self.itemId = itemId
        self.canStart = canStart
        self.compact = compact
        self.start = start
        _downloadProgress = ObservedObject(wrappedValue: DownloadManager.progress.item(itemId))
    }

    var body: some View {
        Group {
            if BookDownloadShown.stored(deletable: downloadManager.isDeletableDownload(itemId: itemId),
                                        hasPhase: downloadManager.phase[itemId] != nil) {
                // Same visual language as the neighbouring buttons: glass
                // capsule, primary/secondary text. No signal colors.
                // Compact: the stored glyph + size says it all. The full label
                // ("Available Offline") wraps badly in the half-width capsule
                // and lives on as the accessibility label instead.
                HStack(spacing: 8) {
                    // The labelled capsule stays, with the one
                    // symbol of the downloaded mark. The mark and the size
                    // are one element; the two buttons stand beside it, each
                    // reached and named on its own.
                    HStack(spacing: 8) {
                        Image(systemName: DownloadedMark.symbol)
                            .foregroundStyle(.primary)
                        Text(ByteCountFormatter.string(
                            fromByteCount: downloadStock.sizeByItem[itemId] ?? 0,
                            countStyle: .file
                        ))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Available Offline"))
                    .accessibilityIdentifier("book-download-done")
                    Spacer(minLength: 8)
                    // Re-check the download: fetches exactly the tracks that
                    // are missing or were stored corrupted (tiny error pages).
                    // 44pt hit areas; the capsule keeps its height via
                    // reduced vertical padding.
                    Button {
                        Task { await start() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.secondary)
                            .frame(width: CoverBadge.detailControl, height: CoverBadge.detailControl)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("Check Download"))
                    deleteButton
                }
                // ONE height source for the whole action row. Every
                // capsule is min. the 44 pt control height + 2 pt padding, so
                // the offline and mark-played capsules always line up.
                .frame(minHeight: CoverBadge.detailControl)
                .padding(.vertical, 2)
                .padding(.horizontal, 14)
                .modifier(AdaptiveGlassBackground(shape: Capsule()))
                // Hug the natural width so the size text never truncates.
                // The mark-played capsule takes the remaining row width instead.
                .fixedSize(horizontal: true, vertical: false)
            } else if let phase = downloadManager.phase[itemId] {
                switch phase {
                case .downloading(let progress):
                    HStack(spacing: 8) {
                        // Unknown total (server without Content-Length) → an
                        // indeterminate bar and no percentage instead of a
                        // bar frozen at 0%.
                        if progress < 0 {
                            ProgressView().tint(AppTheme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ProgressView(value: progress)
                                .tint(AppTheme.accent)
                            Text(progress, format: .percent.precision(.fractionLength(0)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: percentWidth, alignment: .trailing)
                        }
                        Button { downloadManager.pauseDownload(itemId: itemId) } label: {
                            Image(systemName: "pause.circle")
                                .foregroundStyle(.primary)
                        }
                        .accessibilityLabel(Text("Pause Download"))
                        Button { downloadManager.cancelDownload(itemId: itemId) } label: {
                            Image(systemName: "xmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(Text("Cancel Download"))
                    }
                    .frame(minHeight: CoverBadge.detailControl)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 14)
                    .modifier(AdaptiveGlassBackground(shape: Capsule()))
                case .paused(let progress):
                    HStack(spacing: 8) {
                        // Unknown total → no bar frozen at 0%, just the label.
                        if progress < 0 {
                            Text("Paused").font(.subheadline).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ProgressView(value: progress)
                                .tint(.secondary)
                        }
                        Button { downloadManager.resumeDownload(itemId: itemId) } label: {
                            Label("Resume", systemImage: "play.circle")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.accent)
                        }
                        Button { downloadManager.cancelDownload(itemId: itemId) } label: {
                            Image(systemName: "xmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(Text("Cancel Download"))
                    }
                    .frame(minHeight: CoverBadge.detailControl)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 14)
                    .modifier(AdaptiveGlassBackground(shape: Capsule()))
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 6) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(AppTheme.accent)
                            .lineLimit(2)
                        HStack(spacing: 8) {
                            Button {
                                Task { await start() }
                            } label: {
                                // Completed tracks are kept. Only missing files load.
                                Label("Load Missing Files", systemImage: "arrow.down.circle")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .modifier(AdaptiveGlassBackground(shape: Capsule()))
                            // A check that failed leaves the stored book here.
                            if downloadManager.isDeletableDownload(itemId: itemId) { deleteButton }
                        }
                    }
                }
            } else if MediaDownloadOffer.isPossible(router.provider(itemId).capabilities,
                                                    mayKeep: router.provider(itemId).mayKeep(itemId: itemId)) {
                Button {
                    Task { await start() }
                } label: {
                    // A leftover partial folder means only missing files load.
                    Label(
                        compact
                            ? String(localized: "Offline")
                            : downloadManager.hasPartialDownload(itemId: itemId)
                                ? String(localized: "Load Missing Files")
                                : String(localized: "Save Offline"),
                        systemImage: "arrow.down.circle"
                    )
                    .lineLimit(1)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: CoverBadge.detailControl)
                    .padding(.vertical, 2)
                }
                .modifier(AdaptiveGlassBackground(shape: Capsule()))
                // The spoken label keeps the full words in the compact form.
                .accessibilityLabel(downloadManager.hasPartialDownload(itemId: itemId)
                                    ? Text("Load Missing Files") : Text("Save Offline"))
                // Offline a download can't start. Disable instead of failing.
                .disabled(!canStart)
                // Locale-independent handles for the offline states. The
                // labels are translated AND state-dependent ("Save Offline"
                // vs. "Load Missing Files"), so they cannot serve as anchors.
                .accessibilityIdentifier("book-download-start")
            }
        }
    }
}

/// Chapter list of the detail page (lazy List. Books sometimes have 400+ chapters).
/// Tapping starts playback from this chapter; for the active book the current
/// chapter is highlighted.
struct DetailChapterList: View {
    let bookTitle: String
    let chapters: [ABSChapter]
    @ObservedObject var coordinator: PlayerCoordinator
    let entry: LibraryEntry
    /// In the right column of the wide book page instead of a page of its
    /// own: no title of its own, the page's ground shows through.
    var embedded = false

    /// The running chapter, heard from the player: the coordinator says
    /// nothing when only the chapter changes, and the player says too much.
    @State private var runningChapter: ABSChapter?

    private var isActiveBook: Bool { coordinator.activeItem?.id == entry.id }

    private var chapterChanges: AnyPublisher<ABSChapter?, Never> {
        coordinator.viewModel?.$currentChapter.eraseToAnyPublisher() ?? Just<ABSChapter?>(nil).eraseToAnyPublisher()
    }

    var body: some View {
        if embedded {
            rows
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
        } else {
            rows
                .navigationTitle(bookTitle)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var rows: some View {
        list.onReceive(chapterChanges) { if runningChapter != $0 { runningChapter = $0 } }
    }

    private var list: some View {
        List(chapters) { chapter in
            Button {
                Task { await play(chapter) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chapter.title)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        // A jump mark names its start already.
                        if let time = ChapterModel.timeLine(chapter) {
                            Text(time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if isActiveBook, runningChapter == chapter {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(AppTheme.accent)
                    } else {
                        Text(durationText(chapter))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // One chapter into Up Next, with the actions of every title.
            .contextMenu {
                if let offered = ChapterEntryRules.offeredEntry(itemId: entry.id, chapter: chapter, chapters: chapters, shownAsBook: true) {
                    CatalogQueueButtons(itemId: offered, offersPlaylist: false)
                }
            }
            .listRowBackground(embedded ? Color.clear : nil)
            // At the fold the gutter the frame counts on (`FoldColumns`).
            .listRowInsets(embedded ? EdgeInsets(top: 8, leading: FoldSplit.pageGutter, bottom: 8, trailing: 20) : nil)
        }
    }

    private func play(_ chapter: ABSChapter) async {
        // A title that waits for its first second is opened at the place: a
        // second tap keeps it waiting.
        if isActiveBook, let vm = coordinator.viewModel, !vm.startsOverUnheard {
            await vm.play(from: chapter.start, caller: "chapter")
        } else {
            await coordinator.open(item: entry.item, thenSeekTo: chapter.start)
        }
    }

    private func durationText(_ chapter: ABSChapter) -> String {
        DurationText.length(minutes: max(1, WholeNumber.of((chapter.end - chapter.start) / 60) ?? 1))
    }
}

/// Play/pause button for the case that THIS book is already the active session.
/// Its own view so `viewModel` is truly observed as @ObservedObject. Otherwise
/// the button does not reliably react to play/pause changes (see the explanation
/// in `BookDetailScreen.playButton`).
private struct ActivePlayButton: View {
    @ObservedObject var viewModel: PlayerViewModel

    var body: some View {
        DetailMainButton(title: viewModel.isPlaying ? String(localized: "Pause") : String(localized: "Resume"),
                         systemImage: viewModel.isPlaying ? "pause.fill" : "play.fill") {
            viewModel.togglePlayPause()
        }
        // The active button is a SECOND control at the same place. Without
        // its own handle nothing can tell "this book is running" from "this
        // book offers to start".
        .accessibilityIdentifier("book-play-toggle")
    }
}
