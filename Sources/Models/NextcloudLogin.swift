// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The sign-in at a Nextcloud in the browser: what the server answers, and
/// which of the addresses it names count. Pure.
nonisolated enum NextcloudLogin {
    /// Where a sign-in begins, below the server's address.
    static let startPath = "index.php/login/v2"
    /// Where an app password is given back.
    static let givingBackPath = "ocs/v2.php/core/apppassword"

    /// How long the server keeps a sign-in that was begun open.
    static let limit: TimeInterval = 20 * 60

    /// A sign-in that was begun: the page for the person, and where to ask
    /// with which word whether they allowed it.
    struct Start: Equatable, Sendable {
        let page: URL
        let endpoint: URL
        let word: Secret
    }

    enum Offer: Equatable, Sendable {
        case start(Start)
        /// The server names an address that is not its own.
        case elsewhere
        case unreadable
    }

    /// The access the person allowed. It is handed out once.
    struct Grant: Equatable, Sendable {
        let server: String
        let user: String
        let password: Secret
    }

    enum Look: Equatable, Sendable {
        case waiting
        case granted(Grant)
        case lockedOut
    }

    private struct StartBody: Decodable {
        struct Poll: Decodable { let token, endpoint: String }
        let poll: Poll
        let login: String
    }

    private struct GrantBody: Decodable { let server, loginName, appPassword: String }

    /// What the answer to a start offers at the address the person typed.
    static func offer(_ body: Data, typed: URL) -> Offer {
        // bearable, because a body of any other form is said as unreadable
        guard let answer = try? JSONDecoder().decode(StartBody.self, from: body), !answer.poll.token.isEmpty,
              let page = URL(string: answer.login), let endpoint = URL(string: answer.poll.endpoint) else { return .unreadable }
        guard belongs(page, to: typed), belongs(endpoint, to: typed) else { return .elsewhere }
        return .start(Start(page: page, endpoint: endpoint, word: Secret(answer.poll.token)))
    }

    /// What one look says. Before the person allowed it the server answers
    /// 404, as for a word it does not know. A server that fails for a moment
    /// is looked at again.
    static func look(status: Int, body: Data) -> Look {
        if status == 429 { return .lockedOut }
        // bearable, because a page of something in between is no answer yet
        guard status == 200, let answer = try? JSONDecoder().decode(GrantBody.self, from: body),
              !answer.loginName.isEmpty, !answer.appPassword.isEmpty else { return .waiting }
        return .granted(Grant(server: answer.server, user: answer.loginName, password: Secret(answer.appPassword)))
    }

    /// Whether an address the server names is on the host the person typed,
    /// and not without encryption where theirs has it.
    static func belongs(_ named: URL, to typed: URL) -> Bool {
        guard ["http", "https"].contains(named.scheme?.lowercased()), named.user() == nil else { return false }
        return SignInReach.mayCarry(own: typed, target: named)
    }

    /// The address the account is kept under: the one the server names, which
    /// may put the folder right, or the typed one where that does not belong.
    static func address(named: String, typed: URL) -> String {
        var address = URL(string: named).flatMap { belongs($0, to: typed) ? named : nil } ?? typed.absoluteString
        while address.hasSuffix("/") { address.removeLast() }
        return address
    }
}
