// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// The wide playback bar as it is drawn, under a tint no button may take:
/// the label of a `Menu` turns `.primary` into the tint around it, which the
/// code does not show.
@MainActor
struct WideBarDrawnTests {
    /// Higher than the bar, which stands at the bottom: the space the system
    /// keeps free at the top of a window would push it out of the picture.
    static let size = CGSize(width: 900, height: 160)
    /// The bar is 60 high; its rounded ends and edges are left out.
    static let rows = 110..<150
    /// The buttons from the right edge: 12 of padding, play 44, a gap of 16,
    /// then the tools with 44 each, the speed the widest of them, with ground
    /// of its own before the sign of Up Next.
    static let play = 844..<888
    static let speed = 680..<732
    /// From the ground before the speed to the end of Up Next.
    static let speedAndQueue = 670..<784
    static let skips = 560..<640
    static let everyButton = 560..<900
    /// The two lines of text, right of the ring around the cover.
    static let lines = 58..<360

    /// A player that holds a book or an episode and plays nothing.
    static func model(rate: Float = 1, sleep: TimeInterval? = nil, chapter: Bool = true) -> PlayerViewModel {
        let model = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        let facts = LibraryItemMetadata(title: "The Long Way", authorName: "A Reader", narratorName: nil,
                                        seriesName: nil, genres: nil, publishedYear: nil, description: nil)
        model.item = LibraryItemDetail(id: "li_wide-bar", media: LibraryItemMedia(metadata: facts, duration: 3600, chapters: nil, tracks: nil),
                                       userMediaProgress: nil)
        model.duration = 3600
        if chapter {
            let one = ABSChapter(id: 0, start: 0, end: 3600, title: "One")
            model.chapters = [one]
            model.currentChapter = one
        }
        model.playbackRate = rate
        model.sleepTimerRemaining = sleep
        return model
    }

    static func bar(_ model: PlayerViewModel) -> some View {
        MiniPlayerBar(coordinator: CoordinatorRig.make(provider: MockProvider()), viewModel: model,
                      item: LibraryItem(id: "li_wide-bar", media: nil, addedAt: nil), onOpenPlayer: {}, onOpenQueue: {})
    }

    /// The darkest and the brightest value drawn in some columns.
    private static func ink(_ drawn: DrawnSurface.Pixels, _ columns: Range<Int>, _ rows: Range<Int> = Self.rows) -> (dark: Int, bright: Int) {
        let values = columns.flatMap { x in rows.map { drawn[x, $0].brightest } }
        return (values.min() ?? 0, values.max() ?? 0)
    }

    private static func spread(_ drawn: DrawnSurface.Pixels, _ columns: Range<Int>) -> Int {
        columns.flatMap { x in rows.map { drawn[x, $0].spread } }.max() ?? 0
    }

    private static func drawn(_ model: PlayerViewModel, style: UIUserInterfaceStyle = .light,
                              text: DynamicTypeSize = .large) async throws -> DrawnSurface.Pixels {
        let view = VStack(spacing: 0) {
            Spacer(minLength: 0)
            bar(model)
        }
        .tint(Color(red: 1, green: 0, blue: 0))
        .environment(\.dynamicTypeSize, text)
        .ignoresSafeArea()
        return try await DrawnSurface.inWindow(view, size: size, style: style) { window in
            // The bar learns its width with its first layout, and only then
            // it is the wide one with the skips. At an accessibility size it is
            // higher, and the number of the speed stands above the usual rows.
            await eventually("the wide bar is drawn") {
                let rows = text.isAccessibilitySize ? 0..<Int(size.height) : Self.rows
                let now = try? DrawnSurface.pixels(window)
                return [skips, speed, play].allSatisfy { columns in
                    now.map { ink($0, columns, rows) }.map { $0.bright - $0.dark > 100 } ?? false
                }
            }
            return try DrawnSurface.pixels(window)
        }
    }

    enum Moment: CaseIterable, Sendable { case resting, faster, sleeping }

    private static func model(at moment: Moment) -> PlayerViewModel {
        switch moment {
        case .resting: model()
        case .faster: model(rate: 1.5)
        case .sleeping: model(rate: 1.5, sleep: 600)
        }
    }

    @Test("no button of the wide bar wears a colour, at rest, faster and with the timer running",
          arguments: Moment.allCases, [UIUserInterfaceStyle.light, .dark])
    func noButtonIsColoured(moment: Moment, style: UIUserInterfaceStyle) async throws {
        let drawn = try await Self.drawn(Self.model(at: moment), style: style)
        #expect(Self.spread(drawn, Self.everyButton) < 40, "a button wears a colour")
        // The speed in the ink of the play button.
        let speed = Self.ink(drawn, Self.speed), play = Self.ink(drawn, Self.play)
        let apart = style == .dark ? abs(speed.bright - play.bright) : abs(speed.dark - play.dark)
        #expect(apart < 60, "the speed is \(speed), play is \(play)")
    }

    /// The width of what is drawn where the speed stands.
    private static func speedWidth(_ rate: Float) async throws -> Int {
        let picture = try await drawn(model(rate: rate))
        let ground = picture[Self.speed.lowerBound, Self.rows.lowerBound]
        let inked = Self.speed.filter { x in
            Self.rows.contains { ground.brightest - picture[x, $0].brightest > 80 || picture[x, $0].spread > 80 }
        }
        return (inked.last ?? 0) - (inked.first ?? 0)
    }

    @Test("the speed stands as a number, also at 1×: a longer number is wider")
    func theSpeedIsANumber() async throws {
        let one = try await Self.speedWidth(1), quarter = try await Self.speedWidth(1.25)
        #expect(one > 0 && quarter > one + 8, "1× is \(one) wide, 1.25× is \(quarter)")
    }

    @Test("ground stands between the number of every speed and the sign for Up Next, which does not move with the speed")
    func theNumberKeepsItsDistance() async throws {
        var signs: Set<Int> = []
        for rate in SpeedMenu.rates {
            let picture = try await Self.drawn(Self.model(rate: Float(rate)))
            let ground = picture[Self.speedAndQueue.lowerBound, Self.rows.lowerBound].brightest
            let inked = Self.speedAndQueue.filter { x in Self.rows.contains { ground - picture[x, $0].brightest > 80 } }
            // The widest ground between two columns with ink is the one
            // before the sign; the digits stand closer.
            let widest = try #require(zip(inked, inked.dropFirst()).max { $0.1 - $0.0 < $1.1 - $1.0 })
            #expect(widest.1 - widest.0 - 1 >= 13, "\(rate): only \(widest.1 - widest.0 - 1) before the sign")
            signs.insert(widest.1)
        }
        #expect(signs.count == 1, "the sign moves with the speed: \(signs.sorted())")
    }

    @Test("while the timer runs the time left stands by the title, also in an episode without chapters", arguments: [true, false])
    func theTimeLeftStandsByTheTitle(chapter: Bool) async throws {
        let without = try await Self.drawn(Self.model(chapter: chapter))
        #expect(Self.spread(without, Self.lines) < 40, "the precondition: the lines carry no tint without a timer")
        let running = try await Self.drawn(Self.model(sleep: 600, chapter: chapter))
        #expect(Self.spread(running, Self.lines) > 120, "nothing in the bar says that the timer runs")
    }

    @Test("at the largest text the number of the speed stands whole: two speeds of one length look different")
    func theSpeedStandsWholeAtTheLargestText() async throws {
        let slower = try await Self.drawn(Self.model(rate: 1.25), text: .accessibility5)
        let faster = try await Self.drawn(Self.model(rate: 1.75), text: .accessibility5)
        let apart = Self.speed.reduce(0) { sum, x in
            // The bar is higher at this size, so its whole height is read.
            sum + (0..<slower.height).filter { abs(slower[x, $0].brightest - faster[x, $0].brightest) > 100 }.count
        }
        #expect(apart > 10, "1.25× and 1.75× are cut to the same picture")
    }

    @Test("the time left of the timer takes no second line on a small iPhone at the largest text", arguments: [true, false])
    func theTimeLeftKeepsOneLine(chapter: Bool) {
        func height(sleep: TimeInterval?) -> CGFloat {
            let bar = Self.bar(Self.model(sleep: sleep, chapter: chapter))
                .environment(\.dynamicTypeSize, .accessibility5)
                .environment(\.horizontalSizeClass, .compact)
                .environment(\.verticalSizeClass, .regular)
            return DrawnSurface.size(bar, width: 351).height
        }
        let without = height(sleep: nil)
        #expect(without > 0, "the precondition: the bar is drawn")
        // The moon may stand a little higher than the line, a second line is 40 and more.
        #expect(height(sleep: 600) < without + 20, "the bar grows with the timer")
    }
}
#endif
