// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Large "Continue" card for audiobooks. Analogous to the podcast card: cover
/// on top, below it a text area in the cover's average color (soft transition),
/// remaining · last played, title/author and current chapter. Tapping the card
/// resumes directly (Apple style); detail via the info pill at the bottom left,
/// more actions via long-press.
struct BookFeaturedCard: View {
    @Environment(\.itemRouter) private var router
    // The card does not observe DownloadManager/NetworkMonitor at the
    // whole-card level. A download-progress tick published `phase` on every
    // observing view, re-running the (previously unmemoized) chapter validation
    // per card per tick. A very visible hitch with a 186-part book. Now the
    // download badge observes `phase` on its own, the offline dimming observes
    // the network on its own (OfflineDimming), and the chapter title is memoized.
    let entry: LibraryEntry
    @ObservedObject var playerCoordinator: PlayerCoordinator
    let libraryViewModel: LibraryViewModel
    @StateObject private var colorLoader = CoverColorLoader()
    /// The chapter of a book the player does not hold, memoized: recomputed
    /// only when the chapters are learned, the stand changes or the player
    /// takes another book, never per body eval.
    @State private var restingChapter: String?
    private let width = CardMetrics.featuredCardWidth
    // Pill reserve and line heights scale with Dynamic Type. At AX
    // sizes the overlay pill used to grow into the text block.
    @ScaledMetric(relativeTo: .subheadline) private var pillReserve: CGFloat = 40
    @ScaledMetric(relativeTo: .headline) private var titleMinHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var authorMinHeight: CGFloat = 20

    private var coverURL: URL? { router.coverURL(entry.id) }

    var body: some View {
        Button {
            Task { await playerCoordinator.open(item: entry.item) }
        } label: {
            cardBody
        }
        .buttonStyle(.plain)
        .frame(width: width)
        .background(colorLoader.accent)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // Fixed-width eye-catcher card: cap the type size so AX4/AX5 stay
        // legible instead of exploding (content surfaces scale fully).
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .task(id: coverURL) { await colorLoader.load(from: coverURL) }
        .task(id: entry.id) {
            await AppSession.shared.bookChapters.learn(entry.id)
            recomputeChapter()
        }
        // Recompute the chapter on a change of the row's stand and when the
        // player takes another book: the book it left names the stand the
        // player wrote at the switch. Not on every redraw, never on a tick.
        .onChange(of: entry.progress?.currentTime) { recomputeChapter() }
        .onChange(of: playerCoordinator.activeItem?.id) { recomputeChapter() }
        .overlay(alignment: .bottomLeading) { infoPill.padding(CardMetrics.cornerInset) }
        // The marks at the top right of the cover: kind in a mixed row,
        // downloaded or not available offline. They lay the card's corner
        // inset themselves (`CardMarks.edgePadding`).
        .overlay(alignment: .topTrailing) { CardMarks(itemId: entry.id, lock: nil) }
        // The download ring at the CARD's bottom-right corner. A tap on the
        // running ring cancels instead of triggering the card's play action
        // underneath; downloading is an entry of the long-press menu below.
        .overlay(alignment: .bottomTrailing) {
            CardDownloadBadge(itemId: entry.id)
            .padding(CardMetrics.cornerInset)
        }
        .modifier(BookCellContextMenu(
            entry: entry,
            playerCoordinator: playerCoordinator,
            libraryViewModel: libraryViewModel,
            // This card exists ONLY in Continue contexts (the
            // audiobook row, Home's row and both full pages), so the entry
            // belongs on it wherever it appears.
            showsContinueHide: true
        ))
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The cover still dims when offline-unavailable; the wifi.slash
            // marker itself lives in the card-corner badge. The shared
            // MediaAvailabilityScope observes the globals for this item, so a
            // reconnect/download updates ONLY the cover. The card observes nothing.
            MediaAvailabilityScope(itemId: entry.id) { unavailable in
                podcastArtwork(url: coverURL, size: width, corner: 0, thumbnailPixel: 800)
                    .opacity(unavailable ? 0.5 : 1)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, colorLoader.accent],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: width * 0.3)
            }

            VStack(alignment: .leading, spacing: 5) {
                let sub = CardStatusLine.bookText(entry)
                if !sub.isEmpty {
                    CardStatusLine(text: sub)
                }
                // Fixed heights for the variable lines (title 1 line, author,
                // chapter). Otherwise a card with more text gets taller than its
                // neighbours and the row looks uneven.
                Text(entry.item.title)
                    .font(.headline).foregroundStyle(.white).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: titleMinHeight, alignment: .topLeading)
                Text(entry.item.author ?? " ")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: authorMinHeight, alignment: .topLeading)
                // The line that watches the player is built only for the
                // book it holds; every other card shows its memoized chapter.
                if let model = playerCoordinator.viewModel, model.item?.id == entry.id {
                    PlayingChapterLine(model: model)
                } else {
                    ChapterLineText(title: restingChapter)
                }
            }
            .padding(14)
            .padding(.bottom, pillReserve)   // room for the overlay pill
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The card itself is tap-to-play; the pill therefore does NOT play again but
    /// opens the detail page (info), in the shared pill anatomy.
    private var infoPill: some View {
        CardDetailPill(value: entry.id)
    }

    // MARK: - Rich card content

    /// The chapter of a book the player does not hold, from the one chapter
    /// source the player's chapter entries ask: the list the player would
    /// show, and the stand the player left before the row's own. The
    /// player's chapter is the playing line's, never computed here.
    private func recomputeChapter() {
        let source = AppSession.shared.bookChapters
        restingChapter = FeaturedChapter.title(heldChapter: nil, isHeld: false,
                                               chapters: source.chapters(of: entry.id),
                                               position: source.position(of: entry.id))
    }
}

/// The chapter line of a large card, one look for both lines.
private struct ChapterLineText: View {
    let title: String?

    var body: some View {
        Text(title ?? " ")
            .font(.caption2).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 6, alignment: .topLeading)
    }
}

/// The chapter line of the card whose book the player holds: the player's
/// own chapter, the one the mini player names. It hears the chapter and not
/// the time, so a tick does not evaluate it; only a change of chapter does.
private struct PlayingChapterLine: View {
    let model: PlayerViewModel
    @State private var title: String?

    var body: some View {
        ChapterLineText(title: title)
            .onReceive(model.$currentChapter) { chapter in
                title = FeaturedChapter.title(heldChapter: chapter, isHeld: true,
                                              chapters: nil, position: nil)
            }
    }
}

