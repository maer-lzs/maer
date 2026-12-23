// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// The key-value store of iCloud in memory. What it hands out has gone
/// through a property list, as with the real one; a value that is none, and
/// a write past the store's room or its number of keys, does not land and
/// stands in `refused`.
///
/// Two syncs on ONE of these see each other's writes at once, which two
/// devices never do: such a case proves the merge, not the meeting. For two
/// devices take a second store of the same account:
///
///     let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
///     ...                       // both write, neither sees the other
///     phone.deliver()           // the account's state arrives here
///
/// Per key the last write to reach the account stands, whole, as the real
/// store keeps it.
@MainActor
final class UserChoiceFakeCloud: UserChoiceCloudStore {
    /// What the account holds: per key the last write and its number.
    private final class Account {
        var values: [String: (value: Any?, number: Int)] = [:]
        var writes = 0
        func take(_ value: Any?, for key: String) -> Int {
            writes += 1
            values[key] = (value, writes)
            return writes
        }
    }
    private let account: Account
    /// The number of the last write per key that reached this device.
    private var arrived: [String: Int] = [:]

    /// What this device holds. A test plants here and reads here; a planted
    /// value counts as arrived, so it is neither checked nor sent on, and
    /// stays until a later write of its key arrives.
    var storage: [String: Any] = [:]
    /// The keys whose write did not land, in order.
    private(set) var refused: [String] = []
    /// The store's room and its number of keys.
    var roomBytes = 1_048_576
    var mostKeys = 1024
    /// Keys written here that have not reached the account.
    private var unsent: [String] = []
    /// Off: what is written here stays here until it is on again and delivered.
    var isOnline = true

    init() { account = Account() }
    private init(account: Account) {
        self.account = account
        deliver()
    }

    /// A second device of the same account, holding what has reached it.
    func anotherDevice() -> UserChoiceFakeCloud { UserChoiceFakeCloud(account: account) }

    /// Sends what waits here and takes in what the other devices sent; the
    /// keys that changed here. The app hears of them by a notification: a
    /// test calls `reconcile()` or posts it itself.
    @discardableResult
    func deliver() -> [String] {
        if !isOnline { return [] }
        for key in unsent { arrived[key] = account.take(storage[key], for: key) }
        unsent = []
        let changed = account.values.filter { $0.value.number > arrived[$0.key] ?? 0 }
        for (key, write) in changed {
            storage[key] = write.value
            arrived[key] = write.number
        }
        return changed.keys.sorted()
    }

    func dictionary(forKey key: String) -> [String: Any]? { Self.throughAPropertyList(storage[key]) as? [String: Any] }
    func array(forKey key: String) -> [Any]? { Self.throughAPropertyList(storage[key]) as? [Any] }

    func set(_ value: Any?, forKey key: String) {
        var next = storage
        next[key] = value
        let lands = value == nil || Self.throughAPropertyList(value) != nil && next.count <= mostKeys
            && (RoomLimit.bytes(ofPropertyList: next) ?? .max) <= roomBytes
        if lands {
            storage[key] = Self.throughAPropertyList(value)
            unsent.removeAll { $0 == key }
            if isOnline { arrived[key] = account.take(storage[key], for: key) } else { unsent.append(key) }
        } else {
            refused.append(key)
        }
    }

    func synchronize() -> Bool { true }
    var dictionaryRepresentation: [String: Any] { storage }
    func removeObject(forKey key: String) { set(nil, forKey: key) }

    /// The value as it comes back from the disk of the store; nil for one no
    /// property list can hold.
    private static func throughAPropertyList(_ value: Any?) -> Any? {
        // bearable, because a value that is no property list is the answer nil here
        guard let value, let data = try? PropertyListSerialization.data(fromPropertyList: [value], format: .binary, options: 0),
              // bearable, because these bytes were written the line before
              let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any] else { return nil }
        return list.first
    }
}
#endif
