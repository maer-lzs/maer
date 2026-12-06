// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import StoreKit
import SwiftUI

/// The one place that asks the system for the rating sheet. It waits for a
/// quiet moment: the app in the foreground, Start or the library visible, a
/// short pause without a change. `ReviewPromptBook` decides and books.
struct ReviewPromptMoment: ViewModifier {
    let place: ReviewPromptRules.Place
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview

    private struct Moment: Equatable {
        let place: ReviewPromptRules.Place
        let foreground: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: Moment(place: place, foreground: scenePhase == .active)) {
            guard scenePhase == .active, place != .elsewhere else { return }
            // The quiet pause: a tab change or a return to the background
            // within it cancels the ask.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if await ReviewPromptBook.asksNow(place: place, foreground: scenePhase == .active) {
                requestReview()
            }
        }
    }
}

extension View {
    func reviewPromptMoment(place: ReviewPromptRules.Place) -> some View {
        modifier(ReviewPromptMoment(place: place))
    }
}
