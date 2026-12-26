// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// One page of a list a music server pages: the entries that stayed, and
/// how many the server sent. An entry without an id leaves the page
/// (`Identified`), so a page can hold fewer than came; it ends a list only
/// when fewer CAME than were asked for, and the next page starts behind
/// what came. It reads as the list of its entries.
nonisolated struct MusicPage<Item> {
    var items: [Item]
    /// How many entries the server sent for this page.
    var received: Int

    init(items: [Item], received: Int) {
        self.items = items
        self.received = received
    }

    /// A page that lost nothing.
    init(_ items: [Item]) {
        self.init(items: items, received: items.count)
    }
}

extension MusicPage: RandomAccessCollection {
    var startIndex: Int { items.startIndex }
    var endIndex: Int { items.endIndex }
    subscript(position: Int) -> Item { items[position] }
}

extension MusicPage: ExpressibleByArrayLiteral {
    init(arrayLiteral elements: Item...) {
        self.init(elements)
    }
}

/// A list a page shows as far as it is loaded: its entries, each once, how
/// many the server has sent, where the next page starts, and whether the
/// list is at its end. It ends at a page shorter than asked, by what came,
/// and at one that brings nothing new (a server that ignores the offset).
nonisolated struct PagedList<Item: Identifiable> {
    private(set) var items: [Item] = []
    private(set) var received = 0
    private(set) var ended = false
    /// Why the last page asked for did not come, as its sentence; nil when it did.
    var failure: String?

    mutating func take(_ page: MusicPage<Item>, asked size: Int) {
        var held = Set(items.map(\.id))
        let fresh = page.items.filter { held.insert($0.id).inserted }
        items += fresh
        received += page.received
        failure = nil
        ended = page.received < size || (fresh.isEmpty && !page.items.isEmpty)
    }
}

extension MusicPage: Equatable where Item: Equatable {}
extension MusicPage: Sendable where Item: Sendable {}
