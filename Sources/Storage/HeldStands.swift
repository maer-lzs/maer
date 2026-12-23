// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The positions of people who left a server. None are held yet.
nonisolated struct HeldStands {
    /// What waits for one account.
    struct Entry {
        var stands = ListeningStore.Resting()
    }

    let defaults: UserDefaults

    var entries: [Entry] { [] }

    func take(from account: AccountStamp, playing: String?, owns: ((String) -> Bool)? = nil) {}

    func settle() {}

    func takeLastTitles(from account: AccountStamp, playing: String?, owns: ((String) -> Bool)? = nil) {}

    func settleLastTitles() {}

    @discardableResult
    func keepLastTitles(waiting: String?, heardLast: String?, for account: AccountStamp) -> Bool { false }

    func lay(_ part: ListeningStore.Resting, for account: AccountStamp) -> Bool { false }

    @MainActor
    func reviewOld(waiting queue: SyncQueue) {}
}
