// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The mini player without a session (`MiniBarFill`): it names the first
/// order waiting in Up Next or the title heard last, or says that nothing
/// waits, in the bar's place and size; a tap opens Up Next.
struct IdleMiniBar: View {
    let fill: MiniBarFill
    /// The title of the waiting or last heard one, when this device knows it.
    let title: String?
    var compact: Bool = false
    /// Beside the side column, as the mini player there.
    var slim: Bool = false
    let onOpenQueue: () -> Void

    var body: some View {
        Button(action: onOpenQueue) {
            HStack(spacing: 12) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.body)
                    // The circle keeps its size, so the sign grows only as
                    // far as it stays inside: measured at 40 points.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.secondary.opacity(0.15)))
                if !compact {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title ?? Self.fallbackTitle(fill))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let line = Self.secondLine(fill) {
                            Text(line)
                                .font(.caption2)
                                .foregroundStyle(MiniBarSurface.secondLine)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, minHeight: MiniBarSurface.contentHeight(slim: slim), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The mini player's surface, the same shape and tier.
        .modifier(MiniBarSurface(slim: slim))
        // Said here, because the folded bar shows its symbol alone.
        .accessibilityLabel(Text(verbatim: Self.spoken(title: title, fill: fill).label))
        .accessibilityValue(Self.spoken(title: title, fill: fill).value.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityHint(Text("Opens Up Next"))
        .accessibilityIdentifier("mini-player-idle")
    }

    /// What VoiceOver hears of the bar, in both forms: its two lines.
    static func spoken(title: String?, fill: MiniBarFill) -> (label: String, value: LocalizedStringKey?) {
        (title ?? fallbackTitle(fill), secondLine(fill))
    }

    /// The line under the title: what the bar names. An empty bar says
    /// it once, in its title.
    static func secondLine(_ fill: MiniBarFill) -> LocalizedStringKey? {
        switch fill {
        case .waiting: "Waiting in Up Next"
        case .lastPlayed: "Heard last"
        case .session, .empty: nil
        }
    }

    /// The title when this device does not know the one it names.
    static func fallbackTitle(_ fill: MiniBarFill) -> String {
        switch fill {
        case .empty, .session: String(localized: "Nothing in Up Next")
        case .waiting, .lastPlayed: String(localized: "A title")
        }
    }
}
