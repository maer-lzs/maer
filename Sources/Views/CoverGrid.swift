// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Shared cover grid: the album/book/show grids across the
/// tabs all used the same `LazyVGrid(columns:, alignment: .leading, spacing: 20)`
/// with only the column definition differing. One wrapper. The columns are
/// passed through (they are deliberately per-surface, e.g. `.adaptive(min: 108)`
/// vs a fixed count).
/// The columns of a grid of covers on the catalog and music pages: as many
/// tiles of at least 108 pt as fit, 16 pt apart.
enum CoverGridLayout {
    static let columns = [GridItem(.adaptive(minimum: 108), spacing: 16)]
}

struct CoverGrid<Content: View>: View {
    let columns: [GridItem]
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20, content: content)
    }
}
