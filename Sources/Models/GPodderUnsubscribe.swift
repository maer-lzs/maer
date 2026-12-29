// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// An unsubscribe that waits for the next gpodder round. The round takes the
/// feed from the server at once, on every device of that account, so the
/// entry names the gpodder account it was made for and goes out to no other.
nonisolated struct GPodderUnsubscribe: Codable, Equatable {
    /// The feed in gpodder's form (`GPodderVisibleSubscriptions.form`).
    let feed: String
    /// Nil when nobody was signed in to gpodder.
    var account: AccountStamp? = nil
    /// When the feed was left while gpodder was switched off, by the device's
    /// clock in milliseconds: the server is asked first who followed it since
    /// (`GPodderLateUnsubscribe`). Nil for one made while it was on, and in an
    /// entry of an earlier build.
    var leftOffMs: Double? = nil
    /// Which podcasts of this form were left (`place(of:)`): the form drops
    /// parameters that may tell two podcasts apart. Nil in an entry of an
    /// earlier build.
    var places: [String]? = nil

    /// The mark of an address: equal for the spellings of one podcast
    /// (`PodcastIdentity.strictAddress`), different for two podcasts of one
    /// form. A hash, because an address may carry an access.
    static func place(of address: String) -> String {
        String(StableHash.fnv1a64(PodcastIdentity.strictAddress(address)), radix: 16)
    }

    /// Whether it is for the account signed in now. One of nobody goes out
    /// to nobody.
    func goesOut(in defaults: UserDefaults) -> Bool {
        account?.isCurrent(in: defaults) ?? (AccountStamp.now(.gpodder, in: defaults) == nil)
    }

    /// What waits. The list of an earlier build
    /// (`AppStorageKeys.gpodderUserRemovedFeeds`) names no account, so none of
    /// it is read here.
    static func waiting(in defaults: UserDefaults) -> [GPodderUnsubscribe] {
        guard let data = defaults.data(forKey: AppStorageKeys.gpodderUnsubscribes) else { return [] }
        do {
            return try JSONDecoder().decode([GPodderUnsubscribe].self, from: data)
        } catch {
            Logger.gpodder.error("GPODDER waiting unsubscribes not read, none goes out reason=\(FailureReason.of(error), privacy: .public)")
            return []
        }
    }

    static func keep(_ entries: [GPodderUnsubscribe], in defaults: UserDefaults) {
        // The reader saw nothing in a value that does not read: it is kept
        // aside before this write takes its place.
        CorruptStore.setAsideUnreadable([GPodderUnsubscribe].self, defaultsKey: AppStorageKeys.gpodderUnsubscribes, defaults: defaults,
                                        label: "gpodder unsubscribes", log: Logger.gpodder)
        guard !entries.isEmpty else {
            defaults.removeObject(forKey: AppStorageKeys.gpodderUnsubscribes)
            return
        }
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: AppStorageKeys.gpodderUnsubscribes)
        } catch {
            Logger.gpodder.error("GPODDER waiting unsubscribes not written reason=\(FailureReason.of(error), privacy: .public)")
        }
    }
}
