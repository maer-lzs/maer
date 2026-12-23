// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The accounts a running round works for, taken before its first wait and
/// asked after every wait, right before each write. One question for all of
/// them, so no round asks for one account and forgets the other: the server
/// accounts by their stamps (`AccountStamp`), the subscriptions and gpodder
/// by the counts of their changes on this device (`stockTurn`,
/// `accountTurn`), the positions by theirs (`ListeningStore.ownerEpoch`);
/// the counts also end a round that left and came back.
struct AccountRound {
    private let stamps: [AccountStamp.Service: AccountStamp?]
    private let stockTurn: Int
    private let gpodderTurn: Int?
    private let stock: PodcastSubscriptions
    private let positions: Int

    /// `services` are the servers the round reads or writes. The
    /// subscriptions and the positions, and with them the Mär account, are
    /// always asked: what a round lands on this device lands with their
    /// account. The two change hands apart, so each has its count.
    init(_ services: AccountStamp.Service..., stock: PodcastSubscriptions = .shared) {
        stamps = Dictionary(uniqueKeysWithValues: Set(services).map { ($0, AccountStamp.now($0)) })
        gpodderTurn = services.contains(.gpodder) ? GPodderSync.accountTurn : nil
        self.stock = stock
        stockTurn = stock.stockTurn
        positions = ListeningStore.ownerEpoch()
    }

    /// Whether every account is still the one the round began for. Nobody
    /// signed in stays nobody; an open question holds nothing.
    var holds: Bool {
        guard stockTurn == stock.stockTurn, positions == ListeningStore.ownerEpoch(), gpodderTurn == nil || gpodderTurn == GPodderSync.accountTurn else { return false }
        return stamps.allSatisfy { service, stamp in stamp?.isCurrent() ?? (AccountStamp.now(service) == nil) }
    }

    /// Throws once an account was left (`SignInLeft`): nothing of the round
    /// is written, kept or shown as a failure after it.
    func check() throws {
        guard holds else { throw SignInLeft() }
    }
}
