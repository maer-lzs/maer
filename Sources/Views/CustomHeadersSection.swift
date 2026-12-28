// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The headers a guard in front of a server asks for (Cloudflare Access,
/// Authelia, Authentik), entered under the server's credentials in every
/// server sheet: one row per header with its name and its value (always
/// hidden), "Add Header", swipe to delete. The rows are kept for the address
/// in the sheet's field when a row is committed, deleted, or the sheet
/// closes (`CustomHeadersDraft`). The headers a server has stay with it
/// while an address is typed; a sign-in there carries the rows on the
/// screen (`trying`), and they move only once it worked, unless that names a
/// server with headers of its own, whose headers the section then shows. A
/// row the rule refuses says why and is not kept; the header it had stays,
/// as with an emptied field, until the row is taken away.
struct CustomHeadersSection: View {
    /// The sheet's address field, as typed.
    let address: String
    /// The address this sheet's server is saved under now; empty while none
    /// is set up, also after a sign-out that leaves the address in the form.
    let saved: () -> String
    var idPrefix: String
    /// The rows, held by the sheet: its button signs in with them.
    @Binding var draft: CustomHeadersDraft

    struct Row: Identifiable, Equatable {
        let id = UUID()
        var name = ""
        var value = ""
        /// The header its server has for this row. While a field is empty or
        /// refused it stays: only taking the row away deletes it.
        fileprivate(set) var kept: ServerHeaderRule.Header?
    }

    var body: some View {
        Section {
            if draft.unreadable {
                Text("The headers can be read once this device is unlocked.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if draft.notKept {
                Text("The headers could not be saved. They are saved again when you change them or close this page.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(idPrefix)-headers-not-kept")
            }
            ForEach($draft.rows) { $row in
                VStack(alignment: .leading, spacing: 4) {
                    // Wraps instead of cutting a long name at large text sizes.
                    TextField("Header Name", text: $row.name, axis: .vertical)
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { keep() }
                        .accessibilityIdentifier("\(idPrefix)-header-name")
                    SecureField("Value", text: $row.value)
                        .onSubmit { keep() }
                        .accessibilityIdentifier("\(idPrefix)-header-value")
                    if let sentence = Self.sentence(for: row) {
                        Text(sentence)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .onDelete { offsets in
                draft.rows.remove(atOffsets: offsets)
                keep()
            }
            if !draft.unreadable {
                Button {
                    draft.rows.append(Row())
                } label: {
                    Label("Add Header", systemImage: "plus")
                }
                .accessibilityIdentifier("\(idPrefix)-header-add")
            }
        } header: {
            // On the header, one view: on the section they would run once for
            // each of its rows.
            Text("Custom Headers")
                .onAppear { draft.open(typed: address, saved: saved()) }
                .onChange(of: ServerHeaderRule.base(typed: address)) { _, _ in draft.addressTyped(address) }
        } footer: {
            Text("Headers a guard in front of the server asks for, such as Cloudflare Access. They go only to this server.")
        }
        // On every row on purpose: when the sheet closes, only the rows on
        // the screen hear it, whichever they are. Kept again, nothing changes.
        .onDisappear { keep() }
    }

    private func keep() { draft.keep(typed: address, saved: saved()) }

    /// The sentence under a row the rule refuses; none while the row is
    /// still empty in one of its fields.
    static func sentence(for row: Row) -> String? {
        let header = ServerHeaderRule.cleaned(name: row.name, value: row.value)
        guard !header.name.isEmpty, !header.value.isEmpty else { return nil }
        switch ServerHeaderRule.refusal(of: header) {
        case .reservedName: return String(localized: "The app sets this header itself.")
        case .notAToken: return String(localized: "A header name has only letters, digits and signs such as -, no spaces and no colon.")
        case .unsafeValue: return String(localized: "A header value cannot contain a line break.")
        case nil: return nil
        }
    }
}

/// The rows of one sheet and the server each belongs to.
///
/// Typing an address only reads: the rows show what the typed server has.
/// Rows the person entered are kept for the address in the field. The
/// headers a server already had leave it only for an address a sign-in
/// worked at, never for one on the way there or one only saved.
struct CustomHeadersDraft {
    typealias Row = CustomHeadersSection.Row

    var rows: [Row] = []
    /// The keychain could not be read: nothing is shown and nothing kept.
    private(set) var unreadable = false
    /// The last keeping did not land: the rows shown are not saved.
    private(set) var notKept = false

    /// The server the sheet is set up with; its headers follow its address.
    private var savedFor: URL?
    /// The server the rows were read for or last kept under, and what it had.
    private var shownFor: URL?
    private var shown: [ServerHeaderRule.Header] = []
    /// A server not set up, without headers before, that this sheet laid the
    /// person's rows down for: a corrected address takes them along.
    private var laidFor: URL?
    /// The last press of the sheet's button; it knows how it ended.
    private var lastTry: ServerHeaders.Attempt?
    private var opened = false

    /// The section appears: with the sheet, and again whenever it scrolls
    /// back or a page above it closes. Only the first time reads the rows
    /// anew. Later, what the person entered stays, and so does the server
    /// whose headers are still to move; rows nobody changed show what their
    /// server has by now.
    mutating func open(typed address: String, saved: String) {
        if let now = ServerHeaderRule.base(typed: saved) { savedFor = savedFor ?? now } else { leaveTheServer() }
        guard opened else {
            opened = true
            guard let base = ServerHeaderRule.base(typed: address) else { return }
            return read(base)
        }
        // Rows laid down here stay on the screen after a refused sign-in took
        // them from the host.
        if !unreadable, let shownFor, !Self.same(laidFor, shownFor), rows.map(Self.header) == shown,
           let now = ServerHeaders.stored(for: shownFor), now != shown {
            show(now, of: shownFor)
        }
        addressTyped(address)
    }

    /// The person signed out: the next sign-in is a new one, also at
    /// another address, and the headers stay with the server they are for.
    /// `address` is what the field holds after it.
    mutating func signedOut(typed address: String) {
        leaveTheServer()
        guard opened, !unreadable else { return }
        let base = ServerHeaderRule.base(typed: address)
        if Self.same(base, shownFor) { return }
        if let base { return read(base) }
        shownFor = nil
        shown = []
        rows = []
    }

    /// No server is set up any more: none has headers to move.
    private mutating func leaveTheServer() {
        let setUpHere = lastTry.flatMap { $0.worked ? $0.base : nil }
        if Self.same(laidFor, savedFor) || Self.same(laidFor, setUpHere) { laidFor = nil }
        savedFor = nil
        lastTry = nil
    }

    /// The field names another address: its server's headers show, unless
    /// the person has entered rows, which stay. An address without headers
    /// shows those that would move to it, never those of an address that
    /// was only passed on the way.
    mutating func addressTyped(_ address: String) {
        guard !touched, let base = ServerHeaderRule.base(typed: address), unreadable || !Self.same(base, shownFor) else { return }
        guard let stored = ServerHeaders.stored(for: base) else {
            unreadable = true
            return
        }
        unreadable = false
        if !stored.isEmpty { return show(stored, of: base) }
        if let laidFor, Self.same(laidFor, shownFor) { return }
        if let savedFor, let own = ServerHeaders.stored(for: savedFor), !own.isEmpty { return show(own, of: savedFor) }
        show([], of: base)
    }

    /// Runs the button of a sign-in at the address in the field: its
    /// requests, and only they, carry the rows on the screen that are for
    /// that address. The
    /// sign-in ends the attempt (`ServerHeaders.finishAttempt`). A server
    /// with headers of its own keeps them: they are the rows from here on,
    /// also where others were entered.
    ///
    /// The button always runs in a task. A tap arrives outside of one, and
    /// on iOS 18 the app ends when an object of the main actor is freed
    /// while a task-local value is bound there.
    mutating func trying(at address: String, _ button: @escaping @MainActor () -> Void) {
        // Set up by the press before: what was laid for it is its own.
        if let lastTry, lastTry.worked {
            savedFor = lastTry.base
            if Self.same(laidFor, savedFor) { laidFor = nil }
        }
        if opened, !unreadable, let base = ServerHeaderRule.base(typed: address), !Self.same(base, shownFor),
           let own = ServerHeaders.stored(for: base), !own.isEmpty {
            show(own, of: base)
        }
        // may be nil: the section was not shown, or the keychain does not read
        let attempt = attempt(typed: address)
        lastTry = attempt
        let run: @MainActor () -> Void = { ServerHeaders.$attempt.withValue(attempt, operation: button) }
        if withUnsafeCurrentTask(body: { $0 != nil }) { run() } else { Task { run() } }
    }

    /// The complete rows for the address in the field; nil
    /// while the section was not shown or the keychain cannot be read, and
    /// then the kept headers go as with any request.
    func attempt(typed address: String) -> ServerHeaders.Attempt? {
        guard opened, !unreadable, let base = ServerHeaderRule.base(typed: address) else { return nil }
        let moves = Self.same(shownFor, savedFor) && !Self.same(savedFor, base)
        // Rows of a server that is neither this one nor on its way here
        // are not for this one; what the person entered beside them is.
        let isForeign = shownFor != nil && !moves && !Self.same(shownFor, base) && !Self.same(shownFor, laidFor)
        let carried = isForeign ? headers.filter { !shown.contains($0) } : headers
        return ServerHeaders.Attempt(base: base, headers: carried, from: moves ? savedFor : nil, laidBefore: Self.same(laidFor, base))
    }

    /// Keeps the complete rows the rule takes under the sheet's address. An
    /// address that names a server with headers of its own takes nothing:
    /// the rows become that server's, and its headers stay as they are. A
    /// keeping the keychain does not take says so under the rows, and the
    /// next one tries it again.
    mutating func keep(typed address: String, saved: String) {
        guard !unreadable else { return }
        if let now = ServerHeaderRule.base(typed: saved) {
            // Set up now: what was laid for it is its own.
            if Self.same(now, laidFor) { laidFor = nil }
            // Subsonic, Jellyfin and gpodder save the address before they
            // ask: the headers go there only once a sign-in worked.
            if savedFor == nil || Self.same(now, lastTry.flatMap { $0.worked ? $0.base : nil }) {
                guard follow(from: savedFor, to: now) else { return }
                savedFor = now
            }
        }
        guard let base = ServerHeaderRule.base(typed: address) else { return }
        if let laid = laidFor, Self.same(laid, shownFor), !Self.same(laid, base) {
            guard follow(from: laid, to: base) else { return }
            laidFor = Self.same(shownFor, base) ? base : nil
        }
        guard touched else {
            notKept = false
            return
        }
        let entered = headers
        // Only a row still open (half filled, refused) differs.
        guard entered != shown else { return }
        guard Self.same(base, shownFor) else {
            // The sheet's own server on its way to another address: its rows
            // stay together on the screen, and go there with the sign-in.
            if Self.same(shownFor, savedFor) { return }
            return keepElsewhere(entered, for: base)
        }
        lay(entered, for: base)
    }

    /// Rows changed while the field names another server than the one they
    /// were read for: that server keeps what it had, and the typed one gets
    /// what the person entered. Rows only taken away leave their server.
    private mutating func keepElsewhere(_ entered: [ServerHeaderRule.Header], for base: URL) {
        let new = entered.filter { !shown.contains($0) }
        if new.isEmpty {
            guard let shownFor else { return }
            lay(entered, for: shownFor)
            return
        }
        guard let target = ServerHeaders.stored(for: base) else {
            notKept = true
            return
        }
        guard target.isEmpty else { return read(base) }
        guard lay(new, for: base) else { return }
        rows = new.map(Self.row)
    }

    @discardableResult
    private mutating func lay(_ headers: [ServerHeaderRule.Header], for base: URL) -> Bool {
        guard ServerHeaders.set(headers, for: base) else {
            notKept = true
            return false
        }
        notKept = false
        if !Self.same(base, savedFor), shownFor == nil || shown.isEmpty || !Self.same(base, shownFor) { laidFor = base }
        shownFor = base
        shown = headers
        for index in rows.indices { rows[index].kept = Self.taken(rows[index]) ?? rows[index].kept }
        return true
    }

    /// Moves the headers of `before` to `base`; false when the keeping ends
    /// here, because the keychain did not take it or the rows are now those
    /// of a server with headers of its own.
    private mutating func follow(from before: URL?, to base: URL) -> Bool {
        guard let before, !Self.same(before, base) else { return true }
        switch ServerHeaders.move(from: before, to: base) {
        case .targetHasOwn:
            if Self.same(before, laidFor) { laidFor = nil } else { savedFor = base }
            // Rows entered for the target are its own already.
            if Self.same(shownFor, base) { return true }
            read(base)
            return false
        case .notTaken:
            notKept = true
            return false
        case .moved, .nothingToMove:
            if Self.same(shownFor, before) { shownFor = base }
            return true
        }
    }

    private mutating func read(_ base: URL) {
        // Unreadable is not empty: rows shown empty would be kept as none
        // and remove the server's headers.
        guard let stored = ServerHeaders.stored(for: base) else {
            unreadable = true
            return
        }
        unreadable = false
        show(stored, of: base)
    }

    private mutating func show(_ headers: [ServerHeaderRule.Header], of base: URL) {
        shownFor = base
        shown = headers
        rows = headers.map(Self.row)
    }

    /// Whether the rows differ from what their server has.
    private var touched: Bool { rows.filter { !Self.isEmpty($0) }.map(Self.header) != shown }

    /// The complete rows the rule takes, and of an unfinished one the header
    /// it had.
    private var headers: [ServerHeaderRule.Header] { rows.compactMap { Self.taken($0) ?? $0.kept } }

    /// The header of a complete row the rule takes.
    private static func taken(_ row: Row) -> ServerHeaderRule.Header? {
        let header = header(row)
        return header.name.isEmpty || header.value.isEmpty || ServerHeaderRule.refusal(of: header) != nil ? nil : header
    }

    private static func row(_ header: ServerHeaderRule.Header) -> Row { Row(name: header.name, value: header.value, kept: header) }

    private static func header(_ row: Row) -> ServerHeaderRule.Header {
        ServerHeaderRule.cleaned(name: row.name, value: row.value)
    }

    private static func isEmpty(_ row: Row) -> Bool { row.name.isEmpty && row.value.isEmpty }

    private static func same(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        return ServerHeaders.address(a) == ServerHeaders.address(b)
    }
}
