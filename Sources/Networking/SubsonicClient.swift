// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import CryptoKit
import OSLog
import Synchronization

/// Talks to a Subsonic-compatible server (Navidrome, Gonic, Airsonic,
/// Nextcloud Music, …). Auth is per-request via query params: `u` (user), `t`
/// (token = md5(password+salt)), `s` (salt); or `apiKey` alone where a server
/// refuses the token and offers key sign-in (`SubsonicSignIn`). No
/// session/cookie. Deliberately thin: fetches JSON, unwraps the
/// `subsonic-response` body, maps API errors. The provider maps the models onto
/// the shared `LibraryItem` domain.
struct SubsonicClient {
    let baseURL: URL
    let username: String
    /// nil without a stored password: the client then asks as it always
    /// did with an empty one.
    private let password: Secret?
    /// The person's own API key from the form; nil when the field is empty.
    private let apiKey: Secret?

    /// API version we speak and a stable client name (both required by the API).
    /// Booksonic compat: the version NEGOTIATES. Booksonic-Air
    /// answers 1.16.1 with error 30 on EVERY call; on that error we retry
    /// once with the fallback and persist the choice per server host.
    private static let preferredVersion = "1.16.1"
    private static let fallbackVersion = "1.15.0"
    private let clientName = "Maer"
    /// The query names the client adds to every request beside the sign-in:
    /// version, client name, format. They name no picture either, so no
    /// cover file name carries them (`ImageCache.signInQueryNames`).
    nonisolated static let clientQueryNames: Set<String> = ["v", "c", "f"]

    /// Whether a path is one of this client's image addresses (`mediaURL`
    /// with `getCoverArt`, written as `rest/getCoverArt.view`). Only there
    /// do the short query names carry a sign-in (`ImageCache.isClientImage`).
    nonisolated static func buildsImage(path: String) -> Bool {
        path.hasSuffix("/rest/getCoverArt.view")
    }

    private var apiVersion: String {
        Self.negotiatedVersion(server: signInServer) ?? Self.preferredVersion
    }

    /// The version a server answered with error 30, under its server key
    /// (`serverKey`: host, a port off its scheme's default, and path), as
    /// its sign-in mode is kept. Per host, a server that answered 30
    /// pinned every server on its host to the old version for good. A
    /// server at its root on the default port keeps the key it had; any
    /// other asks once more and answers 30 again, if it must.
    nonisolated static func negotiatedVersion(server: String) -> String? {
        AppStorageKeys.string("subsonicApiVersion.\(server)")
    }

    nonisolated static func persistNegotiated(_ version: String, server: String) {
        AppStorageKeys.set(version, for: "subsonicApiVersion.\(server)")
    }

    /// Whether the person's own key field is filled.
    private var keyFilled: Bool { !(apiKey?.isEmpty ?? true) }

    /// The sign-in mode. With the person's own key field filled, the rule
    /// of the field (`SubsonicSignIn.keyMode`): the key alone where the
    /// server offered it and it may travel. With the field empty, the mode
    /// kept per server address (host, port and path) from before the field,
    /// where the key was the password.
    private var signInMode: SubsonicSignIn.Mode {
        if keyFilled {
            return SubsonicSignIn.keyMode(keyFilled: true, offersKeySignIn: Self.keyOffered(server: signInServer),
                                          transportIsSafe: keyTransportIsSafe(baseURL))
        }
        // A stored key mode counts only where the key may travel: an
        // address that changed from https to http falls back to the token.
        let stored = Self.negotiatedSignIn(server: signInServer) ?? .token
        return stored == .apiKey && !keyTransportIsSafe(baseURL) ? .token : stored
    }

    /// The transport check, `SubsonicSignIn.keyTransportIsSafe` in the app.
    /// A witness on a plain loopback server hands in its own.
    private let keyTransportIsSafe: @Sendable (URL) -> Bool

    private var signInServer: String { Self.serverKey(for: baseURL) }

    /// The key under which a server's sign-in mode, type and version are
    /// kept: host, a port that is not the default of its scheme, and path,
    /// so two services on one host stay two. At the default port the key
    /// is the one kept before the port belonged to it.
    nonisolated static func serverKey(for url: URL) -> String {
        ServerAddressSwitch.subsonicKey(of: url)
    }

    /// Every envelope names its server, an error envelope too. The first
    /// answer after a server update can be an error (Navidrome 0.64 answers
    /// an old id with 70), and the version it carries is what turns the new
    /// ids on, so it is learned before any error is looked at.
    nonisolated static func learn(from body: SubsonicBody, server: String) {
        persistReportedType(body.type, server: server)
        persistReportedVersion(body.serverVersion, server: server)
        if !NavidromeIDRule.isDecided(type: reportedType(server: server), version: reportedVersion(server: server)) {
            noteAttemptEnded(server: server)
        }
    }

    /// Per process: the servers a request to which ended without teaching
    /// the form of their ids, and since when a round has waited for each.
    private struct FormWait {
        var ended: Set<String> = []
        var since: [String: Double] = [:]
    }
    private nonisolated static let formWaits = Mutex(FormWait())

    /// A request to `server` ended without teaching the form: no answer, a
    /// failure, or an answer that does not name the type and version.
    nonisolated static func noteAttemptEnded(server: String) {
        formWaits.withLock { $0.ended.insert(server) }
    }

    /// Whether a request to `server` ended without teaching the form, and
    /// how long rounds have waited for it; the first question starts the
    /// clock.
    nonisolated static func formWait(server: String, now: Double) -> (attemptEnded: Bool, waited: Double) {
        formWaits.withLock { state in
            let since = state.since[server] ?? now
            state.since[server] = since
            return (state.ended.contains(server), now - since)
        }
    }

    nonisolated static func negotiatedSignIn(server: String) -> SubsonicSignIn.Mode? {
        AppStorageKeys.string("subsonicSignIn.\(server)").flatMap(SubsonicSignIn.Mode.init(rawValue:))
    }

    nonisolated static func persistSignIn(_ mode: SubsonicSignIn.Mode, server: String) {
        AppStorageKeys.set(mode.rawValue, for: "subsonicSignIn.\(server)")
    }

    /// Whether this server offered key sign-in, asked after a refused token
    /// or before the first sign-in with the key field filled. Only the fact
    /// is kept; a "no" carries the version that gave it (`keyRefusal`).
    nonisolated static func keyOffered(server: String) -> Bool {
        AppStorageKeys.string("subsonicKeyOffered.\(server)") == "1"
    }

    /// Whether the server was asked about key sign-in. A "no" holds for the
    /// version that gave it: an updated server may offer the key and is
    /// asked again.
    nonisolated static func keyOfferKnown(server: String) -> Bool {
        let kept = AppStorageKeys.string("subsonicKeyOffered.\(server)")
        return kept == "1" || kept == keyRefusal(server: server)
    }

    nonisolated static func noteKeyNotOffered(server: String) {
        AppStorageKeys.set(keyRefusal(server: server), for: "subsonicKeyOffered.\(server)")
    }

    /// The "no" of a server at the version it reports now.
    nonisolated private static func keyRefusal(server: String) -> String {
        "0@\(reportedVersion(server: server) ?? "")"
    }

    /// Forgets the key sign-in of a server: the mode chosen and the offer.
    nonisolated static func forgetKeyChoice(server: String) {
        AppStorageKeys.set(nil, for: "subsonicSignIn.\(server)")
        AppStorageKeys.set(nil, for: "subsonicKeyOffered.\(server)")
    }

    nonisolated static func noteKeyOffered(server: String) {
        AppStorageKeys.set("1", for: "subsonicKeyOffered.\(server)")
    }

    /// The type the server last reported about itself, kept per server
    /// address like the sign-in mode, so its name is known before the first
    /// answer after a launch.
    var reportedType: String? { Self.reportedType(server: signInServer) }

    nonisolated static func reportedType(server: String) -> String? {
        AppStorageKeys.string("subsonicType.\(server)")
    }

    /// The version the server last reported about itself, kept like the
    /// type. Together they decide whether Navidrome's new ids apply.
    nonisolated static func reportedVersion(server: String) -> String? {
        AppStorageKeys.string("subsonicServerVersion.\(server)")
    }

    nonisolated static func persistReportedVersion(_ version: String?, server: String) {
        guard let version, !version.isEmpty, version != reportedVersion(server: server) else { return }
        AppStorageKeys.set(version, for: "subsonicServerVersion.\(server)")
    }

    nonisolated static func persistReportedType(_ type: String?, server: String) {
        guard let type, !type.isEmpty, type != reportedType(server: server) else { return }
        AppStorageKeys.set(type, for: "subsonicType.\(server)")
    }

    /// THE reading of a typed server address, the one of every form
    /// (`ServerAddressSwitch.address(of:)`): trimmed, without a scheme as
    /// https, with a host. The client, the key of the server set up here and
    /// the address of its kept song list read it here, so a setting one of
    /// them takes the others take too (a "//host/rest" gave a key without a
    /// client).
    nonisolated static func address(_ setting: String) -> URL? { ServerAddressSwitch.address(of: setting) }

    init?(serverURL: String, username: String, password: Secret?, apiKey: Secret? = nil,
          keyTransportIsSafe: @escaping @Sendable (URL) -> Bool = SubsonicSignIn.keyTransportIsSafe) {
        guard let url = Self.address(serverURL), !username.isEmpty else { return nil }
        self.baseURL = url
        self.username = username
        self.password = password
        self.apiKey = apiKey
        self.keyTransportIsSafe = keyTransportIsSafe
    }

    nonisolated enum SubsonicError: LocalizedError, Equatable, ReportedStatus, SaysForeignRedirect {
        case badURL
        case network
        /// A write the server applies each time it arrives, and which
        /// surely never left this device.
        case neverSent
        /// No answer, with the number the system named (`URLError`).
        case unreached(Int)
        /// The server answered, but not to this device from here: a proxy
        /// that serves LAN, mesh or VPN only gives 403 from outside.
        case blockedHere
        /// An HTTP status of the TRANSPORT, kept apart from `api` on
        /// purpose. Subsonic carries its own failures in the BODY with its
        /// own numbers, and folding the two together would make one number
        /// space out of two that mean different things.
        case http(Int)
        /// The server redirects to another host, which was not asked: the
        /// sign-in stays with the server.
        case redirected(ForeignRedirect)
        case api(code: Int, message: String?)
        /// The server refused the token and offers key sign-in, but the
        /// address is plain http: the key would travel in clear text.
        case keySignInNeedsEncryption
        /// The server refused the token and offers key sign-in over an
        /// encrypted address: the person decides with the switch in the form.
        case keySignInOffered
        case decoding

        var errorDescription: String? {
            switch self {
            case .badURL: return String(localized: "Invalid server URL.")
            case .network, .neverSent, .unreached: return String(localized: "Cannot reach the server.")
            case .blockedHere: return String(localized: "The server is not reachable from this network.")
            // The status and the number of the answer stand behind the
            // sentence (`ErrorSentence.with`).
            case .http: return String(localized: "The server responded with an error.")
            case .redirected(let redirect): return redirect.sentence
            case .api(let code, let message):
                switch SubsonicSignIn.refusal(forCode: code) {
                case .wrongCredentials:
                    return String(localized: "Wrong username or password.")
                case .wrongKey:
                    return String(localized: "The server does not accept this key. Enter the key from the server's music settings as the password.")
                case .mechanismMismatch:
                    // A refused token reaches this sentence only from a
                    // server that offers no key sign-in (else the person
                    // is asked): Airsonic Advanced with a password stored
                    // as bcrypt or argon2 is the measured case. A clear text
                    // password in the query is never the way out, it lands
                    // in server logs.
                    return String(localized: "This server does not accept this way of signing in. Nextcloud Music needs the key from its music settings as the password; Airsonic needs the password stored with a decodable encoder.")
                case .noSignIn:
                    return String(localized: "The server is missing a required part of the request, such as the sign-in.")
                case nil:
                    return message ?? String(localized: "Server error.")
                }
            case .keySignInNeedsEncryption:
                return String(localized: "This server signs in with a key, which is only safe over an encrypted connection. Enter its https address.")
            case .keySignInOffered:
                return String(localized: "This server signs in with an API key from its settings, not with the account password.")
            case .decoding: return String(localized: "Unexpected server response.")
            }
        }

        var reportedCode: Int? {
            switch self {
            case .http(let code), .api(let code, _), .unreached(let code): return code
            default: return nil
            }
        }
        var foreignRedirect: ForeignRedirect? {
            if case .redirected(let redirect) = self { return redirect }
            return nil
        }
        /// Only the HTTP status: the number of Subsonic's answer (40, 70)
        /// is the server's word and the number of no answer the system's,
        /// not a status of the transfer.
        var reportedStatus: Int? {
            if case .http(let code) = self { return code }
            return nil
        }
    }

    /// What a transport status that is not a success means. Pure, so the
    /// sentence is decided once and can be driven by a case.
    ///
    /// Every status except 401 used to become "Cannot reach the server",
    /// so a server that answered 500 looked exactly like a dead network.
    ///
    /// A TRANSPORT 401 is not this protocol's way of saying "wrong
    /// password": it reports auth failures as an API code inside a 200
    /// envelope (40 wrong credentials, 41 token auth unsupported, see
    /// `RequestRetryPolicy.subsonicDecision`). A 401 on the wire is a door
    /// IN FRONT of the server asking for credentials of its own, and the
    /// most common shape of that is a proxy guarding a self-hosted server.
    /// Answering it with "Wrong username or password" would send someone
    /// to change a password that is correct, which is the exact damage
    /// this change was made against, one status code over.
    nonisolated static func failure(forStatus status: Int) -> SubsonicError {
        switch status {
        case 403: return .blockedHere
        default: return .http(status)
        }
    }

    // MARK: - Requests

    /// Builds `<base>/rest/<endpoint>.view` with auth + JSON params. The salt
    /// is fresh per call, as the protocol asks; a server does not remember
    /// it, so an address with its token signs in as long as the password holds.
    private func requestURL(_ endpoint: String, _ params: [String: String] = [:],
                            extraItems: [URLQueryItem] = []) -> URL? {
        // Every address here carries the sign-in, also those the player and
        // the picture loader take (`mediaURL`): none to a public plain
        // address without the consent.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else { return nil }
        let mode = signInMode
        let salt = mode == .token ? Self.randomSalt() : ""
        // The one door of the Subsonic secrets: the token of the password,
        // or the key of the request, from the person's own field where it is
        // filled, else from the password field, where an earlier version
        // stored the key. No stored secret asks as an empty one.
        let secret = mode == .apiKey && keyFilled ? apiKey : password
        let plain = secret?.reveal() ?? ""
        let token = mode == .token ? Self.md5Hex(plain + salt) : ""
        var comps = URLComponents(url: baseURL.appendingPathComponent("rest/\(endpoint).view"),
                                  resolvingAgainstBaseURL: false)
        var items = SubsonicSignIn.items(mode, username: username, secret: plain,
                                         token: token, salt: salt)
        items += [
            URLQueryItem(name: "v", value: apiVersion),
            URLQueryItem(name: "c", value: clientName),
            URLQueryItem(name: "f", value: "json"),
        ]
        items.append(contentsOf: params.map { URLQueryItem(name: $0.key, value: $0.value) })
        items.append(contentsOf: extraItems)
        comps?.setQuery(items)
        return comps?.url
    }

    /// Media URL (stream / cover). Same auth params, but returned for AVPlayer /
    /// image loading instead of decoded. `f=json` is harmless on binary endpoints.
    func mediaURL(_ endpoint: String, _ params: [String: String]) -> URL? {
        requestURL(endpoint, params)
    }

    /// Whether a failure is the server's word that the thing asked for is
    /// not there: HTTP 404 or 410, or Subsonic's code 70.
    nonisolated static func saysNotThere(_ error: Error) -> Bool {
        switch error as? SubsonicError {
        case .http(let code): return code == 404 || code == 410
        case .api(let code, _): return code == 70
        default: return false
        }
    }

    /// Whether a failed question is the server's answer about what was
    /// asked: the thing is not there (HTTP 404 or 410, Subsonic's code 70)
    /// or the body nothing reads. A busy or failing server (429, 5xx), any
    /// other code of the server, a cancelled request, a network that does
    /// not carry the question, or a request this device does not send says
    /// nothing about it, so it is asked again later.
    nonisolated static func isServersAnswer(_ error: Error) -> Bool {
        if case .decoding = error as? SubsonicError { return true }
        return saysNotThere(error)
    }

    /// A failure for a log line: the case and its number, never the
    /// server's message, which is free text.
    nonisolated static func logName(_ error: Error) -> String {
        guard let failure = error as? SubsonicError else { return FailureReason.of(error) }
        switch failure {
        case .http(let code): return "http=\(code)"
        case .redirected: return "redirected"
        case .api(let code, _): return "api=\(code)"
        case .badURL: return "badURL"
        case .network: return "network"
        case .neverSent: return "neverSent"
        case .unreached(let code): return "urlError=\(code)"
        case .blockedHere: return "blockedHere"
        case .keySignInNeedsEncryption: return "keySignInNeedsEncryption"
        case .keySignInOffered: return "keySignInOffered"
        case .decoding: return "decoding"
        }
    }

    /// Whether a call may go out again after an answer that leaves open
    /// whether it landed (`RequestRetryPolicy.fetch`): not a created list,
    /// songs appended, songs removed by position, or a reported play
    /// (`submission=true`); each counts every time it arrives. A rename, a
    /// star or a read may.
    nonisolated static func isRepeatable(_ endpoint: String, _ params: [String: String],
                                         extraItems: [URLQueryItem]) -> Bool {
        switch endpoint {
        case "createPlaylist": return false
        case "updatePlaylist":
            return !extraItems.contains { $0.name == "songIdToAdd" || $0.name == "songIndexToRemove" }
        case "scrobble": return params["submission"] != "true"
        default: return true
        }
    }

    private func get(_ endpoint: String, _ params: [String: String] = [:],
                     extraItems: [URLQueryItem] = []) async throws -> SubsonicBody {
        // Retry parity with the ABS client. Transient failures and the
        // 401 probe run INSIDE the shared policy fetch; on top the Subsonic
        // specialty: auth errors arrive as API code 40/41 in a 200 envelope,
        // so those get the SAME single probe before they count.
        // Nothing goes to a public plain address without the consent: the
        // token and its salt ride in every request.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else {
            let server = baseURL.host ?? ""
            throw CleartextRefusal(host: server)
        }
        // With the person's own key field filled, the server is asked
        // before the first sign-in whether it offers the key, once per
        // version: the answer is kept per server, so the field decides
        // from then on.
        if keyFilled, keyTransportIsSafe(baseURL), !Self.keyOfferKnown(server: signInServer) {
            switch try await keyOfferAnswer() {
            case true?: Self.noteKeyOffered(server: signInServer)
            case false?: Self.noteKeyNotOffered(server: signInServer)
            case nil: break
            }
        }
        var envelopeAuthAttempt = 0
        var versionRetried = false
        var signInRetried = false
        while true {
            // URL builds PER attempt. A version renegotiation must apply.
            guard let url = requestURL(endpoint, params, extraItems: extraItems) else { throw SubsonicError.badURL }
            // The token and the key ride in the address: a redirect takes
            // them along only on the server itself, and the key only where
            // it may travel.
            let server = baseURL
            let safeForKey: (@Sendable (URL) -> Bool)? = signInMode == .apiKey ? keyTransportIsSafe : nil
            let redirects = RedirectGuard { SignInReach.mayCarry(own: server, target: $0) && safeForKey?($0) != false }
            let repeatable = Self.isRepeatable(endpoint, params, extraItems: extraItems)
            let data: Data
            let http: HTTPURLResponse?
            do {
                (data, http) = try await RequestRetryPolicy.fetch(
                    URLRequest(url: url), redirects: redirects,
                    repeatable: repeatable)
            } catch {
                // Cancellation is never a domain error: a request torn down
                // because the user scrolled away must not surface as a
                // "network error" in the UI. Propagate it untranslated.
                if error.isCancellation { throw error }
                Logger.music.notice("SUBSONIC \(endpoint, privacy: .public) without an answer: \(FailureReason.of(error), privacy: .public)")
                Self.noteAttemptEnded(server: signInServer)
                RedirectFindings.shared.note(nil, server: server)
                if !repeatable, RequestRetryPolicy.neverLeft(error) { throw SubsonicError.neverSent }
                throw (error as? URLError).map { SubsonicError.unreached($0.code.rawValue) } ?? SubsonicError.network
            }
            let foreign = redirects.foreignRedirect(of: server)
            RedirectFindings.shared.note(foreign, server: server)
            if redirects.refused {
                Logger.music.error("subsonic redirect refused, another host or no longer encrypted: the sign-in stays with \(self.baseURL.host ?? "?", privacy: .public)")
                // The key's own sentence where the target is why, then the one
                // of another host; the way down to http ends below with the
                // status of the redirect.
                let target = http?.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0, relativeTo: url) }
                if let target, safeForKey?(target) == false {
                    Self.noteAttemptEnded(server: signInServer)
                    throw SubsonicError.keySignInNeedsEncryption
                }
                if let foreign {
                    Self.noteAttemptEnded(server: signInServer)
                    throw SubsonicError.redirected(foreign)
                }
            }
            if let status = http?.statusCode, !(200...299).contains(status) {
                // Survived the policy (incl. the HTTP-401 probe). Final.
                Self.noteAttemptEnded(server: signInServer)
                throw Self.failure(forStatus: status)
            }
            // Decode off-main. Album catalogs are large and this used to run on
            // the main actor (project default isolation). Same pattern as APIClient.
            let env: SubsonicEnvelope
            do {
                // detached because the decode is CPU work and the client is MainActor by default
                env = try await Task.detached(priority: .userInitiated, operation: {
                    // Regression guard: envelope decode stays off the main actor.
                    #if DEBUG
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    #endif
                    return try JSONDecoder().decode(SubsonicEnvelope.self, from: data)
                }).value
            } catch {
                Logger.music.error("SUBSONIC \(endpoint, privacy: .public) answer does not read: \(FailureReason.of(error), privacy: .public)")
                Self.noteAttemptEnded(server: signInServer)
                throw SubsonicError.decoding
            }
            let body = env.subsonicResponse
            Self.learn(from: body, server: signInServer)
            if let err = body.error {
                // Error 30 = incompatible protocol version (Booksonic caps at
                // 1.15.0): negotiate down ONCE, persist per server, retry.
                if err.code == 30, !versionRetried, apiVersion == Self.preferredVersion {
                    versionRetried = true
                    Self.persistNegotiated(Self.fallbackVersion, server: signInServer)
                    Logger.music.notice("subsonic version negotiated down to \(Self.fallbackVersion) for \(self.baseURL.host ?? "?", privacy: .public)")
                    continue
                }
                // A refused sign-in mode: back to the token ONCE, persisted
                // per server. The way to the key is the person's switch.
                if !signInRetried {
                    switch try await signInDecision(afterCode: err.code) {
                    case .retry(let next):
                        signInRetried = true
                        Self.persistSignIn(next, server: signInServer)
                        Logger.music.notice("subsonic sign-in negotiated to \(next.rawValue, privacy: .public) for \(self.baseURL.host ?? "?", privacy: .public)")
                        continue
                    case .needsEncryption:
                        Logger.music.notice("subsonic key sign-in offered but the address is not https, token kept for \(self.baseURL.host ?? "?", privacy: .public)")
                        throw SubsonicError.keySignInNeedsEncryption
                    case .offerKey:
                        Self.noteKeyOffered(server: signInServer)
                        Logger.music.notice("subsonic key sign-in offered, the person decides, token kept for \(self.baseURL.host ?? "?", privacy: .public)")
                        throw SubsonicError.keySignInOffered
                    case .stand:
                        break
                    }
                }
                if case .retry(let ms) = RequestRetryPolicy.subsonicDecision(
                    apiCode: err.code, attempt: envelopeAuthAttempt) {
                    envelopeAuthAttempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                    continue
                }
                throw SubsonicError.api(code: err.code, message: err.message)
            }
            guard body.status == "ok" else {
                throw SubsonicError.api(code: -1, message: body.status)
            }
            return body
        }
    }

    /// What follows an error code, by the pure rule. Only a refused token
    /// needs to know whether the server offers the key.
    private func signInDecision(afterCode code: Int) async throws -> SubsonicSignIn.Decision {
        let current = signInMode
        let offers = code == 41 && current == .token ? try await offersKeySignIn() : false
        return SubsonicSignIn.decision(afterCode: code, current: current, offersKeySignIn: offers,
                                       transportIsSafe: keyTransportIsSafe(baseURL), keyFilled: keyFilled)
    }

    /// A failed answer counts as "no key sign-in", so the refusal keeps its
    /// sentence.
    private func offersKeySignIn() async throws -> Bool {
        try await keyOfferAnswer() ?? false
    }

    /// Asks the server's OpenSubsonic extensions WITHOUT any sign-in: the
    /// list is public (measured on Nextcloud Music and on Navidrome). Nil
    /// when the answer does not read: a failure is no answer, and is not
    /// kept, and neither is one of another host. A cancellation propagates
    /// untranslated.
    private func keyOfferAnswer() async throws -> Bool? {
        var comps = URLComponents(url: baseURL.appendingPathComponent("rest/getOpenSubsonicExtensions.view"),
                                  resolvingAgainstBaseURL: false)
        comps?.setQuery([URLQueryItem(name: "v", value: apiVersion),
                             URLQueryItem(name: "c", value: clientName),
                             URLQueryItem(name: "f", value: "json")])
        guard let url = comps?.url, CleartextConsent.mayReach(baseURL.absoluteString) else { return false }
        do {
            let server = baseURL
            let redirects = RedirectGuard { SignInReach.mayCarry(own: server, target: $0) }
            let (data, _) = try await RequestRetryPolicy.fetch(URLRequest(url: url), redirects: redirects)
            guard !redirects.refused else {
                Logger.music.notice("subsonic extensions not read, \(self.baseURL.host ?? "?", privacy: .public) redirects to another host")
                return nil
            }
            let body = try JSONDecoder().decode(SubsonicEnvelope.self, from: data).subsonicResponse
            // The version this answer is from, before a "no" is kept under it.
            Self.persistReportedVersion(body.serverVersion, server: signInServer)
            return SubsonicSignIn.offersKeySignIn(body.openSubsonicExtensions ?? [])
        } catch {
            if error.isCancellation { throw error }
            Logger.music.notice("subsonic extensions unreadable for \(self.baseURL.host ?? "?", privacy: .public): \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    // MARK: - Endpoints

    /// Connectivity + credential check.
    func ping() async throws {
        _ = try await get("ping")
    }

    /// The server's top-level music folders. Everything else about the library
    /// assignment hangs off this answer, so an empty list means exactly "this
    /// server reports no folders". Never "we did not ask".
    func musicFolders() async throws -> [SourceLibrary] {
        let body = try await get("getMusicFolders")
        return (body.musicFolders?.musicFolder ?? []).compactMap { folder in
            guard let id = folder.id?.value else { return nil }
            return SourceLibrary(id: id, name: folder.name ?? id)
        }
    }

    /// The endpoints below narrow to ONE folder at a time (`musicFolderId`,
    /// API 1.11.0/1.12.0). A type can be fed by several folders, so the union is
    /// assembled here. Never by quietly using the first and dropping the rest.
    /// An empty list means "do not narrow", which is the whole-server answer.
    private func merging<T>(_ musicFolderIds: [String],
                            _ call: (String?) async throws -> [T]) async throws -> [T] {
        guard !musicFolderIds.isEmpty else { return try await call(nil) }
        var out: [T] = []
        for folderId in musicFolderIds { out += try await call(folderId) }
        return out
    }

    /// The most entries one list answer holds in this protocol
    /// (`getAlbumList2`, `getSongsByGenre`): a server answers no more,
    /// whatever is asked.
    nonisolated static let answerLimit = 500

    /// The lists of several folders as one, each entry once by its `id`:
    /// the heads of the lists are compared by `ordered`, or taken in turns
    /// where the list has no order of its own. Each folder's own order
    /// stays, so a longer start of the lists only adds behind what a
    /// shorter one gave, also where the server sorts by another rule than
    /// `ordered`. Pure.
    nonisolated static func union<T>(_ lists: [[T]], ordered: ((T, T) -> Bool)?,
                                     id: ((T) -> String)? = nil) -> [T] {
        var next = Array(repeating: 0, count: lists.count)
        var held: Set<String> = []
        var out: [T] = []
        while true {
            var best: Int?
            for list in lists.indices where next[list] < lists[list].count {
                guard let first = best else { best = list; continue }
                let isBefore = ordered.map { $0(lists[list][next[list]], lists[first][next[first]]) }
                    ?? (next[list] < next[first])
                if isBefore { best = list }
            }
            guard let best else { return out }
            let entry = lists[best][next[best]]
            next[best] += 1
            if let id, !held.insert(id(entry)).inserted { continue }
            out.append(entry)
        }
    }

    /// One page across several folders: the page `offset ..< offset + size`
    /// of their union, from each folder's list from its start. Pure.
    nonisolated static func pageAcross<T>(_ lists: [[T]], size: Int, offset: Int,
                                          ordered: ((T, T) -> Bool)?, id: ((T) -> String)? = nil) -> [T] {
        Array(union(lists, ordered: ordered, id: id).dropFirst(offset).prefix(max(0, size)))
    }

    /// A list from its start, in answers of at most `answerLimit`: `wanted`
    /// entries of it, or all of them. It ends at an answer shorter than
    /// asked, by what came, and at one that brings nothing new (a server
    /// that ignores where the answer starts). An answer that fails fails
    /// the list: a part is never handed on as the whole.
    private func fromStart<T: Decodable & Identifiable>(
        _ wanted: Int = .max, _ ask: (_ offset: Int, _ size: Int) async throws -> SubsonicPage<T>
    ) async throws -> [T] where T.ID == String {
        var items: [T] = []
        var held: Set<String> = []
        var offset = 0
        while items.count < wanted {
            let size = min(Self.answerLimit, wanted - items.count)
            let answer = try await ask(offset, size)
            let fresh = answer.items.filter { held.insert($0.id).inserted }
            items += fresh
            offset += answer.received
            if answer.received < size { break }
            if fresh.isEmpty, !answer.items.isEmpty {
                Logger.music.error("SUBSONIC list ends at \(items.count): a full answer brought nothing new")
                break
            }
        }
        return items
    }

    /// One page of a list that several folders can feed. Without a folder
    /// or with one the server pages itself. Several are read from their
    /// start up to the end of the page and put together (`pageAcross`): the
    /// offset counts in their union, and a page is short only at its end.
    private func pageOfFolders<T: Decodable & Identifiable>(
        _ musicFolderIds: [String], size: Int, offset: Int, ordered: ((T, T) -> Bool)?,
        _ ask: (_ folderId: String?, _ offset: Int, _ size: Int) async throws -> SubsonicPage<T>
    ) async throws -> SubsonicPage<T> where T.ID == String {
        guard musicFolderIds.count > 1 else { return try await ask(musicFolderIds.first, offset, size) }
        var lists: [[T]] = []
        for folderId in musicFolderIds {
            lists.append(try await fromStart(offset + size) { try await ask(folderId, $0, $1) })
        }
        return SubsonicPage(items: Self.pageAcross(lists, size: size, offset: offset, ordered: ordered, id: { $0.id }),
                            dropped: 0)
    }

    /// The articles a server leaves out of its order (Navidrome's list).
    private nonisolated static let articles: Set<String> =
        ["the", "el", "la", "los", "las", "le", "les", "os", "as", "o", "a"]

    /// Whether a name comes before another where the lists of several
    /// folders are put together. A server sorts with or without the article,
    /// and does not say which: the earlier of the two places counts. A name
    /// taken for later than it stands would hold back its whole folder; one
    /// taken for earlier comes when its folder reaches it.
    nonisolated static func nameBefore(_ a: String?, _ b: String?) -> Bool {
        func place(_ name: String) -> String {
            let words = name.split(separator: " ", maxSplits: 1)
            guard words.count == 2, articles.contains(words[0].lowercased()) else { return name }
            let bare = String(words[1])
            return bare.localizedStandardCompare(name) == .orderedAscending ? bare : name
        }
        return place(a ?? "").localizedStandardCompare(place(b ?? "")) == .orderedAscending
    }

    /// The order of an album list by its type, for the page across folders.
    nonisolated static func albumOrder(type: String) -> ((SubsonicAlbum, SubsonicAlbum) -> Bool)? {
        switch type {
        case "alphabeticalByName": return { nameBefore($0.name, $1.name) }
        case "alphabeticalByArtist":
            return { $0.artist == $1.artist ? nameBefore($0.name, $1.name) : nameBefore($0.artist, $1.artist) }
        default: return nil
        }
    }

    /// One answer of an album list, of the whole library or of one folder,
    /// with how many came: for a caller that ends at a short page, which
    /// must not end at a page that lost an entry for want of an id. `genre`
    /// belongs to the type `byGenre`.
    func albumListPage(type: String, size: Int, offset: Int, musicFolderId: String? = nil,
                       genre: String? = nil) async throws -> SubsonicPage<SubsonicAlbum> {
        var params = ["type": type, "size": String(size), "offset": String(offset)]
        if let genre { params["genre"] = genre }
        if let musicFolderId { params["musicFolderId"] = musicFolderId }
        let list = try await get("getAlbumList2", params).albumList2
        return SubsonicPage(items: list?.album, dropped: list?.albumDropped ?? 0)
    }

    /// Every album of the library or of the folders given, by name, however
    /// many answers that takes.
    func wholeAlbumList(musicFolderIds: [String] = []) async throws -> [SubsonicAlbum] {
        let type = "alphabeticalByName"
        var lists: [[SubsonicAlbum]] = []
        for folderId in musicFolderIds.isEmpty ? [nil] : musicFolderIds.map(Optional.some) {
            lists.append(try await fromStart {
                try await albumListPage(type: type, size: $1, offset: $0, musicFolderId: folderId)
            })
        }
        return Self.union(lists, ordered: Self.albumOrder(type: type), id: { $0.id })
    }

    /// A page of albums. `type`: newest | recent | frequent | alphabeticalByName …
    /// Several folders are put together as one page (`pageOfFolders`).
    func albumList2(type: String, size: Int = 100, offset: Int = 0,
                    musicFolderIds: [String] = []) async throws -> [SubsonicAlbum] {
        try await albumList2Counted(type: type, size: size, offset: offset, musicFolderIds: musicFolderIds).items
    }

    /// `albumList2` with how many came, for a caller that pages on.
    func albumList2Counted(type: String, size: Int = 100, offset: Int = 0,
                           musicFolderIds: [String] = []) async throws -> SubsonicPage<SubsonicAlbum> {
        try await pageOfFolders(musicFolderIds, size: size, offset: offset, ordered: Self.albumOrder(type: type)) {
            try await albumListPage(type: type, size: $2, offset: $1, musicFolderId: $0)
        }
    }

    /// One album with its track list.
    func album(id: String) async throws -> SubsonicAlbum? {
        try await get("getAlbum", ["id": id]).album
    }

    /// All artists (indexed A to Z), of the whole library or of the folders
    /// given; an artist two folders hold stands once.
    func artists(musicFolderIds: [String] = []) async throws -> [SubsonicArtist] {
        var lists: [[SubsonicArtist]] = []
        for folderId in musicFolderIds.isEmpty ? [nil] : musicFolderIds.map(Optional.some) {
            let body = try await get("getArtists", folderId.map { ["musicFolderId": $0] } ?? [:])
            lists.append((body.artists?.index ?? []).flatMap { $0.artist ?? [] })
        }
        return Self.union(lists, ordered: { Self.nameBefore($0.name, $1.name) }, id: { $0.id })
    }

    /// One artist with its albums.
    func artist(id: String) async throws -> SubsonicArtist? {
        try await get("getArtist", ["id": id]).artist
    }

    /// Alphabetical song list page (music tab "Titles" entry). Subsonic has no
    /// dedicated all-songs endpoint; `search3` with an empty query is the
    /// de-facto standard for it (Navidrome & co. return the full library,
    /// or the one folder named).
    func songList(offset: Int, size: Int, musicFolderId: String? = nil) async throws -> SubsonicPage<SubsonicSong> {
        var params = [
            "query": "",
            "albumCount": "0",
            "artistCount": "0",
            "songCount": String(size),
            "songOffset": String(offset),
        ]
        if let musicFolderId { params["musicFolderId"] = musicFolderId }
        let body = try await get("search3", params)
        return SubsonicPage(items: body.searchResult3?.song, dropped: body.searchResult3?.songDropped ?? 0)
    }

    /// How many songs the server holds and when it last scanned
    /// (getScanStatus): the question whether a kept song list can be stale.
    func scanStatus() async throws -> SubsonicScanStatus? {
        try await get("getScanStatus").scanStatus
    }

    /// Server genres with song/album counters (getGenres).
    func genres() async throws -> [SubsonicGenre] {
        try await get("getGenres").genres?.genre ?? []
    }

    /// Albums of ONE genre, paged (getAlbumList2 type=byGenre), with how
    /// many came. The list names no order, so folders are taken in turns.
    func albumsByGenre(genre: String, size: Int = 100, offset: Int = 0,
                       musicFolderIds: [String] = []) async throws -> SubsonicPage<SubsonicAlbum> {
        try await pageOfFolders(musicFolderIds, size: size, offset: offset, ordered: nil) {
            try await albumListPage(type: "byGenre", size: $2, offset: $1, musicFolderId: $0, genre: genre)
        }
    }

    /// Songs of ONE genre, paged (getSongsByGenre), with how many came.
    func songsByGenre(genre: String, count: Int, offset: Int,
                      musicFolderIds: [String] = []) async throws -> SubsonicPage<SubsonicSong> {
        try await pageOfFolders(musicFolderIds, size: count, offset: offset, ordered: nil) { folderId, offset, size in
            var params = ["genre": genre, "count": String(size), "offset": String(offset)]
            if let folderId { params["musicFolderId"] = folderId }
            let list = try await get("getSongsByGenre", params).songsByGenre
            return SubsonicPage(items: list?.song, dropped: list?.songDropped ?? 0)
        }
    }

    /// `musicFolderId` since API 1.12.0. A search from the Music tab must not
    /// answer with audiobooks and the other way round. The composite result is
    /// merged field by field, so the union rule stays the same as everywhere.
    func search3(query: String, albumCount: Int = 40, songCount: Int = 40,
                 artistCount: Int = 20, musicFolderIds: [String] = []) async throws -> SubsonicSearchResult3 {
        var artists: [SubsonicArtist] = []
        var albums: [SubsonicAlbum] = []
        var songs: [SubsonicSong] = []
        let pages: [SubsonicSearchResult3] = try await merging(musicFolderIds) { folderId in
            var params = [
                "query": query,
                "albumCount": String(albumCount),
                "songCount": String(songCount),
                "artistCount": String(artistCount),
            ]
            if let folderId { params["musicFolderId"] = folderId }
            let body = try await self.get("search3", params)
            return [body.searchResult3 ?? SubsonicSearchResult3(artist: nil, album: nil, song: nil)]
        }
        for page in pages {
            artists += page.artist ?? []
            albums += page.album ?? []
            songs += page.song ?? []
        }
        return SubsonicSearchResult3(artist: artists, album: albums, song: songs)
    }

    func playlists() async throws -> [SubsonicPlaylist] {
        let list = try await get("getPlaylists").playlists?.playlist ?? []
        return list
    }

    func playlist(id: String) async throws -> SubsonicPlaylist? {
        try await get("getPlaylist", ["id": id]).playlist
    }

    /// Create a server playlist. Newer servers echo the created playlist
    /// (with its id) in the response; older ones return an empty body.
    func createPlaylist(name: String) async throws -> SubsonicPlaylist? {
        try await get("createPlaylist", ["name": name]).playlist
    }

    /// Add songs to an existing playlist (Subsonic `updatePlaylist`, repeated
    /// `songIdToAdd`). Removal is index-based in Subsonic and deferred.
    func updatePlaylist(id: String, songIdsToAdd: [String]) async throws {
        try await MusicAddressParts.add(songIdsToAdd) { part in
            _ = try await get("updatePlaylist", ["playlistId": id], extraItems: Self.addSongItems(part))
        }
    }

    /// Rename a playlist (Subsonic `updatePlaylist` with `name`).
    func renamePlaylist(id: String, name: String) async throws {
        _ = try await get("updatePlaylist", ["playlistId": id, "name": name])
    }

    /// Remove songs by INDEX (Subsonic semantics: `songIndexToRemove` refers
    /// to positions in the CURRENT playlist order. Resolved server-side in
    /// one call, so indices never shift mid-removal).
    func removePlaylistSongs(id: String, indices: [Int]) async throws {
        guard !indices.isEmpty else { return }
        _ = try await get("updatePlaylist", ["playlistId": id],
                          extraItems: Self.removeIndexItems(indices))
    }

    func deletePlaylist(id: String) async throws {
        _ = try await get("deletePlaylist", ["id": id])
    }

    /// Pure (tested): the repeated `songIndexToRemove` items. ONE request
    /// carries all indices, so Subsonic resolves them against the same
    /// snapshot (the duplicate-song case stays index-precise).
    nonisolated static func removeIndexItems(_ indices: [Int]) -> [URLQueryItem] {
        indices.map { URLQueryItem(name: "songIndexToRemove", value: String($0)) }
    }

    /// Pure (tested): the repeated `songIdToAdd` query items for `updatePlaylist`.
    nonisolated static func addSongItems(_ songIds: [String]) -> [URLQueryItem] {
        songIds.map { URLQueryItem(name: "songIdToAdd", value: $0) }
    }

    /// Marks a song as played (Last.fm/ListenBrainz scrobble on servers that
    /// support it). `submission=false` would be a "now playing" ping. `heardMs`
    /// is the moment of a play sent later, in milliseconds since 1970;
    /// without it the server takes the moment the request arrives.
    func scrobble(id: String, submission: Bool = true, heardMs: Double? = nil) async throws {
        var params = ["id": id, "submission": submission ? "true" : "false"]
        if let moment = heardMs.flatMap({ WholeNumber.of($0.rounded()) }) { params["time"] = String(moment) }
        _ = try await get("scrobble", params)
    }

    func star(id: String, starred: Bool) async throws {
        _ = try await get(starred ? "star" : "unstar", ["id": id])
    }

    /// Starred albums (favorites).
    func starredAlbums(musicFolderIds: [String] = []) async throws -> [SubsonicAlbum] {
        try await merging(musicFolderIds) { folderId in
            var params: [String: String] = [:]
            if let folderId { params["musicFolderId"] = folderId }
            return try await get("getStarred2", params).starred2?.album ?? []
        }
    }

    // MARK: - OpenSubsonic metadata. All best-effort: servers without
    // configured agents legitimately return empty objects.

    /// Artist biography, image URLs and similar artists.
    func artistInfo(id: String) async throws -> SubsonicArtistInfo? {
        try await get("getArtistInfo2", ["id": id]).artistInfo2
    }

    /// Album notes/description.
    func albumInfo(id: String) async throws -> SubsonicAlbumInfo? {
        try await get("getAlbumInfo2", ["id": id]).albumInfo
    }

    /// The artist's most popular songs (agent-backed; by artist NAME).
    func topSongs(artist: String, count: Int = 10) async throws -> [SubsonicSong] {
        try await get("getTopSongs", ["artist": artist, "count": String(count)]).topSongs?.song ?? []
    }

    /// OpenSubsonic structured lyrics for one song (synced when available).
    func lyrics(songId: String) async throws -> [SubsonicStructuredLyrics] {
        try await get("getLyricsBySongId", ["id": songId]).lyricsList?.structuredLyrics ?? []
    }

    /// One song by id (used for tap-to-play on top songs).
    func song(id: String) async throws -> SubsonicSong? {
        try await get("getSong", ["id": id]).song
    }

    /// When a song was played last. A song nobody heard has neither date nor
    /// count at Navidrome (measured at 0.64.2 to 0.66.0). OpenSubsonic lets
    /// a server leave the date out always, so elsewhere none says nothing.
    func lastPlay(of id: String) async throws -> LastPlay {
        let answer = try await get("getSong", ["id": id])
        guard let song = answer.song else { return .unnamed }
        guard let played = song.played else { return song.playCount == 0 || answer.type == "navidrome" ? .never : .unnamed }
        return ServerTimestamp.milliseconds(played).map { .at(ms: $0) } ?? .unnamed
    }

    /// A random set of songs across the library. The pool for whole-library
    /// shuffle. `size` is capped server-side (Subsonic max is 500).
    func randomSongs(size: Int = 100, musicFolderIds: [String] = []) async throws -> [SubsonicSong] {
        try await merging(musicFolderIds) { folderId in
            var params = ["size": String(size)]
            if let folderId { params["musicFolderId"] = folderId }
            return try await get("getRandomSongs", params).randomSongs?.song ?? []
        }
    }

    // MARK: - Bookmarks (play-position sync. Playlist continue-listening)

    /// All of the user's play-position bookmarks (song + position + comment).
    func getBookmarks() async throws -> [SubsonicBookmark] {
        try await get("getBookmarks").bookmarks?.bookmark ?? []
    }

    /// Create/replace the bookmark for a song (Subsonic keeps one per song per
    /// user). `comment` carries the enclosing playlist item id (Mär context).
    func createBookmark(songId: String, positionMs: Int, comment: String) async throws {
        _ = try await get("createBookmark",
                          ["id": songId, "position": String(max(0, positionMs)), "comment": comment])
    }

    /// Delete a song's bookmark (used when playback moves on to the next song).
    func deleteBookmark(songId: String) async throws {
        _ = try await get("deleteBookmark", ["id": songId])
    }

    // MARK: - Helpers

    private static func randomSalt() -> String {
        // 8 random bytes hex. Enough entropy for a per-request salt.
        (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    private static func md5Hex(_ string: String) -> String {
        Insecure.MD5.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
