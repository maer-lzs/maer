// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Feeds that arrived over the account (subscription family) but could
/// not be followed on this device: the feed demanded a sign-in, is gone,
/// timed out, was unreachable or unreadable. Visible instead of failing
/// silently on every reconcile. The marker stops the endless retry: an
/// adoption skips a marked feed until the person retries, signs in or
/// removes it. Pure rules over a UserDefaults dictionary
/// (feed key ⇒ address, reason, status).
nonisolated enum FeedAdoptionPending {
    enum Reason: String, Sendable, CaseIterable, Equatable {
        /// 401 or 403: credentials, not "gone" or "down".
        case signIn
        /// 401 or 403 at an address that carries its access in itself (a
        /// token in the link) and has no credentials here: there is nothing
        /// to sign in with; the subscription may have ended or the link is
        /// no longer valid.
        case accessRefused
        /// 404 or 410: the address names nothing any more.
        case notFound
        /// Another non-2xx answer; `status` carries it.
        case server
        case timeout
        case unreachable
        /// Asked over https, and the server turned the connection away or
        /// failed to secure it.
        case noHTTPS
        /// Asked over https, and the certificate of the server is not right.
        case certificate
        /// A 2xx whose body is no feed.
        case unreadable
        /// Not asked: the login would go to a public http address without
        /// the consent of its origin. The row offers the question.
        case consent
        /// The server sends a feed with access on from https to http: not
        /// followed.
        case withoutEncryption
        /// The person dismissed the placeholder HERE. A local choice: the
        /// account keeps the subscription, this device stops offering it
        /// until a newer statement arrives.
        case dismissed

        /// The feed's reading of the shared meaning. A pause that survived
        /// the ladder is a server answer here; `status` carries the 429.
        init(_ meaning: StatusMeaning) {
            switch meaning {
            case .signIn: self = .signIn
            case .notFound: self = .notFound
            case .throttled, .server: self = .server
            }
        }

        /// THE reading of a request for a feed that ended without an answer.
        /// What a missing network causes stays `unreachable`, and so does
        /// everything at an address that was not asked over https. Pure.
        static func from(failure error: any Error, asked: URL) -> Reason {
            guard let code = (error as? URLError)?.code else { return .unreachable }
            if code == .timedOut { return .timeout }
            guard asked.scheme?.lowercased() == "https" else { return .unreachable }
            switch code {
            case .cannotConnectToHost, .secureConnectionFailed: return .noHTTPS
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid: return .certificate
            default: return .unreachable
            }
        }

        static func from(status: Int) -> Reason {
            Reason(StatusMeaning.from(status: status))
        }

        /// The reading for one feed: a refusal at a token address without
        /// credentials is `accessRefused`, never "needs a sign-in".
        static func from(meaning: StatusMeaning, tokenAddress: Bool, hasCredentials: Bool) -> Reason {
            let reason = Reason(meaning)
            return reason == .signIn && tokenAddress && !hasCredentials ? .accessRefused : reason
        }

        /// `signIn` nil is a sign-in that cannot be read now: it may be
        /// there, so the refusal is not called the token's.
        static func from(meaning: StatusMeaning, tokenAddress: Bool, signIn: Bool?) -> Reason {
            from(meaning: meaning, tokenAddress: tokenAddress, hasCredentials: signIn != false)
        }
    }

    struct Entry: Equatable, Sendable {
        var feedURL: String
        var reason: Reason
        var status: Int?
        /// The stamp of the account statement this marker answers. A newer
        /// statement (the person subscribed again elsewhere) beats it.
        var statementT: Double? = nil
    }

    /// What became of one subscription the account offered, in the words of
    /// the log line: followed, skipped as the free twin of a held premium
    /// feed (the store answers yes without holding it), or marked with the
    /// reason. One reading per offer, so a feed that does not arrive says
    /// why on the device, not only in the code. Not followed without a mark
    /// is the follow that was not asked (a sign-in it depends on cannot be
    /// read now): nothing is marked, and a later round asks again.
    static func outcome(ok: Bool, held: Bool, reason: Reason?) -> String {
        guard ok else { return reason.map { "marked reason=\($0.rawValue)" } ?? "notAsked" }
        return held ? "followed" : "twin"
    }

    /// What a person reads who gave `address`, where the reason lies in the
    /// secure connection; nil where the usual sentence stays. An address
    /// given with http is asked over https all the same, so the sentence
    /// says why it does not load. Pure.
    static func sentence(_ reason: Reason, address: String) -> String? {
        let isHTTP = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
        switch reason {
        case .noHTTPS where isHTTP, .certificate where isHTTP:
            return String(localized: "This feed cannot be reached over an encrypted connection (no https), so Mär does not load it.")
        case .certificate:
            return String(localized: "Secure connection failed (certificate problem). Is HTTPS set up correctly on the server?")
        default:
            return nil
        }
    }

    /// The reason a feed could not be followed, as a short phrase. The ONE
    /// wording for the "Not followed yet" section and the import summary.
    static func phrase(_ reason: Reason, status: Int?) -> String {
        switch reason {
        case .signIn: return String(localized: "needs a sign-in")
        case .accessRefused: return String(localized: "access refused: the subscription may have ended or the link is no longer valid")
        case .notFound: return String(localized: "feed not found")
        case .timeout: return String(localized: "timed out")
        case .unreachable, .noHTTPS, .certificate: return String(localized: "not reachable")
        case .withoutEncryption: return String(localized: "your sign-in details would be sent without encryption")
        case .unreadable: return String(localized: "feed unreadable")
        case .consent: return String(localized: "waits for your consent to send its login without encryption")
        // The status stands behind the phrase through the one place; without
        // one there is no bracket, never a 0.
        case .server: return ErrorSentence.with(String(localized: "server answered with an error"), code: status)
        // Dismissed placeholders are filtered out before any surface shows
        // them; the case exists for exhaustiveness only.
        case .dismissed: return "dismissed"
        }
    }

    static func pending(defaults: UserDefaults = AppStorageKeys.store) -> [String: Entry] {
        var out: [String: Entry] = [:]
        for (key, raw) in defaults.dictionary(forKey: AppStorageKeys.podcastFeedsNeedingSignIn) ?? [:] {
            if let map = raw as? [String: String], let url = map["url"],
               let reason = map["reason"].flatMap(Reason.init(rawValue:)) {
                out[key] = Entry(feedURL: url, reason: reason, status: map["status"].flatMap(Int.init),
                                 statementT: map["t"].flatMap(Double.init))
            } else if let url = raw as? String {
                // The first shape stored the address only, for the sign-in
                // case alone.
                out[key] = Entry(feedURL: url, reason: .signIn, status: nil)
            }
        }
        return out
    }

    /// Posted when access to feeds may have arrived: a Mär sync sign-in, or
    /// another device's feed credentials applied here. `userInfo["by"]`
    /// names the occasion.
    static let accessArrived = Notification.Name("FeedAdoptionAccessArrived")

    /// The feeds that get exactly one fresh attempt when access arrived:
    /// those refused for access (a sign-in, or a token link that may have
    /// travelled anew). A dismissed or a missing feed is not the access's to
    /// fix.
    static func retryOnNewAccess(_ pending: [String: Entry]) -> [String] {
        pending.filter { $0.value.reason == .signIn || $0.value.reason == .accessRefused }.map(\.key).sorted()
    }

    /// May the adoption fetch this feed? No while it is marked, unless the
    /// account brought a NEWER statement than the marker answered: then the
    /// person acted again elsewhere and the marker is spent.
    static func shouldAttempt(feedKey: String, statementT: Double? = nil,
                              defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard let entry = pending(defaults: defaults)[feedKey] else { return true }
        if let statementT, let answered = entry.statementT, statementT > answered { return true }
        return false
    }

    static func mark(feedKey: String, feedURL: String, reason: Reason, status: Int? = nil,
                     statementT: Double? = nil, defaults: UserDefaults = AppStorageKeys.store) {
        // A stored value that is no table is set aside before the write: the
        // marks it may carry stay recoverable.
        CorruptStore.setAsideUnlessTable(of: Any.self, defaultsKey: AppStorageKeys.podcastFeedsNeedingSignIn,
                                         defaults: defaults, label: "FEEDPENDING")
        var map = defaults.dictionary(forKey: AppStorageKeys.podcastFeedsNeedingSignIn) ?? [:]
        var entry = ["url": feedURL, "reason": reason.rawValue]
        if let status { entry["status"] = String(status) }
        if let statementT { entry["t"] = String(statementT) }
        map[feedKey] = entry
        defaults.set(map, forKey: AppStorageKeys.podcastFeedsNeedingSignIn)
    }

    /// Idempotent: clearing an unmarked key changes nothing.
    static func clear(feedKey: String, defaults: UserDefaults = AppStorageKeys.store) {
        var map = defaults.dictionary(forKey: AppStorageKeys.podcastFeedsNeedingSignIn) ?? [:]
        guard map.removeValue(forKey: feedKey) != nil else { return }
        if map.isEmpty {
            defaults.removeObject(forKey: AppStorageKeys.podcastFeedsNeedingSignIn)
        } else {
            defaults.set(map, forKey: AppStorageKeys.podcastFeedsNeedingSignIn)
        }
    }
}
