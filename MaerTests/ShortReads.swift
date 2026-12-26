// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

// Short ways the witnesses ask the app's rules, each over the one way the
// app itself takes.

extension StandStore {
    /// One title's stand among all of them.
    func stand(for itemId: String) async throws -> Stand? { try await all()[itemId] }
}

extension ContinueSources {
    /// The started titles of a settings dictionary as the store lays it.
    nonisolated static func started(in defaults: [String: Any], serverKnows: Set<String>) -> [Extra] {
        started(positions: ListeningStore.positions(inDictionary: defaults), serverKnows: serverKnows)
    }

    /// The titles of "Listen Again" of a settings dictionary.
    nonisolated static func positionless(in defaults: [String: Any], serverKnows: Set<String>,
                                         hiddenMarkers: [String: Double] = [:],
                                         deadStore: UserDefaults = AppStorageKeys.store) -> [Extra] {
        positionless(positions: ListeningStore.positions(inDictionary: defaults), serverKnows: serverKnows,
                     hiddenMarkers: hiddenMarkers, deadStore: deadStore)
    }
}

extension ForeignStateMerge {
    /// The entry with its reason, or nil when the local knowledge stays.
    nonisolated static func adoption(local: [Double]?, foreign: ForeignListeningState,
                                     duration: Double) -> (entry: [Double], reason: Reason)? {
        guard case .adopt(let entry, let reason) = verdict(local: local, foreign: foreign, duration: duration) else { return nil }
        return (entry, reason)
    }

    /// The entry alone.
    nonisolated static func adopt(local: [Double]?, foreign: ForeignListeningState, duration: Double) -> [Double]? {
        adoption(local: local, foreign: foreign, duration: duration)?.entry
    }
}

extension BarUnion {
    /// The union after one change, as a value.
    nonisolated static func after(union: Set<String>, bySource: [String: Set<String>], noSource: Set<String>,
                                  added: Set<String>, removed: Set<String>) -> Set<String> {
        var next = union
        carry(&next, bySource: bySource, noSource: noSource, added: added, removed: removed)
        return next
    }
}
#endif
