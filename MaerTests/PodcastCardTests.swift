// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
@testable import Maer

/// The episode card in Continue: title and the line under it stand together,
/// the room for a second title line lies below both.
@MainActor
struct PodcastCardTests {
    /// The card's lines as drawn at its width, white on black: their height
    /// and the rows of pixels each line of text covers, from the top down.
    private func drawn(_ title: String) throws -> (height: Int, lines: [Range<Int>]) {
        let renderer = ImageRenderer(content: PodcastCardLines(title: title, show: "HHH", room: 69)
            .frame(width: CardMetrics.featuredCardWidth - 28)
            .background(Color.black)
            .environment(\.dynamicTypeSize, .large))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var lines: [Range<Int>] = []
        for row in 0..<image.height {
            guard (0..<image.width).contains(where: { pixels[row * context.bytesPerRow + $0] > 100 }) else { continue }
            if let last = lines.last, last.upperBound == row {
                lines[lines.count - 1] = last.lowerBound..<(row + 1)
            } else {
                lines.append(row..<(row + 1))
            }
        }
        return (image.height, lines)
    }

    @Test("the show stands as close under a title of one line as under one of two, and both cards are as tall")
    func titleAndShowStandWithoutAGap() throws {
        // Capitals alone, so no letter reaches above or below its line.
        let short = try drawn("HHH"), long = try drawn("HHHHHHHHHH HHHHHHHHHH")
        try #require(short.lines.count == 2 && long.lines.count == 3, "the precondition: one line of title, and two")
        let gaps = [short.lines[1].lowerBound - short.lines[0].upperBound, long.lines[2].lowerBound - long.lines[1].upperBound]
        #expect(abs(gaps[0] - gaps[1]) <= 1, "the room for the second line stands between title and show: \(gaps)")
        #expect(short.height == long.height, "the card with more text is taller")
    }

    /// The heights the card keeps free, read as the card reads them: from the
    /// text size around it.
    private struct Reserve: View {
        @ScaledMetric(relativeTo: .headline) private var title: CGFloat = 44
        @ScaledMetric(relativeTo: .subheadline) private var show: CGFloat = 20
        @ScaledMetric(relativeTo: .subheadline) private var pill: CGFloat = 40
        var body: some View { Color.clear.frame(width: 10, height: title + 5 + show + pill) }
    }

    private func height(_ view: some View, at size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size))
        renderer.scale = 2
        return try #require(renderer.uiImage).size.height
    }

    /// The card caps the size of its text, not the room it keeps: past the
    /// cap the text stays and the card grows by its reserve alone. A metric
    /// read below the cap would stop with the text.
    @Test("past the cap of its text the card still grows by the room it keeps", .ownStores)
    func theRoomFollowsTheTextSizeAroundTheCard() throws {
        let show = OwnPodcastStore.show("https://card.example/feed.xml")
        let episode = try #require(show.episodes.first)
        let card = PodcastFeaturedCard(item: podcastLibraryItem(show: show, episode: episode),
                                       playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        let grown = try height(card, at: .accessibility5) - height(card, at: .accessibility1)
        let reserve = try height(Reserve(), at: .accessibility5) - height(Reserve(), at: .accessibility1)
        try #require(reserve > 20, "the precondition: the reserve grows past the cap")
        #expect(abs(grown - reserve) <= 2, "the card grows by \(grown), its reserve by \(reserve)")
    }
}
#endif
