// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether a new address for a music server names another server than the
/// stored one. What one server handed out (a Jellyfin access token, a
/// Subsonic key) belongs to that server alone; sent with a request to
/// another, it gives that server's owner access to the first. So a switch
/// forgets it before the next client is built.
///
/// Another host, port or path is another server. The scheme is not: http
/// and https of the same host are one server, and so are letters in
/// another case, a trailing slash and the default port of the address's
/// own scheme (80 for http, 443 for https): `https://h:80` is another
/// port. An empty stored address is no switch, there is nothing of a
/// server to forget. The same server no longer encrypted is no switch
/// either, but what it handed out goes all the same (`dropsEncryption`).
nonisolated enum ServerAddressSwitch {
    /// The address a client stands on before the first sign-in.
    static let placeholder = "https://example.invalid"

    static func isSwitch(from stored: String, to new: String) -> Bool {
        let before = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !before.isEmpty, !after.isEmpty else { return false }
        // The placeholder before the first sign-in is no server: read as
        // one, the first sign-in emptied every row of the widgets.
        guard before != placeholder else { return false }
        // An address that does not read is no proof of the same server.
        guard let old = place(of: before), let fresh = place(of: after) else { return true }
        return old != fresh
    }

    /// Whether a new address names the same server as the stored one, no
    /// longer encrypted: https (or no scheme, read as https) before, http
    /// after. What that server handed out under https would travel in
    /// clear text from then on, so it is forgotten; the server's rows stay,
    /// it is the same server. The way up keeps everything.
    static func dropsEncryption(from stored: String, to new: String) -> Bool {
        let before = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !before.isEmpty, !after.isEmpty, !isSwitch(from: before, to: after) else { return false }
        return scheme(of: before) == "https" && scheme(of: after) == "http"
    }

    /// The reading of a stored or typed address that every side of a
    /// switch and of a drop takes: trimmed, read as https without a scheme,
    /// with a host. So the key of a server stored without a scheme is the
    /// key its values were written under in the time with https, and a drop
    /// from there forgets them. Nil for an address without a host, or with
    /// an empty scheme ("://host"), where no request can go.
    static func address(of typed: String) -> URL? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// The scheme of an address, lowercased; https without one, by the one
    /// reading.
    private static func scheme(of address: String) -> String {
        Self.address(of: address)?.scheme?.lowercased() ?? "https"
    }

    /// Whether new settings name another account: another server by
    /// `isSwitch`, or another user at the same server. What the stored
    /// account was handed out, and what it wrote, belong to it alone. Names
    /// are compared without case and surrounding spaces; an empty stored or
    /// new name is no switch (an empty field leaves the stored name).
    static func isAccountSwitch(fromAddress: String, fromUser: String, toAddress: String, toUser: String) -> Bool {
        if isSwitch(from: fromAddress, to: toAddress) { return true }
        let before = fromUser.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let after = toUser.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !fromAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !before.isEmpty, !after.isEmpty else { return false }
        return before != after
    }

    /// The one name of an account at a music server, for what compares names
    /// instead of asking for a switch: two accounts share it exactly where
    /// `isAccountSwitch` sees none. An address that does not read stands for
    /// itself, without a sign-in in it.
    static func accountName(address: String, user: String) -> String {
        let server = place(of: address).map { $0.host + ($0.port.map { ":\($0)" } ?? "") + $0.path } ?? ABSServerScope.identity(of: address)
        return server + "|" + user.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// What a server said when asked for the signed-in user's id.
    enum UserAnswer: Equatable, Sendable {
        case id(String)
        /// It answered, without an id.
        case carriesNone
        /// It could not be asked (no answer, an error): nothing is known.
        case notRead
    }

    /// Who signed in at a server, as far as it is known: the id the server
    /// names, and the name typed with a password. A token and a single
    /// sign-on bring no name.
    struct Person: Equatable, Sendable {
        var id = ""
        var name = ""
        var isKnown: Bool { !id.isEmpty || !name.isEmpty }
    }

    /// Whether an id Audiobookshelf names is one it made by chance, so two
    /// servers that name the same one hold the same user. Two forms count: a
    /// UUID of version 4, and the older `usr_` with 15 to 20 small letters
    /// and digits. Every other id says nothing: a name, a number, the
    /// `root` each server of the older kind has.
    static func isRandomId(_ id: String) -> Bool {
        if id.utf8.count == 36, let uuid = UUID(uuidString: id)?.uuid {
            return uuid.6 >> 4 == 4 && uuid.8 >> 6 == 2
        }
        let made = id.utf8.dropFirst(4)
        let (digits, letters) = (UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"))
        return id.hasPrefix("usr_") && (15...20).contains(made.count)
            && made.allSatisfy { digits.contains($0) || letters.contains($0) } && made.contains(where: digits.contains)
    }

    /// What two sign-ins at one server say about each other. `unknown` is
    /// neither: nothing of the one before goes out, and nothing is forgotten.
    enum Verdict: Equatable, Sendable {
        case same, another, unknown
    }

    /// Whether the person who signed in at a server (`answer` to the
    /// question who it is, and the typed `name`) is the one from before. Two
    /// ids decide, or two typed names where one id is missing. A server that
    /// named the user before and names none now has another one, unless the
    /// name is the same. A question that failed is never read as an answer.
    static func verdict(former: Person, answer: UserAnswer, name: String) -> Verdict {
        func compared(_ before: String, _ after: String) -> Verdict {
            let (one, two) = (before.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                              after.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            guard !one.isEmpty, !two.isEmpty else { return .unknown }
            return one == two ? .same : .another
        }
        let byName = compared(former.name, name)
        switch answer {
        case .notRead:
            return .unknown
        case .carriesNone:
            return byName == .unknown && !former.id.isEmpty ? .another : byName
        case .id(let id):
            let byId = compared(former.id, id)
            return byId == .unknown ? byName : byId
        }
    }

    /// The password field of a form after a new address or user, and
    /// whether the stored password is forgotten. On a switch of the account
    /// the stored password goes with it: a field the page filled with it is
    /// emptied, so it goes nowhere the person did not send it; a password
    /// typed for the new account stays, also the same word (`isTyped`,
    /// `SecretField`). Without names given only
    /// the address decides. The stored password is a `Secret`: the field is
    /// compared with it, nothing is revealed. The same server no longer
    /// encrypted forgets it the same way: it would travel in clear text, and
    /// only a password the person types again for the plain address goes.
    static func password(typed: String, stored: Secret?,
                         from storedAddress: String, to new: String,
                         fromUser: String = "", toUser: String = "", isTyped: Bool = false) -> (field: String, forgetsStored: Bool) {
        guard isAccountSwitch(fromAddress: storedAddress, fromUser: fromUser, toAddress: new, toUser: toUser)
                || dropsEncryption(from: storedAddress, to: new)
        else { return (typed, false) }
        return (!isTyped && Secret(typed) == stored ? "" : typed, true)
    }

    /// The one name of the server an address names by this rule: host,
    /// port and path; nil for an address that does not read. Two addresses
    /// with the same key are no switch.
    static func serverKey(of address: String) -> String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let place = place(of: text) else { return nil }
        return place.host + (place.port.map { ":\($0)" } ?? "") + place.path
    }

    /// Host, port and path of an address, compared without case, without
    /// a trailing slash and without the default port of its own scheme.
    private struct Place: Equatable {
        let host: String
        let port: Int?
        let path: String
    }

    private static func place(of address: String) -> Place? {
        guard let url = Self.address(of: address), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host, !host.isEmpty else { return nil }
        var path = parts.path.lowercased()
        while path.hasSuffix("/") { path.removeLast() }
        return Place(host: host.lowercased(), port: foreignPort(scheme: parts.scheme, port: parts.port), path: path)
    }

    /// The port of an address unless it is the default of its own scheme:
    /// 80 at https is a port, 443 at https is none. Also the Subsonic
    /// client's key of a server (`SubsonicClient.serverKey`).
    nonisolated static func foreignPort(scheme: String?, port: Int?) -> Int? {
        let own = ["http": 80, "https": 443][scheme?.lowercased() ?? ""]
        return port.flatMap { $0 == own ? nil : $0 }
    }

    /// The key under which the Subsonic client keeps a server's values
    /// (`SubsonicClient.serverKey`): host, a foreign port and path as the
    /// address spells them. Without the port it is the key kept before the
    /// port belonged to it (`SubsonicKeyMove`).
    nonisolated static func subsonicKey(of url: URL, withPort: Bool = true) -> String {
        let port = withPort ? foreignPort(scheme: url.scheme, port: url.port).map { ":\($0)" } ?? "" : ""
        return (url.host ?? "") + port + url.path
    }
}
