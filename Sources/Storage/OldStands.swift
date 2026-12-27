// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The entries from before entries named their account. They are of the
/// person signed in at the first start that names accounts: the rows of the
/// queue and the bookmarks take that name (`SyncQueue.nameOwn`,
/// `BookmarkQueue.nameOwn`), the places kept lie in the stock, which is
/// always that person's.
///
/// Only where the device noted another person at that server after they were
/// made (`SyncQueue.changeOfPerson`) is a proof asked for: the server knows,
/// for the person signed in, the place this device sent, the one it kept or
/// the one that waits. Until it answered they are usable on the device and
/// nothing of them goes out. Without a proof, or once somebody else signs
/// in, they are nobody's: unsent, unshown, never deleted. Another address,
/// scheme or port is no other person. What is heard since names its account
/// and is not touched. The title that waits and the one heard last name no
/// account either: one from before that moment goes with its place.
nonisolated extension HeldStands {
    /// How far the server's place may lie from one of this device.
    private static let tolerance: Double = 5

    /// The first start with a server signed in, and the moment up to which
    /// an entry needs a proof; nil where no change of person was noted.
    private var since: Double? { (defaults.object(forKey: AppStorageKeys.heldStandsSince) as? NSNumber)?.doubleValue }
    private var provesUntil: Double? { (defaults.object(forKey: AppStorageKeys.oldStandsUntil) as? NSNumber)?.doubleValue }

    /// By title, the moment of the old place, whether it was found to be
    /// nobody's (1), proven (2) or still waits for the server's answer (0),
    /// and the place that waits in the queue where one does.
    private var old: [String: [Double]] { defaults.dictionary(forKey: AppStorageKeys.oldStands) as? [String: [Double]] ?? [:] }

    private func setOld(_ list: [String: [Double]]) {
        CorruptStore.setAsideUnlessTable(of: [Double].self, defaultsKey: AppStorageKeys.oldStands, defaults: defaults, label: "old positions")
        AppStorageKeys.set(list.isEmpty ? nil : list, for: AppStorageKeys.oldStands, in: defaults)
    }

    /// Every start, before the first page reads a position. The first one
    /// with a server signed in keeps its moment and whether a change of
    /// person is noted; only then are entries noted for a proof. A table
    /// that does not read yet is looked at once it does. The rows are asked
    /// at every start, for one that did not read may read later.
    @MainActor
    func reviewOld(waiting queue: SyncQueue) {
        takeOwed()
        noteUserByServer()
        // may be nil: nobody was ever signed in, or the settings do not read yet; the next start asks again
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        if since == nil {
            let now = Date().timeIntervalSince1970 * 1000
            if let changed = queue.changeOfPerson(at: server) { AppStorageKeys.set(min(changed, now), for: AppStorageKeys.oldStandsUntil, in: defaults) }
            AppStorageKeys.set(now, for: AppStorageKeys.heldStandsSince, in: defaults)
        }
        if let provesUntil {
            if ListeningStore.readFailed(in: defaults) {
                ListeningStore.onceRead(in: defaults) { HeldStands(defaults: $0).noteOldPlacesOnce() }
            }
            // Also where the line above read the table: then it runs nothing.
            noteOldPlacesOnce()
            noteOldRows(queue.allPending(), until: provesUntil)
        }
        queue.nameOwn()
    }

    /// An id an older build noted counts as named by the server: it wrote
    /// the note from the server's answer alone. The old address may be gone
    /// for good when the person enters the new one, so nobody can be asked.
    /// Since then every sign-in notes itself who named the id.
    private func noteUserByServer() {
        guard defaults.object(forKey: AppStorageKeys.absUserByServer) == nil,
              let noted = defaults.string(forKey: AppStorageKeys.absSignedInUser), !noted.isEmpty else { return }
        AppStorageKeys.set(noted, for: AppStorageKeys.absUserByServer, in: defaults)
    }

    /// The kept places this device never sent, once per device: a place in
    /// the stock names no account, so a later one is told by its moment
    /// alone. Not an episode's: it may have come with the Mär account, and
    /// this device then never sent it.
    private func noteOldPlacesOnce() {
        guard let provesUntil, !defaults.bool(forKey: AppStorageKeys.heldStandsReviewed), !ListeningStore.readFailed(in: defaults) else { return }
        let kept = ListeningStore.resting(where: { ItemNamespace.of($0) == nil }, in: defaults)
        var places = kept.backups.compactMapValues { ProgressMark.timestamp($0) }
            .filter { $0.value <= provesUntil && $0.value > (ProgressMark.timestamp(kept.flushed[$0.key]) ?? 0) }
        // A last title is looked at with a place that was sent too. Without
        // one here nothing tells when it was heard, and it stays.
        for id in lastTitles where ItemNamespace.of(id) == nil {
            if let at = lastMoment(of: id), at <= provesUntil { places[id] = at }
        }
        note(places.mapValues { [$0, 0] })
        AppStorageKeys.set(true, for: AppStorageKeys.heldStandsReviewed, in: defaults)
    }

    /// The rows of the queue that name no account.
    private func noteOldRows(_ waiting: [String: SyncQueue.PendingUpdate], until: Double) {
        note(waiting.filter { ItemNamespace.isAudiobookshelf($0.key) && $0.value.account == nil && ($0.value.queuedAt ?? 0) <= until }
            .mapValues { [$0.queuedAt ?? 0, 0, $0.currentTime] })
    }

    /// Per title the latest moment waits for the answer, with the place of
    /// the queue; what was answered stays as it is.
    private func note(_ entries: [String: [Double]]) {
        var list = old
        for (id, entry) in entries {
            guard let before = list[id], before.count >= 2 else {
                list[id] = entry
                continue
            }
            if before[0] < entry[0] {
                list[id] = entry + before.dropFirst(entry.count)
            } else if before.count == 2, before[1] == 0 {
                list[id] = before + entry.dropFirst(2)
            }
        }
        guard list != old else { return }
        setOld(list)
        Logger.library.notice("STAND \(list.count) old positions wait for the server's answer")
    }

    /// Whether a place of `id` made at `atMs` was found to be nobody's.
    func refuses(_ id: String, atMs: Double?) -> Bool { isOld(id, atMs: atMs, answered: 1) }

    /// Whether it still waits for the server's answer: usable, but it does
    /// not go out.
    func awaitsProof(_ id: String, atMs: Double?) -> Bool { isOld(id, atMs: atMs, answered: 0) }

    /// The person signed in took the old places of `ids` for theirs.
    func claimOld(_ ids: Set<String>) {
        var list = old
        for (id, entry) in list where ids.contains(id) && entry.count >= 2 { list[id]?[1] = 2 }
        if list != old { setOld(list) }
    }

    private func isOld(_ id: String, atMs: Double?, answered: Double) -> Bool {
        guard let entry = old[id], entry.count >= 2 else { return false }
        return entry[1] == answered && (atMs ?? 0) <= entry[0]
    }

    /// The server answered for the titles `owns` names: `server` is the
    /// place it knows for the person signed in, nil for none. Every caller
    /// asks before it weighs the place of this device against the answer.
    func judgeOld(where owns: (String) -> Bool, server: (String) -> Double?) {
        var list = old
        let asked = list.filter { $0.value.count >= 2 && $0.value[1] == 0 && owns($0.key) }
        guard !asked.isEmpty, !ListeningStore.readFailed(in: defaults) else { return }
        // Only what is as old as the note: what was heard since stays.
        func isAsOld(_ id: String, _ entry: [Double]) -> Bool {
            entry.allSatisfy(\.isFinite) && (ProgressMark.timestamp(entry) ?? 0) <= asked[id]?.first ?? 0
        }
        var part = ListeningStore.resting(where: { asked[$0] != nil }, in: defaults)
        (part.rawRows, part.rawFlushed) = ([], [])
        part.backups = part.backups.filter { isAsOld($0.key, $0.value) }
        part.flushed = part.flushed.filter { isAsOld($0.key, $0.value) }
        for (id, entry) in asked {
            let own = [part.flushed[id]?.first, part.backups[id]?.first, entry.dropFirst(2).first]
            var answered = entry
            answered[1] = Self.isProven(own.compactMap { $0 }, server: server(id)) ? 2 : 1
            // Kept as answered: every start looks at the queue again.
            list[id] = answered
        }
        part.backups = part.backups.filter { list[$0.key]?[1] == 1 }
        part.flushed = part.flushed.filter { list[$0.key]?[1] == 1 }
        guard part.isEmpty || lay(part, for: nobody) else { return }
        setOld(list)
    }

    /// Whose an old entry without a proof is.
    var nobody: AccountStamp {
        AccountStamp(service: .audiobookshelf, server: defaults.string(forKey: AppStorageKeys.absSignedInServer) ?? "", user: nil)
    }

    /// The moment of the place kept or sent of `id`, the later one.
    func lastMoment(of id: String) -> Double? {
        [ListeningStore.backup(id, in: defaults), ListeningStore.flushed(id, in: defaults)].compactMap { ProgressMark.timestamp($0) }.max()
    }

    /// Whether the server's place for the person signed in is one of this
    /// device's.
    static func isProven(_ own: [Double], server: Double?) -> Bool {
        guard let server, server.isFinite else { return false }
        return own.contains { $0.isFinite && abs($0 - server) <= tolerance }
    }

    /// The same for an answer that names every place of the person at the
    /// server signed in now. Answered entries ask nothing any more: the
    /// register of the books is a file, read here on the main actor.
    /// `chosen`: the title the person opened or plays now. It is theirs by
    /// that, also before anything new of it was written.
    func judgeOld(answer: [String: BookProgress], except chosen: () -> String? = { nil }) {
        // Not for one title asked about alone: somebody opens that one now.
        defer { layOldLastTitles(except: chosen) }
        guard old.values.contains(where: { $0.count >= 2 && $0[1] == 0 }),
              let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        judgeOld(where: Self.books(of: server)) { answer[$0]?.currentTime }
    }

    /// Before the person at `server` leaves it: places from before the first
    /// start here, of books `owner` knows to be of another server, wait for
    /// whoever signs in there, not for the one who leaves. A device that
    /// knew two servers kept the places of both in one stock.
    func layOldOfOtherServers(than server: String, owner: (String) -> String?) {
        guard let since, !ListeningStore.readFailed(in: defaults) else { return }
        // The register may still name an address the one who leaves went on from.
        let theirs = [server] + AddressMoves(defaults: defaults).left.map(\.server)
        // may be nil: no register knows the book, or it is of one of these
        func elsewhere(_ id: String, _ entry: [Double]) -> String? {
            guard entry.allSatisfy(\.isFinite), (ProgressMark.timestamp(entry) ?? 0) <= since else { return nil }
            return owner(id).flatMap { known in theirs.contains { Self.isSame($0, known) } ? nil : known }
        }
        let kept = ListeningStore.resting(where: { ItemNamespace.of($0) == nil }, in: defaults)
        var parts: [String: ListeningStore.Resting] = [:]
        for (id, entry) in kept.backups {
            if let other = elsewhere(id, entry) { parts[other, default: .init()].backups[id] = entry }
        }
        for (id, entry) in kept.flushed {
            if let other = elsewhere(id, entry) { parts[other, default: .init()].flushed[id] = entry }
        }
        for (other, part) in parts {
            // The count tells it from an entry that is nobody's for good.
            _ = lay(part, for: AccountStamp(service: .audiobookshelf, server: other, user: nil,
                                            change: AppStorageKeys.absAccountChanges(at: other, in: defaults)))
        }
    }
}
