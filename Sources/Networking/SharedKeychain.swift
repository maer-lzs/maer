// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// The door to the items the person's Apple devices share in the iCloud
/// keychain: the sign-ins of private feeds and the headers of servers.
///
/// While the way over iCloud is open (`ICloudWay`), an item stands there.
/// While it is closed, this device reads and writes an item of its own and
/// leaves the shared one alone: a deletion in the iCloud keychain deletes at
/// every device. The own items are made from the shared ones when the way
/// closes, and until every one of them is there and read back the shared one
/// still answers, so "no own item" never reads as "none". When the way opens
/// again, the newer of the two stands (`SharedItemRule`).
nonisolated enum SharedKeychain {
    /// One class of shared items. A name is what follows the prefix.
    struct Family: Sendable {
        /// What stands before the name of every item.
        let prefix: String
        /// The same for the item beside it that carries its moment.
        let momentPrefix: String
        /// Where this device notes that the way is closed for the class.
        let awayKey: String
        /// When this device last wrote an item (ms), nil when unknown.
        let writtenAt: @Sendable (String) -> Double?
        /// When the person removed an item on this device (ms).
        let removedAt: @Sendable (String) -> Double?
        /// Notes the moment of an item that came from another device, or of
        /// its removal there.
        let note: @Sendable (_ name: String, _ ms: Double, _ isRemoval: Bool) -> Void
        let digest: @Sendable (String) -> String

        /// The value of the moment item that belongs to `value`; nil is the
        /// item's removal.
        func moment(of value: String?, at ms: Double) -> String? {
            do {
                let item = ServerHeaderTravel.MomentItem(t: ms, d: value.map(digest) ?? Self.removed)
                return String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
            } catch {
                Logger.library.error("ICLOUD-KEYCHAIN a moment does not encode: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        }

        /// The hash of a removed item, for every family.
        static let removed = ServerHeaderTravel.digest([])

        fileprivate func name(_ account: String) -> String { String(account.dropFirst(prefix.count)) }
    }

    /// What a device whose way is closed notes for a class.
    struct Away: Codable, Equatable, Sendable {
        /// Every shared item has its own beside it, read back.
        var isSettled = false
        /// The items the person removed here meanwhile, with the moment.
        var removed: [String: Double] = [:]
    }

    /// Which items answer now.
    private enum Mode {
        case iCloud
        case device
        /// The own items first, the shared ones where none is: the way
        /// closed or opened, and not every item could follow yet.
        case both(Away)
    }

    /// The items move and are written in one turn.
    private static let turn = Mutex(())

    // MARK: Reading

    static func read(_ account: String, of family: Family) -> KeychainRead {
        inTurn(family) { mode in
            switch mode {
            case .iCloud: return KeychainStore.read(forKey: account)
            case .device: return KeychainStore.read(forKey: account, in: .device)
            case .both(let away):
                let own = KeychainStore.read(forKey: account, in: .device)
                guard own == .missing, away.removed[family.name(account)] == nil else { return own }
                return KeychainStore.read(forKey: account, in: .iCloud)
            }
        }
    }

    /// Every item of the class, account to value; nil while the keychain
    /// cannot be listed.
    static func values(of family: Family) -> [String: String]? {
        inTurn(family) { mode in
            switch mode {
            case .iCloud: return KeychainStore.values(withPrefix: family.prefix)
            case .device: return KeychainStore.values(withPrefix: family.prefix, in: .device)
            case .both(let away):
                guard let own = KeychainStore.values(withPrefix: family.prefix, in: .device),
                      let shared = KeychainStore.values(withPrefix: family.prefix, in: .iCloud) else { return nil }
                return shared.filter { away.removed[family.name($0.key)] == nil }.merging(own) { _, own in own }
            }
        }
    }

    /// The moment items of the other devices, account to value; none while
    /// the way is closed, where the moments of this device count alone.
    static func moments(of family: Family) -> [String: String]? {
        inTurn(family) { mode in
            guard case .iCloud = mode else { return [:] }
            return KeychainStore.values(withPrefix: family.momentPrefix)
        }
    }

    // MARK: Writing

    /// Says whether the write landed.
    static func save(_ value: String, account: String, of family: Family) -> Bool {
        inTurn(family) { mode in
            if case .iCloud = mode { return KeychainStore.save(value, forKey: account, synchronizable: true) }
            guard KeychainStore.write(value, forKey: account, keepsTwin: true) == errSecSuccess else { return false }
            if var away = away(family), away.removed.removeValue(forKey: family.name(account)) != nil { keep(away, family) }
            return true
        }
    }

    /// Takes an item away. `byHand` false is no removal by the person (an
    /// add that failed, another account on the device): a shared item then
    /// comes back when the way opens.
    static func remove(_ account: String, of family: Family, byHand: Bool = true) {
        inTurn(family) { mode in
            if case .iCloud = mode {
                KeychainStore.delete(forKey: account)
                return
            }
            KeychainStore.delete(forKey: account, in: .device)
            guard byHand else { return }
            var away = away(family) ?? Away()
            away.removed[family.name(account)] = Date().timeIntervalSince1970 * 1000
            keep(away, family)
        }
    }

    /// Lays the moment of an item, or of its removal, beside it for the
    /// other devices; nothing while the way is closed.
    static func saveMoment(_ value: String, account: String, of family: Family) -> Bool {
        inTurn(family) { mode in
            guard case .iCloud = mode else { return true }
            return KeychainStore.save(value, forKey: account, synchronizable: true)
        }
    }

    /// The same for the item that stands there now, or its removal.
    static func noteMoment(_ name: String, at ms: Double, isRemoval: Bool = false, of family: Family) {
        inTurn(family) { mode in
            guard case .iCloud = mode else { return }
            let value: String?
            switch KeychainStore.read(forKey: family.prefix + name, in: .iCloud) {
            case .value(let secret) where !isRemoval: value = secret.reveal()
            case .missing where isRemoval: value = nil
            default: return
            }
            writeMoment(name, value: value, at: ms, of: family)
        }
    }

    private static func writeMoment(_ name: String, value: String?, at ms: Double, of family: Family) {
        guard let moment = family.moment(of: value, at: ms) else { return }
        guard KeychainStore.save(moment, forKey: family.momentPrefix + name, synchronizable: true) else {
            Logger.library.error("ICLOUD-KEYCHAIN a moment was not taken by the keychain")
            return
        }
    }

    // MARK: The way opens and closes

    /// The way over iCloud may have opened or closed (the switch, the
    /// sign-in at Mär Sync and the sign-out): the items of both classes
    /// follow at once, not at their next read.
    static func followWay(by caller: String) {
        Logger.library.notice("ICLOUD-KEYCHAIN way by=\(caller, privacy: .public) open=\(ICloudWay.isOpen())")
        PodcastFeedAuth.followWay()
        ServerHeaders.followWay()
    }

    /// The items of one class follow the way of now.
    static func follow(_ family: Family) {
        // Items this device kept alone before go to the other devices too.
        if ICloudWay.isOpen(), away(family) == nil { turn.withLock { _ in keep(Away(isSettled: true), family) } }
        inTurn(family) { _ in }
    }

    /// The way is asked before the turn: its answer reads the access of the
    /// service, which has turns of its own.
    private static func inTurn<T>(_ family: Family, _ body: (Mode) -> T) -> T {
        let isOpen = ICloudWay.isOpen()
        return turn.withLock { _ in body(mode(family, isOpen: isOpen)) }
    }

    private static func mode(_ family: Family, isOpen: Bool) -> Mode {
        let noted = away(family)
        if isOpen {
            guard let noted else { return .iCloud }
            guard reunite(family, noted) else { return .both(noted) }
            keep(nil, family)
            return .iCloud
        }
        var away = noted ?? Away()
        if away.isSettled { return .device }
        guard makeOwn(family, away) else { return .both(away) }
        away.isSettled = true
        keep(away, family)
        return .device
    }

    /// An own item beside every shared one, each read back. False when the
    /// keychain could not be listed or did not take one.
    private static func makeOwn(_ family: Family, _ away: Away) -> Bool {
        guard let own = KeychainStore.values(withPrefix: family.prefix, in: .device),
              let shared = KeychainStore.values(withPrefix: family.prefix, in: .iCloud),
              let moments = sharedMoments(family) else { return false }
        var isWhole = true
        for (account, value) in shared where own[account] == nil && away.removed[family.name(account)] == nil {
            guard KeychainStore.write(value, forKey: account, keepsTwin: true) == errSecSuccess,
                  KeychainStore.read(forKey: account, in: .device) == .value(Secret(value)) else {
                isWhole = false
                continue
            }
            let name = family.name(account)
            if let moment = moments[name], moment.d == family.digest(value), moment.t > family.writtenAt(name) ?? 0 {
                family.note(name, moment.t, false)
            }
        }
        Logger.library.notice("ICLOUD-KEYCHAIN closed class=\(family.prefix, privacy: .public) shared=\(shared.count) own=\(own.count) whole=\(isWhole)")
        return isWhole
    }

    /// One item again of every own and shared one. False when the keychain
    /// could not be listed or did not take one; what moved then stays moved.
    private static func reunite(_ family: Family, _ away: Away) -> Bool {
        guard let own = KeychainStore.values(withPrefix: family.prefix, in: .device),
              let shared = KeychainStore.values(withPrefix: family.prefix, in: .iCloud),
              let moments = sharedMoments(family) else { return false }
        let names = Set(own.keys).union(shared.keys).map(family.name).sorted()
        var isWhole = true
        for name in names {
            let account = family.prefix + name
            let theirs = moments[name]
            let ownRemovedAt = away.removed[name].map { family.removedAt(name) ?? $0 }
            let sharedAt = shared[account].flatMap { value in theirs?.d == family.digest(value) ? theirs?.t : nil }
            let sharedRemovedAt = theirs?.d == Family.removed ? theirs?.t : nil
            switch SharedItemRule.verdict(own: own[account].map { .init(value: $0, at: family.writtenAt(name)) }, ownRemovedAt: ownRemovedAt,
                                          shared: shared[account].map { .init(value: $0, at: sharedAt) }, sharedRemovedAt: sharedRemovedAt) {
            case .own:
                guard let value = own[account], KeychainStore.save(value, forKey: account, synchronizable: true) else {
                    isWhole = false
                    continue
                }
                if let at = family.writtenAt(name) { writeMoment(name, value: value, at: at, of: family) }
            case .others:
                isWhole = KeychainStore.delete(forKey: account, in: .device) && isWhole
                if let sharedAt { family.note(name, sharedAt, false) }
            case .removed:
                isWhole = KeychainStore.delete(forKey: account) && isWhole
                if let ownRemovedAt { writeMoment(name, value: nil, at: ownRemovedAt, of: family) }
                else if let sharedRemovedAt { family.note(name, sharedRemovedAt, true) }
            case .nothing:
                break
            }
        }
        Logger.library.notice("ICLOUD-KEYCHAIN open class=\(family.prefix, privacy: .public) shared=\(shared.count) own=\(own.count) whole=\(isWhole)")
        return isWhole
    }

    /// The moments in the iCloud keychain by name; nil while it cannot be
    /// listed. One of another form counts for nothing.
    private static func sharedMoments(_ family: Family) -> [String: ServerHeaderTravel.MomentItem]? {
        guard let items = KeychainStore.values(withPrefix: family.momentPrefix, in: .iCloud) else { return nil }
        var out: [String: ServerHeaderTravel.MomentItem] = [:]
        for (account, raw) in items {
            do {
                out[String(account.dropFirst(family.momentPrefix.count))] =
                    try JSONDecoder().decode(ServerHeaderTravel.MomentItem.self, from: Data(raw.utf8))
            } catch {
                Logger.library.notice("ICLOUD-KEYCHAIN a moment does not decode, counted as none: \(FailureReason.of(error), privacy: .public)")
            }
        }
        return out
    }

    // MARK: What this device notes

    private static func away(_ family: Family) -> Away? {
        guard let data = AppStorageKeys.data(family.awayKey) else { return nil }
        do {
            return try JSONDecoder().decode(Away.self, from: data)
        } catch {
            // Read as not settled: the shared items still answer.
            Logger.library.error("ICLOUD-KEYCHAIN note does not decode, made again: \(FailureReason.of(error), privacy: .public)")
            return Away()
        }
    }

    private static func keep(_ away: Away?, _ family: Family) {
        do {
            AppStorageKeys.set(try away.map { try JSONEncoder().encode($0) }, for: family.awayKey)
        } catch {
            Logger.library.error("ICLOUD-KEYCHAIN note not written: \(FailureReason.of(error), privacy: .public)")
        }
    }
}

/// Which of two items stands when the way over iCloud opens again.
nonisolated enum SharedItemRule {
    struct Item: Equatable, Sendable {
        let value: String
        /// Epoch milliseconds; nil and zero are a moment unknown.
        var at: Double?
    }

    enum Verdict: Equatable, Sendable {
        /// This device's item goes to the others.
        case own
        /// The shared item stands, this device's copy goes.
        case others
        /// The item was removed: it goes at both places.
        case removed
        case nothing
    }

    /// The newer moment stands, and one unknown never beats one known. An
    /// item that vanished from the iCloud keychain without a moment was
    /// taken by a build that deletes there when its switch goes off: the own
    /// one stands.
    static func verdict(own: Item?, ownRemovedAt: Double? = nil, shared: Item?, sharedRemovedAt: Double? = nil) -> Verdict {
        let ownAt = own?.at ?? 0, sharedAt = shared?.at ?? 0
        guard own != nil else {
            guard shared != nil else { return .nothing }
            guard let ownRemovedAt else { return .others }
            return sharedAt > ownRemovedAt ? .others : .removed
        }
        guard shared != nil else { return (sharedRemovedAt ?? -1) > ownAt ? .removed : .own }
        return ownAt > sharedAt ? .own : .others
    }
}
