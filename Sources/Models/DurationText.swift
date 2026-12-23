// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one way the app writes a duration: "x hr y min" or "y min", in
/// German "x Std. y Min." or "y Min.", and a remaining time the same with
/// "left". Two forms stood side by side ("x h y min" on episodes and the
/// catalogue), so one person saw both. Positions in a clock form
/// (h:mm:ss) are a different question and stay where they are.
nonisolated enum DurationText {
    /// Whole minutes split for the text.
    static func parts(minutes total: Int) -> (hours: Int, minutes: Int) {
        let total = max(0, total)
        return (total / 60, total % 60)
    }

    /// Whole hours alone, where a row counts hours (the radio card).
    static func hours(_ count: Int) -> String {
        String(localized: "\(max(0, count)) hr")
    }

    /// A length: whole minutes, rounded down.
    static func length(seconds: Double) -> String {
        length(minutes: PodcastDuration.wholeSeconds(seconds) / 60)
    }

    /// A full hour stands as hours alone ("1 hr", never "1 hr 0 min").
    static func length(minutes total: Int) -> String {
        let (hours, minutes) = parts(minutes: total)
        if hours > 0, minutes == 0 { return Self.hours(hours) }
        if hours > 0 { return String(localized: "\(hours) hr \(minutes) min") }
        return String(localized: "\(minutes) min")
    }

    /// What is left: minutes rounded UP, so "0 min" stands only at the end.
    static func remaining(seconds: Double) -> String {
        remaining(minutes: ProgressMark.minutesLeft(seconds))
    }

    static func remaining(minutes total: Int) -> String {
        let (hours, minutes) = parts(minutes: total)
        if hours > 0, minutes == 0 { return String(localized: "\(hours) hr left") }
        if hours > 0 { return String(localized: "\(hours) hr \(minutes) min left") }
        return String(localized: "\(minutes) min left")
    }
}

/// The line under the full player's title: what is left of the chapter (the
/// part, the song) and when the whole title ends at the current speed,
/// named by what the whole is, so "ends" never reads as the chapter's end.
nonisolated enum RemainingLine {
    enum Form: Equatable, Sendable {
        /// "… in chapter · book ends …"
        case book
        /// A book without chapters of its own, in parts the app names
        /// ("Part 2 of 40"): "… in part · book ends …"
        case bookInParts
        /// "… in chapter · episode ends …"
        case episode
        /// A bundle in parts (a radio-play collection): "… in part · collection ends …"
        case collection
        /// Several songs: "… · album ends …"
        case album
        /// One song: its remaining time alone; its end is the title's end.
        case song
    }

    /// `partsAreFallback`: the chapters are the parts the app names itself
    /// (`ChapterModel.resolved`), not chapters the title carries.
    static func form(isMusic: Bool, isPodcast: Bool, hasParts: Bool, chapterCount: Int,
                     partsAreFallback: Bool = false) -> Form {
        if isMusic { return chapterCount > 1 ? .album : .song }
        if isPodcast { return .episode }
        if hasParts { return .collection }
        return partsAreFallback ? .bookInParts : .book
    }

    /// The whole line, which VoiceOver hears at every size: with estimated
    /// durations the time left in the part alone, since no end of the whole
    /// is known.
    static func whole<Line>(estimated: Bool, left: Line, line: @autoclosure () -> Line) -> Line {
        estimated ? left : line()
    }
}
