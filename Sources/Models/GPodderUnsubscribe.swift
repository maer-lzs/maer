// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// An unsubscribe that waits for the next gpodder round. The list still
/// names no account.
nonisolated struct GPodderUnsubscribe: Equatable {
    let feed: String

    static func waiting(in defaults: UserDefaults) -> [GPodderUnsubscribe] {
        (AppStorageKeys.stringArray(AppStorageKeys.gpodderUserRemovedFeeds, defaults: defaults) ?? []).map(GPodderUnsubscribe.init)
    }
}
