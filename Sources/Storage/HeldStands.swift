// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The positions of the titles of people who left their server
/// (Audiobookshelf, Subsonic, Jellyfin).
/// A position in the stock (`ListeningStore`) names no account, so where a
/// sign-in may have brought another person, those of the one before leave
/// the stock and lie here with the stamp of their account (`AccountStamp`),
/// on the device. Out of the stock they begin no book, go to no server and
/// show nowhere. They return once that person is signed in there again; a
/// person nobody can tell keeps them here. The stands that waited to be
/// sent for a person who left lie beside them. Signing out alone moves
/// nothing: until somebody else signs in, a downloaded book goes on at the
/// place of the last person.
nonisolated struct HeldStands {
    /// What one account left.
    struct Entry: Codable, Equatable, Sendable {
        var account: AccountStamp
        /// The title that played on through the sign-in: what the player
        /// wrote of it since is this account's too.
        var playing: String?
        var stands: ListeningStore.Resting
        /// The stands that waited to be sent for it (`SyncQueue`): the queue
        /// holds one per title, and the next person needs that place.
        var waiting: [String: SyncQueue.PendingUpdate] = [:]
        /// The title that waited for it there, and the one it heard last
        /// (`takeLastTitles`).
        var waitingTitle: String?
        var heardLast: String?
        /// The moment (ms) this account left while the table did not read:
        /// what it holds up to then is still to be taken (`takeOwed`).
        var owedUntil: Double?
        var holdsNothing: Bool {
            playing == nil && stands.isEmpty && waiting.isEmpty && waitingTitle == nil && heardLast == nil && owedUntil == nil
        }

        /// What `other` holds of the same person joins this; per title the
        /// later one stays. The last titles carry no moment: those here stay.
        mutating func join(_ other: Entry) {
            stands.add(other.stands)
            waiting.merge(other.waiting) { ($1.queuedAt ?? 0) > ($0.queuedAt ?? 0) ? $1 : $0 }
            playing = playing ?? other.playing
            waitingTitle = waitingTitle ?? other.waitingTitle
            heardLast = heardLast ?? other.heardLast
            if let until = other.owedUntil { owedUntil = max(owedUntil ?? 0, until) }
        }
    }

    let defaults: UserDefaults

    var entries: [Entry] {
        CorruptStore.load([Entry].self, defaultsKey: AppStorageKeys.heldStands, defaults: defaults, label: "held positions").value ?? []
    }

    /// Whether they lie here now: only then may they leave the stock.
    func save(_ entries: [Entry]) -> Bool {
        CorruptStore.setAsideUnreadable([Entry].self, defaultsKey: AppStorageKeys.heldStands, defaults: defaults, label: "held positions")
        do {
            let data = try JSONEncoder().encode(entries)
            AppStorageKeys.set(entries.isEmpty ? nil : data, for: AppStorageKeys.heldStands, in: defaults)
            return true
        } catch {
            Logger.library.error("STAND held positions NOT written: they do not encode")
            return false
        }
    }

    static func isSame(_ one: String, _ other: String) -> Bool { !ServerAddressSwitch.isSwitch(from: one, to: other) }

    /// Whether a title is a book or an episode of `server`, which no other
    /// server is known to hold. An episode's place lies in the pot of the
    /// devices too: the one held here does not come back from there
    /// (`withoutHeld`), a later one does.
    static func books(of server: String) -> (String) -> Bool {
        let owner = ownerOfBooks()
        return { id in ItemNamespace.isAudiobookshelf(id) && (owner(id).map { isSame($0, server) } ?? true) }
    }

    /// The server each book is known to be of, by a register read once.
    static func ownerOfBooks() -> (String) -> String? {
        // may be nil: without the register no owner is known, and the id alone decides
        let owners = ItemOwnerShelf.app?.read().value
        return { owners?.owner(of: $0) }
    }

    /// The titles whose places in the stock are of `account`, or those
    /// `among` names. What the stock holds of a service is of the person
    /// signed in there: at every change of server or person it leaves. Only
    /// Subsonic keeps rows of several servers in it, each under its stamp.
    func titles(of account: AccountStamp, among: ((String) -> Bool)? = nil) -> (String) -> Bool {
        let ofTheService: (String) -> Bool = switch account.service {
        case .subsonic: ItemNamespace.isSubsonic
        case .jellyfin: ItemNamespace.isJellyfin
        case .audiobookshelf, .gpodder: ItemNamespace.isAudiobookshelf
        }
        let owns = among ?? ofTheService
        return { owns($0) && !MusicServerStampBook.isElsewhere($0, kind: .stand, than: account.server, in: defaults) }
    }

    /// The table does not read, so what it holds of `account` cannot leave
    /// now. The mark stays on the device, and the read that succeeds takes
    /// it before anything else.
    private func owe(_ account: AccountStamp, until: Double) {
        var list = entries
        let index = Self.place(of: account, in: &list)
        list[index].owedUntil = until
        _ = save(list)
        Logger.library.error("STAND positions of the account before not all held: the table did not read, they follow")
        // Takes them, and gives them back where their user is here again.
        ListeningStore.onceRead(in: defaults) { defaults in
            let places = HeldStands(defaults: defaults)
            places.settleLastTitles()
            places.settle()
        }
    }

    /// Takes what is owed, once the table reads.
    func takeOwed() {
        let owed = entries.filter { $0.owedUntil != nil }
        guard !owed.isEmpty, !ListeningStore.readFailed(in: defaults) else { return }
        // As at every change: an old place nobody proved is nobody's.
        for entry in owed { judgeOld(where: titles(of: entry.account)) { _ in nil } }
        var (list, taken) = (entries, ListeningStore.Resting())
        // Who left first has the older places.
        for index in list.indices.filter({ list[$0].owedUntil != nil }).sorted(by: { (list[$0].owedUntil ?? 0) < (list[$1].owedUntil ?? 0) }) {
            let (account, until) = (list[index].account, list[index].owedUntil ?? 0)
            // What another one left playing is that one's (`settle`). Which
            // title plays on is not asked here, so none is forgotten.
            let elsewhere = Set(list.filter { $0.account != account }.compactMap(\.playing))
            func isOwed(_ id: String, _ entry: [Double]) -> Bool {
                entry.allSatisfy(\.isFinite) && (ProgressMark.timestamp(entry) ?? 0) <= until && !elsewhere.contains(id)
                    && taken.backups[id] == nil && taken.flushed[id] == nil
            }
            var own = stock(where: titles(of: account))
            own.backups = own.backups.filter { isOwed($0.key, $0.value) }
            own.flushed = own.flushed.filter { isOwed($0.key, $0.value) }
            list[index].stands.add(own)
            taken.add(own)
        }
        guard save(list) else { return }
        ListeningStore.takeAway(taken, in: defaults)
        // The mark goes last: an end of the app in between takes them again.
        for index in list.indices { list[index].owedUntil = nil }
        _ = save(list.filter { !$0.holdsNothing })
        Logger.library.notice("STAND \(taken.backups.count) owed positions held for the account before")
    }

    /// `places` of the pot of the devices without those held here for
    /// somebody who is not known to be signed in: as old as the held one or
    /// older, the pot still has them.
    func withoutHeld(_ places: [String: [Double]]) -> [String: [Double]] {
        guard !places.isEmpty else { return places }
        let others = entries.filter { !$0.stands.backups.isEmpty && $0.account.verdict(in: defaults) != .same }
        guard !others.isEmpty else { return places }
        return places.filter { id, entry in
            !others.contains { held in
                ProgressMark.timestamp(held.stands.backups[id]).map { (ProgressMark.timestamp(entry) ?? 0) <= $0 } ?? false
            }
        }
    }

    /// The positions of the titles of `account` (`titles(of:among:)`) leave
    /// the stock and wait here for it. `playing` is the title that plays on.
    func take(from account: AccountStamp, playing: String?, owns: ((String) -> Bool)? = nil) {
        if ListeningStore.readFailed(in: defaults), !ListeningStore.readAgainAfterFailure(in: defaults) {
            owe(account, until: Date().timeIntervalSince1970 * 1000)
        }
        let owns = titles(of: account, among: owns)
        // First, for it writes the entries too: an old place nobody proved
        // is not theirs to come back to.
        judgeOld(where: owns) { _ in nil }
        let before = entries
        var (list, taken) = (before, ListeningStore.Resting())
        // The title an earlier account left playing is still that one's.
        for index in list.indices where list[index].account.service == account.service && Self.isSame(list[index].account.server, account.server) {
            taken.add(followPlaying(of: &list[index], playsNow: playing))
        }
        let followed = Set(taken.backups.keys).union(taken.flushed.keys)
        func isTheirs(_ id: String, _ entry: [Double]) -> Bool {
            !followed.contains(id) && entry.allSatisfy(\.isFinite)
        }
        var own = stock { owns($0) }
        own.backups = own.backups.filter { isTheirs($0.key, $0.value) }
        own.flushed = own.flushed.filter { isTheirs($0.key, $0.value) }
        // may be nil: no title plays on, or an earlier account has it
        let playsOn = playing.flatMap { id in owns(id) && !list.contains { $0.playing == id } ? id : nil }
        if !own.isEmpty || playsOn != nil {
            let index = Self.place(of: account, in: &list)
            list[index].stands.add(own)
            list[index].playing = playsOn ?? list[index].playing
        }
        taken.add(own)
        // Lying here already they still leave the stock: the app may have
        // ended between the two.
        guard list == before || save(list), !taken.isEmpty else { return }
        ListeningStore.takeAway(taken, in: defaults)
        Logger.library.notice("STAND \(taken.backups.count) positions held for the account before")
    }

    /// The entry of `account`, laid down where it has none. One person has
    /// one entry; of those nobody can name, one sign-in has one.
    static func place(of account: AccountStamp, in list: inout [Entry]) -> Int {
        if let index = index(of: account, in: list) { return index }
        list.append(Entry(account: account, playing: nil, stands: .init()))
        return list.count - 1
    }

    private static func index(of account: AccountStamp, in list: [Entry]) -> Int? {
        list.firstIndex {
            $0.account == account || (account.user != nil && $0.account.service == account.service
                && $0.account.user == account.user && isSame($0.account.server, account.server))
        }
    }

    // MARK: The same user under a new address

    /// What lies here for the user signed in now under an address they left
    /// lies here under the one of now (`AddressMoves`).
    private func followMoves() {
        let moves = AddressMoves(defaults: defaults)
        var (list, following): ([Entry], [Entry]) = ([], [])
        for var entry in entries {
            guard let now = moves.next(entry.account) else {
                list.append(entry)
                continue
            }
            entry.account = now
            // What the address before took was not taken by this one, which
            // may be another server: left as sent, a younger place there
            // would count as this device's own. Where nothing else is kept
            // it stays as a place of this device, as old as it is: without a
            // network the book goes on there.
            entry.stands.backups.merge(entry.stands.flushed) { kept, _ in kept }
            entry.stands.flushed = [:]
            for id in entry.waiting.keys {
                entry.waiting[id]?.account = now
                entry.waiting[id]?.server = now.server
            }
            following.append(entry)
        }
        guard !following.isEmpty else { return }
        for entry in following {
            if let index = Self.index(of: entry.account, in: list) { list[index].join(entry) } else { list.append(entry) }
        }
        _ = save(list)
    }

    /// A part of the stock leaves it and waits here for `account`; false
    /// when it could not be laid down, and then it stays there.
    func lay(_ part: ListeningStore.Resting, for account: AccountStamp) -> Bool {
        var list = entries
        let index = Self.place(of: account, in: &list)
        list[index].stands.add(part)
        guard save(list) else { return false }
        ListeningStore.takeAway(part, in: defaults)
        Logger.library.notice("STAND \(part.backups.count) positions laid away for the person before")
        return true
    }

    /// The places in episodes of `account`, the part of its titles that
    /// rests with the account of the sync, wait here for it.
    func layTravelling(for account: AccountStamp) -> Bool {
        let owns = titles(of: account)
        let part = stock { owns($0) && PodcastCloudSync.potCarries($0) }
        return part.isEmpty || lay(part, for: account)
    }

    /// Stands that waited to be sent for accounts that left lie here, each
    /// with its account; per title the later one. False when they could not
    /// be laid down: then they may not leave the queue.
    func keep(_ waiting: [(itemId: String, update: SyncQueue.PendingUpdate, account: AccountStamp)]) -> Bool {
        guard !waiting.isEmpty else { return true }
        var list = entries
        for (itemId, before, account) in waiting {
            // Under its own name from here on, also one that had none.
            var update = before
            update.account = account
            let index = Self.place(of: account, in: &list)
            if let before = list[index].waiting[itemId], (before.queuedAt ?? 0) > (update.queuedAt ?? 0) { continue }
            list[index].waiting[itemId] = update
        }
        return save(list)
    }

    /// The waiting stands of the account signed in now.
    func returning() -> [Entry] {
        followMoves()
        return entries.filter { !$0.waiting.isEmpty && $0.account.isCurrent(in: defaults) }
    }

    /// The stands of `back` are in the queue again. Another user may have
    /// signed in since they were read, so only these leave.
    func returned(_ back: [Entry]) {
        var list = entries
        for entry in back {
            guard let index = list.firstIndex(where: { $0.account == entry.account }) else { continue }
            for (itemId, update) in entry.waiting where list[index].waiting[itemId] == update { list[index].waiting[itemId] = nil }
        }
        _ = save(list.filter { !$0.holdsNothing })
    }

    /// Those of the account signed in now go back into the stock; the newer
    /// of two stays. What played on for another one follows them first.
    func settle() {
        takeOwed()
        followMoves()
        let before = entries
        // Given back while the table does not read they would be in memory
        // only, and an end of the app would lose them.
        guard !before.isEmpty, !ListeningStore.readFailed(in: defaults) else { return }
        var (kept, taken, back): ([Entry], ListeningStore.Resting, ListeningStore.Resting) = ([], .init(), .init())
        var unnamed = ListeningStore.Resting()
        for var entry in before {
            let verdict = entry.account.verdict(in: defaults)
            let isUnnamed = verdict != .same && LeftAccounts(defaults: defaults).usesPlaces(of: entry.account)
            if isUnnamed { unnamed.add(entry.stands) }
            switch isUnnamed ? .same : verdict {
            case .same:
                // Under the same id another Subsonic server's title has its
                // place there: this one waits until that is gone. The whole
                // stock is asked, for a single title's is not shown here.
                let own = entry.stands
                let others = stock { id in
                    (own.backups[id] != nil || own.flushed[id] != nil) && MusicServerStampBook.isElsewhere(id, kind: .stand, in: defaults)
                }
                let elsewhere = { (id: String) in others.backups[id] != nil || others.flushed[id] != nil }
                back.add(entry.stands.filter { !elsewhere($0) })
                // What waits to be sent the queue takes itself (`returning`).
                (entry.stands, entry.playing) = (entry.stands.filter(elsewhere), nil)
                if entry.holdsNothing { continue }
            case .another:
                taken.add(followPlaying(of: &entry, playsNow: nil))
            case .unknown:
                break
            }
            kept.append(entry)
        }
        // Noted before they are back, or an end of the app in between would
        // let them go out.
        noteUnnamed(unnamed)
        // Back before they leave here: an end of the app in between leaves
        // them in both places, and the newer one counts.
        ListeningStore.giveBack(back, in: defaults)
        MusicServerStampBook.stamp(Array(Set(back.backups.keys).union(back.flushed.keys)), kind: .stand, in: defaults)
        guard kept != before, save(kept) else { return }
        ListeningStore.takeAway(taken, in: defaults)
    }

    /// By title, the moments of the places a person nobody ever named left
    /// here, which whoever is signed in uses (`LeftAccounts.usesPlaces`). A
    /// place keeps its moment until its title is heard on, so the moment
    /// tells it from the listener's own.
    private var unnamedStands: [String: [Double]] {
        defaults.dictionary(forKey: AppStorageKeys.unnamedStands) as? [String: [Double]] ?? [:]
    }

    private func noteUnnamed(_ stands: ListeningStore.Resting) {
        guard !stands.backups.isEmpty || !stands.flushed.isEmpty else { return }
        var list = unnamedStands
        for (id, entry) in Array(stands.backups) + Array(stands.flushed) {
            // may be nil: a place without a moment, which begins no title
            guard let atMs = ProgressMark.timestamp(entry), list[id]?.contains(atMs) != true else { continue }
            list[id, default: []].append(atMs)
        }
        CorruptStore.setAsideUnlessTable(of: [Double].self, defaultsKey: AppStorageKeys.unnamedStands, defaults: defaults, label: "positions of nobody known")
        AppStorageKeys.set(list, for: AppStorageKeys.unnamedStands, in: defaults)
    }

    /// Whether the place this device holds of `id` is of a person nobody ever
    /// named: it begins the title, and goes out only once somebody heard on.
    func isUnnamed(_ id: String) -> Bool {
        guard let moments = unnamedStands[id], let held = ListeningStore.mark(id, in: defaults) else { return false }
        return moments.contains(held.updatedAtMs)
    }

    /// What the player wrote of the title `entry` left playing joins it.
    /// Answers what leaves the stock.
    private func followPlaying(of entry: inout Entry, playsNow: String?) -> ListeningStore.Resting {
        guard let id = entry.playing else { return .init() }
        var since = stock { $0 == id }
        since.backups = since.backups.filter { $0.value.allSatisfy(\.isFinite) }
        since.flushed = since.flushed.filter { $0.value.allSatisfy(\.isFinite) }
        entry.stands.add(since)
        if id != playsNow { entry.playing = nil }
        return since
    }

    /// The part of the stock `owns` names. Rows that do not read stay where
    /// they are: they begin no book.
    private func stock(where owns: (String) -> Bool) -> ListeningStore.Resting {
        var part = ListeningStore.resting(where: owns, in: defaults)
        (part.rawRows, part.rawFlushed) = ([], [])
        return part
    }
}

nonisolated extension ListeningStore.Resting {
    var isEmpty: Bool { backups.isEmpty && flushed.isEmpty }

    /// The entries of the titles `isIncluded` names.
    func filter(_ isIncluded: (String) -> Bool) -> ListeningStore.Resting {
        .init(backups: backups.filter { isIncluded($0.key) }, flushed: flushed.filter { isIncluded($0.key) })
    }

    /// The entries of `other` beside these, per title the newer one.
    mutating func add(_ other: ListeningStore.Resting) {
        backups.merge(other.backups) { ListeningStore.newer($1, $0) }
        flushed.merge(other.flushed) { ListeningStore.newer($1, $0) }
    }
}
