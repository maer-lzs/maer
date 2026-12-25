// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The door to the items the person's Apple devices share in the iCloud
/// keychain: the sign-ins of private feeds and the headers of servers.
nonisolated enum SharedKeychain {
    /// One class of shared items.
    struct Family: Sendable {
        /// What stands before the name of every item.
        let prefix: String
        /// The same for the item beside it that carries its moment.
        let momentPrefix: String
        let digest: @Sendable (String) -> String

        /// The value of the moment item that belongs to `value`; nil is the
        /// item's removal.
        func moment(of value: String?, at ms: Double) -> String? {
            do {
                let item = ServerHeaderTravel.MomentItem(t: ms, d: value.map(digest) ?? Self.removed)
                return String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
            } catch {
                Logger.library.error("ICLOUD-KEYCHAIN a moment does not encode: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        }

        /// The hash of a removed item, for every family.
        static let removed = ServerHeaderTravel.digest([])
    }
}

/// Which of two items stands when the way over iCloud opens again.
nonisolated enum SharedItemRule {
    struct Item: Equatable, Sendable {
        let value: String
        /// Epoch milliseconds; nil and zero are a moment unknown.
        var at: Double?
    }

    enum Verdict: Equatable, Sendable {
        /// This device's item goes to the others.
        case own
        /// The shared item stands, this device's copy goes.
        case others
        /// The item was removed: it goes at both places.
        case removed
        case nothing
    }

    static func verdict(own: Item?, ownRemovedAt: Double? = nil, shared: Item?, sharedRemovedAt: Double? = nil) -> Verdict {
        .others
    }
}
