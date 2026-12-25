// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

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

    static func read(_ sealed: Any, feedKey: String, key: FeedKeyStore.Answer) -> Reading {
        guard let text = sealed as? String, let version = FeedAuthCrypto.version(of: Data(text.utf8)) else { return .damaged }
        guard version <= FeedAuthCrypto.feedEnvelope else { return .newer }
        guard version == FeedAuthCrypto.feedEnvelope else { return .damaged }
        let held: Data
        switch key {
        case .held(let feed): held = feed
        case .missing: return .closed
        case .unreadable: return .keyUnreadable
        }
        switch FeedAuthCrypto.open(Data(text.utf8), code: nil, feed: held) {
        case .plaintext(let plain):
            // The key of the entry is the hash of its address: an envelope
            // moved to another entry would subscribe to another feed.
            guard let address = String(data: plain, encoding: .utf8),
                  PodcastIdentity.feedKey(address) == feedKey else { return .damaged }
            return .address(address)
        case .sealedForAnother: return .closed
        case .newerFormat: return .newer
        case .unreadable: return .damaged
        }
    }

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
    static func document(_ blob: [String: Any], key: () -> FeedKeyStore.Answer) -> Document {
        var out = Document()
        var asked: FeedKeyStore.Answer?
        for (cloudKey, raw) in blob where cloudKey.hasPrefix(UserChoiceCatalog.subscriptionPrefix) {
            guard let entry = raw as? [String: Any], let sealed = envelope(in: entry), let t = entry["t"] else { continue }
            let answer = asked ?? key()
            asked = answer
            switch read(sealed, feedKey: String(cloudKey.dropFirst(UserChoiceCatalog.subscriptionPrefix.count)), key: answer) {
            case .address(let address): out.opened[cloudKey] = ["t": t, "v": address]
            case .closed: out.closed += 1
            case .keyUnreadable: out.keyUnreadable += 1
            case .newer: out.newer += 1
            case .damaged: out.damaged += 1
            }
        }
        return out
    }

    /// The value of the kind `z`, as the service's document carries it.
    private static func envelope(in entry: [String: Any]) -> Any? {
        guard let value = entry[UserChoiceEntry.rawWireKey] as? [String: Any], value.count == 1 else { return nil }
        return value[kind]
    }

    /// Says how many opened, and never which: a line names no address.
    static func say(_ read: Document) {
        let left = read.closed + read.keyUnreadable + read.newer + read.damaged
        guard left > 0 else { return }
        Logger.library.notice("CHOICE sealed subscriptions left as they came=\(left) opened=\(read.opened.count) closed=\(read.closed) keyUnreadable=\(read.keyUnreadable) newer=\(read.newer) damaged=\(read.damaged)")
    }
}
