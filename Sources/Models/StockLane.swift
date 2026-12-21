// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A row filled from a kept catalogue stock: while the stock loads it says
/// so, held it carries its titles, and without a stock or a switched-on
/// source it stands empty.
nonisolated struct StockLane<Item> {
    var loading: Bool
    var items: [Item]

    static func of(read: KeptRead, active: Bool, items: () -> [Item]) -> StockLane {
        guard active else { return StockLane(loading: false, items: []) }
        switch KeptRead.placeholder(read) {
        case .loading: return StockLane(loading: true, items: [])
        case .hidden: return StockLane(loading: false, items: items())
        case .asToday, .unreadable: return StockLane(loading: false, items: [])
        }
    }
}
