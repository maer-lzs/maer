// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Where a source's sign-in may travel, pure: a sign-in, a token or a key
/// of a source goes only to that source's own host. An address a feed or a
/// server names on another host (a CDN, a counting service in front of the
/// file) is asked without it.
nonisolated enum SignInReach {
    /// Whether the sign-in of the source at `own` may travel to `target`:
    /// the same host, compared without case, and never from https down to
    /// http. A source whose own address is not known binds its sign-in to
    /// no host.
    static func mayCarry(own: URL?, target: URL) -> Bool {
        guard let host = own?.host?.lowercased(), !host.isEmpty, target.host?.lowercased() == host else { return false }
        if own?.scheme?.lowercased() == "https", target.scheme?.lowercased() != "https" { return false }
        return true
    }

    /// Whether the address carries the sign-in in its query, as every
    /// address of a Subsonic client does (`/rest/<endpoint>.view` with the
    /// salted token or the key): whoever is asked with it can sign in with
    /// it. The path decides too, since `t` and `s` mean other things at an
    /// address of someone else.
    static func rides(in url: URL) -> Bool {
        guard isSubsonic(url),
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        let names = Set(query.map(\.name)).intersection(signInNames)
        return names.contains("apiKey") || names.isSuperset(of: ["t", "s"])
    }

    /// Whether the path is one of the Subsonic interface.
    static func isSubsonic(_ url: URL) -> Bool {
        let path = url.pathComponents.suffix(2)
        return path.count == 2 && path.first == "rest" && path.last?.hasSuffix(".view") == true
    }

    /// The query names of a Subsonic sign-in: user, token, salt, the
    /// password form and the key.
    private static let signInNames: Set<String> = ["u", "t", "s", "p", "apiKey"]

    /// The address a redirect to `target` is followed to, for a request that
    /// began at `asked`; nil when it is not followed. At the server itself it
    /// is `target`. So it is on another host, or from https down to http,
    /// where `target` carries no part of the sign-in in `asked`: a server that
    /// keeps its songs at a storage service sends them on with an address of
    /// that service alone. Where another host is handed the query of the
    /// sign-in, it is asked without it; an address that holds a part of it
    /// elsewhere is not followed. The user name alone signs nobody in: only
    /// its item of the query is left out, and it stops no redirect.
    ///
    /// It holds where the app follows a redirect itself (`RedirectGuard`:
    /// the covers and every request of its own sessions). The player and
    /// the background session of the downloads follow on their own and ask
    /// nobody: the end of a song is asked for before they get an address
    /// (`ServerHeaders.endAddress`), and a redirect that would hand the
    /// sign-in on (`handsOn`) ends the song there.
    static func next(from asked: URL?, to target: URL) -> URL? {
        guard let asked, rides(in: asked), !mayCarry(own: asked, target: target) else { return target }
        guard handsOn(from: asked, to: target) else { return without(target) { isName($0, of: asked) } }
        guard asked.scheme?.lowercased() != "https" || target.scheme?.lowercased() == "https" else { return nil }
        return without(target) { signInNames.contains($0.name) }.flatMap { holds($0, signInOf: asked) ? nil : $0 }
    }

    /// Whether a redirect from `asked` to `target` would take the sign-in in
    /// the address to another host, or from https down to http.
    static func handsOn(from asked: URL, to target: URL) -> Bool {
        rides(in: asked) && !mayCarry(own: asked, target: target) && holds(target, signInOf: asked)
    }

    /// The server a Subsonic address belongs to: what stands before `/rest/`.
    static func server(of url: URL) -> URL {
        guard isSubsonic(url), var bare = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        bare.query = nil
        bare.path = "/" + url.pathComponents.dropFirst().dropLast(2).joined(separator: "/")
        return bare.url ?? url
    }

    /// `target` without the items of its query that `leaves` names; as it is
    /// where there is none.
    private static func without(_ target: URL, _ leaves: (URLQueryItem) -> Bool) -> URL? {
        guard var bare = URLComponents(url: target, resolvingAgainstBaseURL: false) else { return nil }
        guard let items = bare.queryItems, items.contains(where: leaves) else { return target }
        let kept = items.filter { !leaves($0) }
        bare.setQuery(kept.isEmpty ? nil : kept)
        return bare.url
    }

    /// Whether an item is the user name of the sign-in in `asked`.
    private static func isName(_ item: URLQueryItem, of asked: URL) -> Bool {
        item.name == "u" && URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "u" && $0.value?.lowercased() == item.value?.lowercased() } == true
    }

    /// Whether the answer to an address with a sign-in came from another host,
    /// which was asked without it: it says nothing about the server.
    static func answeredElsewhere(asked: URL, by answered: URL?) -> Bool {
        rides(in: asked) && answered?.host.map { $0.lowercased() != asked.host?.lowercased() } == true
    }

    /// Whether `target` holds a secret of the sign-in in the query of
    /// `asked`, under any name, in its path or inside an address it encodes.
    private static func holds(_ target: URL, signInOf asked: URL) -> Bool {
        let secrets = (URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { signInNames.contains($0.name) && $0.name != "u" && $0.value?.isEmpty == false }
        let readings = readings(of: target.absoluteString.lowercased())
        return secrets.contains { secret in readings.contains { $0.contains((secret.value ?? "").lowercased()) } }
    }

    /// A text as it stands and with its percent signs resolved, as often as
    /// an address inside an address inside an address needs.
    private static func readings(of text: String) -> [String] {
        var readings = [text]
        for _ in 0..<3 {
            guard let last = readings.last, let next = last.removingPercentEncoding, next != last else { break }
            readings.append(next)
        }
        return readings + readings.map { $0.replacingOccurrences(of: "+", with: " ") }
    }
}
