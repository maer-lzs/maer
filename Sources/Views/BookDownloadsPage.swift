// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Every downloaded book: the page the Downloads heading of the books tab
/// opens, the same rows as the tab, all of them, as in podcasts.
struct BookDownloadsPage: View {
    @ObservedObject var viewModel: LibraryViewModel
    @ObservedObject var playerCoordinator: PlayerCoordinator

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.downloadedEntries) { entry in
                    BookDownloadRow(entry: entry, playerCoordinator: playerCoordinator,
                                    libraryViewModel: viewModel)
                }
            }
            .bottomBarClearance()
        }
        .navigationTitle(Text("Downloads list"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
