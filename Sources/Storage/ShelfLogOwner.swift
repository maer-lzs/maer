// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The hand-over of a log kept in rows by a keeper (the listen history,
/// the listen log) to the account that holds the device's stock, by the
/// shelf's one rule (`RestingShelf.handOver`): what rests for an account,
/// its rows this build cannot decode, the replacement in the transaction of
/// the mark, and the hold while it cannot happen, kept on the disk
/// (`HeldNotes`). Before, each log carried its own copy of every piece.
///
/// The log gives what differs: its entries, its read, what runs before a
/// hand-over, and how the notes released by it are written.
@MainActor
final class ShelfLogOwner<Entry: Codable & Equatable & Sendable, Note: Codable & Equatable> {
    /// What rests for an account: its entries, and its rows this build
    /// cannot decode, as stored (key and payload), so they never stand under
    /// another account and come back unread.
    nonisolated struct Resting: Codable, Equatable {
        var entries: [String: Entry]
        var unread: [String: Data]? = nil
    }

    let label: String
    /// Hands the log to the account that holds the device's stock; nil:
    /// the log stays with whoever wrote it (a witness without a shelf).
    let follower: ShelfFollower?
    private let family: String
    private let logger: Logger
    private let keeper: RowKeeper<Entry>
    private let database: MaerDatabase
    /// How the log names one waiting item and many (`entry`, `note`).
    private let one: String, many: String
    private(set) var hold = HandOverHold<Note>()
    private var heldNotes: HeldNotes<Note>?

    /// The log's entries now, and how a replacement sets them.
    var entries: () -> [String: Entry] = { [:] }
    var setEntries: ([String: Entry]) -> Void = { _ in }
    /// The log's start read, before every hand-over.
    var loadIfNeeded: () -> Void = {}
    /// What runs before a hand-over (the listen log writes its queue).
    var beforeHandOver: () -> Void = {}
    /// How the notes released by a hand-over are written, in order.
    var release: ([Note]) -> Void = { _ in }
    /// Hears that the stock changed hands, and that rows unread at the start
    /// were read.
    var stockChanged: () -> Void = {}
    /// Whether the hold may be written to the disk now (the listen log keeps
    /// released notes there while its queue still holds them).
    var mayKeepHold: () -> Bool = { true }

    init(family: String, label: String, logger: Logger, one: String, many: String,
         keeper: RowKeeper<Entry>, database: MaerDatabase) {
        self.family = family
        self.label = label
        self.logger = logger
        self.one = one
        self.many = many
        self.keeper = keeper
        self.database = database
        let follower = database.restingShelf.map { ShelfFollower(family: family, shelf: $0, label: label, isOfAListener: true) }
        self.follower = follower
        keeper.mark = { [weak follower] in follower?.mark() }
        keeper.lateRead = { [weak self] in self?.stockChanged() }
        heldNotes = database.restingShelf.map { HeldNotes(directory: $0.directory, family: family) }
        if let kept = heldNotes?.restore(), kept != .init() {
            hold = HandOverHold(kept: kept)
            logger.notice("\(label, privacy: .public) hold read back waiting=\(kept.waiting.count) held=\(kept.target != nil)")
        }
    }

    /// Hands the log to `scope`. False while the hand-over cannot happen;
    /// it is then tried again before the next item, and items wait for it.
    func follow(owner scope: String, previous: String?) -> Bool {
        beforeHandOver()
        let before = follower?.handedTo
        guard handOver(to: scope, previous: previous) else {
            hold.hold(scope: scope, previous: previous)
            keepHold()
            return false
        }
        let (waited, elsewhere) = hold.handedOver(to: scope)
        if elsewhere > 0 {
            logger.notice("\(self.label, privacy: .public) \(self.many, privacy: .public) wait for another account count=\(elsewhere) handedTo=\(scope, privacy: .private(mask: .hash))")
        }
        if !waited.isEmpty {
            logger.notice("\(self.label, privacy: .public) \(self.many, privacy: .public) written after the hand-over count=\(waited.count)")
            release(waited)
        }
        // After the items are in the log and their write is queued.
        keepHold()
        if follower?.handedTo != before { stockChanged() }
        return true
    }

    /// A held hand-over, tried again.
    func followIfHeld() {
        guard let target = hold.target else { return }
        _ = follow(owner: target.scope, previous: target.previous)
    }

    /// Whether `note` waits for a held hand-over: tried again first; while
    /// it still holds, the note is kept for after it.
    func waits(_ note: Note) -> Bool {
        followIfHeld()
        guard hold.keep(note) else { return false }
        keepHold()
        logger.notice("\(self.label, privacy: .public) \(self.one, privacy: .public) waits for the hand-over waiting=\(self.hold.waiting.count)")
        return true
    }

    /// The hold as it stands now, on the disk (`HeldNotes.keep`).
    func keepHold() {
        guard mayKeepHold() else { return }
        heldNotes?.keep(hold.kept, label: label)
    }

    /// The rows are being written; their unread part is read after.
    private struct RowsStillWriting: Error {}

    /// The rows this build cannot decode, as stored; nil when there are
    /// none. Throws when the read fails, so a hand-over holds.
    private func undecodedRows() throws -> [String: Data]? {
        guard keeper.startIncomplete else { return nil }
        // Read after the chain, never beside it: a hand-over right after a
        // replacement would see the rows before its write landed.
        guard keeper.mayReadBesideTheChain else {
            logger.notice("\(self.label, privacy: .public) owner held: a write of the rows is on its way")
            throw RowsStillWriting()
        }
        let rows = try keeper.undecodedNow()
        return rows.isEmpty ? nil : rows
    }

    private func handOver(to scope: String, previous: String?) -> Bool {
        guard let follower else { return true }
        loadIfNeeded()
        // Rows the start could not read are read again first: once read,
        // the hand-over goes on here instead of after the next write.
        _ = keeper.readAgainNow()
        let rested = entries().count
        guard let step = follower.follow(
            to: scope, previous: previous, unread: keeper.startReadFailed, landing: .marked,
            landed: { [database, family] name in
                try OwnerMark.stands(family: family, replacement: name, database: database)
            },
            current: {
                let unread = try undecodedRows()
                let entries = entries()
                logger.notice("\(self.label, privacy: .public) owner rest taken at=\(Date().timeIntervalSince1970, privacy: .public) entries=\(entries.count) unread=\(unread?.count ?? 0)")
                return Resting(entries: entries, unread: unread)
            },
            replace: { rest, _, _ in try replace(with: rest) }) else { return false }
        switch step {
        case .kept: return true
        case .first: logger.notice("\(self.label, privacy: .public) owner first entries=\(rested)")
        case .unread: logger.notice("\(self.label, privacy: .public) owner held: rows unread")
        case .moved: logger.notice("\(self.label, privacy: .public) owner moved rested=\(rested) entries=\(self.entries().count)")
        }
        return step != .unread
    }

    /// The entries of the new owner replace the ones here, in the same
    /// transaction as the mark; the holding settles once the rows hold them.
    private func replace(with incoming: Resting?) throws {
        // What can throw comes first: a replacement that throws touches nothing.
        let leaving = try undecodedRows() ?? [:]
        let coming = incoming?.entries ?? [:]
        setEntries(coming)
        let carried = keeper.carriedRows(leaving: leaving, coming: incoming?.unread ?? [:], kept: Set(coming.keys))
        keeper.write(emptying: .allowed, also: carried) { [weak self] in self?.entries() }
        if !(incoming?.unread ?? [:]).isEmpty { keeper.noteRowsNotRead() }
    }
}

/// A log that hands itself over by `ShelfLogOwner`: the account calls are
/// the same for each.
@MainActor
protocol ShelfLog: AccessFollower {
    associatedtype Entry: Codable & Equatable & Sendable
    associatedtype Note: Codable & Equatable
    var shelfOwner: ShelfLogOwner<Entry, Note> { get }
    /// The account signed in now; a witness hands in its own.
    var identity: () -> String? { get }
}

extension ShelfLog {
    /// Hands the log to `scope` (`ShelfLogOwner.follow`).
    @discardableResult
    func follow(owner scope: String, previous: String? = nil) -> Bool {
        shelfOwner.follow(owner: scope, previous: previous)
    }

    /// At start: the log follows the account signed in now, against the
    /// device's stock owner; signed out, it stays with the stock.
    func followAtStart() {
        guard let scope = identity() else { return }
        follow(owner: scope, previous: StockOwner.owner(in: .standard,
                                                        shelf: AppStorageKeys.identityShelf(for: .standard)))
    }

    /// The log follows a change of account at the moment of the change.
    func followOwner(previous: String?) {
        guard let scope = identity() else { return }
        follow(owner: scope, previous: previous)
    }

    /// No carrier: the log stays on this device. A held hand-over is tried
    /// again at every change of way, besides before the next item.
    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        shelfOwner.followIfHeld()
    }
}
