// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// The calls a stand-in for the system's search index received.
@MainActor
final class SpotlightRecorder {
    var calls: [String] = []
    var failAdd = false
    /// The items the offer is built from.
    var items: [LibraryItem] = []
    /// Holds the next removal until it is let go.
    var holdNextRemoval = false
    var held: CheckedContinuation<Void, Never>?

    @available(iOS 27, *)
    func index() -> SpotlightIndex.Index<AudiobookEntity> { index(naming: \.itemId) }

    /// The index of one kind; `name` gives what a call writes for an entity.
    @available(iOS 27, *)
    func index<Entity>(naming name: @escaping @Sendable (Entity) -> String) -> SpotlightIndex.Index<Entity> {
        SpotlightIndex.Index(
            removeAll: {
                self.calls.append("remove")
                if self.holdNextRemoval {
                    self.holdNextRemoval = false
                    await withCheckedContinuation { self.held = $0 }
                }
            },
            add: { entities in
                if self.failAdd { throw URLError(.cannotWriteToFile) }
                self.calls.append("add " + entities.map(name).sorted().joined(separator: ","))
            })
    }
}
#endif
