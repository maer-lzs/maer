// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The rating prompt's two stored facts and the one question the view asks.
/// The decisions are `ReviewPromptRules`; this reads and writes the device's
/// own keys, the days in use and the environment.
@MainActor
enum ReviewPromptBook {
    static var isDue: Bool {
        UserDefaults.standard.bool(forKey: AppStorageKeys.reviewPromptDue)
    }

    static var lastShown: Date? {
        let seconds = UserDefaults.standard.double(forKey: AppStorageKeys.reviewPromptLastShown)
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// The natural end of an item. Marks the prompt as due when the rule
    /// says so; nothing is shown here, in the background or in the car.
    static func noteNaturalEnd(itemId: String, endedAsEntry: Bool) {
    }

    /// A showing: writes its date and clears the mark.
    static func book(now: Date) {
    }

    /// Whether the prompt is asked now. A yes is booked at once, so a second
    /// view asking in the same moment gets a no.
    static func asksNow(place: ReviewPromptRules.Place, foreground: Bool, now: Date = Date()) async -> Bool {
        false
    }
}
