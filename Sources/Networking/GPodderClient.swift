// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// HTTP client for the gpodder sync API (mygpo protocol) as spoken by oPodSync
/// and gpodder.net, and for the app "GPodder Sync" of a Nextcloud, which has
/// paths and forms of its own (`GPodderClient+Nextcloud.swift`). Auth: HTTP
/// Basic (at the API login also sets a session cookie, sent along by the
/// shared cookie store). Pure transport. The reconcile logic lives in
/// `GPodderSync`.
enum GPodderError: Error, LocalizedError, ReportedStatus, SaysForeignRedirect {
    case badURL, network, status(Int), badPayload
    /// A 401 or 403 that survived the login retry: the credentials, or a
    /// block on this network. The number rides along.
    case signIn(Int)
    /// Basic auth cannot carry a colon in the user name (RFC 7617): the
    /// server would split the name there. Nothing is sent.
    case colonInUserName
    /// A Nextcloud without the app that keeps podcasts.
    case appMissing
    /// A Nextcloud that switched the account off: no password helps.
    case accountDisabled
    /// A Nextcloud that takes no sign-in for a while, the right one neither.
    case tooManyAttempts
    /// A change the server answered with yes and does not show.
    case notKept
    /// A server that has no sign-in in the browser.
    case noBrowserSignIn
    /// A sign-in in the browser that would lead to another host, or away
    /// from https.
    case signInElsewhere
    /// Nobody allowed the sign-in in the browser in time.
    case signInRanOut
    /// Another host was named for the request, and the way ends there.
    case redirected(ForeignRedirect)
    var errorDescription: String? {
        switch self {
        case .colonInUserName: return String(localized: "A gpodder username cannot contain a colon.")
        case .badURL: return String(localized: "Invalid server URL.")
        case .network: return String(localized: "Cannot reach the gpodder server.")
        // The status stands behind the sentence (`ErrorSentence.with`).
        case .status: return String(localized: "The server responded with an error.")
        case .notKept: return String(localized: "The server did not keep the change. Try again later.")
        case .appMissing: return String(localized: "Your Nextcloud needs the app “GPodder Sync”. Turn it on there, then try again.")
        case .accountDisabled: return String(localized: "This account is locked on the server. Ask whoever runs the server.")
        case .noBrowserSignIn: return String(localized: "This server does not work with the browser. Enter your username and password above.")
        case .signInElsewhere: return String(localized: "Your Nextcloud sent Mär to another address, so Mär stopped. In Nextcloud, under Security, create an app password. Enter it above with your username.")
        case .redirected(let redirect): return redirect.sentence
        case .signInRanOut: return String(localized: "Signing in took too long. Please start again.")
        case .tooManyAttempts: return String(localized: "The server is not taking sign-ins right now. Try again in a few minutes.")
        case .signIn: return String(localized: "The gpodder server rejected the login.")
        // A 2xx with an unreadable body (captive portal, proxy login page)
        // is an error, never "0 subscriptions", which would arm the
        // mass-delete guard.
        case .badPayload: return String(localized: "The server response could not be read.")
        }
    }

    var reportedCode: Int? {
        switch self {
        case .status(let code), .signIn(let code): return code
        case .appMissing: return 404
        case .accountDisabled: return 401
        case .tooManyAttempts: return 429
        default: return nil
        }
    }

    /// The same number: both carry an HTTP status.
    var reportedStatus: Int? { reportedCode }

    var foreignRedirect: ForeignRedirect? {
        if case .redirected(let redirect) = self { return redirect }
        return nil
    }
}

/// An episode action from the server response (`GET episodes`).
struct GPodderEpisodeAction: Codable, Equatable {
    let podcast: String?     // feed URL
    let episode: String?     // enclosure URL
    let action: String?      // "play" | "download" | "delete" | "new"
    let timestamp: String?   // ISO 8601, without timezone
    let position: Int?       // current position (s)
    let total: Int?          // total duration (s)
    let started: Int?
}

struct GPodderConfig {
    let baseURL: URL
    let username: String
    /// Nil only before a sign-in in the browser, which asks without one.
    let password: Secret?
    let deviceId: String
}

final class GPodderClient {
    let config: GPodderConfig
    /// Whether the person started what this client asks: only then a sign-in
    /// a Nextcloud refused is tried again.
    let byPerson: Bool
    /// Whether the person agreed to send to this address in the open, for a
    /// request after the consent went with the account (`NextcloudSignIn.giveBack`).
    let isAgreed: Bool
    /// Whether the server is a Nextcloud, as far as it was asked.
    var isNextcloud: Bool
    /// Whether a path of the gpodder API answered this client.
    var answersAPI = false

    init(config: GPodderConfig, byPerson: Bool = false, isAgreed: Bool = false) {
        self.config = config
        self.isAgreed = isAgreed
        self.byPerson = byPerson
        isNextcloud = Self.isKnownNextcloud(config.baseURL)
    }

    // MARK: - Public API

    /// Register THIS device (idempotent upsert in the gpodder API): required
    /// by stricter servers (PodFetch/Pinepods/Nextcloud) that 404 unknown
    /// device ids; oPodSync creates devices implicitly, so this is additive.
    func registerDevice(caption: String) async throws {
        let body = try JSONBody.data([
            "caption": caption, "type": "mobile",
        ])
        var req = try request("api/2/devices/\(Self.segment(config.username))/\(Self.segment(config.deviceId)).json",
                              method: "POST")
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await send(req)
    }

    /// Removes the cookies the server's own host set: its login cookie
    /// would answer for the account that was left. Its name differs from
    /// server to server, and whatever else the host set, on any port, it
    /// sets again. A cookie that names its domain carries a dot before it.
    static func forgetCookies(of server: URL, store: HTTPCookieStorage? = HTTP.cookieStore(.cookies)) {
        guard let store, let host = server.host?.lowercased() else { return }
        for cookie in store.cookies ?? [] where cookie.domain.lowercased().trimmingPrefix(".") == host { store.deleteCookie(cookie) }
    }

    /// Login via Basic auth → session cookie. Throws on wrong credentials.
    /// A Nextcloud has no way to sign in alone: its list is asked for.
    func login() async throws {
        try await spoken {
            _ = try await send(request("api/2/auth/\(Self.segment(config.username))/login.json", method: "POST"),
                               allowAuthRetry: false)
        } nextcloud: {
            _ = try await nextcloudSubscriptions()
        }
    }

    /// Full current subscription list of this device (URLs). An unreadable
    /// 2xx body THROWS (`badPayload`). "connection went weird" must never
    /// read as "the user has no subscriptions" (the mass-delete guard stays
    /// as the second line for the REAL empty list).
    func subscriptions() async throws -> [String] {
        let data = try await spoken { try await send(request(subsPath, method: "GET")) } nextcloud: { try await nextcloudSubscriptions() }
        return try Self.logged(data, label: "subscriptions") { try Self.parseSubscriptions($0) }
    }

    /// Whether the server's answer about changes covers every device of the
    /// account. gpodder.net keeps the changes per device.
    var answersForEveryDevice: Bool { config.baseURL.host() != nil && !isGpodderNet }

    var isGpodderNet: Bool {
        guard let host = config.baseURL.host()?.lowercased() else { return false }
        return host == "gpodder.net" || host.hasSuffix(".gpodder.net")
    }

    /// What changed in the subscriptions since a moment of the server's
    /// clock, in seconds. An answer of another form throws.
    func subscriptionChanges(since: Int) async throws -> GPodderSubscriptionChanges {
        let data = try await spoken {
            try await send(request(subsPath, method: "GET", query: [URLQueryItem(name: "since", value: String(since))]))
        } nextcloud: {
            try await nextcloudSubscriptions(since: since)
        }
        return try Self.logged(data, label: "subscription changes") { try Self.parseChanges($0) }
    }

    /// Upload subscription changes (add/remove of feed URLs).
    func uploadSubscriptions(add: [String], remove: [String]) async throws {
        try await spoken {
            let body = try JSONBody.data(["add": add, "remove": remove])
            _ = try await send(request(subsPath, method: "POST", body: body))
        } nextcloud: {
            try await changeNextcloudSubscriptions(add: add, remove: remove)
        }
    }

    /// What an upload did not change at a Nextcloud, whose yes does not say
    /// that it kept something, in the compared form: read from its list right
    /// after. Another podcast of the same form that stays is no removal the
    /// server refused. Nothing for every other server.
    func notKept(add: [String], remove: [String]) async throws -> (add: Set<String>, remove: Set<String>) {
        guard isNextcloud else { return ([], []) }
        let held = try await subscriptions()
        let places = Set(held.map(GPodderUnsubscribe.place))
        return (Set(add.map(GPodderVisibleSubscriptions.form)).subtracting(held.map(GPodderVisibleSubscriptions.form)),
                Set(remove.filter { places.contains(GPodderUnsubscribe.place(of: $0)) }.map(GPodderVisibleSubscriptions.form)))
    }

    /// Episode actions since `since` (0 = everything). Returns actions + new marker.
    /// A Nextcloud is always asked for everything and moves no marker.
    func episodeActions(since: Int) async throws -> (actions: [GPodderEpisodeAction], timestamp: Int) {
        try await spoken {
            let data = try await send(request(
                "api/2/episodes/\(Self.segment(config.username)).json",
                method: "GET",
                query: [URLQueryItem(name: "since", value: String(since))]
            ))
            return try Self.decodeActions(data)
        } nextcloud: {
            let actions = try await nextcloudActions()
            return (actions, 0)
        }
    }

    /// The answer of `GET episodes` read one action at a time: a number
    /// with a fraction is rounded, and an action with a field of another
    /// type costs only itself. A body that is not the answer at all (no
    /// object, no list, no marker) still throws: unreadable is not empty.
    static func decodeActions(_ data: Data) throws -> (actions: [GPodderEpisodeAction], timestamp: Int) {
        // bearable, because a body that is no JSON throws `badPayload` right below
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = top["actions"] as? [Any],
              let timestamp = wholeNumber(top["timestamp"]) else {
            throw GPodderError.badPayload
        }
        var actions: [GPodderEpisodeAction] = []
        var dropped = 0
        for row in rows {
            guard let fields = row as? [String: Any], let action = Self.action(fields) else { dropped += 1; continue }
            actions.append(action)
        }
        if dropped > 0 { Logger.gpodder.notice("gpodder episode actions dropped=\(dropped) of \(rows.count): a field of another type") }
        return (actions, timestamp)
    }

    /// One action, or nil when a field it names holds another type.
    private static func action(_ fields: [String: Any]) -> GPodderEpisodeAction? {
        func text(_ key: String) -> String?? {
            guard let value = fields[key], !(value is NSNull) else { return .some(nil) }
            return (value as? String).map { .some($0) }
        }
        func number(_ key: String) -> Int?? {
            guard let value = fields[key], !(value is NSNull) else { return .some(nil) }
            return wholeNumber(value).map { .some($0) }
        }
        guard let podcast = text("podcast"), let episode = text("episode"), let action = text("action"),
              let timestamp = text("timestamp"), let position = number("position"), let total = number("total"),
              let started = number("started") else { return nil }
        return GPodderEpisodeAction(podcast: podcast, episode: episode, action: action, timestamp: timestamp,
                                    position: position, total: total, started: started)
    }

    /// A JSON number as a whole number, rounded; nil for anything else
    /// (a Bool is no number here) or a value the device cannot count.
    private static func wholeNumber(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return WholeNumber.of(number.doubleValue.rounded())
    }

    /// Upload episode actions. Returns the new server marker.
    @discardableResult
    func uploadEpisodeActions(_ actions: [[String: Any]]) async throws -> Int {
        guard !actions.isEmpty else { return 0 }
        return try await spoken { try await uploadToAPI(actions) } nextcloud: {
            try await uploadNextcloudActions(actions)
            return 0
        }
    }

    /// Upload one stand, heard at `heardAtMs`. A Nextcloud keeps what was
    /// written last, so it is asked first whether it holds a newer one, and
    /// `stillCounts` whether this one still goes.
    func uploadStand(_ action: [String: Any], heardAtMs: Double, stillCounts: () -> Bool = { true }) async throws {
        try await spoken { _ = try await uploadToAPI([action]) } nextcloud: {
            try await uploadNextcloudStand(action, heardAtMs: heardAtMs, stillCounts: stillCounts)
        }
    }

    private func uploadToAPI(_ actions: [[String: Any]]) async throws -> Int {
        let body = try JSONBody.data(actions)
        // Each arrival stores the actions again: sent once after an answer
        // that leaves open whether they landed.
        let data = try await send(request("api/2/episodes/\(Self.segment(config.username)).json",
                                          method: "POST", body: body), repeatable: false)
        // bearable, because the POST itself SUCCEEDED. Throwing
        // on a broken timestamp body would falsely fail the upload. Marker 0
        // only widens the next fetch window (idempotent), it deletes nothing.
        return (try? JSONDecoder().decode(TimestampResp.self, from: data))?.timestamp ?? 0
    }

    // MARK: - Internal

    private var subsPath: String {
        "api/2/subscriptions/\(Self.segment(config.username))/\(Self.segment(config.deviceId)).json"
    }

    func request(_ path: String, method: String,
                         query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        guard let url = Self.address(base: config.baseURL, path: path, query: query) else { throw GPodderError.badURL }
        guard let password = config.password else { throw GPodderError.signIn(401) }
        guard let authorization = Self.basicAuthorization(user: config.username, password: password) else {
            throw GPodderError.colonInUserName
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    /// One question over the wire, whatever the server speaks. It follows a
    /// redirect only where the sign-in may go: what another host answers says
    /// nothing about the sign-in or the server, and is not even asked for.
    func exchange(_ req: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        // Nothing goes to a public plain address without the consent: the
        // password rides in every request (Basic).
        guard isAgreed || CleartextConsent.mayReach(config.baseURL.absoluteString) else {
            throw CleartextRefusal(host: config.baseURL.host ?? "")
        }
        // The cookie lane: session-based servers keep their login this way.
        // No door-side retry: this client runs its own loop, which knows
        // that a 401 may mean "log in first" and retries after the login.
        let own = config.baseURL
        let redirects = RedirectGuard { SignInReach.mayCarry(own: own, target: $0) }
        let answer: (Data, HTTPURLResponse?)
        do {
            answer = try await HTTP.data(for: req, lane: .cookies, retry: false, redirects: redirects)
        } catch {
            if !error.isCancellation { RedirectFindings.shared.note(nil, server: own) }
            throw error
        }
        let foreign = redirects.foreignRedirect(of: own)
        RedirectFindings.shared.note(foreign, server: own)
        if redirects.refused {
            Logger.gpodder.error("GPODDER redirect refused, another host or no longer encrypted: the sign-in stays with \(own.host ?? "-", privacy: .public)")
        }
        if let foreign { throw GPodderError.redirected(foreign) }
        return answer
    }

    /// `repeatable: false` for a write the server stores each time it
    /// arrives: no second round after a dropped connection or a 5xx. The
    /// login retry after a 401 stays, nothing was stored there.
    @discardableResult
    private func send(_ req: URLRequest, allowAuthRetry: Bool = true, attempt: Int = 0,
                      repeatable: Bool = true) async throws -> Data {
        let (data, resp): (Data, HTTPURLResponse?)
        do { (data, resp) = try await exchange(req) }
        catch {
            // Transient network errors (timeout, connection dropped) are tried
            // again by the shared policy: a brief server hiccup should not fail
            // the whole reconcile. A real offline error is not retried, and a
            // cancellation during the wait propagates.
            if case .retry(let ms) = RequestRetryPolicy.decide(status: nil, urlErrorCode: (error as? URLError)?.code.rawValue,
                                                               attempt: attempt, repeatable: repeatable) {
                try await Self.pause(ms: ms)
                return try await send(req, allowAuthRetry: allowAuthRetry, attempt: attempt + 1, repeatable: repeatable)
            }
            throw Self.doorFailure(error)
        }
        guard let http = resp else { throw GPodderError.network }
        // A refusal in the form of a Nextcloud that is one is final: it
        // counts refusals and locks out.
        if http.statusCode == 401, !answersAPI, NextcloudServer.message(data) != nil, try await recognisesNextcloud() == true {
            throw refused(with: data)
        }
        // 401 with plain basic auth: some servers (e.g. gpodder.net) first want
        // a login → session cookie. Log in once and retry.
        if http.statusCode == 401, allowAuthRetry {
            try await login()
            return try await send(req, allowAuthRetry: false, attempt: attempt, repeatable: repeatable)
        }
        // Transient server errors (rate limit, 5xx) by the shared policy; a
        // 401 has had its login above and is final here.
        if http.statusCode != 401,
           case .retry(let ms) = RequestRetryPolicy.decide(status: http.statusCode, urlErrorCode: nil,
                                                           attempt: attempt, repeatable: repeatable) {
            try await Self.pause(ms: ms)
            return try await send(req, allowAuthRetry: allowAuthRetry, attempt: attempt + 1, repeatable: repeatable)
        }
        guard (200..<300).contains(http.statusCode) else {
            // What survived the ladder above is final: a 401 has had its
            // login retry, a 429 its two waits. Only the refusal has a
            // sentence of its own; every other answer keeps its number.
            switch StatusMeaning.from(status: http.statusCode) {
            case .signIn: throw GPodderError.signIn(http.statusCode)
            case .notFound, .throttled, .server: throw GPodderError.status(http.statusCode)
            }
        }
        return data
    }

    /// The wait of the shared policy before a retry.
    static func pause(ms: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
    }

    /// What a failure of the door becomes in this client: a cancellation, a
    /// host's rest (`EndedUnasked`) and a failed TLS stay what they are, so
    /// a cancelled round says nothing and a refused certificate is named;
    /// only the rest is `network`. Every failure used to become `network`.
    /// Pure.
    nonisolated static func doorFailure(_ error: Error) -> Error {
        if error.isCancellation || error is EndedUnasked || error is CleartextRefusal || error is GPodderError { return error }
        if let url = error as? URLError, Self.tlsCodes.contains(url.code) { return error }
        return GPodderError.network
    }

    /// The failures of a secure connection, kept as they are.
    nonisolated private static let tlsCodes: Set<URLError.Code> = [
        .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
        .clientCertificateRequired,
    ]

    /// A user name or device id as ONE path segment, percent-encoded once:
    /// a slash inside it is encoded too, so it never splits the path.
    nonisolated static func segment(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? s
    }

    /// Whether `path` is a valid encoded path: only characters a path may
    /// carry, and every `%` the start of a valid escape.
    nonisolated static func isEncodedPath(_ path: String) -> Bool {
        let allowed = CharacterSet.urlPathAllowed.union(CharacterSet(charactersIn: "%"))
        guard path.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return path.removingPercentEncoding != nil
    }

    /// The Basic auth header, or nil when the user name holds a colon
    /// (RFC 7617: the server reads the name up to the first colon). The
    /// one door of the gpodder password: it comes out only here.
    nonisolated static func basicAuthorization(user: String, password: Secret) -> String? {
        guard !user.contains(":") else { return nil }
        return "Basic \(Data("\(user):\(password.reveal())".utf8).base64EncodedString())"
    }

    nonisolated private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/")
        return set
    }()

    /// The request address: the base's path, then `path` as it stands, its
    /// segments already encoded by `segment`. Joined on the encoded path,
    /// never through `appendingPathComponent`, which would encode every `%`
    /// a second time (a name with a space reached the server as `%20`).
    /// A path that is not encoded (a space, a stray `%`) gives nil: setting
    /// it as the encoded path would end the process (`percentEncodedPath`
    /// requires a valid encoding).
    nonisolated static func address(base: URL, path: String, query: [URLQueryItem] = []) -> URL? {
        guard isEncodedPath(path) else { return nil }
        guard var comp = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var basePath = comp.percentEncodedPath
        while basePath.hasSuffix("/") { basePath.removeLast() }
        comp.percentEncodedPath = basePath + "/" + path
        if !query.isEmpty { comp.setQuery(query) }
        return comp.url
    }

    // MARK: - Payload parsing (pure)

    /// The subscriptions body: a string array (plain form) or the change
    /// format. ANYTHING else. Captive-portal HTML, a proxy login page, an
    /// empty body, foreign JSON. Throws `badPayload` instead of decaying to
    /// an empty list.
    nonisolated static func parseSubscriptions(_ data: Data) throws -> [String] {
        if let arr = try? JSONDecoder().decode([String].self, from: data) { return arr }
        if let changes = try? JSONDecoder().decode(SubChanges.self, from: data) { return changes.add }
        throw GPodderError.badPayload
    }

    /// The answer about changes, whole: both lists and the server's time.
    nonisolated static func parseChanges(_ data: Data) throws -> GPodderSubscriptionChanges {
        do {
            let changes = try JSONDecoder().decode(SubChanges.self, from: data)
            return GPodderSubscriptionChanges(add: changes.add, remove: changes.remove, timestamp: changes.timestamp)
        } catch {
            throw GPodderError.badPayload
        }
    }

    /// Wraps a parse with the line of a body that does not read: its size
    /// and its form, so a captive portal is told apart in the device log.
    private nonisolated static func logged<T>(_ data: Data, label: String, _ parse: (Data) throws -> T) throws -> T {
        do { return try parse(data) }
        catch {
            Logger.gpodder.error("gpodder \(label, privacy: .public): unreadable 2xx body (\(data.count) bytes) form=\(form(of: data), privacy: .public)")
            throw error
        }
    }

    /// What a body looks like by its first sign, never a word of it: a list
    /// in another form holds feed addresses, and an address may carry the
    /// access of a private feed.
    nonisolated static func form(of data: Data) -> String {
        guard let first = data.first(where: { $0 > UInt8(ascii: " ") }) else { return "empty" }
        return switch first {
        case UInt8(ascii: "<"): "markup"
        case UInt8(ascii: "["): "list"
        case UInt8(ascii: "{"): "object"
        default: "other"
        }
    }

    // MARK: - Decodables

    private nonisolated struct SubChanges: Decodable { let add: [String]; let remove: [String]; let timestamp: Int }
    private struct TimestampResp: Decodable { let timestamp: Int }
}
