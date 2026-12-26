// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a settings page writes when it saves. Pure, so the decision has a
/// witness without the page.
nonisolated enum SourcePageWrite {
    /// The address a page stores: only one the person committed (signed in,
    /// tested), never what stands half typed in the field when a switch moves
    /// or the page closes. Nil: nothing is stored.
    static func addressToStore(field: String, committed: Bool) -> String? {
        guard committed else { return nil }
        let trimmed = typed(field)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The value of a switch a page writes on leaving: nil when the person
    /// did not change it on the page, so a value that came from the other
    /// device in the meantime stays.
    static func switchToWrite(readAtOpen: Bool, onPage: Bool) -> Bool? {
        onPage == readAtOpen ? nil : onPage
    }

    /// What a page shows after a load that may have changed the stored
    /// choice, and what it writes: a choice made on the page during the load
    /// wins and is written, otherwise the stored one is shown.
    static func afterLoad<Choice: Equatable>(before: Choice, onPage: Choice, stored: Choice) -> (page: Choice, write: Choice?) {
        onPage == before ? (stored, nil) : (onPage, onPage)
    }

    /// Whether leaving the page stores the fields: only for the stored
    /// address, user and password. Another address, user or password is a
    /// draft: leaving stores none of it, and the button signs in with what
    /// the form holds. An empty field keeps the stored value, so it is no
    /// draft either. A password is compared as typed, spaces and all. An
    /// API key is access like a password: a new one is a draft by the same
    /// rule.
    static func savesOnLeaving(addressField: String, userField: String, passwordField: String = "",
                               keyField: String = "",
                               storedAddress: String, storedUser: String, storedPassword: String = "",
                               storedKey: String = "") -> Bool {
        !isDraft(field: addressField, stored: storedAddress) && !isDraft(field: userField, stored: storedUser)
            && (passwordField.isEmpty || passwordField == storedPassword)
            && (keyField.isEmpty || keyField == storedKey)
    }

    /// What a typed address or user says, spaces and line breaks aside: the
    /// one reading of a field on a source page, for the draft and for what
    /// is stored, so a pasted line break neither hides a draft nor lands in
    /// the stored address.
    static func typed(_ field: String) -> String {
        field.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A field holds a draft when it is filled and says other than the
    /// stored value, spaces aside.
    static func isDraft(field: String, stored: String) -> Bool {
        let said = typed(field)
        return !said.isEmpty && said != typed(stored)
    }

    /// The button stores and signs in while a draft stands; otherwise it
    /// only asks the server with what is stored.
    static func buttonTitle(draft: Bool) -> String {
        draft ? "Sign In" : "Test connection"
    }
}

/// The address and user a person typed on a source page and did not sign in
/// with yet.
nonisolated enum SourceDraft {
    struct Draft: Equatable, Sendable {
        var address: String
        var user: String
    }

    /// Its own key beside the stored address: the stored account stays as
    /// it is until the person signs in. Never a password.
    static func key(service: String) -> String { "sourceDraft.\(service)" }

    static func save(_ draft: Draft, service: String, defaults: UserDefaults = AppStorageKeys.store) {
        defaults.set([withoutAccess(draft.address), draft.user], forKey: key(service: service))
    }

    /// The address without the user and password that may stand before its
    /// host, with a scheme or without one: a draft lies in the settings,
    /// where no access may.
    private static func withoutAccess(_ address: String) -> String {
        // Only letters before it make it a scheme; further back it belongs to a path.
        let scheme = address.range(of: "://").flatMap { address[..<$0.lowerBound].allSatisfy(\.isLetter) ? $0.upperBound : nil }
        let start = scheme ?? address.startIndex
        let end = address[start...].firstIndex { "/?#".contains($0) } ?? address.endIndex
        var at = address[start..<end].lastIndex(of: "@")
        let host = address[(at.map(address.index(after:)) ?? start)..<end]
        if endsInsideAPassword(host), let later = endOfPassword(in: address, from: end) { at = later }
        guard let at else { return address }
        return String(address[..<start] + address[address.index(after: at)...])
    }

    /// Whether what looks like host and port is a user and the begin of a
    /// password with a slash, a question mark or a hash in it: a port is
    /// digits only.
    private static func endsInsideAPassword(_ host: Substring) -> Bool {
        let name = host.hasPrefix("[") ? host.drop { $0 != "]" } : host
        guard let colon = name.firstIndex(of: ":") else { return false }
        let port = name[name.index(after: colon)...]
        return port.isEmpty || !port.allSatisfy { ("0"..."9").contains($0) }
    }

    /// The first `@` after a slash, question mark or hash that can end a
    /// password: one right behind a slash begins a part of a path. An
    /// address half typed keeps its host this way.
    private static func endOfPassword(in address: String, from end: String.Index) -> String.Index? {
        address[end...].indices.first { $0 > end && address[$0] == "@" && address[address.index(before: $0)] != "/" }
    }

    /// The draft without an access: one that an older build stored with it is
    /// cleaned where it lies.
    static func load(service: String, defaults: UserDefaults = AppStorageKeys.store) -> Draft? {
        guard let pair = AppStorageKeys.stringArray(key(service: service), defaults: defaults), pair.count == 2 else { return nil }
        let draft = Draft(address: withoutAccess(pair[0]), user: pair[1])
        if draft.address != pair[0] { save(draft, service: service, defaults: defaults) }
        return draft
    }

    /// Gone once the address is stored, or once the fields say the stored
    /// account again.
    static func clear(service: String, defaults: UserDefaults = AppStorageKeys.store) {
        defaults.removeObject(forKey: key(service: service))
    }
}

/// Whether the answer to a question still belongs to what is asked now:
/// after an `await`, the address, region or choice it was asked for may have
/// changed. Pure.
nonisolated enum AskedStill {
    static func current(asked: String, now: String) -> Bool {
        asked == now
    }
}

/// The question a page waits for, so its line belongs to that question and
/// not to a switch the last answer clears. Pure.
nonisolated struct RunningQuestion {
    private var asked: String?

    mutating func begins(_ question: String) { asked = question }

    /// The wait for `question` is over, whatever came of it. An overtaken one
    /// ends nothing: the line of the newer question stays.
    mutating func ends(_ question: String) {
        if asked == question { asked = nil }
    }

    /// Whether the line stands: only while the page waits for the question
    /// it asks now. `now` is nil while it asks nothing.
    func shows(now: String?) -> Bool { now != nil && asked == now }
}

/// The library a page keeps after the server listed its libraries. Pure.
nonisolated enum LibraryChoice {
    /// The choice a page stores: a stored one stays, also when the list
    /// lacks it, since a library missing for a while (rights, a server
    /// being rebuilt) is no wish to choose another; only no choice takes
    /// the first.
    static func kept(selected: String, answer: [String]) -> String {
        selected.isEmpty ? (answer.first ?? selected) : selected
    }

    /// The library a page shows: the stored one when the list has it, else
    /// the first, as the load takes it (`LibraryViewModel.resolveAndLoad`).
    static func shown(selected: String, answer: [String]) -> String {
        answer.contains(selected) ? selected : (answer.first ?? selected)
    }

    /// Whether books kept on the device may stand for the chosen library:
    /// its own, those of the library the load took in its place
    /// (`inPlace`: the chosen one, then the one taken), and those that do
    /// not say whose they are.
    static func shows(booksOf library: String?, selected: String?, inPlace: [String]) -> Bool {
        guard let library, let selected, !selected.isEmpty else { return true }
        return library == selected || inPlace == [selected, library]
    }
}

nonisolated extension PodcastAutoDownloadRules {
    /// The episodes the automation still owns after a sweep: `present` is
    /// what the disk holds now. Before the disk was read (`scanned` false)
    /// nothing is known to be gone, and an episode whose download just
    /// `begun` has no file yet and still is the automation's.
    static func stillOwned(owned: Set<String>, present: Set<String>, scanned: Bool,
                           begun: Set<String>) -> Set<String> {
        guard scanned else { return owned }
        return owned.intersection(present.union(begun))
    }
}
