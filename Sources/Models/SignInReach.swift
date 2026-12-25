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
    /// elsewhere is not followed.
    ///
    /// It holds where the app follows a redirect itself (`RedirectGuard`:
    /// the covers and every request of its own sessions). The player and
    /// the background session of the downloads follow on their own and ask
    /// nobody, so there a server can hand the sign-in on.
    static func next(from asked: URL?, to target: URL) -> URL? {
        guard let asked, rides(in: asked), !mayCarry(own: asked, target: target), holds(target, signInOf: asked) else { return target }
        guard asked.scheme?.lowercased() != "https" || target.scheme?.lowercased() == "https",
              var bare = URLComponents(url: target, resolvingAgainstBaseURL: false) else { return nil }
        let kept = bare.queryItems?.filter { !signInNames.contains($0.name) } ?? []
        bare.setQuery(kept.isEmpty ? nil : kept)
        return bare.url.flatMap { holds($0, signInOf: asked) ? nil : $0 }
    }

    /// Whether the answer to an address with a sign-in came from another host,
    /// which was asked without it: it says nothing about the server.
    static func answeredElsewhere(asked: URL, by answered: URL?) -> Bool {
        rides(in: asked) && answered?.host.map { $0.lowercased() != asked.host?.lowercased() } == true
    }

    /// Whether `target` holds any part of the sign-in in the query of
    /// `asked`, under any name, in its path or inside an address it encodes.
    /// The user name counts only as a whole word outside the host: a short
    /// one is part of many words.
    private static func holds(_ target: URL, signInOf asked: URL) -> Bool {
        let parts = (URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { signInNames.contains($0.name) && $0.value?.isEmpty == false }
        let whole = target.absoluteString.lowercased()
        guard var bare = URLComponents(url: target, resolvingAgainstBaseURL: false) else { return true }
        bare.scheme = nil
        bare.host = nil
        bare.port = nil
        let outside = (bare.string ?? whole).lowercased()
        return parts.contains { part in
            let value = (part.value ?? "").lowercased()
            if part.name == "u" { return readings(of: outside).contains { holdsWord(value, in: $0) } }
            return readings(of: whole).contains { $0.contains(value) }
        }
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

    private static func holdsWord(_ word: String, in text: String) -> Bool {
        text.ranges(of: word).contains { range in
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
            return ![before, after].contains { $0.map { $0.isLetter || $0.isNumber } ?? false }
        }
    }
}
