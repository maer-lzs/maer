// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which colour a surface carries, as a media type whose colour it takes
/// (`MediaType.tint`), or nil for the neutral accent. One rule for the
/// app and the widget. The colours are the type colours; this rule only
/// says where they stand.
nonisolated enum SurfaceTint {
    enum Surface: Equatable {
        case tab(MediaType)
        case search
        case settings
        /// The player and the mini player, by what plays.
        case player(playing: MediaType?)
        /// One element of Start, by its medium.
        case startElement(MediaType?)
        case widgetRow(MediaType?)
        case widgetHeading(first: MediaType?)
    }

    /// The widget's heading: neutral, or the colour of its first entry.
    enum HeadingVariant: String, CaseIterable, Sendable {
        case neutral, firstEntry
    }

    static func type(of surface: Surface, colourfulStart: Bool = false,
                     heading: HeadingVariant = .neutral) -> MediaType? {
        switch surface {
        case .tab(let tab): return medium(tab)
        case .search, .settings: return nil
        case .player(let playing): return medium(playing)
        case .startElement(let kind): return colourfulStart ? medium(kind) : nil
        case .widgetRow(let kind): return medium(kind)
        case .widgetHeading(let first): return heading == .firstEntry ? medium(first) : nil
        }
    }

    /// Start aggregates every medium and carries none of its own.
    private static func medium(_ type: MediaType?) -> MediaType? {
        type == .home ? nil : type
    }

    /// A type colour as red, green and blue from 0 to 1, where the app
    /// draws its own: in the light appearance a darker tone that carries
    /// white text and stands as text on white with at least 4.5:1
    /// (`TextContrast`); in the dark appearance nil, the system's light tone
    /// stays. Start has none. The podcasts take the violet (chosen at the
    /// pictures, 05.12.2026).
    static func tone(_ type: MediaType, dark: Bool) -> [Double]? {
        guard !dark else { return nil }
        let hex: Int
        switch type {
        case .home: return nil
        case .audiobooks: hex = 0xB2621C
        case .music: hex = 0xE03135
        case .podcasts: hex = 0xA64AD8
        case .radio: hex = 0x00819C
        }
        return [Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255]
    }

    /// What the always dark player does with the colour of what plays, for
    /// the view of the type colours: keep its white, take the tone lifted
    /// against its ground, or take the tone as it is.
    enum PlayerVariant: String, CaseIterable, Sendable {
        case white, toneOnGround, plain
    }

    /// The colour the player draws its controls in, nil for its white.
    /// Lifted against the ground: a tone that reads on the ground (4.5:1,
    /// `TextContrast.readable`) stays, one that does not is mixed toward
    /// white by the smallest share that reads, and where not even white
    /// reads the player keeps its white.
    static func playerTone(_ tone: [Double]?, ground: [Double], variant: PlayerVariant) -> [Double]? {
        guard let tone, tone.count >= 3, ground.count >= 3 else { return nil }
        switch variant {
        case .white: return nil
        case .plain: return tone
        case .toneOnGround:
            let readable = TextContrast.readable
            guard contrast(tone, ground) < readable else { return tone }
            guard contrast([1, 1, 1], ground) >= readable else { return nil }
            func mixed(_ share: Double) -> [Double] { (0..<3).map { tone[$0] + (1 - tone[$0]) * share } }
            // White reads, so the upper end always does; halve toward the least.
            var low = 0.0, high = 1.0
            for _ in 0..<30 {
                let mid = (low + high) / 2
                if contrast(mixed(mid), ground) >= readable { high = mid } else { low = mid }
            }
            return mixed(high)
        }
    }

    /// The share of the tone in the pill behind a chosen tab.
    static let pillOpacity = 0.16

    /// The colour of a chosen tab's word on its pill, the tone at
    /// `pillOpacity` over the bar's ground: the tone where it reads 4.5:1
    /// there (`TextContrast.readable`), else the tone moved toward black or
    /// white, whichever reads further on the pill, by the smallest share
    /// that reads. The pill keeps the tone; only the word moves.
    static func pillWord(_ tone: [Double], ground: [Double]) -> [Double] {
        guard tone.count >= 3, ground.count >= 3 else { return tone }
        let pill = (0..<3).map { ground[$0] * (1 - pillOpacity) + tone[$0] * pillOpacity }
        let readable = TextContrast.readable
        guard contrast(tone, pill) < readable else { return tone }
        let end: [Double] = contrast([0, 0, 0], pill) >= contrast([1, 1, 1], pill) ? [0, 0, 0] : [1, 1, 1]
        func mixed(_ share: Double) -> [Double] { (0..<3).map { tone[$0] + (end[$0] - tone[$0]) * share } }
        guard contrast(end, pill) >= readable else { return end }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if contrast(mixed(mid), pill) >= readable { high = mid } else { low = mid }
        }
        return mixed(high)
    }

    /// What the word reaches on its pill: 4.5:1 with room, since the
    /// rendered ground is never exactly the one reckoned with.
    static let pillTarget = TextContrast.readable + 0.1

    /// The grounds the word is reckoned on: the pill's own base. Measured in
    /// the pictures of 05.12.2026, the pill on the glass alone took the
    /// colour of what lay under the bar, and over a violet cover the word
    /// of the podcasts fell to 2.75:1; on the opaque base the ground is the
    /// same over any content.
    static func pillGrounds(dark: Bool) -> [[Double]] { [pillBase(dark: dark)] }

    /// The opaque neutral base under the chosen pill's tint, by appearance.
    static func pillBase(dark: Bool) -> [Double] {
        dark ? [0.11, 0.11, 0.11] : [0.97, 0.97, 0.97]
    }

    /// The word of a chosen tab that reads `pillTarget` on the pill over
    /// every one of `grounds`: the tone where it does, else the tone moved
    /// toward black or white, whichever reads further on the first pill, by
    /// the smallest share that reads on all of them.
    static func pillWord(_ tone: [Double], grounds: [[Double]]) -> [Double] {
        guard tone.count >= 3, let first = grounds.first, first.count >= 3 else { return tone }
        let pills = grounds.filter { $0.count >= 3 }.map { ground in
            (0..<3).map { ground[$0] * (1 - pillOpacity) + tone[$0] * pillOpacity }
        }
        func reads(_ word: [Double]) -> Bool { pills.allSatisfy { contrast(word, $0) >= pillTarget } }
        guard !reads(tone) else { return tone }
        let end: [Double] = contrast([0, 0, 0], pills[0]) >= contrast([1, 1, 1], pills[0]) ? [0, 0, 0] : [1, 1, 1]
        func mixed(_ share: Double) -> [Double] { (0..<3).map { tone[$0] + (end[$0] - tone[$0]) * share } }
        guard reads(end) else { return end }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if reads(mixed(mid)) { high = mid } else { low = mid }
        }
        return mixed(high)
    }

    /// The WCAG contrast of two colours, lighter over darker.
    private static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let la = TextContrast.luminance(red: a[0], green: a[1], blue: a[2])
        let lb = TextContrast.luminance(red: b[0], green: b[1], blue: b[2])
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
