// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Global, transient glass pill (icon + a sentence of up to two lines) showing where the current
/// state comes from and how it is saved. Two hosts: above the mini bar in the
/// library, on every level of its stack (`LibraryView`), and in the full
/// player, in the space its controls leave free (`FullPlayerOverlay`).
///
/// Its own view observing the one channel (`PlaybackNotices`), so a notice
/// arrives without any other redraw; what shows, and for how long, the
/// channel decides.
struct ResumeMessageBanner: View {
    @ObservedObject var notices: PlaybackNotices
    /// Where a notice that asks for a decision leads (`leadsToDecision`):
    /// the full player with its question. Nil where the question already
    /// stands, then the tap opens the log like every other.
    var onDecision: (() -> Void)? = nil
    @State private var showsLog = false

    /// A capsule around one line at the standard text size. Around two lines
    /// or large text a full capsule would cut into the corners of the text.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    /// The catalog key of the pill's hint, for VoiceOver: what the tap does.
    /// The question only where the notice asks for it and this host can
    /// open it, the page of the switches where a source is off; everywhere
    /// else the log.
    static func tapHint(leadsToDecision: Bool, leadsToSources: Bool = false, canDecide: Bool) -> String {
        if leadsToDecision && canDecide { return "Opens the question" }
        return leadsToSources ? "External Sources & Privacy" : "Shows all notices"
    }

    /// Whether a tap opens the question instead of the log.
    nonisolated static func opensQuestion(_ notice: PlaybackNotice, canDecide: Bool) -> Bool {
        notice.leadsToDecision && canDecide
    }

    var body: some View {
        Group {
            if let hint = notices.shown {
                Label(hint.label, systemImage: hint.icon)
                    .font(.subheadline).bold()
                    // Two lines: a sentence that also says what to do does
                    // not fit in one on a small iPhone.
                    .lineLimit(2)
                    // No fixedSize across. The pill must never grow past the
                    // screen; long hints scale down instead of clipping.
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .modifier(AdaptiveGlassBackground(shape: shape))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    // A tap opens the log, the decision a conflict asks for,
                    // or the switches when a source is off. The pill takes exactly its own shape, nothing
                    // beside or under it: the sort menu, sign-out, search,
                    // the mini player and the player controls keep every
                    // touch outside it. Reading the log does not end a
                    // stopping error; the next start does.
                    .contentShape(shape)
                    .onTapGesture { if Self.opensQuestion(hint, canDecide: onDecision != nil) { onDecision?() } else if hint.leadsToSources { SourcesLink.open() } else { showsLog = true } }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(Text(LocalizedStringKey(Self.tapHint(leadsToDecision: hint.leadsToDecision, leadsToSources: hint.leadsToSources, canDecide: onDecision != nil))))
                    .accessibilityIdentifier("notice-pill")
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.5), value: notices.shown)
        // On the container, which stays when the pill goes after its time,
        // so the log stays open.
        .sheet(isPresented: $showsLog) {
            // A settings page outside the settings sheet: its stack sets the
            // row style like the sheet does.
            NavigationStack { NoticeLogView(notices: notices) }
                .softTopScrollEdge()
                .labelStyle(RowLabelStyle())
                .followsAppearanceChoice()
        }
    }
}

extension EnvironmentValues {
    /// Whether the full player's pill has room (`PlayerDismissZones.noticeSlot`).
    @Entry var noticePillHasRoom: Bool = true
}

/// The lines under the full player's controls: a held error the pill does
/// not say (`NoticePlacement`), then a failure that lasts beyond
/// the pill (`errorMessage`), the same sentence once
/// (`NoticePlacement.linesUnderControls`). It observes the channel itself,
/// the smallest leaf that reads it.
struct ControlsNoticeLines: View {
    @ObservedObject var notices: PlaybackNotices
    let error: String?
    @Environment(\.noticePillHasRoom) private var pillHasRoom

    var body: some View {
        let lines = NoticePlacement.linesUnderControls(shown: notices.shown, held: notices.held, pillHasRoom: pillHasRoom, error: error)
        ForEach(lines, id: \.self) { line in
            Text(line)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
    }
}
