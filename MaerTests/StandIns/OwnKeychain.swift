// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Synchronization
@testable import Maer

/// The four calls of the keychain over items in memory, in the place of the
/// system's (`KeychainCalls`): `KeychainStore` runs unchanged above it. It
/// keeps a local and a synchronized item of one account as two items, as
/// the system does, answers with the system's status numbers, and can be
/// locked, refuse writes and hold bytes that are no text.
///
/// Unlike the system it answers a read over both worlds with the local item
/// first; the system promises no order.
nonisolated final class OwnKeychain: Sendable {
    private struct Place: Hashable {
        var service: String
        var account: String
        var synchronizable: Bool
    }
    private struct Item {
        var data: Data?
        var accessible: String?
        let created: Date
    }
    private struct State {
        var items: [Place: Item] = [:]
        var isLocked = false
        var writeStatus = errSecSuccess
        var kept: Set<String> = []
    }
    /// What a query names. `synchronizable` nil means both worlds.
    private struct Query {
        let service: String?
        let account: String?
        let synchronizable: Bool?
        let fields: [String: Any]

        init(_ query: CFDictionary) {
            fields = query as NSDictionary as? [String: Any] ?? [:]
            service = fields[kSecAttrService as String] as? String
            account = fields[kSecAttrAccount as String] as? String
            // Left out means local items only, as the system reads it.
            let world = fields[kSecAttrSynchronizable as String]
            synchronizable = world == nil ? false : world as? Bool
        }

        func names(_ place: Place) -> Bool {
            (service == nil || service == place.service) && (account == nil || account == place.account)
                && (synchronizable == nil || synchronizable == place.synchronizable)
        }

        func asks(_ key: CFString) -> Bool { fields[key as String] as? Bool ?? false }
    }

    private let state = Mutex(State())

    // MARK: What a test plants and asks

    /// Locked as before the first unlock: every call answers that the item
    /// cannot be reached now.
    func lock(_ isLocked: Bool = true) { state.withLock { $0.isLocked = isLocked } }

    /// Every add and update answers this status and writes nothing;
    /// `errSecSuccess` lets them write again.
    func refuseWrites(_ status: OSStatus = errSecInteractionNotAllowed) { state.withLock { $0.writeStatus = status } }

    /// A delete of this account reports that it is done and leaves the item.
    func keepDespiteDelete(_ account: String) { state.withLock { _ = $0.kept.insert(account) } }

    /// An item that is there and whose bytes are no text.
    func spoil(_ account: String, synchronizable: Bool = false) {
        let place = Place(service: KeychainStore.service, account: account, synchronizable: synchronizable)
        state.withLock { $0.items[place] = Item(data: Data([0xFF, 0xFE, 0xFD]), accessible: nil, created: Date()) }
    }

    /// The accounts that hold an item, each once per world it stands in.
    var accounts: [String] { state.withLock { $0.items.keys.map(\.account).sorted() } }

    /// The worlds an account stands in: false local, true the iCloud keychain.
    func worlds(of account: String) -> [Bool] {
        state.withLock { state in
            state.items.keys.filter { $0.account == account }.map(\.synchronizable).sorted { !$0 && $1 }
        }
    }

    /// The protection class of an account's item, the local one first.
    func accessible(of account: String) -> String? {
        state.withLock { state in
            [false, true].compactMap { world in
                state.items.first { $0.key.account == account && $0.key.synchronizable == world }?.value.accessible
            }.first
        }
    }

    // MARK: The four calls

    /// For `KeychainCalls.$own`.
    var calls: KeychainCalls {
        KeychainCalls(add: { self.add($0) }, update: { self.update($0, $1) },
                      copy: { self.copy($0) }, delete: { self.delete($0) })
    }

    private func add(_ attributes: CFDictionary) -> OSStatus {
        let query = Query(attributes)
        guard let service = query.service, let account = query.account, let world = query.synchronizable else { return errSecParam }
        let accessible = query.fields[kSecAttrAccessible as String] as? String
        // The system takes no item that stays on this device into the iCloud keychain.
        if world, accessible?.hasSuffix("u") == true { return errSecParam }
        let item = Item(data: query.fields[kSecValueData as String] as? Data, accessible: accessible, created: Date())
        let place = Place(service: service, account: account, synchronizable: world)
        return state.withLock { state in
            if state.isLocked { return errSecInteractionNotAllowed }
            if state.writeStatus != errSecSuccess { return state.writeStatus }
            if state.items[place] != nil { return errSecDuplicateItem }
            state.items[place] = item
            return errSecSuccess
        }
    }

    private func update(_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus {
        let query = Query(query)
        let fields = Query(changes).fields
        let data = fields[kSecValueData as String] as? Data
        let accessible = fields[kSecAttrAccessible as String] as? String
        let places = matching(query)
        return state.withLock { state in
            if state.isLocked { return errSecInteractionNotAllowed }
            if state.writeStatus != errSecSuccess { return state.writeStatus }
            if places.isEmpty { return errSecItemNotFound }
            for place in places {
                if let data { state.items[place]?.data = data }
                if let accessible { state.items[place]?.accessible = accessible }
            }
            return errSecSuccess
        }
    }

    private func copy(_ query: CFDictionary) -> (status: OSStatus, result: AnyObject?) {
        let query = Query(query)
        let places = matching(query)
        let (isLocked, found) = state.withLock { state in
            (state.isLocked, places.compactMap { place in state.items[place].map { (place: place, item: $0) } })
        }
        if isLocked { return (errSecInteractionNotAllowed, nil) }
        guard !found.isEmpty else { return (errSecItemNotFound, nil) }
        let answers = found.compactMap { answer($0.place, $0.item, query) }
        let wantsAll = query.fields[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String
        if wantsAll { return (errSecSuccess, answers as NSArray) }
        return (errSecSuccess, answers.first)
    }

    /// One item in the form the query asks for: its bytes, its attributes,
    /// or both; nil when it asks for neither.
    private func answer(_ place: Place, _ item: Item, _ query: Query) -> AnyObject? {
        let wantsData = query.asks(kSecReturnData)
        guard query.asks(kSecReturnAttributes) else { return wantsData ? item.data as NSData? : nil }
        var out: [String: Any] = [
            kSecAttrService as String: place.service, kSecAttrAccount as String: place.account,
            kSecAttrSynchronizable as String: place.synchronizable, kSecAttrCreationDate as String: item.created,
        ]
        if let accessible = item.accessible { out[kSecAttrAccessible as String] = accessible }
        if wantsData, let data = item.data { out[kSecValueData as String] = data }
        return out as NSDictionary
    }

    private func delete(_ query: CFDictionary) -> OSStatus {
        let places = matching(Query(query))
        return state.withLock { state in
            if state.isLocked { return errSecInteractionNotAllowed }
            if places.isEmpty { return errSecItemNotFound }
            for place in places where !state.kept.contains(place.account) { state.items[place] = nil }
            return errSecSuccess
        }
    }

    /// The places a query names, the local item of an account before its twin.
    private func matching(_ query: Query) -> [Place] {
        state.withLock { Array($0.items.keys) }.filter(query.names)
            .sorted { ($0.account, $0.synchronizable ? 1 : 0) < ($1.account, $1.synchronizable ? 1 : 0) }
    }
}
#endif
