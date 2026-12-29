// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The books of one author or one series, each with a large cover, title
/// and time under it, under a line that counts them.
struct BookShelfPage: View {
    let title: String
    let entries: [LibraryEntry]
    let playerCoordinator: PlayerCoordinator
    let libraryViewModel: LibraryViewModel
    @State private var width: CGFloat = 0

    private var countLine: String {
        let books = String(localized: "\(entries.count) books")
        let done = BookShelfRule.finished(entries)
        return done == 0 ? books : books + ", " + String(localized: "\(done) finished")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(verbatim: countLine).font(.subheadline).foregroundStyle(.secondary)
                }
                if width > 0 {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: BookShelfRule.spacing, alignment: .top),
                                             count: BookShelfRule.columns(width: width)),
                              alignment: .leading, spacing: 28) {
                        ForEach(entries) { entry in
                            BookGridCell(entry: entry, width: BookShelfRule.side(width: width),
                                         playerCoordinator: playerCoordinator, libraryViewModel: libraryViewModel,
                                         isLarge: true)
                        }
                    }
                }
            }
            .padding(.horizontal, BookShelfRule.margin)
            .bottomBarClearance()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .untitledDetailPage()
    }
}
