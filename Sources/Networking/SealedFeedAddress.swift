// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A subscription whose feed address travels sealed. The entry of the choices
/// keeps its key and its moment; its value is of the kind `z`, the text of an
/// envelope 2 (`FeedAuthCrypto`) over the address, and stands inside `v`: an
/// entry without `v` is an unsubscribe in every version, and one of the kind
/// `x` was read as one by earlier versions.
///
/// This build opens such an entry and writes addresses as before. What does
/// not open stays in the document as it came, and is neither a subscription
/// nor an unsubscribe.
nonisolated enum SealedFeedAddress {
    static let kind = "z"

    /// What one sealed entry says on this device.
    enum Reading: Equatable {
        case address(String)
        /// The key is missing, or it does not fit.
        case closed
        /// The key cannot be read now; a later round asks again.
        case keyUnreadable
        /// A newer build sealed it.
        case newer
        /// No envelope of the feed key, or one over another feed's address.
        case damaged
    }

    static func read(_ sealed: Any, feedKey: String, key: FeedKeyStore.Answer) -> Reading { .damaged }

    /// The sealed subscriptions of a document, read.
    struct Document {
        /// The entries that opened, by their key, in the form of an open one.
        var opened: [String: [String: Any]] = [:]
        var closed = 0, keyUnreadable = 0, newer = 0, damaged = 0

        /// Whether the page says that this device did not sign in with the
        /// password the addresses are sealed with: only while none opens. A
        /// key that opens one fits, and a key that cannot be read now may.
        var needsPassword: Bool { opened.isEmpty && closed > 0 }

        /// The document as this device reads it, the opened entries open.
        /// For reading alone: what goes out keeps the envelope.
        func over(_ blob: [String: Any]) -> [String: Any] {
            opened.isEmpty ? blob : blob.merging(opened) { $1 }
        }
    }

    /// `key` is asked only where the document holds a sealed entry.
    static func document(_ blob: [String: Any], key: () -> FeedKeyStore.Answer) -> Document { Document() }

    /// Says how many opened, and never which: a line names no address.
    static func say(_ read: Document) {}
}
