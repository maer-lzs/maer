// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CloudKit
import Foundation
import OSLog

/// What a record type says to live in a zone of its own: how a value is
/// named, how it goes into a record and how it comes back. The mechanics
/// of a zone (account, zone, silent push, changes by token, a batched
/// modify, the failure translation) are written once in `CKZoneDatabase`
/// and never per type; a second zone is a second codec, not a second
/// database class.
protocol CloudRecordCodec: Sendable {
    associatedtype Value: Equatable & Sendable
    static var zoneName: String { get }
    static var recordType: String { get }
    /// One fixed id per device, so the subscription is written once and
    /// re-saving it changes nothing.
    static var subscriptionID: String { get }
    static func recordName(for value: Value) -> String
    static func fill(_ record: CKRecord, with value: Value)
    /// Nil when the record lacks what a value needs.
    static func value(from record: CKRecord) -> Value?
}

/// What one fetch since a token brought.
nonisolated struct CloudZoneChanges<Value: Equatable & Sendable>: Equatable, Sendable {
    var changed: [Value] = []
    /// Records deleted on the server, by record name (not a tombstone: a
    /// deletion of the row itself).
    var deletedRecordNames: [String] = []
    /// The token to ask with next time, opaque.
    var token: Data?
    var moreComing = false
}

/// What the iCloud account says when a round asks for it.
nonisolated enum CloudAccount: Equatable, Sendable {
    /// Signed in. `owner` names the account and nothing about it; another
    /// account has another name.
    case available(owner: String)
    /// Nobody is signed in, or the account may not use iCloud.
    case none
    /// No answer now (the network, an account being checked): the next
    /// round asks again.
    case unsure

    /// Whether somebody is signed in, nil while the answer is open.
    static func signedIn(_ status: CKAccountStatus) -> Bool? {
        switch status {
        case .available: true
        case .noAccount, .restricted: false
        case .couldNotDetermine, .temporarilyUnavailable: nil
        @unknown default: nil
        }
    }

    /// The account question that ended in an error: an iCloud that takes
    /// nobody's name says there is no account, every other error leaves the
    /// answer open.
    static func unanswered(_ error: Error) -> CloudAccount {
        CloudZoneFailures.failure(from: error) == .noAccount ? .none : .unsure
    }
}

/// Counts the changes of the iCloud account in this run. A zone made and a
/// name read under one count say nothing under the next.
@MainActor
final class CloudAccountWatch {
    static let shared = CloudAccountWatch()
    private(set) var changes = 0

    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(accountChanged), name: .CKAccountChanged, object: nil)
    }

    func noteChange() { changes += 1 }

    @objc private nonisolated func accountChanged() {
        Task { @MainActor in self.noteChange() }
    }
}

/// The questions a carrier asks its zone. Small on purpose: a witness
/// answers them from a dictionary.
protocol CloudZoneDatabase<Value>: AnyObject, Sendable {
    associatedtype Value: Equatable & Sendable
    func account() async -> CloudAccount
    func ensureZone() async throws
    /// Asks the cloud to push silently when the zone changes. Once per
    /// device; a push only WAKES the fetch, it never carries a value.
    func ensureSubscription() async throws
    func changes(since token: Data?) async throws -> CloudZoneChanges<Value>
    /// Saves and deletes; the caller batches to at most `CloudZoneLimits.batch`.
    func modify(save: [Value], delete recordNames: [String]) async throws
    /// Saves a record under a name nothing stands under. False when one
    /// does: it stays as it is, whether this device has seen it or not.
    func create(_ value: Value) async throws -> Bool
}

nonisolated enum CloudZoneLimits {
    /// CloudKit refuses more than 400 records in one modify.
    static let batch = 400
}

/// The real thing: the private database of the app's container, one
/// zone and one record type per codec. Every call is one CloudKit
/// operation; errors come back as `CloudStandFailure`.
final class CKZoneDatabase<Codec: CloudRecordCodec>: CloudZoneDatabase {
    typealias Value = Codec.Value

    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }
    private let zoneID = CKRecordZone.ID(zoneName: Codec.zoneName, ownerName: CKCurrentUserDefaultName)

    init(container: CKContainer = CKContainer(identifier: "iCloud.fm.maer.app")) {
        self.container = container
    }

    /// The account's name as this run read it, and the count of account
    /// changes it was read under.
    private var owner: (name: String, changes: Int)?

    func account() async -> CloudAccount {
        let changes = CloudAccountWatch.shared.changes
        do {
            guard let signedIn = CloudAccount.signedIn(try await container.accountStatus()) else { return .unsure }
            guard signedIn else { return .none }
            if let owner, owner.changes == changes { return .available(owner: owner.name) }
            let name = CloudStandNaming.recordName(for: try await container.userRecordID().recordName)
            owner = (name, changes)
            return .available(owner: name)
        } catch {
            Logger.library.notice("CLOUD account not answered reason=\(FailureReason.of(error), privacy: .public)")
            return CloudAccount.unanswered(error)
        }
    }

    func ensureZone() async throws {
        do {
            _ = try await database.save(CKRecordZone(zoneID: zoneID))
        } catch {
            throw CloudZoneFailures.failure(from: error)
        }
    }

    /// The zone's silent push. `shouldSendContentAvailable` is what makes
    /// it silent: no alert, no badge, no sound. The subscription id is
    /// fixed, so saving it again is idempotent.
    func ensureSubscription() async throws {
        let subscription = CKRecordZoneSubscription(zoneID: zoneID, subscriptionID: Codec.subscriptionID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        do {
            _ = try await database.save(subscription)
        } catch {
            throw CloudZoneFailures.failure(from: error)
        }
    }

    func changes(since token: Data?) async throws -> CloudZoneChanges<Value> {
        let previous = token.flatMap { data in
            // bearable, because an unreadable token counts as none: the pull starts over
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
        }
        do {
            let result = try await database.recordZoneChanges(inZoneWith: zoneID, since: previous)
            let fetched = result.modificationResultsByID.values.map { modification in modification.map { change in change.record } }
            return try Self.page(records: fetched, deleted: result.deletions.map(\.recordID.recordName),
                                 token: { try NSKeyedArchiver.archivedData(withRootObject: result.changeToken, requiringSecureCoding: true) },
                                 moreComing: result.moreComing)
        } catch {
            throw CloudZoneFailures.failure(from: error)
        }
    }

    /// One page of a pull as the carriers take it. A record that could not
    /// be fetched throws before the token is asked, so the token stays.
    static func page(records: [Result<CKRecord, any Error>], deleted: [String],
                     token: () throws -> Data, moreComing: Bool) throws -> CloudZoneChanges<Value> {
        if let unfetched = CloudZoneFailures.firstFetchFailure(records) {
            throw unfetched
        }
        var out = CloudZoneChanges<Value>()
        for fetched in records {
            guard case .success(let record) = fetched,
                  let value = Codec.value(from: record) else { continue }
            out.changed.append(value)
        }
        out.deletedRecordNames = deleted
        out.token = try token()
        out.moreComing = moreComing
        return out
    }

    private func record(of value: Value) -> CKRecord {
        let record = CKRecord(recordType: Codec.recordType,
                              recordID: CKRecord.ID(recordName: Codec.recordName(for: value), zoneID: zoneID))
        Codec.fill(record, with: value)
        return record
    }

    func create(_ value: Value) async throws -> Bool {
        do {
            // A record made here carries no change tag, so the server refuses
            // it wherever one stands.
            let outcome = try await database.modifyRecords(saving: [record(of: value)], deleting: [],
                                                           savePolicy: .ifServerRecordUnchanged, atomically: false)
            if let refused = CloudZoneFailures.firstRefusal(outcome.saveResults.values.map { $0.map { _ in () } }) { throw refused }
            return true
        } catch {
            if CloudZoneFailures.saysOneStands(error) { return false }
            throw CloudZoneFailures.failure(from: error)
        }
    }

    func modify(save: [Value], delete recordNames: [String]) async throws {
        let records = save.map(record)
        let deletions = recordNames.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
        do {
            // allKeys: the newest wins by the moment in the record, the
            // server's change tag has nothing to say about it.
            let outcome = try await database.modifyRecords(saving: records, deleting: deletions,
                                                           savePolicy: .allKeys, atomically: false)
            // The call answers per record; a record the server refused
            // (a type missing from the production schema, a quota) is a
            // failure of the batch, so the queue keeps it. A record the
            // server took is saved again next round with allKeys, which
            // is the same record.
            if let refused = CloudZoneFailures.firstRefusal(outcome.saveResults.values.map { $0.map { _ in () } })
                ?? CloudZoneFailures.firstRefusal(outcome.deleteResults.values.map { $0 }) {
                throw CloudZoneFailures.failure(from: refused)
            }
        } catch {
            throw CloudZoneFailures.failure(from: error)
        }
    }
}

/// A zone behind the switch: while the way over iCloud is closed
/// (`ICloudWay`), no question goes out, and an answer that was still on its
/// way is not taken.
final class SwitchedZoneDatabase<Inner: CloudZoneDatabase>: CloudZoneDatabase {
    typealias Value = Inner.Value
    private let inner: Inner
    private let isOpen: @MainActor () -> Bool

    init(_ inner: Inner, isOpen: @escaping @MainActor () -> Bool = { ICloudWay.isOpen() }) {
        self.inner = inner
        self.isOpen = isOpen
    }

    private func pass() throws {
        guard isOpen() else { throw CloudStandFailure.closed }
    }

    func account() async -> CloudAccount { isOpen() ? await inner.account() : .unsure }

    func ensureZone() async throws {
        try pass()
        try await inner.ensureZone()
    }

    func ensureSubscription() async throws {
        try pass()
        try await inner.ensureSubscription()
    }

    func changes(since token: Data?) async throws -> CloudZoneChanges<Value> {
        try pass()
        let page = try await inner.changes(since: token)
        try pass()
        return page
    }

    func modify(save: [Value], delete recordNames: [String]) async throws {
        try pass()
        try await inner.modify(save: save, delete: recordNames)
    }

    func create(_ value: Value) async throws -> Bool {
        try pass()
        return try await inner.create(value)
    }
}

/// The one translation of CloudKit's errors into those the carriers act on.
nonisolated enum CloudZoneFailures {
    static func firstRefusal(_ results: [Result<Void, any Error>]) -> (any Error)? {
        for result in results {
            if case .failure(let error) = result { return error }
        }
        return nil
    }

    /// Whether a save that asked for an unchanged record met another one.
    static func saysOneStands(_ error: any Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        return ck.code == .serverRecordChanged
            || ck.code == .partialFailure && ck.partialErrorsByItemID?.values.contains(where: saysOneStands) == true
    }

    /// The first record of a pull that could not be fetched. A pull with
    /// one is no pull: skipped, its record never came back once the token
    /// moved past it, so the pull throws and the token stays.
    static func firstFetchFailure<V>(_ results: [Result<V, any Error>]) -> (any Error)? {
        for result in results {
            if case .failure(let error) = result { return error }
        }
        return nil
    }

    static func failure(from error: Error) -> CloudStandFailure {
        if let failure = error as? CloudStandFailure { return failure }
        if let ck = error as? CKError {
            switch ck.code {
            case .notAuthenticated: return .noAccount
            case .quotaExceeded: return .full
            case .changeTokenExpired: return .tokenExpired
            // The person deleted the app's iCloud data: the zone is made again.
            case .zoneNotFound, .userDeletedZone: return .zoneGone
            case .partialFailure:
                // The batch as a whole failed on some records: the first
                // record's own error names the reason.
                if let inner = ck.partialErrorsByItemID?.values.first { return failure(from: inner) }
                return .transport("ck \(ck.code.rawValue)")
            default:
                // The server's own sentence, when it sends one ("Cannot
                // create new type Stand in production schema"); it never
                // carries a value, the record names are ids or hashes.
                let server = (ck.errorUserInfo["ServerErrorDescription"] as? String).map { " \($0)" } ?? ""
                return staysRefused(ck.code) ? .refused(ck.code.rawValue, "ck \(ck.code.rawValue)\(server)")
                    : .transport("ck \(ck.code.rawValue)\(server)")
            }
        }
        return .transport(String(describing: type(of: error)))
    }

    /// The answers that do not go away by asking again.
    static func staysRefused(_ code: CKError.Code) -> Bool {
        switch code {
        case .badContainer, .badDatabase, .missingEntitlement, .permissionFailure, .invalidArguments,
             .serverRejectedRequest, .constraintViolation, .incompatibleVersion, .managedAccountRestricted: true
        default: false
        }
    }
}

/// What a carrier forgets when its zone went, written once for the four:
/// the zone counts as not made, the token and the subscription go, in
/// memory and in the defaults, so the next pass makes the zone again and
/// asks from the start.
nonisolated enum CloudZoneForgetting {
    static func forget(zoneReady: inout Bool, token: inout Data?, subscribed: inout Bool,
                       defaults: UserDefaults, tokenKey: String, subscribedKey: String,
                       family: String, by caller: String) {
        zoneReady = false
        token = nil
        defaults.removeObject(forKey: tokenKey)
        subscribed = false
        defaults.removeObject(forKey: subscribedKey)
        Logger.library.notice("\(family, privacy: .public) cloud zone gone by=\(caller, privacy: .public); made again on the next pass")
    }
}
