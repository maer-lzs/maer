// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import UIKit

/// The parts both widgets build the same way, once.
enum WidgetCovers {
    /// The covers the app left in the app group for these names, by name.
    static func images(_ store: WidgetCoverStore, named names: [String]) -> [String: UIImage] {
        var images: [String: UIImage] = [:]
        for name in names {
            // bearable, because a cover that does not read shows the placeholder, and the widget has no line of its own.
            if let url = store.url(named: name), let data = try? Data(contentsOf: url) {
                images[name] = UIImage(data: data)
            }
        }
        return images
    }
}

/// A square cover, or the placeholder with the mark of its kind.
struct WidgetCoverTile: View {
    let image: UIImage?
    let symbol: String
    var cornerRadius: CGFloat = 5
    var symbolFont: Font = .caption

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay(Image(systemName: symbol).font(symbolFont).foregroundStyle(.secondary))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// What a widget shows while it has nothing: its mark and one sentence.
struct WidgetEmptyFace: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
