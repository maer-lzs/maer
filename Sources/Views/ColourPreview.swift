// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The view of the type colours, to look at both forms side by side: Start
/// in colour and the heading of the "Continue" widget. Debug builds set it
/// in the diagnostics; a release build reads neither and stays as it is.
/// The widget reads its heading's variant whenever it draws.
enum ColourPreview {
    /// Start in colour; a launch argument sets it as well.
    nonisolated static let colourfulStartKey = "colourPreviewColourfulStart"

    static var colourfulStart: Bool {
        #if DEBUG
        AppStorageKeys.bool(colourfulStartKey)
        #else
        false
        #endif
    }

    /// What the player does with the colour of what plays, by the launch
    /// argument `-colourPreviewPlayer white|toneOnGround|plain`; white
    /// without it and in a release build.
    static var playerVariant: SurfaceTint.PlayerVariant {
        #if DEBUG
        AppStorageKeys.string("colourPreviewPlayer").flatMap(SurfaceTint.PlayerVariant.init(rawValue:)) ?? .white
        #else
        .white
        #endif
    }

    /// The widget's heading variant from a launch argument
    /// (`-colourPreviewWidgetHeading firstEntry`), written where the widget
    /// reads it; debug builds only.
    static func takeWidgetHeadingArgument() {
        #if DEBUG
        guard let raw = AppStorageKeys.string("colourPreviewWidgetHeading"),
              let variant = SurfaceTint.HeadingVariant(rawValue: raw) else { return }
        WidgetHeadingPreview.write(variant)
        #endif
    }
}

#if DEBUG
/// The two switches of the view, verbatim like every diagnostic.
struct ColourPreviewSection: View {
    @AppStorage(ColourPreview.colourfulStartKey) private var colourfulStart = false
    @State private var heading = WidgetHeadingPreview.read()

    var body: some View {
        Section {
            AppSwitch(isOn: $colourfulStart) {
                Text(verbatim: "Start in Farbe")
            }
            Picker(selection: $heading) {
                Text(verbatim: "neutral").tag(SurfaceTint.HeadingVariant.neutral)
                Text(verbatim: "Farbe des ersten Eintrags").tag(SurfaceTint.HeadingVariant.firstEntry)
            } label: {
                Text(verbatim: "Widget-Überschrift")
            }
            .onChange(of: heading) { _, variant in WidgetHeadingPreview.write(variant) }
        } header: {
            Text(verbatim: "Farb-Ansicht")
        }
    }
}
#endif
