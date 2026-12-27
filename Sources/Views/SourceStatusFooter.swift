// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The end of a source form: the working line while it asks, then the
/// answer, red when it failed, and the way to the local network settings
/// when iOS kept the app from a server at home.
struct SourceStatusFooter: View {
    let isWorking: Bool
    let message: String?
    let isError: Bool
    /// A handle for the server journeys (`<prefix>-status-ok` or `-error`);
    /// the colour alone is no handle.
    var accessibilityPrefix: String?
    /// Where the page finds the sentence. A page shows one at a time.
    fileprivate static let place = "source-status"

    var body: some View {
        if isWorking {
            WorkingLine("Working…")
        }
        if let message {
            let text = Text(message)
                .font(.footnote)
                .foregroundStyle(isError ? .red : .secondary)
                .id(Self.place)
            if let accessibilityPrefix {
                text.accessibilityIdentifier("\(accessibilityPrefix)-status-\(isError ? "error" : "ok")")
            } else {
                text
            }
            LocalNetworkSettingsButton(message: message)
        }
    }
}

/// Brings a new outcome to the person: the page scrolls to its sentence, and
/// VoiceOver speaks it once. It hangs on the form and not on the footer,
/// because a list builds no row that is out of sight. What came while the
/// app was not in front, as on the way back from the browser, waits until
/// it is: before that nothing is spoken.
private struct SourceStatusTold: ViewModifier {
    /// Nil while the page is asking, so the same sentence counts anew after
    /// each question.
    let outcome: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var untold: String?

    func body(content: Content) -> some View {
        ScrollViewReader { page in
            content
                .onChange(of: outcome) {
                    untold = outcome
                    tell(page)
                }
                .onChange(of: scenePhase) { tell(page) }
        }
    }

    private func tell(_ page: ScrollViewProxy) {
        guard scenePhase == .active, let sentence = untold else { return }
        untold = nil
        withAnimation { page.scrollTo(SourceStatusFooter.place) }
        // High: VoiceOver reads the page anew when the app comes back, and
        // that would cut an ordinary announcement off.
        var spoken = AttributedString(sentence)
        spoken.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(spoken).post()
    }
}

extension View {
    /// For the form that holds a `SourceStatusFooter`, with the same values.
    func tellsSourceStatus(isWorking: Bool, message: String?) -> some View {
        modifier(SourceStatusTold(outcome: isWorking ? nil : message))
    }
}
