// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Security

/// The Audiobookshelf sign-in as one keychain item: address, access and
/// renewal token, written in one go. The three single items stay beside it
/// for older builds and are written after it. Until all of them are written
/// the item names what stood before (`former`), and a start that finds it so
/// puts that back: an end of the app between two writes leaves the sign-in
/// before whole, never the access or the renewal token of one at the
/// address of another. What else the app noted is still of the one before,
/// but where the keychain did not take the last step of a sign-in (`finish`):
/// then the notes are of the new one, and the start that goes back puts them
/// right (`wasTakenBack`, `AuthViewModel.noteTheOneBefore`).
///
/// The item counts only while the single items are its own or on their way
/// to it: an older build writes past it, and its sign-in or sign-out holds.
nonisolated struct ABSStoredAccess: Codable, Equatable, Sendable {
    /// What the single items held before this sign-in or renewal.
    struct Former: Equatable, Sendable {
        /// nil: no address stood, or a damaged one.
        var address: String?
        /// nil: no access stood, or a damaged one.
        var access: Secret?
        /// An access stood that could not be read.
        var accessUnread = false
        var renewal: Secret?
    }

    var address: String
    var access: Secret
    /// nil: the access does not expire.
    var renewal: Secret?
    /// nil once the single items are written too.
    var former: Former?

    init(address: String, access: Secret, renewal: Secret?, former: Former? = nil) {
        self.address = address
        self.access = access
        self.renewal = renewal
        self.former = former
    }

    private enum CodingKeys: String, CodingKey {
        case address, access, renewal, hasFormer, formerAddress, formerAccess, formerAccessUnread, formerRenewal
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        func secret(_ key: CodingKeys) throws -> Secret? { try fields.decodeIfPresent(String.self, forKey: key).map { Secret($0) } }
        address = try fields.decode(String.self, forKey: .address)
        access = Secret(try fields.decode(String.self, forKey: .access))
        renewal = try secret(.renewal)
        former = try fields.decode(Bool.self, forKey: .hasFormer)
            ? Former(address: try fields.decodeIfPresent(String.self, forKey: .formerAddress), access: try secret(.formerAccess),
                     accessUnread: try fields.decode(Bool.self, forKey: .formerAccessUnread), renewal: try secret(.formerRenewal))
            : nil
    }

    /// The tokens come out here, into the one item of the keychain.
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        func put(_ secret: Secret?, _ key: CodingKeys) throws { try fields.encodeIfPresent(secret?.reveal(), forKey: key) }
        try fields.encode(address, forKey: .address)
        try put(access, .access)
        try put(renewal, .renewal)
        try fields.encode(former != nil, forKey: .hasFormer)
        try fields.encodeIfPresent(former?.address, forKey: .formerAddress)
        try put(former?.access, .formerAccess)
        try fields.encode(former?.accessUnread ?? false, forKey: .formerAccessUnread)
        try put(former?.renewal, .formerRenewal)
    }

    /// Whether the single items are this sign-in's or were left on the way
    /// to it: the address is written first, then the access. Pure.
    func covers(address standing: String?, access held: Secret?) -> Bool {
        guard let former else { return standing == address && held == access }
        let isFormerAccess = former.accessUnread || held == former.access
        return standing == address ? held == access || isFormerAccess : standing == former.address && isFormerAccess
    }

    // MARK: The item

    /// What the item says of the single items as `read` finds them.
    enum Standing: Equatable, Sendable {
        /// No item, or one whose text is no sign-in: the single items hold.
        case bare
        case counts(ABSStoredAccess)
        /// The app ended before the single items were all written.
        case unfinished(ABSStoredAccess, former: Former)
        /// An older build signed in or out since.
        case outdated(ABSStoredAccess)
        /// One of them cannot be read now.
        case unread
    }

    typealias Read = (String) -> KeychainRead

    static func standing(_ read: Read = { KeychainStore.read(forKey: $0) }) -> Standing {
        let item: ABSStoredAccess
        switch KeychainStore.read(forKey: KeychainKey.apiAccess) {
        case .unreadable: return .unread
        case .missing, .undecodable: return .bare
        case .value(let text):
            do {
                item = try JSONDecoder().decode(ABSStoredAccess.self, from: Data(text.reveal().utf8))
            } catch {
                Logger.library.error("AUTH the item of the sign-in does not decode, the single items count: \(FailureReason.of(error), privacy: .public)")
                return .bare
            }
        }
        let (address, access) = (read(KeychainKey.serverURL), read(KeychainKey.apiToken))
        if address == .unreadable || access == .unreadable { return .unread }
        guard item.covers(address: address.secret?.reveal(), access: access.secret) else { return .outdated(item) }
        guard let former = item.former else { return .counts(item) }
        return .unfinished(item, former: former)
    }

    /// Whether a sign-in stands, for a question at the launch that writes
    /// nothing; unknown counts as signed in, like everywhere.
    static func holdsSignIn() -> Bool {
        let single = { (key: String) in KeychainStore.read(forKey: key) }
        switch standing() {
        case .unread, .counts: return true
        case .unfinished(_, let former): return former.address != nil && (former.access != nil || former.accessUnread)
        case .bare, .outdated: return SignInState.of(url: single(KeychainKey.serverURL), token: single(KeychainKey.apiToken)).signedIn
        }
    }

    /// The two states of `absSignInUnfinished`: the app noted who signed in
    /// though the sign-in was not finished, and a start took it back.
    static let noted = "noted"
    private static let takenBack = "takenBack"

    /// Whether the app's notes are of a sign-in that a start took back.
    static var wasTakenBack: Bool { AppStorageKeys.string(AppStorageKeys.absSignInUnfinished) == takenBack }

    /// Address and access at a start, after the single items are put right.
    /// What cannot be put right now is unknown, and nothing is sent.
    static func settled(_ read: Read) -> (url: KeychainRead, token: KeychainRead) {
        switch standing(read) {
        case .unread:
            return (.unreadable, .unreadable)
        case .unfinished(let item, let former):
            // Before the first step back: an end of the app after the last
            // one still leaves the notes to be put right.
            if AppStorageKeys.string(AppStorageKeys.absSignInUnfinished) != nil {
                AppStorageKeys.set(takenBack, for: AppStorageKeys.absSignInUnfinished)
            }
            guard item.goBack(to: former) else {
                Logger.library.error("AUTH a sign-in the app ended in cannot be taken back now")
                return (.unreadable, .unreadable)
            }
            Logger.library.notice("AUTH the app ended in a sign-in: the one before stands")
        case .outdated(let item):
            // The renewal token first: without the item nothing tells whose it is.
            if TokenRenewal.dropStored(item.renewal), TokenRenewal.dropStored(item.former?.renewal) { forget() }
            Logger.library.notice("AUTH an older build signed in or out since: the single items hold")
        case .bare, .counts:
            break
        }
        return (read(KeychainKey.serverURL), read(KeychainKey.apiToken))
    }

    /// Puts back what stood before, in the other direction than it was
    /// written, so an end of the app in here is found again. What the
    /// sign-in did not write yet is not touched. Says whether all of it holds.
    private func goBack(to former: Former) -> Bool {
        if renewal != former.renewal {
            guard TokenRenewal.dropStored(renewal) else { return false }
            if let before = former.renewal, !TokenRenewal.storeRenewal(before) { return false }
        }
        let held = KeychainStore.read(forKey: KeychainKey.apiToken)
        if held.secret == access, access != former.access {
            if let before = former.access {
                guard TokenRenewal.storeAccess(before) == .new else { return false }
            } else if !KeychainStore.delete(forKey: KeychainKey.apiToken) {
                // Also where the one before could not be read: nobody knows
                // it, so the person signs in again.
                return false
            }
        }
        let isPutBack = former.address.map { KeychainStore.save($0, forKey: KeychainKey.serverURL) }
            ?? KeychainStore.delete(forKey: KeychainKey.serverURL)
        guard isPutBack else { return false }
        guard let address = former.address, let access = former.access else { return Self.forget() }
        return ABSStoredAccess(address: address, access: access, renewal: former.renewal).save()
    }

    /// Says whether the keychain took it.
    @discardableResult
    func save() -> Bool {
        do {
            let data = try JSONEncoder().encode(self)
            return KeychainStore.save(String(decoding: data, as: UTF8.self), forKey: KeychainKey.apiAccess)
        } catch {
            Logger.library.error("AUTH the item of the sign-in does not encode: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// The single items are written: from here on the sign-in stands. An
    /// item the keychain does not take so goes, and the single items hold
    /// alone, or the next start would put back the one before. Says whether
    /// the sign-in stands.
    @discardableResult
    static func finish() -> Bool {
        switch standing() {
        case .unfinished(var item, let former):
            item.former = nil
            if item.save() { return true }
            // Without the item nothing tells the renewal token of the one before.
            if former.renewal != item.renewal, !TokenRenewal.dropStored(former.renewal) { return false }
            return forget()
        case .bare, .counts, .outdated:
            return true
        case .unread:
            return forget()
        }
    }

    /// Says whether the item is gone.
    @discardableResult
    static func forget() -> Bool { KeychainStore.delete(forKey: KeychainKey.apiAccess) }

    /// The item goes back to what it was before a sign-in that was not taken.
    static func putBack(_ before: Standing) {
        if case .counts(let item) = before { item.save() } else { forget() }
    }

    /// Changes the item before the single item it is about is written. One
    /// that is missing is made from the single items only where `making`
    /// says so: at a sign-out nothing may come back.
    static func change(making: Bool, _ edit: (inout ABSStoredAccess) -> Void) {
        let before: ABSStoredAccess?
        var item: ABSStoredAccess
        switch standing() {
        case .counts(let stands), .unfinished(let stands, _):
            (before, item) = (stands, stands)
        case .bare where making, .outdated where making:
            let renewal = TokenRenewal.Door.keychain.read()
            guard let address = KeychainStore.read(forKey: KeychainKey.serverURL).secret,
                  let access = KeychainStore.read(forKey: KeychainKey.apiToken).secret, renewal != .unreadable else { return }
            (before, item) = (nil, ABSStoredAccess(address: address.reveal(), access: access, renewal: renewal.secret))
        case .bare, .outdated, .unread:
            return
        }
        edit(&item)
        if item != before { item.save() }
    }
}
