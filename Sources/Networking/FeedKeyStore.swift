// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Security

/// Where `feed` of the one-secret derivation lives: the keychain of THIS
/// device, one item per service, never in a backup and never in the iCloud
/// keychain. It comes only from a password the service has never seen (the
/// new one of a move or a change, or one that only ever travelled as its
/// proof), so the service cannot open what is sealed with it.
///
/// The feed credential blocks are sealed with it (envelope 2,
/// `FeedAuthCrypto.seal(_:feed:)`). Every device that signed in with the
/// password holds the same one, so no code has to travel between them.
nonisolated enum FeedKeyStore {
    /// The keychain account for one service: host and port, lowercased,
    /// like the held service key.
    static func account(for baseURL: URL) -> String? {
        place(for: baseURL).map { "maerSyncFeed:" + $0 }
    }

    /// Where the mark of the sign-in lies that brought the key.
    static func markAccount(for baseURL: URL) -> String? {
        place(for: baseURL).map { "maerSyncFeedMark:" + $0 }
    }

    private static func place(for baseURL: URL) -> String? {
        guard let host = baseURL.host?.lowercased(), !host.isEmpty else { return nil }
        let port = baseURL.port.map { ":\($0)" } ?? ""
        return host + port
    }

    /// `mark` is the random mark of the sign-in, the same as in the item of
    /// its access. It is written behind the key: the new mark never stands
    /// beside the key of a former sign-in.
    static func keep(_ feed: Data, for baseURL: URL, mark: String? = nil) {
        guard let account = account(for: baseURL), feed.count == 32 else { return }
        let onlyHere = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let saved = KeychainStore.save(feed.base64EncodedString(), forKey: account,
                                       accessible: onlyHere)
        Logger.library.notice("MAERSYNC feed key kept=\(saved, privacy: .public)")
        if saved, let mark, let markAccount = markAccount(for: baseURL) {
            KeychainStore.save(mark, forKey: markAccount, accessible: onlyHere)
        }
    }

    /// The key of the sign-in that stands. When the item of the access
    /// carries a mark, the key counts only beside the same one: any other
    /// belongs to the sign-in before at the same service, and with it this
    /// device would seal the feeds of one account so that only the other
    /// opens them. nil then, until the person signs in again. An access
    /// without a mark is the old form, there the key counts.
    static func held(for baseURL: URL) -> Data? {
        guard let account = account(for: baseURL),
              let stored = KeychainStore.load(forKey: account), !stored.isEmpty,
              let feed = Data(base64Encoded: stored.reveal()) else { return nil }
        let signedIn = MaerSyncStoredAccess.counting(AppStorageKeys.maerSyncAccessRead, beside: AppStorageKeys.maerSyncTokenRead)
        guard let item = signedIn, let mark = item.feedMark,
              URL(string: item.url).flatMap(Self.account(for:)) == account else { return feed }
        let beside = markAccount(for: baseURL).flatMap { KeychainStore.load(forKey: $0) }
        return beside == Secret(mark) ? feed : nil
    }
}
