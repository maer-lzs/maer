// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What changed between two states of the library cache, as rows: the items
/// that are new, changed, moved or gone, and the progress entries likewise.
/// The sibling of `PodcastRowDiff` for a flat list. Pure, so the rule is
/// witnessed without a database.
nonisolated struct LibraryRowDiff: Equatable, Sendable {
    struct ItemRow: Equatable, Sendable {
        var position: Int
        var item: LibraryItem
    }

    struct ProgressRow: Equatable, Sendable {
        var itemId: String
        var progress: BookProgress
    }

    var itemsUpserted: [ItemRow] = []
    var itemsRemoved: [String] = []
    var progressUpserted: [ProgressRow] = []
    var progressRemoved: [String] = []
    /// The library of the cache the diff leads to: written into every
    /// upserted row.
    var library: String?
    /// Every row is marked with `library`: the base was read and did not
    /// carry it, so rows the diff leaves alone are marked too.
    var stampsAll = false

    var isEmpty: Bool {
        itemsUpserted.isEmpty && itemsRemoved.isEmpty && progressUpserted.isEmpty && progressRemoved.isEmpty
            && !stampsAll
    }

    /// The library rows belong to: the one they all carry. A row without
    /// it, rows of two libraries, or no rows are no known library.
    static func owner(of libraries: [String?]) -> String? {
        guard let first = libraries.first, let library = first,
              libraries.allSatisfy({ $0 == library }) else { return nil }
        return library
    }

    static func compute(previous: LibraryDiskCache?, current: LibraryDiskCache) -> LibraryRowDiff {
        var diff = LibraryRowDiff()
        diff.library = current.libraryId
        // Over a known base that names another or no library, the rows the
        // diff leaves alone are marked too; over no base every row is new.
        if let previous, let library = current.libraryId, previous.libraryId != library {
            diff.stampsAll = true
        }
        var before: [String: (position: Int, item: LibraryItem)] = [:]
        for (position, item) in (previous?.items ?? []).enumerated() { before[item.id] = (position, item) }
        var seen = Set<String>()
        for (position, item) in current.items.enumerated() {
            seen.insert(item.id)
            let old = before[item.id]
            if old == nil || old!.position != position || old!.item != item {
                diff.itemsUpserted.append(ItemRow(position: position, item: item))
            }
        }
        diff.itemsRemoved = before.keys.filter { !seen.contains($0) }.sorted()

        let previousProgress = previous?.progress ?? [:]
        for (itemId, progress) in current.progress.sorted(by: { $0.key < $1.key })
        where previousProgress[itemId] != progress {
            diff.progressUpserted.append(ProgressRow(itemId: itemId, progress: progress))
        }
        diff.progressRemoved = previousProgress.keys.filter { current.progress[$0] == nil }.sorted()
        return diff
    }
}
