// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// THE single download-progress indicator for every media type (books,
/// podcasts, music). A subtle determinate ring when the total size is known,
/// an indeterminate spinner for the `-1` sentinel (server sent no
/// Content-Length). Ring/spinner only. Tap-to-cancel is supplied by the
/// enclosing control (`DownloadRing` button, `DownloadInstallRing` overlay).
/// The determinate case uses a custom trim arc rather than
/// `ProgressView(value:).circular`, which does not render determinately on iOS.
struct UnifiedDownloadRing: View {
    let fraction: Double
    var lineWidth: CGFloat = 3
    var tint: Color = .secondary

    var body: some View {
        if fraction < 0 {
            // Unknown size → indeterminate spinner.
            ProgressView()
                .tint(tint)
        } else {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.3), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(0.03, fraction))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .animation(.linear(duration: 0.3), value: fraction)
        }
    }
}

/// Small inline download indicator for the control clusters (podcast row/card,
/// music album). Thin wrapper around `UnifiedDownloadRing` so every surface
/// shares the same look and the same determinate/indeterminate behaviour.
struct DownloadRing: View {
    let fraction: Double
    var tint: Color = .secondary
    /// Half of its control at the standard text size; it grows with the
    /// text and stops at the control's edge.
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 22

    var body: some View {
        let side = min(scaledSide, CoverBadge.detailControl)
        UnifiedDownloadRing(fraction: fraction, lineWidth: 2.5, tint: tint)
            .frame(width: side, height: side)
    }
}

/// The running download as a state, no control: the ring with its name and,
/// when the size is known, its progress for VoiceOver. A page's head shows
/// it (`DetailStates`); cancelling stays an entry of the page's menu.
struct DownloadingRing: View {
    let fraction: Double

    var body: some View {
        DownloadRing(fraction: fraction)
            .accessibilityElement()
            .accessibilityLabel(Text("Downloading"))
            .accessibilityValue(fraction >= 0 ? Text(fraction.formatted(.percent.precision(.fractionLength(0)))) : Text(verbatim: ""))
    }
}

/// The running download as a ring that cancels when tapped: one control for
/// the album and the episode. The ring alone is a shape, so the control
/// carries its name and, when the size is known, its progress for VoiceOver.
/// The caller sets the button style (a toolbar keeps its own).
struct CancelDownloadRing: View {
    let fraction: Double
    /// The tap target around the ring; nil keeps the ring's own size.
    var side: CGFloat? = nil
    let cancel: () -> Void

    var body: some View {
        Button(action: cancel) {
            DownloadRing(fraction: fraction)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Cancel Download"))
        .accessibilityValue(fraction >= 0 ? Text(fraction.formatted(.percent.precision(.fractionLength(0)))) : Text(verbatim: ""))
    }
}
