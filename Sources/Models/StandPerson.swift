// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CryptoKit
import Foundation

/// Whose stand of an Audiobookshelf episode an entry is. Two people of one
/// server can share a Mär Sync account, and the pot has one entry per
/// episode; the fifth number of the entry names who heard it. The number is
/// made of the id the server gave the user, never of the server's address,
/// which differs at home and on the way.
nonisolated enum StandPerson {
    /// Posted on the main actor when another person is noted as the one
    /// signed in at Audiobookshelf, or the server named them only now.
    static let becameKnown = Notification.Name("StandPersonBecameKnown")

    /// Posted on the main actor when the server answered who is signed in,
    /// also that it names nobody: what waited for that goes out.
    static let answered = Notification.Name("StandPersonAnswered")

    /// What Audiobookshelf said about an episode in this run.
    enum ServerWord: Equatable, Sendable {
        case unanswered
        /// The moment of the place it holds; nil where it holds none.
        case holds(Double?)
    }

    /// The first 53 bits of the SHA-256 of the id, which a floating number
    /// holds to the unit; nil for no id. Android and desktop make the same.
    static func number(ofUser id: String?) -> Double? {
        let known = (id ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !known.isEmpty else { return nil }
        let bits = SHA256.hash(data: Data(known.utf8)).prefix(8).reduce(0 as UInt64) { $0 << 8 | UInt64($1) }
        return Double(bits >> 11)
    }

    /// The number an entry carries; nil where it names nobody.
    static func number(in entry: [Double]) -> Double? {
        entry.count > 4 && entry[4] > 0 ? entry[4] : nil
    }

    /// The number of the person signed in at Audiobookshelf now, for the
    /// entry of an episode; nil for every other title, whose entries name
    /// nobody, and while nobody can say who that is.
    static func now(for itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Double? {
        ItemNamespace.isABSPodcast(itemId) ? listener(of: itemId, in: defaults) : nil
    }

    /// The same number for every title of the server, a book as well as an
    /// episode: who hears it now, as the claim of the playing device names
    /// them.
    static func listener(of itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Double? {
        guard ItemNamespace.isAudiobookshelf(itemId) else { return nil }
        return number(ofUser: AccountStamp.now(.audiobookshelf, in: defaults)?.user)
    }

    /// The question who is signed in has no answer. An earlier moment stays:
    /// what was heard since then still names nobody.
    static func opens(in defaults: UserDefaults = AppStorageKeys.store, nowMs: Double = Date().timeIntervalSince1970 * 1000) {
        guard since(in: defaults) == nil else { return }
        defaults.set(nowMs, forKey: AppStorageKeys.absPersonOpenSince)
    }

    private static func since(in defaults: UserDefaults) -> Double? {
        defaults.object(forKey: AppStorageKeys.absPersonOpenSince) as? Double
    }

    /// Whether nobody can say who hears a title of the server now.
    static func isOpen(for itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        since(in: defaults) != nil && ItemNamespace.isAudiobookshelf(itemId)
            && AccountStamp.now(.audiobookshelf, in: defaults) != nil && listener(of: itemId, in: defaults) == nil
    }

    /// Whether a place waits on this device: heard here since the question
    /// is open. A device that got it would take it for its own person's.
    static func waits(_ entry: [Double], of itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        namesNobody(entry, of: itemId, in: defaults) && isOpen(for: itemId, in: defaults)
    }

    private static func namesNobody(_ entry: [Double], of itemId: String, in defaults: UserDefaults) -> Bool {
        guard ItemNamespace.isABSPodcast(itemId), number(in: entry) == nil, let since = since(in: defaults) else { return false }
        return (ProgressMark.timestamp(entry) ?? 0) >= since
    }

    /// The server answered: what was heard since the question opened is of
    /// the one signed in, and gets their number with its own moment. A server
    /// that names nobody leaves it without one, and so does a place of
    /// somebody nobody ever named (`isUnnamed`), which whoever is signed in
    /// uses. Asked once the places of somebody else left the stock.
    static func isAnswered(isUnnamed: (String) -> Bool, in defaults: UserDefaults = AppStorageKeys.store) {
        guard since(in: defaults) != nil else { return }
        for (id, entry) in ListeningStore.positions(in: defaults) where namesNobody(entry, of: id, in: defaults) && !isUnnamed(id) {
            guard let person = now(for: id, in: defaults) else { continue }
            let named = ProgressMark.entry(position: entry[0], duration: ProgressMark.markedDuration(entry) ?? 0, nowMs: entry[1],
                                           form: ProgressMark.markedForm(entry), person: person)
            ListeningStore.store(id, entry: named, epoch: nil, in: defaults)
        }
        defaults.removeObject(forKey: AppStorageKeys.absPersonOpenSince)
        NotificationCenter.default.post(name: answered, object: nil)
    }

    /// Whether a claim that names `person` is somebody else's: the number is
    /// not the one of the person signed in at Audiobookshelf, or the server
    /// has not said yet who that is. A device without a sign-in there has no
    /// second person: the claim counts as one that names nobody.
    static func isAnothers(_ person: Double?, in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard let person, let account = AccountStamp.now(.audiobookshelf, in: defaults) else { return false }
        return number(ofUser: account.user) != person
    }

    /// Whether this device takes a newer entry of the pot for `person`. One
    /// that names somebody is taken by that person alone. One that names
    /// nobody comes from a version before, and is taken once the server
    /// answered, unless it holds a later place of the person.
    static func takes(_ entry: [Double], of itemId: String, for person: Double?, word: ServerWord) -> Bool {
        guard ItemNamespace.isABSPodcast(itemId) else { return true }
        if let named = number(in: entry) { return named == person }
        guard case .holds(let atMs) = word else { return false }
        return (atMs ?? 0) <= (ProgressMark.timestamp(entry) ?? 0)
    }
}
