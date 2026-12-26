// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a redirect to another host says about the server that was asked,
/// pure. The sign-in never goes along (`SignInReach`), so the request ends
/// there, and the person reads why.
nonisolated enum ForeignRedirect: Equatable, Sendable {
    /// The server lives under another name now: host, the port where the
    /// address names one, and the folder it lives in there.
    case moved(to: String)
    /// A sign-in page stands in front of the server.
    case signInAhead

    /// What the redirect of a request to `asked` means that names `target`;
    /// nil on the host itself, also at another port. `server` is the address
    /// the person entered.
    ///
    /// Moved is only a server that hands on path and query as they were
    /// asked, with a folder before the path added or dropped. A sign-in page
    /// has a path of its own or takes the address along in a query. A request
    /// without a path of its own says nothing: a page at `/` looks the same.
    /// Neither does one to `/login`, a name such a page has too.
    static func of(asked: URL, target: URL, server: URL?) -> ForeignRedirect? {
        guard let from = asked.host?.lowercased(), let host = target.host?.lowercased(), !host.isEmpty, from != host else { return nil }
        let path = asked.path, reached = target.path
        let base = server.map(ServerHeaderRule.basePath) ?? ""
        let own = path == base || path.hasPrefix(base + "/") ? String(path.dropFirst(base.count)) : path
        guard own.count > 1, own.lowercased() != "/login", query(of: asked) == query(of: target),
              reached.hasSuffix(path) || (path.hasSuffix(reached) && reached.hasSuffix(own)) else { return .signInAhead }
        let shown = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        // What stands before the path that was asked is the folder there.
        var folder = URLComponents()
        folder.path = String(reached.dropLast(own.count))
        return .moved(to: shown + (target.port.map { ":\($0)" } ?? "") + folder.percentEncodedPath)
    }

    private static func query(of url: URL) -> [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    /// Names the address to enter, never the path of a request or a query.
    var sentence: String {
        switch self {
        case .moved(let server):
            String(localized: "Your server redirects to \(server). If that is your server, enter this address.")
        case .signInAhead:
            String(localized: "A sign-in stands in front of the server (Cloudflare Access, for example). Enter what it asks for under Custom Headers.")
        }
    }
}

/// An error of a server's client that may say its request ended at a redirect
/// to another host.
nonisolated protocol SaysForeignRedirect {
    var foreignRedirect: ForeignRedirect? { get }
}
