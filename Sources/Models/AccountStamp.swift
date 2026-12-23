// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whose something is that waits: the account signed in at one server when it
/// was made. Nothing asks for it yet: every account counts as the same.
nonisolated struct AccountStamp: Codable, Hashable, Sendable {
    enum Service: String, Codable, Sendable, CaseIterable {
        case audiobookshelf, jellyfin, subsonic, gpodder
    }

    let service: Service
    let user: String?

    init(service: Service, server: String = "", user: String? = nil, change: Int? = nil, name: String? = nil) { (self.service, self.user) = (service, user) }

    static func now(_ service: Service, in defaults: UserDefaults = AppStorageKeys.store) -> AccountStamp? { AccountStamp(service: service) }

    static func now(of itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> AccountStamp? { now(.audiobookshelf, in: defaults) }

    func verdict(in defaults: UserDefaults = AppStorageKeys.store) -> ServerAddressSwitch.Verdict { .same }
}
