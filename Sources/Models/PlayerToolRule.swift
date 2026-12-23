// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which tools the player's extras row shows for the running title.
///
/// Every tool appears BECAUSE the title's kind or source knows it, never
/// because it is not something else: a positive assignment, so a future
/// family (a new server, a new stream kind) inherits nothing by accident.
/// Fewer buttons that all do something beat more buttons of which some do
/// nothing.
nonisolated enum PlayerToolRule {
    enum Tool: CaseIterable, Sendable {
        case queue
        case bookmarks
        case lyrics
        case transcript
        case driveMode
        case markFinished
        case playlist
        case source
    }

    /// What the running title IS, as far as the tools are concerned. A
    /// catalogue reading and a server audiobook are both spoken word; a
    /// Jamendo track and a Subsonic song are both music; a station is a
    /// stream. The family says where a title comes from, this says what
    /// it is, and the tools follow the second.
    enum Content: Sendable {
        case spokenWord
        case music
        case liveStream
    }

    struct Input: Sendable {
        var content: Content
        /// From the source, not the title: only a server that keeps
        /// bookmarks has the tool.
        var providerKeepsBookmarks: Bool
        /// Only when a text or a transcript was actually found.
        var hasLyrics: Bool
        var hasTranscript: Bool
        /// Free catalogues carry a source page to link to.
        var isCatalogue: Bool
    }

    /// `driveModeOpen`: drive mode's tool only while its gate is open
    /// (`DriveModeGate`).
    static func tools(for input: Input, driveModeOpen: Bool = DriveModeGate.isOpen) -> Set<Tool> {
        var set: Set<Tool> = [.queue]
        if driveModeOpen { set.insert(.driveMode) }
        if input.providerKeepsBookmarks { set.insert(.bookmarks) }
        if input.hasLyrics { set.insert(.lyrics) }
        if input.hasTranscript { set.insert(.transcript) }
        if input.isCatalogue { set.insert(.source) }
        switch input.content {
        case .spokenWord:
            // A reading or an episode is finished at some point; a song
            // and a stream are not, so only here does the mark exist.
            set.insert(.markFinished)
            set.insert(.playlist)
        case .music:
            set.insert(.playlist)
        case .liveStream:
            break
        }
        return set
    }

    /// The buttons of the full player's second row; every other tool stands
    /// in "…".
    enum RowButton: CaseIterable, Sendable {
        case speed, queue, repeats, sleepTimer, sound, more
    }

    /// Speed and queue never stand together: spoken word has a speed, music
    /// its queue and its repeat. With the tools at the side the queue, the
    /// sleep timer and "…" stand in the column.
    static func rowButtons(isLiveStream: Bool, isMusic: Bool, toolsAtSide: Bool) -> Set<RowButton> {
        var set: Set<RowButton> = []
        if !isLiveStream {
            if isMusic {
                if !toolsAtSide { set.insert(.queue) }
                set.insert(.repeats)
            } else {
                set.insert(.speed)
            }
            set.insert(.sound)
        }
        if !toolsAtSide { set.formUnion([.sleepTimer, .more]) }
        return set
    }

    /// The queue as a line of "…": for music it is a button of the row.
    static func menuHoldsQueue(isMusic: Bool, tools: Set<Tool>) -> Bool {
        isMusic ? false : tools.contains(.queue)
    }

    /// The tools that are one glyph each, in the order they are drawn: the
    /// cells of the side column. The source is text and stands beside them.
    static func glyphTools(_ tools: Set<Tool>) -> [Tool] {
        let order: [Tool] = [.queue, .bookmarks, .lyrics, .transcript, .driveMode, .markFinished, .playlist]
        return order.filter { tools.contains($0) }
    }

    /// The lines of "…" in the same order.
    static func menuTools(isMusic: Bool, tools: Set<Tool>) -> [Tool] {
        glyphTools(tools).filter { $0 != .queue || menuHoldsQueue(isMusic: isMusic, tools: tools) }
    }
}

/// What the lines under the title in the full player do and say.
nonisolated enum PlayerHeaderRule {
    /// A fallback book's line names its part, so it opens the parts; any
    /// other line leads to its source.
    static func subtitleOpensParts(isFallback: Bool, hasParts: Bool) -> Bool {
        isFallback && hasParts
    }

    /// "N of M" stands only for real chapters: a fallback line already says
    /// its position.
    static func showsCounter(isFallback: Bool, hasParts: Bool) -> Bool {
        !isFallback && hasParts
    }

    /// Whether the line of the time keeps only the time left: at the
    /// accessibility sizes, and where no end of the whole is known.
    static func keepsOnlyTimeLeft(accessibilitySize: Bool, durationsEstimated: Bool) -> Bool {
        accessibilitySize || durationsEstimated
    }
}
