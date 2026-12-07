// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// When Mär asks for an App Store rating. The system decides whether the
/// sheet appears and never tells whether the person rated, so the app keeps
/// its own limit: at most once in 365 days from the last showing.
///
/// The trigger is a book, a podcast episode or an audiobook of a free
/// catalog heard to its natural end; that only marks the prompt as due. It is shown at the next
/// quiet moment in the foreground on Start or in the library, only in the
/// production environment, and only when Mär was in use on at least 7 of the
/// last 30 days.
nonisolated enum ReviewPromptRules {
    /// The days that must pass after a showing before the next one.
    static let pauseDays = 365
    /// The window the days in use are counted in, and how many it needs.
    static let usageWindowDays = 30
    static let minimumDaysInUse = 7

    /// Where the app stands when the prompt is asked.
    enum Place: Equatable, Sendable {
        case start, library, elsewhere
    }

    /// Whether the end of an item marks the prompt as due. A book, a podcast
    /// episode or an audiobook of a free catalog heard to its natural end
    /// does; whether a catalog item is an audiobook says the rule of the
    /// books tab with the form it was started in (a Gutenberg music work
    /// started as an album is music). The end of a chapter played as an
    /// entry ends no book.
    static func marksDue(itemId: String, markedForm: ProgressMark.StartedForm?, endedAsEntry: Bool) -> Bool {
        guard !endedAsEntry else { return false }
        switch MediaFamily.of(itemId) {
        case .book, .podcast: return true
        case .catalog: return MediaFamily.booksTabMember(itemId, markedForm: markedForm)
        case .music, .radio, .unknown: return false
        }
    }

    /// The place of the visible tab: Start, the audiobook library, or
    /// anywhere else. The open full player and drive mode are elsewhere.
    static func place(tab: MediaType, fullPlayerShown: Bool, driveModeActive: Bool) -> Place {
        guard !fullPlayerShown, !driveModeActive else { return .elsewhere }
        switch tab {
        case .home: return .start
        case .audiobooks: return .library
        default: return .elsewhere
        }
    }

    /// The days with listening in a run of daily seconds.
    static func daysInUse(_ dailySeconds: [Int]) -> Int {
        dailySeconds.filter { $0 > 0 }.count
    }

    /// Whether a pause of `pauseDays` has passed since the last showing.
    /// Never shown passes.
    static func pauseOver(lastShown: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let lastShown else { return true }
        guard let allowed = calendar.date(byAdding: .day, value: pauseDays, to: lastShown) else { return false }
        return now >= allowed
    }

    /// Whether the prompt is asked now.
    static func mayShow(due: Bool, lastShown: Date?, now: Date, daysInUse: Int,
                        environment: MetricGate.Environment, place: Place, foreground: Bool) -> Bool {
        due
            && foreground
            && place != .elsewhere
            && environment == .production
            && daysInUse >= minimumDaysInUse
            && pauseOver(lastShown: lastShown, now: now)
    }
}
