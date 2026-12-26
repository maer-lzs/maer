// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import UIKit

/// Minimal Jellyfin API client for music and audiobooks: token auth via
/// `/Users/AuthenticateByName`, then the token in the `Authorization:
/// MediaBrowser` header on every request, a stream and a download included
/// (`streamAuthorization`). No address carries it, a picture's neither
/// (`imageAuthorization`). Same shape as the Subsonic client.
/// Endpoints per the official API reference:
/// https://api.jellyfin.org/. Items, Artists, Playlists, UserLibrary,
/// Audio/universal, Lyrics.
@MainActor
final class JellyfinClient {
    nonisolated let serverURL: String
    let username: String
    /// nil without a stored password (a sign-in by Quick Connect).
    private var password: Secret?
    /// The stored password could not be read: nil above is unknown, not none.
    private var passwordUnknown: Bool
    /// Reads the stored password again when a sign-in is needed and it was
    /// unknown: once the device is unlocked, the hold heals by itself.
    private let rereadPassword: (@Sendable () -> KeychainRead)?
    private let deviceId: String
    /// Persisted access token + user id (keychain-backed via the caller).
    private var accessToken: Secret?
    private var userId: String?

    enum JellyfinError: LocalizedError, Equatable, ReportedStatus, SaysForeignRedirect {
        var reportedCode: Int? {
            switch self {
            case .http(let code), .unreached(let code): return code
            default: return nil
            }
        }
        /// Only the HTTP status: the number of a request that got no answer
        /// is the system's.
        var reportedStatus: Int? {
            if case .http(let code) = self { return code }
            return nil
        }
        nonisolated var foreignRedirect: ForeignRedirect? {
            if case .redirected(let redirect) = self { return redirect }
            return nil
        }

        case badURL
        /// Nothing was asked, or the request ended without a reason of the
        /// system's.
        case network
        /// A write the server applies each time it arrives, and which
        /// surely never left this device.
        case neverSent
        /// The request got no answer; the number is the system's
        /// (`URLError`): no name, no trust, no network, a timeout.
        case unreached(Int)
        case auth
        /// The server answered, but not to this device from here. A
        /// self-hosted Jellyfin behind a proxy that serves LAN, mesh or VPN
        /// only gives 403 from outside the tunnel, and it is neither
        /// silence nor a wrong password.
        case blockedHere
        /// The server answered with a status that is none of the above. The
        /// code travels, because "could not be reached" for a 500 sends
        /// someone to their router while the server is the thing that broke.
        case http(Int)
        /// The server redirects to another host, which was not asked: the
        /// sign-in stays with the server.
        case redirected(ForeignRedirect)
        case decoding
        /// The server refused the token and there is no password to sign in
        /// with again: a Quick Connect sign-in ended on the server.
        case signInAgain
        /// The server refused the token, and the stored password cannot be
        /// read yet (the device not unlocked since it started): nothing is
        /// sent, and the sign-in is not called invalid. The sentence of the
        /// audiobook server's same case.
        case accessUnknown
        nonisolated var errorDescription: String? {
            switch self {
            case .accessUnknown: return String(localized: "The server access can be read once this device is unlocked.")
            case .signInAgain: return String(localized: "This Jellyfin sign-in is no longer valid. Sign in again.")
            case .badURL: return String(localized: "Invalid server URL.")
            case .network, .neverSent, .unreached: return String(localized: "The Jellyfin server could not be reached.")
            case .auth: return String(localized: "Jellyfin sign-in failed. Check username and password.")
            case .blockedHere: return String(localized: "The Jellyfin server is not reachable from this network.")
            // The status stands behind the sentence (`ErrorSentence.with`).
            case .http: return String(localized: "The Jellyfin server answered with an error.")
            case .redirected(let redirect): return redirect.sentence
            case .decoding: return String(localized: "Unexpected answer from the Jellyfin server.")
            }
        }
    }

    /// Whether a failure is the server's word that the thing asked for is
    /// not there: HTTP 404 or 410.
    nonisolated static func saysNotThere(_ error: Error) -> Bool {
        guard case .http(let code) = error as? JellyfinError else { return false }
        return code == 404 || code == 410
    }

    /// What a status that is not a success means. Pure, so the sentence is
    /// decided once and can be driven by a case instead of by a server.
    ///
    /// A 403 used to end up as `.auth` here and as `.network` at the two
    /// browsing doors: the same code, two contradicting sentences, and the
    /// first one sends someone to change a password that is correct.
    nonisolated static func failure(forStatus status: Int?) -> JellyfinError {
        switch status {
        case .none: return .network
        case 401: return .auth
        case 403: return .blockedHere
        case let code?: return .http(code)
        }
    }

    init(serverURL: String, username: String, password: Secret?, deviceId: String,
         accessToken: Secret?, userId: String?, passwordUnknown: Bool = false,
         rereadPassword: (@Sendable () -> KeychainRead)? = nil) {
        self.serverURL = serverURL
        self.username = username
        self.password = password
        self.passwordUnknown = passwordUnknown
        self.rereadPassword = rereadPassword
        self.deviceId = deviceId
        self.accessToken = accessToken
        self.userId = userId
    }

    /// Called after a fresh sign-in so the caller can persist the pair.
    var onTokenRefresh: ((_ token: Secret, _ userId: String) -> Void)?

    /// Called when a sign-in is needed and the stored password cannot be
    /// read yet: the client holds, and the caller can say so.
    var onAccessUnknown: (() -> Void)?

    // MARK: - Auth

    /// The `Authorization: MediaBrowser …` header for every request. Without a
    /// token it is the handshake AuthenticateByName needs before one exists;
    /// with a token it carries it as `Token="…"`. This token form is the only
    /// authorization Jellyfin 12 accepts (the legacy `X-Emby-Token` header is
    /// off by default), and older servers accept it too, so it is the one
    /// shape for both the handshake and every authorized call.
    /// The device and the version stand in the server's list of devices.
    /// The door of the token in the header: it comes out only here.
    nonisolated static func authorizationHeader(deviceId: String, device: String = "iPhone", token: Secret? = nil) -> String {
        var value = "MediaBrowser Client=\"Maer\", Device=\"\(device)\", DeviceId=\"\(deviceId)\", Version=\"\(appVersion)\""
        if let token { value += ", Token=\"\(token.reveal())\"" }
        return value
    }

    nonisolated private static let appVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private func authorizationHeader(token: Secret? = nil) -> String {
        JellyfinClient.authorizationHeader(deviceId: deviceId, device: UIDevice.current.model, token: token)
    }

    /// The name an access has in an address of this server, which addresses
    /// of covers carried once. No cover file name takes it in
    /// (`ImageCache.signInQueryNames`).
    nonisolated static let mediaAuthQueryName = "ApiKey"

    /// Whether a path is one of this client's image addresses
    /// (`Items/<id>/Images/<type>`, see `imageURL(itemId:maxWidth:)`, and
    /// the indexed form `Items/<id>/Images/<type>/<index>`).
    nonisolated static func buildsImage(path: String) -> Bool {
        ServerPicturePath.isJellyfin(path)
    }

    /// The server, by the one reading of the forms: without a scheme as
    /// https, nil without a host, so no request goes to a relative address.
    private func base() throws -> URL {
        var raw = SourcePageWrite.typed(serverURL)
        // The slashes of the path end, never those of the scheme: "https://"
        // must not turn into the host "https".
        while raw.hasSuffix("/"), !raw.hasSuffix("://") { raw = String(raw.dropLast()) }
        guard let url = ServerAddressSwitch.address(of: raw) else { throw JellyfinError.badURL }
        return url
    }

    /// Sign in with username/password → caches + reports token and user id.
    @discardableResult
    func authenticate() async throws -> Secret {
        let url = try base().appendingPathComponent("Users/AuthenticateByName")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        // The door of the password: the body of the sign-in by name.
        request.httpBody = try JSONEncoder().encode(["Username": username, "Pw": password?.reveal() ?? ""])
        let (data, http) = try await fetch(request)
        guard let status = http?.statusCode, (200...299).contains(status) else {
            throw Self.failure(forStatus: http?.statusCode)
        }
        guard let auth = try? JSONDecoder().decode(JFAuthResponse.self, from: data),
              let token = auth.accessToken, let uid = auth.user?.id else {
            throw JellyfinError.decoding
        }
        accessToken = token
        userId = uid
        onTokenRefresh?(token, uid)
        Logger.music.notice("jellyfin sign-in ok (user id cached)")
        return token
    }

    // MARK: - Quick Connect

    /// A Quick Connect request: the client header without a token, since
    /// none exists before the trade.
    private func quickConnectRequest(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                                     body: Data? = nil) throws -> URLRequest {
        var comps = URLComponents(url: try base().appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { comps?.setQuery(query) }
        guard let url = comps?.url else { throw JellyfinError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    /// Whether the server offers Quick Connect (`/QuickConnect/Enabled`).
    /// A server that cannot be asked does not offer it; the line says why.
    func quickConnectOffered() async -> Bool {
        do {
            let (data, http) = try await fetch(try quickConnectRequest("QuickConnect/Enabled"))
            return JellyfinQuickConnect.offered(status: http?.statusCode, body: data)
        } catch {
            Logger.music.notice("JELLYFIN quick connect not asked: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// Asks the server for a code and the secret behind it.
    func quickConnectStart() async throws -> (secret: Secret, code: String) {
        let (data, http) = try await fetch(try quickConnectRequest("QuickConnect/Initiate", method: "POST"), repeatable: false)
        guard let status = http?.statusCode, (200...299).contains(status) else {
            throw Self.failure(forStatus: http?.statusCode)
        }
        // bearable, because an unreadable answer throws decoding right below
        guard let state = try? JSONDecoder().decode(JFQuickConnectState.self, from: data),
              let secret = state.secret, let code = state.code else {
            throw JellyfinError.decoding
        }
        return (secret, code)
    }

    /// One look at the code (`/QuickConnect/Connect`). A look that does not
    /// reach the server is a failure without a status.
    func quickConnectAnswer(secret: Secret) async -> JellyfinQuickConnect.Answer {
        do {
            let request = try quickConnectRequest("QuickConnect/Connect",
                                                  query: [URLQueryItem(name: "secret", value: Self.quickConnectValue(secret))])
            let (data, http) = try await fetch(request)
            // bearable, because an unreadable 200 becomes a failure of status 200 in the rule
            let state = try? JSONDecoder().decode(JFQuickConnectState.self, from: data)
            return JellyfinQuickConnect.answer(status: http?.statusCode, authenticated: state?.authenticated)
        } catch {
            Logger.music.notice("JELLYFIN quick connect look failed: \(FailureReason.of(error), privacy: .public)")
            return .failed(status: nil)
        }
    }

    /// The door of the Quick Connect secret: the query of the look and the
    /// body of the trade both take it from here.
    private static func quickConnectValue(_ secret: Secret) -> String { secret.reveal() }

    /// Trades an approved secret for a token, the user id and the user's
    /// name, and keeps the first two in this client.
    func signIn(quickConnectSecret: Secret) async throws -> (token: Secret, userId: String, userName: String) {
        let body = try JSONEncoder().encode(["Secret": Self.quickConnectValue(quickConnectSecret)])
        let request = try quickConnectRequest("Users/AuthenticateWithQuickConnect", method: "POST", body: body)
        let (data, http) = try await fetch(request, repeatable: false)
        guard let status = http?.statusCode, (200...299).contains(status) else {
            throw Self.failure(forStatus: http?.statusCode)
        }
        // bearable, because an unreadable answer throws decoding right below
        guard let auth = try? JSONDecoder().decode(JFAuthResponse.self, from: data),
              let token = auth.accessToken, let user = auth.user else {
            throw JellyfinError.decoding
        }
        accessToken = token
        userId = user.id
        Logger.music.notice("jellyfin quick connect sign-in ok (user id cached)")
        return (token, user.id, user.name ?? "")
    }

    /// A sign-in is needed. A password that was unknown is read again: read
    /// now, it signs in; still unknown, the client holds and sends nothing.
    /// The hold is told once (`onAccessUnknown`), not at every request.
    private func resolveUnknownPassword() throws {
        guard password == nil, passwordUnknown else { return }
        guard case .value(let read)? = rereadPassword?() else {
            if !holdTold {
                holdTold = true
                onAccessUnknown?()
            }
            throw JellyfinError.accessUnknown
        }
        password = read
        passwordUnknown = false
    }
    /// Set once the hold was told. Never reset: once the password is read,
    /// `passwordUnknown` is false and this client never holds again; a new
    /// hold comes with a new client.
    private var holdTold = false

    /// Ensures a token exists (silent sign-in with the stored credentials).
    /// Without a password there is nothing to sign in with again: the token
    /// came from Quick Connect, and the person signs in anew.
    private func ensureAuth() async throws -> (token: Secret, userId: String) {
        if let accessToken, let userId { return (accessToken, userId) }
        try resolveUnknownPassword()
        guard !(password?.isEmpty ?? true) else { throw username.isEmpty ? JellyfinError.auth : JellyfinError.signInAgain }
        guard !username.isEmpty else { throw JellyfinError.auth }
        try await signInOnce()
        guard let accessToken, let userId else { throw JellyfinError.auth }
        return (accessToken, userId)
    }

    /// The sign-in by name under way.
    private var signingIn: Task<Void, Error>?

    /// Signs in by name; questions that need it at the same time share one
    /// sign-in. Each sign-in of a device hands out a new token, so side by
    /// side one would end what the other was just given.
    private func signInOnce() async throws {
        let running = signingIn ?? Task {
            defer { signingIn = nil }
            try await authenticate()
        }
        signingIn = running
        try await running.value
    }

    /// Reachability + credentials probe; nil on success, else user-facing
    /// text. A token without a password is asked with the token itself.
    func testConnection() async -> String? {
        do {
            if password?.isEmpty ?? true, accessToken != nil {
                _ = try await get("Users/Me", as: JFUser.self)
            } else {
                try resolveUnknownPassword()
                try await signInOnce()
            }
            return nil
        } catch {
            return ErrorSentence.of(error)
        }
    }

    /// Whether the server itself answers now, and not a proxy before it.
    func answersForTheUser() async -> Bool {
        // bearable, because no answer is the finding: whoever asks waits
        (try? await get("Users/Me", as: JFUser.self)) != nil
    }

    // MARK: - Request core

    /// Follows a redirect only where the sign-in may go (`SignInReach`): a
    /// 401 of another host would otherwise end the token held here. Another
    /// host is said as such, the way down to http by the redirect's status.
    private func fetch(_ request: URLRequest, repeatable: Bool = true) async throws -> (Data, HTTPURLResponse?) {
        // Nothing goes to a public plain address without the consent: the
        // password at the sign-in, the token in every request after it.
        let server = try base()
        guard CleartextConsent.mayReach(server.absoluteString) else {
            throw CleartextRefusal(host: server.host ?? "")
        }
        let redirects = RedirectGuard { SignInReach.mayCarry(own: server, target: $0) }
        let answer: (Data, HTTPURLResponse?)
        do {
            answer = try await RequestRetryPolicy.fetch(request, redirects: redirects, repeatable: repeatable)
        } catch {
            // Convention: cancellation propagates untranslated.
            if error.isCancellation { throw error }
            RedirectFindings.shared.note(nil, server: server)
            Logger.music.notice("JELLYFIN request without an answer: \(FailureReason.of(error), privacy: .public)")
            if !repeatable, RequestRetryPolicy.neverLeft(error) { throw JellyfinError.neverSent }
            throw (error as? URLError).map { JellyfinError.unreached($0.code.rawValue) } ?? JellyfinError.network
        }
        let foreign = redirects.foreignRedirect(of: server)
        RedirectFindings.shared.note(foreign, server: server)
        if redirects.refused {
            Logger.music.error("JELLYFIN redirect refused, another host or no longer encrypted: the sign-in stays with \(server.host ?? "-", privacy: .public)")
        }
        if let foreign { throw JellyfinError.redirected(foreign) }
        return answer
    }

    /// The address of a request: the path below the server, the query only
    /// when there is one.
    nonisolated static func address(base: URL, path: String, query: [String: String]) -> URL? {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        comps?.setQuery(query.isEmpty ? nil : query.map { URLQueryItem(name: $0.key, value: $0.value) })
        return comps?.url
    }

    /// An authorized request with one silent re-auth on 401 (a revoked
    /// token must not strand the source until re-entry); the body of an
    /// answer in 200...299, else the failure of its status.
    private func authorized(method: String?, path: String, query: [String: String],
                            body: Data?, repeatable: Bool) async throws -> Data {
        var (token, _) = try await ensureAuth()
        for attempt in 0..<2 {
            guard let url = Self.address(base: try base(), path: path, query: query) else { throw JellyfinError.badURL }
            var request = URLRequest(url: url)
            if let method { request.httpMethod = method }
            request.setValue(authorizationHeader(token: token), forHTTPHeaderField: "Authorization")
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
            }
            let (data, http) = try await fetch(request, repeatable: repeatable)
            if http?.statusCode == 401, attempt == 0 {
                // Another question may have signed in meanwhile: only the
                // token the server refused goes.
                if accessToken == token { accessToken = nil }
                (token, _) = try await ensureAuth()
                continue
            }
            guard let status = http?.statusCode, (200...299).contains(status) else {
                throw Self.failure(forStatus: http?.statusCode)
            }
            return data
        }
        throw JellyfinError.auth
    }

    /// Authorized GET returning a decoded value.
    private func get<T: Decodable & Sendable>(_ path: String, _ query: [String: String] = [:],
                                   as type: T.Type) async throws -> T {
        let data = try await authorized(method: nil, path: path, query: query, body: nil, repeatable: true)
        // Decode off-main. Album catalogs are large (same pattern as the
        // Subsonic client; the class is MainActor by project default).
        do {
            // detached because the decode is CPU work and the client is MainActor by default
            return try await Task.detached(priority: .userInitiated, operation: {
                try JSONDecoder().decode(T.self, from: data)
            }).value
        } catch {
            Logger.music.error("JELLYFIN answer does not read as \(String(describing: T.self), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            throw JellyfinError.decoding
        }
    }

    /// A body with REAL JSON types.
    ///
    /// The dictionary variant below can only send strings, and the UserData
    /// endpoint wants a NUMBER for the ticks and a BOOL for `Played`. Sending
    /// `"true"` is not the same thing, and a server that ignores a mistyped
    /// field does it silently. Measured: `Played: false` in every answer;
    /// this is the first thing to rule out before anyone concludes the server
    /// cannot mark a book finished.
    private func post(_ path: String, _ query: [String: String] = [:],
                      jsonData: Data, method: String = "POST") async throws -> Data {
        try await postRaw(path, query, body: jsonData, method: method)
    }

    /// `repeatable: false` for a write the server applies each time it
    /// arrives (`RequestRetryPolicy.fetch`).
    private func post(_ path: String, _ query: [String: String] = [:],
                      jsonBody: [String: String]? = nil, method: String = "POST",
                      repeatable: Bool = true) async throws -> Data {
        try await postRaw(path, query,
                          body: jsonBody.flatMap { try? JSONEncoder().encode($0) },
                          method: method, repeatable: repeatable)
    }

    private func postRaw(_ path: String, _ query: [String: String] = [:],
                         body: Data? = nil, method: String = "POST",
                         repeatable: Bool = true) async throws -> Data {
        try await authorized(method: method, path: path, query: query, body: body, repeatable: repeatable)
    }

    // MARK: - Audiobooks (scope MEASURED, not assumed)
    //
    // Measured against Jellyfin 12.0 (books are native there), and the
    // measurements draw the scope of everything below:
    //
    //   * Every file in a `books` library yields ONE `AudioBook`, with its
    //     folder as `ParentId` (listed only when `Fields` asks for it),
    //     `Album` from the tag, `IndexNumber` from the track tag (empty
    //     without one), plus a bare `Folder` element with no duration. No
    //     element represents a book as a whole, and a folder may be a book
    //     or a shelf of single-file books, so the provider folds the files
    //     of one folder that share the album tag into one book
    //     (`JellyfinBookFold`). On 10.11 with the Bookshelf plugin a folder
    //     produced no entry at all; a single file is one `AudioBook` on both.
    //   * `Chapters` is 0 and Jellyfin generates none for `AudioBook`.
    //   * The listening position travels over `UserData` per element, NOT
    //     over the session route: `/Sessions/Playing…` with PositionTicks
    //     read back as 0, the UserData write read back identical.

    /// The user's libraries, with their kind. The audiobook path needs to know
    /// which one is `books`.
    func views() async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Views", [:], as: JFItemsResult.self)
        return result.items ?? []
    }

    /// The fields the book path asks for. `ParentId` is in the list because
    /// Jellyfin 12 leaves it out of a listing otherwise (measured: none of
    /// the elements carried it without, all of them with), and the fold
    /// groups by it; without it the fold would see nothing and say nothing.
    nonisolated static let bookFields = "DateCreated,Genres,Overview,Path,ParentId"

    /// The query of the audiobook listing, pure so a witness can hold that
    /// it asks for `ParentId`.
    nonisolated static func audioBookListQuery(parentId: String, startIndex: Int, limit: Int) -> [String: String] {
        ["ParentId": parentId, "IncludeItemTypes": "AudioBook", "Recursive": "true",
         "SortBy": "SortName", "SortOrder": "Ascending",
         "StartIndex": String(startIndex), "Limit": String(limit),
         "Fields": bookFields]
    }

    nonisolated static func audioBookFolderQuery(parentId: String) -> [String: String] {
        ["ParentId": parentId, "IncludeItemTypes": "Folder", "Recursive": "true",
         "Fields": "ParentId"]
    }

    /// The audiobooks of one library: every file, page by page
    /// (`allPagesCounted`). `AudioBook` is the type Jellyfin assigns to every audio
    /// file in a `books` library; the provider folds the files of one book
    /// into one, so a listing cut after one page would cut books and make
    /// a leftover file a book of its own.
    func audioBooks(parentId: String, limit: Int = 500) async throws -> (items: [JFItem], lost: Int) {
        let (_, uid) = try await ensureAuth()
        let listing = try await Self.allPagesCounted(limit: limit) { start, limit in
            let result = try await self.get("Users/\(uid)/Items",
                                            Self.audioBookListQuery(parentId: parentId, startIndex: start, limit: limit),
                                            as: JFItemsResult.self)
            return (result.items ?? [], result.totalRecordCount, result.itemsDropped)
        }
        return (listing.items, listing.lost)
    }

    /// The most pages a listing is asked for: a server that answered full
    /// pages past this has not ended its listing, and a cut one is no whole.
    nonisolated static let mostPages = 1_000

    /// Every item of a listing: pages asked from where the last ended, until
    /// a page comes back short or empty or the server's total is reached. A
    /// page that fails throws, so a listing cut in the middle never stands
    /// as the whole stock. A full page that brings no item not held already
    /// throws too: the server ignores where the page starts, and asking on
    /// would only bring the same page again. A page ends the listing at the
    /// number of items that CAME, those that left for want of an id
    /// (`dropped`) counted with them; a listing that lost items is not
    /// whole (`lost`).
    nonisolated static func allPagesCounted(limit: Int,
                                            page: (_ start: Int, _ limit: Int) async throws -> (items: [JFItem], total: Int?, dropped: Int))
        async throws -> (items: [JFItem], whole: Bool, lost: Int) {
        // Each item once, in the order it came; the next page starts where
        // the server's last one ended, doubles counted there.
        var all: [JFItem] = []
        var held: Set<String> = []
        var asked = 0
        var lost = 0
        func listing() -> (items: [JFItem], whole: Bool, lost: Int) { (all, lost == 0, lost) }
        for _ in 0..<mostPages {
            let next = try await page(asked, limit)
            let came = next.items.count + next.dropped
            asked += came
            lost += next.dropped
            var fresh = 0
            for item in next.items where held.insert(item.id).inserted {
                all.append(item)
                fresh += 1
            }
            if came < limit { return listing() }
            if let total = next.total, held.count + lost >= total { return listing() }
            // A page whose items all left for want of an id moved on all the
            // same; only a page that brought nothing at all stands still.
            guard fresh > 0 || next.dropped > 0 else {
                Logger.music.error("JELLYFIN listing stopped at \(held.count, privacy: .public): a full page brought nothing new, the server ignores StartIndex")
                throw URLError(.cannotParseResponse)
            }
        }
        throw URLError(.dataLengthExceedsMaximum)
    }

    /// The folders under one library, so a folded book can carry its folder's
    /// name behind the album tag. One call per listing, not one per book.
    func audioBookFolders(parentId: String) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", Self.audioBookFolderQuery(parentId: parentId),
                                   as: JFItemsResult.self)
        return result.items ?? []
    }

    /// Write the listening position. The measured road. And the only one:
    /// the session route did not persist anything.
    /// The body of a UserData write. Typed, so the ticks travel as a NUMBER
    /// and `Played` as a BOOL. A quoted "true" is a string, and a server that
    /// ignores a mistyped field does it without a word.
    /// `LastPlayedDate` travels with every write: the server keeps it, and
    /// the next read of the position learns when it was written. Without
    /// it the server's position has no moment, and a device's older backup
    /// of the position always won at its start.
    nonisolated struct UserDataWrite: Encodable {
        // `Int` is 64 bits on every device the app runs on; the JSON is the same.
        let PlaybackPositionTicks: Int
        let Played: Bool
        let LastPlayedDate: String
    }

    /// The body of a position write. A position whose ticks the device
    /// cannot count is not written: the encoding fails, and the caller logs
    /// the failure by its reason.
    nonisolated static func userDataBody(seconds: Double, isFinished: Bool, now: Date = Date()) throws -> Data {
        guard let ticks = WholeNumber.of(max(0, seconds) * 10_000_000) else {
            throw EncodingError.invalidValue(seconds, .init(codingPath: [], debugDescription: "position is no whole number of ticks"))
        }
        return try JSONEncoder().encode(UserDataWrite(
            PlaybackPositionTicks: ticks,
            Played: isFinished,
            LastPlayedDate: moment(now)))
    }

    /// A moment as the server reads it: ISO 8601 in universal time, with its
    /// `Z`. The short form `yyyyMMddHHmmss` is off by the zone of the server
    /// on some versions. The formatter knows no region, calendar or clock.
    nonisolated static func moment(_ date: Date) -> String {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return stamp.string(from: date)
    }

    func setPlaybackPosition(itemId: String, seconds: Double, isFinished: Bool) async throws {
        let (_, uid) = try await ensureAuth()
        _ = try await post("UserItems/\(itemId)/UserData", ["userId": uid],
                           jsonData: try Self.userDataBody(seconds: seconds,
                                                           isFinished: isFinished))
    }

    // MARK: - Music endpoints (scope: albums/artists/songs/playlists/covers/search)

    func albums(sortBy: String, sortOrder: String = "Ascending",
                startIndex: Int = 0, limit: Int = 500) async throws -> [JFItem] {
        try await albumsCounted(sortBy: sortBy, sortOrder: sortOrder, startIndex: startIndex, limit: limit).items
    }

    /// `albums` with how many came: items without an id left the page
    /// (`JFItemsResult.itemsDropped`), and the next page starts behind them.
    func albumsCounted(sortBy: String, sortOrder: String = "Ascending",
                       startIndex: Int = 0, limit: Int = 500) async throws -> (items: [JFItem], received: Int) {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "MusicAlbum", "Recursive": "true",
            "SortBy": sortBy, "SortOrder": sortOrder,
            "StartIndex": String(startIndex), "Limit": String(limit),
            "Fields": "DateCreated,Genres",
        ], as: JFItemsResult.self)
        let items = result.items ?? []
        return (items, items.count + result.itemsDropped)
    }

    /// Every album of the server by name, however many pages that takes.
    func wholeAlbumList(limit: Int = 500) async throws -> [JFItem] {
        try await Self.allPagesCounted(limit: limit) { start, limit in
            let page = try await self.albumsCounted(sortBy: "SortName", startIndex: start, limit: limit)
            return (page.items, nil, page.received - page.items.count)
        }.items
    }

    func albumSongs(albumId: String) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "ParentId": albumId, "IncludeItemTypes": "Audio",
            "SortBy": "ParentIndexNumber,IndexNumber,SortName",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    /// The query of a single-item fetch. `ParentId` is asked for the same
    /// way as in the listing, so a book's detail carries its folder too.
    nonisolated static let itemQuery: [String: String] = ["Fields": "ParentId"]

    /// Generic single-item fetch (song, album, playlist, artist, folder).
    func item(id: String) async throws -> JFItem? {
        let (_, uid) = try await ensureAuth()
        return try await get("Users/\(uid)/Items/\(id)", Self.itemQuery, as: JFItem.self)
    }

    func artists() async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Artists", [
            "userId": uid, "Recursive": "true", "SortBy": "SortName",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    func artistAlbums(artistId: String) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "MusicAlbum", "Recursive": "true",
            "AlbumArtistIds": artistId, "SortBy": "ProductionYear,SortName",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    /// A song list page (music tab "Titles" entry), sorted by the server.
    /// `DateCreated` is asked for because the list merged with another
    /// server sorts by it; play count and last play come in `UserData`.
    func songs(startIndex: Int, limit: Int, sortBy: String, sortOrder: String) async throws -> [JFItem] {
        try await songsCounted(startIndex: startIndex, limit: limit, sortBy: sortBy, sortOrder: sortOrder).items
    }

    /// `songs` with how many came (`JFItemsResult.itemsDropped`).
    func songsCounted(startIndex: Int, limit: Int, sortBy: String, sortOrder: String) async throws
        -> (items: [JFItem], received: Int) {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true",
            "SortBy": sortBy, "SortOrder": sortOrder,
            "Fields": "DateCreated",
            "StartIndex": String(startIndex), "Limit": String(limit),
        ], as: JFItemsResult.self)
        let items = result.items ?? []
        return (items, items.count + result.itemsDropped)
    }

    func topSongs(artistId: String, limit: Int) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true",
            "ArtistIds": artistId, "SortBy": "PlayCount", "SortOrder": "Descending",
            "Limit": String(limit),
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    /// The server's music genres. Jellyfin ships NO counts on this list
    /// (honest limit. The page sorts alphabetically for this provider).
    func musicGenres() async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("MusicGenres", [
            "userId": uid, "SortBy": "SortName", "SortOrder": "Ascending",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    /// Albums of ONE genre (Genres filter on the items query), with how
    /// many came (`JFItemsResult.itemsDropped`).
    func albumsByGenre(genre: String, startIndex: Int = 0, limit: Int = 100) async throws
        -> (items: [JFItem], received: Int) {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "MusicAlbum", "Recursive": "true",
            "Genres": genre, "SortBy": "SortName", "SortOrder": "Ascending",
            "StartIndex": String(startIndex), "Limit": String(limit),
            "Fields": "DateCreated,Genres",
        ], as: JFItemsResult.self)
        let items = result.items ?? []
        return (items, items.count + result.itemsDropped)
    }

    /// Songs of ONE genre, paged, with how many came.
    func songsByGenre(genre: String, startIndex: Int, limit: Int) async throws -> (items: [JFItem], received: Int) {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true",
            "Genres": genre, "SortBy": "SortName", "SortOrder": "Ascending",
            "StartIndex": String(startIndex), "Limit": String(limit),
        ], as: JFItemsResult.self)
        let items = result.items ?? []
        return (items, items.count + result.itemsDropped)
    }

    func randomSongs(limit: Int) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "Audio", "Recursive": "true",
            "SortBy": "Random", "Limit": String(limit),
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    func playlists() async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "Playlist", "Recursive": "true", "SortBy": "SortName",
            // The number of songs comes only when it is asked for.
            "Fields": "ChildCount",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    func playlistSongs(playlistId: String) async throws -> [JFItem] {
        try await playlistListing(playlistId: playlistId).items ?? []
    }

    /// The songs with what the server counts beside them.
    func playlistListing(playlistId: String) async throws -> JFItemsResult {
        let (_, uid) = try await ensureAuth()
        return try await get("Playlists/\(playlistId)/Items", ["userId": uid],
                             as: JFItemsResult.self)
    }

    func createPlaylist(name: String) async throws -> String? {
        let (_, uid) = try await ensureAuth()
        // A second create would make a second list: sent once.
        let data = try await post("Playlists", jsonBody: [
            "Name": name, "UserId": uid, "MediaType": "Audio",
        ], repeatable: false)
        do {
            return try JSONDecoder().decode(JFCreatedPlaylist.self, from: data).id
        } catch {
            Logger.music.error("JELLYFIN created playlist answer does not read: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    func addToPlaylist(playlistId: String, songIds: [String]) async throws {
        let (_, uid) = try await ensureAuth()
        try await MusicAddressParts.add(songIds) { part in
            // A second append adds the songs twice: sent once.
            _ = try await post("Playlists/\(playlistId)/Items",
                               ["Ids": part.joined(separator: ","), "UserId": uid], repeatable: false)
        }
    }

    /// Rename (Jellyfin 10.9+: POST /Playlists/{id} updates the playlist).
    func renamePlaylist(playlistId: String, name: String) async throws {
        _ = try await post("Playlists/\(playlistId)", jsonBody: ["Name": name])
    }

    /// Remove entries by their PlaylistItemIds (NOT song ids).
    func removeFromPlaylist(playlistId: String, entryIds: [String]) async throws {
        for part in MusicAddressParts.of(entryIds) {
            _ = try await post("Playlists/\(playlistId)/Items",
                               ["EntryIds": part.joined(separator: ",")], method: "DELETE")
        }
    }

    func deletePlaylist(playlistId: String) async throws {
        _ = try await post("Items/\(playlistId)", method: "DELETE")
    }

    func search(term: String, limit: Int = 60) async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "searchTerm": term, "Recursive": "true",
            "IncludeItemTypes": "MusicAlbum,Audio,MusicArtist,Playlist",
            "Limit": String(limit),
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    func favoriteAlbums() async throws -> [JFItem] {
        let (_, uid) = try await ensureAuth()
        let result = try await get("Users/\(uid)/Items", [
            "IncludeItemTypes": "MusicAlbum", "Recursive": "true", "Filters": "IsFavorite",
        ], as: JFItemsResult.self)
        return result.items ?? []
    }

    func setFavorite(itemId: String, on: Bool) async throws {
        let (_, uid) = try await ensureAuth()
        _ = try await post("Users/\(uid)/FavoriteItems/\(itemId)", method: on ? "POST" : "DELETE")
    }

    /// Counts a play, heard at `heard`. The server raises the number only for
    /// a play that names its moment; without one the first play sets it to
    /// one, and every further one changes neither number nor date.
    func markPlayed(itemId: String, at heard: Date) async throws {
        let (_, uid) = try await ensureAuth()
        // A reported play may count each time it arrives: sent once.
        _ = try await post("Users/\(uid)/PlayedItems/\(itemId)", ["datePlayed": Self.moment(heard)], repeatable: false)
    }

    func lyrics(songId: String) async throws -> JFLyricsResponse {
        try await get("Audio/\(songId)/Lyrics", [:], as: JFLyricsResponse.self)
    }

    // MARK: - Media URLs

    /// The access of a stream or a download, for the `Authorization` header
    /// of its request; nil without a token, for an address that is not this
    /// server's (`SignInReach`), and for a public plain address without the
    /// consent. Without an address: for the server itself.
    func streamAuthorization(for url: URL? = nil) -> String? {
        // bearable, because an address without a host has no stream to sign in to
        guard let accessToken, let base = try? base(), SignInReach.mayCarry(own: base, target: url ?? base),
              CleartextConsent.mayReach(base.absoluteString) else { return nil }
        return authorizationHeader(token: accessToken)
    }

    /// The address of a stream, without the token: the player and the
    /// downloads send it as a header. Nil without a token.
    func streamURL(songId: String) -> URL? {
        // The token goes along with the address: none to a public plain
        // address without the consent.
        guard accessToken != nil, let userId, let base = try? base(),
              CleartextConsent.mayReach(base.absoluteString) else { return nil }
        var comps = URLComponents(url: base.appendingPathComponent("Audio/\(songId)/universal"),
                                  resolvingAgainstBaseURL: false)
        comps?.setQuery([
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "deviceId", value: deviceId),
            // Direct-play the common containers; the server transcodes the rest.
            URLQueryItem(name: "container", value: "mp3,aac,m4a,flac,alac,ogg,opus,wav"),
            URLQueryItem(name: "transcodingContainer", value: "mp3"),
            URLQueryItem(name: "audioCodec", value: "mp3"),
        ])
        return comps?.url
    }

    /// The access for a picture this server refused without it, for the
    /// `Authorization` header; nil for an address on another host or path,
    /// for one that is no picture, without a token, and for a public plain
    /// address without the consent.
    func imageAuthorization(for url: URL) -> String? {
        // bearable, because an address without a host has no picture to sign in to
        guard Self.buildsImage(path: url.path), let accessToken, let base = try? base(),
              ServerHeaderRule.lies(url, on: base), CleartextConsent.mayReach(base.absoluteString) else { return nil }
        return authorizationHeader(token: accessToken)
    }

    /// The address of a picture, without the token: the server gives its
    /// pictures to everyone. Nil without a sign-in.
    func imageURL(itemId: String, maxWidth: Int) -> URL? {
        // bearable, because an address without a host builds no picture
        guard accessToken != nil, let base = try? base(),
              CleartextConsent.mayReach(base.absoluteString) else { return nil }
        var comps = URLComponents(url: base.appendingPathComponent("Items/\(itemId)/Images/Primary"),
                                  resolvingAgainstBaseURL: false)
        comps?.setQuery([
            URLQueryItem(name: "maxWidth", value: String(maxWidth)),
        ])
        return comps?.url
    }
}
