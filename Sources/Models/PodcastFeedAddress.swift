// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The address a feed or a cover request actually goes to. One rule, one
/// place.
///
/// Podcast directories still hand out `http://` addresses for feeds and
/// covers that answer identically over https, so they are raised. A server
/// the person entered (`KnownServers`) keeps the scheme it was entered
/// with: a server reached only over http (a mesh address, a home network
/// without a certificate) answers nothing over https. App Transport Security
/// lets cleartext through (`NSAllowsArbitraryLoads` alone).
///
/// There is deliberately NO fallback to http when https fails for a foreign
/// host: it would trade a clear failure for a confusing one.
nonisolated enum PodcastFeedAddress {

    /// The URL to request for a stored or directory-supplied feed address.
    /// Scheme-less input is assumed to be https (the same assumption the
    /// subscribe path always made); `http://` is raised to https unless the
    /// host is one of the person's own servers (`ownHosts`). A host with a
    /// port is read like the same host without one.
    static func requestURL(_ raw: String, ownHosts: Set<String> = KnownServers.ownHosts()) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let scheme = URL(string: trimmed)?.scheme?.lowercased(),
           scheme != "http", scheme != "https", !namesItsHost(trimmed, scheme: scheme) {
            // Something that is not web transport at all (file:, itpc:, …).
            // Handing it to URLSession is not this rule's business.
            return URL(string: trimmed)
        }
        if let url = URL(string: trimmed), url.scheme?.lowercased() == "http",
           let host = url.host()?.lowercased(), ownHosts.contains(host) {
            return url
        }
        return URL(string: upgradedString(trimmed))
    }

    /// `nas.local:13378/feed` reads to `URL` as the scheme `nas.local`,
    /// `anna:word@nas.local/feed` as the scheme `anna`. What stands before
    /// the colon is a host or a name when the address has no `://` and,
    /// written with `https://`, begins with that very host, or with that
    /// name, a password and a host whose port or path follows. The last
    /// condition leaves `mailto:anna@example.org` an address of mail.
    private static func namesItsHost(_ address: String, scheme: String) -> Bool {
        guard !address.contains("://"), let read = URLComponents(string: "https://" + address),
              let host = read.host, !host.isEmpty else { return false }
        return host.lowercased() == scheme
            || (read.user?.lowercased() == scheme && read.password != nil && (read.port != nil || !read.path.isEmpty))
    }

    /// The same rule for an address that is already a `URL`. The funnel every
    /// feed and cover fetch passes through, so a call site that builds its URL
    /// itself cannot sneak cleartext past the rule.
    static func upgraded(_ url: URL, ownHosts: Set<String> = KnownServers.ownHosts()) -> URL {
        guard url.scheme?.lowercased() == "http" else { return url }
        // The device itself is no service: no certificate names it, and a
        // witness's stand on the loopback is reached over the same door as
        // the open net. A server the person entered keeps its scheme. Every
        // other host is raised.
        if let host = url.host()?.lowercased(), loopback.contains(host) || ownHosts.contains(host) { return url }
        return URL(string: upgradedString(url.absoluteString)) ?? url
    }

    /// The device's own addresses, the one place the rule leaves cleartext.
    static let loopback: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// Query parameters whose VALUES are access secrets. A feed carrying
    /// one is the token-URL premium class: access baked into the URL, no
    /// login. ONE set feeds detection, masking and the OPML export guard.
    /// "freebie" is the ZEIT premium class.
    static let secretQueryParams: Set<String> =
        ["token", "auth", "key", "secret", "freebie"]

    /// Words of a query name that say its value is access, wider than
    /// `secretQueryParams`, which decides premium: an address carrying one
    /// stays home, and is not called premium for it (`api_key`,
    /// `access_token`, `password`, `sig`, `session_id` and the like). A word
    /// counts whole, never inside another (`author`, `keyword`, `design`,
    /// `passage` are no access).
    static let accessNameParts: Set<String> = ["token", "auth", "key", "secret", "pass", "password", "passwd",
                                               "sig", "signature", "session", "sid", "freebie", "apikey"]

    /// Whether a query name names access: the name or one of its words
    /// (split at `_`, `-`, `.` and where a small letter meets a capital) is
    /// one of `accessNameParts`.
    static func namesAccess(_ name: String) -> Bool {
        var words: [String] = []
        var word = ""
        var previous: Character?
        for character in name {
            if !character.isLetter && !character.isNumber {
                words.append(word); word = ""
            } else {
                if character.isUppercase, let previous, previous.isLowercase { words.append(word); word = "" }
                word.append(character)
            }
            previous = character
        }
        words.append(word)
        if ([name] + words).contains(where: { accessNameParts.contains($0.lowercased()) }) { return true }
        // A name written as one word (`authtoken`, `accesskey`, `sessionid`):
        // it begins or ends with a hard word, or ends with `key` right after
        // a word that makes it access. Soft words (`auth`, `key`, `pass`,
        // `sig`) count only whole, so `author`, `keyword`, `passage`,
        // `monkey` and `sigma` stay names.
        let joined = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if accessHardWords.contains(where: { joined.hasPrefix($0) || joined.hasSuffix($0) }) { return true }
        if accessKeyLeads.contains(where: { joined.hasSuffix($0 + "key") }) { return true }
        return joined.hasPrefix("session") || joined.hasSuffix("pass") || joined.hasSuffix("auth")
    }

    /// Words that say access at the beginning or the end of a name written
    /// as one, and as a whole name.
    static let accessHardWords = ["token", "secret", "password", "passwd", "passcode", "passphrase", "apikey", "signature",
                                  "pwd", "hmac"]

    /// Words that make a following `key` an access key.
    static let accessKeyLeads = ["api", "access", "auth", "secret", "private", "session", "client", "signing"]

    /// Path segments that say access when another segment follows them.
    static let accessPathSegments = ["private", "token", "secret", "auth", "key"]

    /// Hosts that put a listener's secret in the last segment of a feed's
    /// path, with no word for it, as `host/segment`: the segment before the
    /// secret. Supercast (`<show>.supercast.com/feeds/<token>`) and
    /// Supporting Cast (`<show>.supportingcast.fm/content/<token>.rss`).
    /// The host counts with its subdomains, never as a part of another name.
    static let accessPathHosts = ["supercast.com/feeds", "supportingcast.fm/content"]

    /// Whether a path carries access: a whole segment from
    /// `accessPathSegments` (any case) with a further segment behind it, as
    /// in `…/podcast/123/private/<id>.rss`, or on a host of
    /// `accessPathHosts` its segment with a further one behind it. A long id
    /// alone is no sign, open feeds carry them (an Acast show is 24 hex
    /// characters), and a segment that only contains such a word
    /// (`keynote`) is none either.
    static func pathCarriesAccess(_ raw: String) -> Bool {
        var rest = Substring(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if let cut = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) { rest = rest[..<cut] }
        guard let slash = rest.firstIndex(of: "/") else { return false }
        let segments = rest[rest.index(after: slash)...].split(separator: "/")
        if segments.dropLast().contains(where: { accessPathSegments.contains($0.lowercased()) }) { return true }
        let host = rest[..<slash].lowercased().split(separator: "@").last.map(String.init) ?? ""
        return accessPathHosts.contains { entry in
            let parts = entry.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, host == parts[0] || host.hasSuffix("." + parts[0]) else { return false }
            return segments.dropLast().contains { $0.lowercased() == parts[1] }
        }
    }

    /// Whether an address carries access at all: a secret in its query, by
    /// the premium names or a name with an access part, a segment of its
    /// path that says access (`pathCarriesAccess`), or a user or password
    /// before its host (also written without a scheme). Such an address
    /// stays home. The pairs after a `#` count by the same names as those
    /// of the query. The page on maer.fm (`site/l/l.js`) asks the same
    /// question with the same four lists.
    static func carriesAccess(_ raw: String) -> Bool {
        if isTokenFeedURL(raw) { return true }
        if pathCarriesAccess(raw) { return true }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = text.firstIndex(of: "#")
        let beforeHash = text[..<(hash ?? text.endIndex)]
        var pairs: [Substring] = []
        if let q = beforeHash.firstIndex(of: "?") {
            pairs += beforeHash[beforeHash.index(after: q)...].split(separator: "&")
        }
        if let hash { pairs += text[text.index(after: hash)...].split(separator: "&") }
        if pairs.contains(where: { pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            let name = parts.first.map(String.init) ?? ""
            return parts.count == 2 && !parts[1].isEmpty && namesAccess(name)
        }) {
            return true
        }
        return carriesSignIn(text)
    }

    /// Whether an episode's own part of its id is an address with access.
    /// `carriesAccess` reads a GUID in the form of a mail address
    /// (`episode12@podcast.example`) as a user before a host; it is no
    /// address, and nothing in it is access. An address names its scheme or
    /// has something behind its host.
    static func isAddressWithAccess(_ original: String) -> Bool {
        guard original.contains("://") || original.contains(where: { "/?#".contains($0) }) else { return false }
        return carriesAccess(original)
    }

    /// Whether a user or password stands before the host, also in an
    /// address written without a scheme.
    static func carriesSignIn(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains("://") ? text : "https://" + text) else { return false }
        return url.user != nil || url.password != nil
    }

    /// Token-URL premium class: a known secret parameter with a non-empty
    /// value. Conservative string parse, works for raw and normalized URLs.
    /// Lives here rather than with the subscriptions so the export builder
    /// and the source watch reach it without the store.
    static func isTokenFeedURL(_ raw: String) -> Bool {
        guard let q = raw.firstIndex(of: "?") else { return false }
        return raw[raw.index(after: q)...].split(separator: "&").contains { pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            return parts.count == 2 && !parts[1].isEmpty
                && secretQueryParams.contains(parts[0].lowercased())
        }
    }

    private static func upgradedString(_ address: String) -> String {
        let lowered = address.lowercased()
        if lowered.hasPrefix("http://") {
            return "https://" + address.dropFirst("http://".count)
        }
        if lowered.hasPrefix("https://") { return address }
        return "https://" + address
    }
}
