// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The one catalog tile with its menu: a tap opens the item's page (a
/// bundle of old time radio its show page), a long press offers Play,
/// Play Next and Play Last, on every surface that shows a catalog item.
struct CatalogItemTile: View {
    @Environment(\.pushFreeAudiobooksRoute) private var pushFreeAudiobooksRoute
    @Environment(\.catalogFacts) private var catalogFacts
    let item: LibraryItem
    var placeholderSystemImage: String = "book.closed"
    /// The kind mark of a mixed row; nil where every tile is of one kind.
    var kind: MediaType?
    /// Cell-cost sweep: plain reference. Actions only, no subscription.
    let playerCoordinator: PlayerCoordinator

    var body: some View {
        FreeCatalogBookTile(
            item: item,
            placeholderSystemImage: placeholderSystemImage,
            onTap: { pushFreeAudiobooksRoute(catalogFacts.route(item.id)) }
        )
        .stackedKind(kind)
        .contextMenu {
            Button {
                Task { await playerCoordinator.open(item: item) }
            } label: { Label("Play", systemImage: "play.fill") }
            CatalogQueueButtons(itemId: item.id, chain: playerCoordinator, title: item.title)
        }
    }
}
