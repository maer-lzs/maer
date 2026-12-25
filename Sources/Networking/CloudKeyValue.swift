// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// THE door to the shared cloud key-value store. Every family (choices,
/// claims, podcast pot, statistics, playlists, quota watch) takes its store
/// from here, so one rule holds for all of them at once:
///
/// A DEBUG build on the SIMULATOR gets an in-memory store, unless
/// `MAER_LIVE_KVS=1` stands in the environment. A simulator signed into a
/// real account can then never write into it, whatever test starts the
/// app and with whatever arguments. The per-family silence switches remain
/// as a second fence, but the door is the construction: seed stations in a
/// person's account were the cost of trusting a switch.
@MainActor
enum CloudKeyValue {
    static let store: any UserChoiceCloudStore = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MAER_LIVE_KVS"] != "1" {
            Logger.library.notice("KVS door: simulator DEBUG build, the shared store is in memory (MAER_LIVE_KVS=1 for live)")
            return SwitchedCloudStore(InMemoryCloudStore())
        }
        #endif
        return SwitchedCloudStore(NSUbiquitousKeyValueStore.default)
    }()

    /// Whether the door leads to the real store.
    static var isLive: Bool { notificationObject != nil }

    /// The sender to observe for external changes: the real store, or nil
    /// when the store is the in-memory one (which posts nothing).
    static var notificationObject: NSUbiquitousKeyValueStore? { store.appleStore }
}

/// The cloud key-value store as the families see it, injectable so a
/// two-device merge is provable in units (the store does not run on the
/// simulator; tests hand in a dictionary fake).
@MainActor
protocol UserChoiceCloudStore: AnyObject {
    func dictionary(forKey key: String) -> [String: Any]?
    func array(forKey key: String) -> [Any]?
    func set(_ value: Any?, forKey key: String)
    func synchronize() -> Bool
    /// Every key the store holds. The claim family keeps one key per
    /// device and reads all of them.
    var dictionaryRepresentation: [String: Any] { get }
    func removeObject(forKey key: String)
    /// Apple's store behind this one; nil for one in memory.
    var appleStore: NSUbiquitousKeyValueStore? { get }
    /// The last word of a device whose switch just went off.
    func setPastTheSwitch(_ value: Any?, forKey key: String)
}

extension UserChoiceCloudStore {
    var appleStore: NSUbiquitousKeyValueStore? { nil }
    func setPastTheSwitch(_ value: Any?, forKey key: String) { set(value, forKey: key) }
}

extension NSUbiquitousKeyValueStore: UserChoiceCloudStore {
    var appleStore: NSUbiquitousKeyValueStore? { self }
}

/// The shared store behind the switch: while the way over iCloud is closed
/// (`ICloudWay`), it reads as empty and takes nothing, whoever asks.
@MainActor
final class SwitchedCloudStore: UserChoiceCloudStore {
    private let inner: any UserChoiceCloudStore
    private let isOpen: @MainActor () -> Bool

    init(_ inner: any UserChoiceCloudStore, isOpen: @escaping @MainActor () -> Bool = { ICloudWay.isOpen() }) {
        self.inner = inner
        self.isOpen = isOpen
    }

    func dictionary(forKey key: String) -> [String: Any]? { isOpen() ? inner.dictionary(forKey: key) : nil }
    func array(forKey key: String) -> [Any]? { isOpen() ? inner.array(forKey: key) : nil }
    func set(_ value: Any?, forKey key: String) { if isOpen() { inner.set(value, forKey: key) } }
    func synchronize() -> Bool { isOpen() && inner.synchronize() }
    var dictionaryRepresentation: [String: Any] { isOpen() ? inner.dictionaryRepresentation : [:] }
    func removeObject(forKey key: String) { if isOpen() { inner.removeObject(forKey: key) } }
    var appleStore: NSUbiquitousKeyValueStore? { inner.appleStore }

    func setPastTheSwitch(_ value: Any?, forKey key: String) {
        inner.set(value, forKey: key)
        _ = inner.synchronize()
    }
}

/// The in-memory store behind the door. Speaks the same protocol as the
/// real one; nothing leaves the process.
@MainActor
final class InMemoryCloudStore: UserChoiceCloudStore {
    private var values: [String: Any] = [:]

    init() {}

    func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
    func set(_ value: Any?, forKey key: String) {
        if let value { values[key] = value } else { values.removeValue(forKey: key) }
    }
    func synchronize() -> Bool { true }
    var dictionaryRepresentation: [String: Any] { values }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}
