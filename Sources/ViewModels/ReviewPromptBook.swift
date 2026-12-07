// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The rating prompt's two stored facts and the one question the view asks.
/// The decisions are `ReviewPromptRules`; this reads and writes the device's
/// own keys through the settings door, the days in use and the environment.
@MainActor
enum ReviewPromptBook {
    static var isDue: Bool { AppStorageKeys.reviewPromptIsDue }
    static var lastShown: Date? { AppStorageKeys.reviewPromptLastShownDate }

    /// The natural end of an item. Marks the prompt as due when the rule
    /// says so; nothing is shown here, in the background or in the car.
    static func noteNaturalEnd(itemId: String, markedForm: ProgressMark.StartedForm?, endedAsEntry: Bool) {
        guard ReviewPromptRules.marksDue(itemId: itemId, markedForm: markedForm, endedAsEntry: endedAsEntry) else { return }
        AppStorageKeys.reviewPromptIsDue = true
    }

    /// A showing: writes its date and clears the mark.
    static func book(now: Date) {
        AppStorageKeys.reviewPromptLastShownDate = now
        AppStorageKeys.reviewPromptIsDue = false
    }

    /// Whether the prompt is asked now. A yes is booked at once, so a second
    /// view asking in the same moment gets a no.
    static func asksNow(place: ReviewPromptRules.Place, foreground: Bool, now: Date = Date()) async -> Bool {
        // Cheap facts first: without the mark nothing reads the environment.
        guard isDue, foreground, place != .elsewhere else { return false }
        let environment = await readEnvironment()
        let days = ReviewPromptRules.daysInUse(
            ListeningStatsStore.shared.dailySeconds(lastDays: ReviewPromptRules.usageWindowDays).map(\.seconds))
        // Read again after the wait: another view may have booked it.
        guard ReviewPromptRules.mayShow(due: isDue, lastShown: lastShown, now: now, daysInUse: days,
                                        environment: environment, place: place, foreground: foreground)
        else { return false }
        book(now: now)
        Logger.library.notice("REVIEW prompt asked days=\(days)")
        return true
    }

    /// The environment, read once per process. A Debug build is never the
    /// App Store's.
    private static var environment: MetricGate.Environment?
    private static func readEnvironment() async -> MetricGate.Environment {
        if let environment { return environment }
        #if DEBUG
        let read = MetricGate.Environment.xcode
        #else
        let read = await MetricReceiver.readEnvironment()
        #endif
        environment = read
        return read
    }
}
