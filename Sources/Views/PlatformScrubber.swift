// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import UIKit

/// Where the app runs: the iOS app on a Mac or not. One place asks the
/// runtime (`DeviceIdentity` names the device by it).
nonisolated enum PlatformIdiom {
    static var isAppOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac
            || ProcessInfo.processInfo.isMacCatalystApp
    }
}

/// The player's progress bar, one form on every device and in every
/// posture: a bar with round ends and no thumb, the played part bright,
/// the rest muted; it grows while a finger holds it. A drag or a tap
/// anywhere on it seeks. It never builds the system `Slider`, whose
/// haptics configuration crashes the iOS app on a Mac.
struct PlatformScrubber: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Same contract as `Slider(onEditingChanged:)`: true when a drag
    /// begins, false when the finger lets go (the caller seeks on false).
    let onEditingChanged: (Bool) -> Void
    /// The system took the drag away: nothing was chosen, so the caller
    /// only lets go and shows again what is.
    let onCancelled: () -> Void
    /// The bar's colour: white on the player's dark ground, the label
    /// colour on a sheet that follows the appearance.
    var color: Color = .white

    /// The bar's thickness at rest and while held.
    nonisolated static let restHeight: CGFloat = 7
    nonisolated static let heldHeight: CGFloat = 12
    /// The area that takes the finger, taller than the bar and as tall as
    /// the system slider's.
    static let hitHeight: CGFloat = 32

    /// The bar grows while a finger holds it.
    nonisolated static func height(held: Bool) -> CGFloat { held ? heldHeight : restHeight }

    @State private var hold = ScrubHold()
    /// True while the system gives the finger to this bar. It falls also
    /// when a system gesture or a call takes the drag, which `onEnded` never
    /// hears of.
    @GestureState private var touched = false

    /// The arithmetic lives in `ScrubberMath`, pure, so its edges have
    /// witnesses: an empty range, a track of no width, a step at the ceiling.
    private var fraction: Double { ScrubberMath.fraction(of: value, in: range) }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = Self.height(held: hold.held)
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.25))
                Capsule().fill(color.opacity(hold.held ? 1 : 0.85))
                    .frame(width: width * fraction)
            }
            .frame(height: height)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.15), value: hold.held)
            .contentShape(Rectangle())
            // A drawn bar carries no adjustable trait, VoiceOver or keyboard
            // control of its own; they are built here by hand.
            .accessibilityElement()
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text(accessibilityValueText))
            .accessibilityAdjustableAction { direction in
                let next = ScrubberMath.stepped(from: value, in: range, increasing: direction == .increment)
                ScrubStep.choose(next, set: { value = $0 }, onEditingChanged: onEditingChanged)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touched) { _, touched, _ in touched = true }
                    .onChanged { drag in
                        if hold.moved() { onEditingChanged(true) }
                        value = position(of: drag.location.x, width: width)
                    }
                    .onEnded { drag in
                        // The finger let go. If `touched` fell first, the
                        // bar was let go already: it is taken up again, or
                        // the caller would seek nowhere.
                        if hold.moved() { onEditingChanged(true) }
                        value = position(of: drag.location.x, width: width)
                        if hold.released() { onEditingChanged(false) }
                    }
            )
            .onChange(of: touched) { _, touched in
                if !touched, hold.released() { onCancelled() }
            }
        }
        .frame(height: Self.hitHeight)
    }

    /// Spoken position in the one form of a time, never a raw number.
    private var accessibilityValueText: String {
        ClockText.position(value.rounded())
    }

    private func position(of x: CGFloat, width: CGFloat) -> Double {
        ScrubberMath.value(atX: Double(x), width: Double(width), in: range)
    }
}
