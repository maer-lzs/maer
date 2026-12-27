// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// What the section header says about the ACTIVE sort/filter.
///
/// Pure so the rule is testable: only DEVIATIONS from the default are named.
/// That is the whole point of the move. Today a filtered grid looks broken
/// rather than filtered, because nothing on the surface says it is narrowed.
/// A filtered surface must never look like the full stock: the HEAD
/// names the active filter ("All Books · Unfinished"). One pure rule for
/// every surface of the class; no filter, no change. A forgotten filter
/// makes stock look vanished, and the head prevents that phantom finding
/// in one word.
nonisolated enum FilteredHead {
    static func title(_ base: String, filterLabel: String?) -> String {
        guard let filterLabel, !filterLabel.isEmpty else { return base }
        return "\(base) · \(filterLabel)"
    }
}

nonisolated enum SortIndicator {
    /// Joins the non-default parts; nil when everything is at its default and
    /// the control stays a bare symbol.
    static func summary(_ parts: [String?]) -> String? {
        let kept = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return kept.isEmpty ? nil : kept.joined(separator: " · ")
    }

    /// A part that only shows up once it deviates.
    static func part(_ label: @autoclosure () -> String, ifNot isDefault: Bool) -> String? {
        isDefault ? nil : label()
    }
}

/// Not a glass button but a plain control at the surface it sorts. No glass,
/// no background, no border; black or white like the buttons around it, and
/// in the tint only while an order or a filter differs from the usual one.
///
/// The idiom is the existing change-country line under the radio rows
/// (small, secondary, no surface), not a new machinery. The active value
/// appears as a short caption in front of the symbol as soon as it deviates:
/// a bare symbol does not say WHAT it is sorted by.
struct SectionSortControl<MenuContent: View>: View {
    /// nil = everything at its default, so only the symbol shows.
    let activeLabel: String?
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        Menu {
            menu()
        } label: {
            HStack(spacing: 5) {
                if let activeLabel {
                    Text(activeLabel)
                        .font(.subheadline)
                        // Not the style `.secondary`: in the label of a menu
                        // that may be a level of the tint around it.
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(activeLabel == nil ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tint))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Sort and filter"))
        .accessibilityValue(Text(activeLabel ?? String(localized: "Default")))
        .accessibilityIdentifier("section-sort-control")
    }
}
