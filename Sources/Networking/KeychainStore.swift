// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Security
import Synchronization

/// Very simple keychain wrapper. Enough for a single-user app. No third-party
/// dependency needed. `nonisolated`: the Security-framework `SecItem*` calls are
/// thread-safe, so credential access must be usable from background/nonisolated
/// contexts (the project uses default MainActor isolation).
nonisolated enum KeychainStore {
    // IMPORTANT: adjust to your actual bundle id (see README).
    /// Internal (not private) so the migration test can query attributes of
    /// items under the real service.
    static let service = "fm.maer.app"

    /// Default accessibility is AfterFirstUnlock. Without it the
    /// WhenUnlocked default makes every background/locked read fail, and a
    /// failed credential read used to cascade into "source logged out".
    /// The parameter is for the items that never leave this device
    /// (`ThisDeviceOnly`).
    /// `synchronizable` puts an item into the iCloud keychain. The
    /// channel for what gpodder cannot carry (Basic-auth credentials). URL
    /// and secret are a PAIR: whoever stores one synchronized must store the
    /// other the same way, or a second device inherits half a state.
    /// Returns whether the item was written. A caller that books a moment
    /// for a write must book it only when this says so.
    /// `adding` is the add itself, handed in so a witness can let it fail;
    /// the app passes nothing.
    @discardableResult
    static func save(_ value: String, forKey key: String,
                     accessible: CFString = kSecAttrAccessibleAfterFirstUnlock,
                     synchronizable: Bool = false,
                     adding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) -> Bool {
        write(value, forKey: key, accessible: accessible, synchronizable: synchronizable, adding: adding) == errSecSuccess
    }

    /// Where one item of an account stands: on this device alone or in the
    /// iCloud keychain. The two are two items.
    enum Place: Sendable {
        case device, iCloud

        var flag: CFBoolean { self == .iCloud ? kCFBooleanTrue : kCFBooleanFalse }
    }

    /// The status of the last write of `key` that failed, until one holds:
    /// the number a sentence about it carries (`ErrorSentence.with`).
    static func failedStatus(forKey key: String) -> OSStatus? {
        failures.writes.withLock { $0[key] }
    }

    /// The sentence a form says for its sign-in, from the first of its keys
    /// whose last write failed; nil when every one holds.
    static func notStoredSentence(forKeys keys: [String]) -> String? {
        keys.lazy.compactMap { failedStatus(forKey: $0) }.first.map { ErrorSentence.notStored(status: $0) }
    }

    private static var failures: KeychainFailures { KeychainCalls.current.failures }

    /// The same write as `save`, with the status the keychain reported.
    /// `keepsTwin` leaves the item of the other place where it is: taking an
    /// item out of the iCloud keychain takes it from every device.
    static func write(_ value: String, forKey key: String,
                      accessible: CFString = kSecAttrAccessibleAfterFirstUnlock,
                      synchronizable: Bool = false, keepsTwin: Bool = false,
                      adding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) -> OSStatus {
        let data = Data(value.utf8)
        // The place is part of the item's identity: Apple keeps a local and
        // a synchronized item under the same account as TWO items, and
        // that is the twin every save has to deal with.
        var place: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue : kCFBooleanFalse
        ]
        // The new place stands BEFORE the other world is cleared. A save
        // that cleared both worlds first and added after lost the item when
        // the add failed, and the answer said only `false`; for one password
        // a person types that was a retry, for the rewrite of every feed
        // credential at a sign-in it was a lost access to a paid feed.
        var add = place
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = accessible
        var status = adding(add as CFDictionary)
        if status == errSecDuplicateItem {
            // Same key, same place: the item is updated, not doubled. This
            // is the case that once wrote NOTHING when the clearing missed
            // the synchronized twin.
            let update: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: accessible]
            status = KeychainCalls.current.update(place as CFDictionary, update as CFDictionary)
        }
        // The status is READ, like at the three other calls of this file:
        // this is the call that carries the person's change.
        guard status == errSecSuccess else {
            Logger.library.error("keychain write for \(LogId.of(key), privacy: .public) failed: \(status)")
            failures.writes.withLock { $0[key] = status }
            return status
        }
        failures.writes.withLock { $0[key] = nil }
        if keepsTwin { return status }
        // Only now the twin in the OTHER world goes, so the switch and the
        // service really move an item instead of doubling it.
        place[kSecAttrSynchronizable as String] = synchronizable ? kCFBooleanFalse : kCFBooleanTrue
        let cleared = KeychainCalls.current.delete(place as CFDictionary)
        guard cleared == errSecSuccess || cleared == errSecItemNotFound || read(forKey: key) == .value(Secret(value)) else {
            // The twin stayed and is what a read finds: the person's value
            // stands in the keychain and nothing uses it.
            Logger.library.error("keychain write for \(LogId.of(key), privacy: .public): the twin was not removed: \(cleared)")
            failures.writes.withLock { $0[key] = cleared }
            return cleared
        }
        return status
    }

    /// The items of a listing under `prefix`, each read by the rule of
    /// `read` (`KeychainRead.of`): an item whose bytes do not decode is
    /// `.undecodable`, not left out, where a caller would take it for
    /// missing. Pure.
    static func listed(_ items: [(account: String, data: Data?)], prefix: String) -> [String: KeychainRead] {
        var out: [String: KeychainRead] = [:]
        for item in items where item.account.hasPrefix(prefix) {
            out[item.account] = KeychainRead.of(status: errSecSuccess, data: item.data)
        }
        return out
    }

    /// Every item whose account starts with `prefix`, as account to value.
    ///
    /// A class that has to travel as a whole needs to know what it consists
    /// of, so the keychain has a listing door.
    ///
    /// `SynchronizableAny`, because a plain listing means "local items only", and the one class that lives
    /// in the iCloud keychain is the feed credentials, so a listing without
    /// it would answer about everything except the thing being asked about.
    ///
    /// **Nil is not empty.** A locked or failing keychain answers nil, an
    /// empty dictionary means the listing worked and there is nothing. The
    /// two must not collapse: "this person has no credentials" is exactly
    /// the reading that would let a caller write an empty block over a full
    /// one, and a locked keychain is the state a background launch is most
    /// likely to be in.
    ///
    /// `place` nil lists both places.
    static func values(withPrefix prefix: String, in place: Place? = nil) -> [String: String]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: place?.flag ?? kSecAttrSynchronizableAny,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true
        ]
        let (status, result) = KeychainCalls.current.copy(query as CFDictionary)
        // Not found IS an answer: the listing worked and there is nothing.
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess else {
            Logger.library.error("keychain listing failed: \(status)")
            return nil
        }
        let items: [(account: String, data: Data?)] = ((result as? [[String: Any]]) ?? []).compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            return (account, item[kSecValueData as String] as? Data)
        }
        // An item that does not decode is there: a listing that left it out
        // would read as "none" for it, and a caller that writes the whole
        // set (the sign-ins of the feeds travel as one block) would delete
        // it on the other devices. Such a listing answers nil, as a
        // keychain that cannot be listed does.
        // The rule decides; the values are taken from the bytes, so no
        // secret is revealed here beside the stock of the fence.
        let undecodable = listed(items, prefix: prefix).values.filter { read in
            switch read {
            case .value, .missing: return false
            case .undecodable, .unreadable: return true
            }
        }.count
        var out: [String: String] = [:]
        for item in items where item.account.hasPrefix(prefix) {
            if let data = item.data, let value = String(data: data, encoding: .utf8) { out[item.account] = value }
        }
        guard undecodable == 0 else {
            Logger.library.error("keychain listing holds \(undecodable) items that do not decode; read as not listable")
            return nil
        }
        return out
    }

    /// How the items whose account starts with `prefix` were made: their
    /// creation date and whether they live in the iCloud keychain, by
    /// account, every item of an account (a local one and one of the iCloud
    /// keychain may stand side by side); attributes only, no value. Nil when
    /// the keychain cannot be listed (locked), empty when nothing is there.
    static func made(withPrefix prefix: String) -> [String: [(created: Date?, synchronizable: Bool)]]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        let (status, result) = KeychainCalls.current.copy(query as CFDictionary)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess else {
            Logger.library.error("keychain listing of attributes failed: \(status)")
            return nil
        }
        var out: [String: [(created: Date?, synchronizable: Bool)]] = [:]
        for item in (result as? [[String: Any]]) ?? [] {
            guard let account = item[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) else { continue }
            out[account, default: []].append((item[kSecAttrCreationDate as String] as? Date,
                                              (item[kSecAttrSynchronizable as String] as? Bool) ?? false))
        }
        return out
    }

    /// The value of an item as a secret; its reader reveals it where it is used.
    static func load(forKey key: String) -> Secret? {
        read(forKey: key).secret
    }

    /// The same read, saying whether a missing value is missing or could
    /// not be read (`KeychainRead`).
    static func read(forKey key: String) -> KeychainRead { read(forKey: key, in: nil) }

    /// The same at one place; nil asks both.
    static func read(forKey key: String, in place: Place?) -> KeychainRead {
        // Synchronizable ANY: a device that inherited an item through the
        // iCloud keychain must find it here, and a local item must keep
        // being found after the switch was flipped.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: place?.flag ?? kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        let (status, result) = KeychainCalls.current.copy(query as CFDictionary)
        let read = KeychainRead.of(status: status, data: result as? Data)
        // An unreadable item is NOT the same as a missing one. Log every
        // non-notFound failure (e.g. -25308 interactionNotAllowed while the
        // device is locked).
        if status != errSecSuccess && status != errSecItemNotFound,
           failures.failedReads.withLock { $0.first(key) } {
            Logger.library.error("keychain read for \(LogId.of(key), privacy: .public) failed: \(status) (said once per run)")
        }
        return read
    }

    /// Every deletion names its caller, so a credential that is gone leaves
    /// a trail. Only the key name is logged, never a value. Answers whether
    /// the item is gone: a locked keychain keeps it.
    @discardableResult
    static func delete(forKey key: String, in place: Place? = nil, caller: StaticString = #function,
                       file: StaticString = #fileID) -> Bool {
        // `kSecAttrSynchronizableAny`: a delete must reach BOTH worlds.
        // Otherwise a synchronized twin survives an apparent deletion. Only
        // the door of the shared items (`SharedKeychain`) names one place.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: place?.flag ?? kSecAttrSynchronizableAny
        ]
        let status = KeychainCalls.current.delete(query as CFDictionary)
        // A deleted sign-in has nothing left that failed; one that stays
        // keeps its status for the form that asks (`failedStatus`).
        let gone = status == errSecSuccess || status == errSecItemNotFound
        failures.writes.withLock { $0[key] = gone ? nil : status }
        Logger.library.notice("KEYCHAIN delete key=\(LogId.of(key), privacy: .public) by=\(String(describing: file), privacy: .public)#\(String(describing: caller), privacy: .public) status=\(status)")
        return gone
    }
}

/// The four calls of the keychain. The app has the system's; a witness puts
/// its own in their place, and everything `KeychainStore` decides over them
/// (the two worlds, the twin, the status) stays the same code.
nonisolated struct KeychainCalls: Sendable {
    var add: @Sendable (CFDictionary) -> OSStatus
    var update: @Sendable (_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus
    var copy: @Sendable (CFDictionary) -> (status: OSStatus, result: AnyObject?)
    var delete: @Sendable (CFDictionary) -> OSStatus
    /// What failed at this keychain.
    let failures = KeychainFailures()

    static let system = KeychainCalls(
        add: { SecItemAdd($0, nil) },
        update: { SecItemUpdate($0, $1) },
        copy: { query in
            var result: AnyObject?
            let status = SecItemCopyMatching(query, &result)
            return (status, result)
        },
        delete: { SecItemDelete($0) })

    #if DEBUG
    /// A witness's keychain, for the task that set it and the tasks that
    /// task starts; a detached task reaches the system's. The app never
    /// sets it.
    @TaskLocal static var own: KeychainCalls?
    #endif

    static var current: KeychainCalls {
        #if DEBUG
        if let own { return own }
        #endif
        return system
    }
}

/// The status of each key's last failed write, and the keys whose read
/// failed in this run, said once each.
nonisolated final class KeychainFailures: Sendable {
    let writes = Mutex<[String: OSStatus]>([:])
    let failedReads = Mutex(FailureOnce())
}

/// What a read of one item found. An item that could not be read (the
/// device not yet unlocked since it started, -25308) is not a missing one:
/// a reader that holds the answer for the process asks again later.
nonisolated enum KeychainRead: Equatable, Sendable {
    /// The value, as a secret: a read shows itself without it.
    case value(Secret)
    case missing
    case unreadable
    /// The item is there, but its bytes do not decode. No access to a
    /// reader of values, and reading again does not change that; but it is
    /// not gone, so a read back after a removal must not take it for gone.
    case undecodable

    static func of(status: OSStatus, data: Data?) -> KeychainRead {
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess else { return .unreadable }
        guard let data, let text = String(data: data, encoding: .utf8) else { return .undecodable }
        return .value(Secret(text))
    }

    var secret: Secret? {
        if case .value(let secret) = self { return secret }
        return nil
    }
}

nonisolated enum KeychainKey {
    static let serverURL = "serverURL"
    static let apiToken = "apiToken"
    /// The renewal token of an expiring `apiToken`; read and written only
    /// by its door (`TokenRenewal.Door`).
    static let apiRefreshToken = "apiRefreshToken"
    /// Address, access and renewal token of the Audiobookshelf sign-in in
    /// one item (`ABSStoredAccess`), written in one go before the three
    /// above, which stay for older builds.
    static let apiAccess = "apiAccess"
    static let podcastIndexSecret = "podcastIndexSecret"
    static let gpodderPassword = "gpodderPassword"
    /// The app password of a Nextcloud this app fetched itself, with its
    /// account (`NextcloudAccess`); `gpodderPassword` is what signs in.
    /// Address, user and password a Nextcloud gave out in the browser, in
    /// one item (`NextcloudAccess`).
    static let gpodderAccess = "gpodderAccess"
    static let subsonicPassword = "subsonicPassword"
    static let subsonicApiKey = "subsonicApiKey"
    static let jellyfinPassword = "jellyfinPassword"
    static let jellyfinToken = "jellyfinToken"
    static let maerSyncToken = "maerSyncToken"
    /// Address, account and token of the Mär Sync access in one item
    /// (`MaerSyncStoredAccess`), written in one go; `maerSyncToken` stays
    /// the bare token for older builds.
    static let maerSyncAccess = "maerSyncAccess"
    // The second places of the names this device keeps for itself stand
    // beside their rule (`StoredIdentity.ShelfKey`).
}

/// The person's own Subsonic API key, kept like the password: in the
/// keychain, on this device only; nil when the field is empty. Beside the
/// keychain rather than in `AppStorageKeys`, so the model layer reaches up
/// no further.
nonisolated extension AppStorageKeys {
    static var subsonicStoredApiKey: Secret? {
        KeychainStore.load(forKey: KeychainKey.subsonicApiKey)
    }
    @discardableResult
    static func setSubsonicApiKey(_ value: String) -> Bool {
        if value.isEmpty { return KeychainStore.delete(forKey: KeychainKey.subsonicApiKey) }
        return KeychainStore.save(value, forKey: KeychainKey.subsonicApiKey)
    }
}

/// Whether a failure of a key is the first in this run: the line is
/// written once per key, not at every read (a grid reads the lock of each
/// show at every render).
nonisolated struct FailureOnce {
    private var said: Set<String> = []

    mutating func first(_ key: String) -> Bool {
        said.insert(key).inserted
    }
}

/// The access of Mär Sync as one keychain item: address, account and
/// token, written in one go, so a crash between two writes cannot leave a
/// new token beside an old address. The bare token under `maerSyncToken`
/// stays beside it for older builds, which read only that.
nonisolated struct MaerSyncStoredAccess: Codable, Equatable, Sendable {
    var url: String
    var owner: String
    var token: Secret
    /// Which feed key belongs to this sign-in: a random mark made when it
    /// is stored, the same as beside the key (`FeedKeyStore.keep`). Nothing
    /// derived from the key or the password: this item may be in a backup.
    /// nil in an item written before the mark was.
    var feedMark: String?

    init(url: String, owner: String, token: Secret, feedMark: String? = nil) {
        self.url = url
        self.owner = owner
        self.token = token
        self.feedMark = feedMark
    }

    private enum CodingKeys: String, CodingKey { case url, owner, token, feedMark }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        url = try fields.decode(String.self, forKey: .url)
        owner = try fields.decode(String.self, forKey: .owner)
        token = Secret(try fields.decode(String.self, forKey: .token))
        feedMark = try fields.decodeIfPresent(String.self, forKey: .feedMark)
    }

    /// The token comes out here, into the one item of the keychain.
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(url, forKey: .url)
        try fields.encode(owner, forKey: .owner)
        try fields.encode(token.reveal(), forKey: .token)
        try fields.encodeIfPresent(feedMark, forKey: .feedMark)
    }

    /// The item while it counts: only as long as its token is the bare
    /// token. An older build writes past the item, and its sign-in to
    /// another service or its sign-out must hold; a crash between the item
    /// and the bare token leaves the former sign-in whole.
    static func counting(_ item: KeychainRead, beside bare: KeychainRead) -> MaerSyncStoredAccess? {
        of(item).flatMap { bare == .value($0.token) ? $0 : nil }
    }

    /// The item as the keychain holds it; nil when it is missing or its
    /// text is no access, which says a line.
    static func of(_ read: KeychainRead) -> MaerSyncStoredAccess? {
        guard case .value(let secret) = read else { return nil }
        do {
            return try JSONDecoder().decode(MaerSyncStoredAccess.self, from: Data(secret.reveal().utf8))
        } catch {
            Logger.library.error("MAERSYNC the item of the access does not decode, the bare token counts: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }
}

nonisolated extension AppStorageKeys {
    /// The one item of the access, saying whether it is missing or could
    /// not be read.
    static var maerSyncAccessRead: KeychainRead {
        KeychainStore.read(forKey: KeychainKey.maerSyncAccess)
    }
    /// Writes the one item; nil deletes it. Says whether the keychain took
    /// it, or whether it is gone.
    @discardableResult
    static func setMaerSyncAccess(_ value: MaerSyncStoredAccess?) -> Bool {
        guard let value else { return KeychainStore.delete(forKey: KeychainKey.maerSyncAccess) }
        do {
            let data = try JSONEncoder().encode(value)
            return KeychainStore.save(String(decoding: data, as: UTF8.self), forKey: KeychainKey.maerSyncAccess)
        } catch {
            Logger.library.error("MAERSYNC the item of the access does not encode: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }
}
