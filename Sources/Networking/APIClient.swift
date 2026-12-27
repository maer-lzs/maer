// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

enum APIError: LocalizedError, ReportedStatus, SaysForeignRedirect {
    case invalidURL
    case invalidResponse
    case http(Int, String)
    case decoding(String)
    /// The stored access could not be read yet: nothing was sent.
    case accessUnknown
    /// The access expired and its renewal got no answer: nothing is known
    /// about the sign-in, and the next request renews.
    case accessNotRenewed
    /// The server redirects to another host, which was not asked: the
    /// sign-in stays with the server.
    case redirected(ForeignRedirect)

    var foreignRedirect: ForeignRedirect? {
        if case .redirected(let redirect) = self { return redirect }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .redirected(let redirect):
            return redirect.sentence
        case .accessUnknown:
            return String(localized: "The server access can be read once this device is unlocked.")
        case .accessNotRenewed:
            return String(localized: "Cannot reach the server.")
        case .invalidURL:
            return String(localized: "Invalid server address.")
        case .invalidResponse:
            return String(localized: "Invalid response from the server.")
        // The status stands behind the sentence (`ErrorSentence.with`).
        case .http(let code, let body):
            if code == 401 {
                return String(localized: "The server rejected the token. Please check the token.")
            }
            let detail = APIError.sanitize(body)
            if detail.isEmpty {
                return String(localized: "Server error.")
            }
            return String(localized: "Server error: \(detail)")
        case .decoding(let detail):
            return String(localized: "Unexpected response format from the server: \(detail)")
        }
    }

    var reportedCode: Int? {
        if case .http(let code, _) = self { return code }
        return nil
    }

    /// The same number: an HTTP status is all this error reports.
    var reportedStatus: Int? { reportedCode }

    /// Condense a raw error body (often a whole HTML or JSON page) into a short,
    /// readable line: strip tags, collapse whitespace, truncate.
    static func sanitize(_ body: String) -> String {
        var text = body.replacingOccurrences(
            of: "<[^>]+>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "\\s+", with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(160))
    }
}

/// Slim API client for Audiobookshelf.
///
/// Deliberate design decision: NO username/password login is used. Instead a
/// long-lived API token is used (from the Audiobookshelf web interface:
/// Settings -> Users -> open your own account -> token, or on newer versions:
/// Settings -> API Keys). This is the same principle the existing scan script on
/// the Pi uses (.abs-token). It makes the client independent of whether the
/// server uses the old or the new JWT access/refresh token system.
@MainActor
final class APIClient {
    /// A request body as JSON; throws for one JSON cannot carry (a number
    /// that is infinite or undefined, a value of no JSON type). Before, such
    /// a body raised an exception in `JSONSerialization` that stopped the
    /// app, a progress with NaN among them. Pure.
    nonisolated static func jsonBody(_ object: Any) throws -> Data {
        try JSONBody.data(object)
    }

    private(set) var baseURL: URL
    private(set) var token: Secret?

    /// The door of the token in the `Authorization: Bearer` header, for
    /// every request of the client, the stream (`streamAuthHeaders`) and
    /// the pictures (`imageAuthorization`); nil without a token.
    var authorization: String? {
        guard let token, !token.isEmpty else { return nil }
        return "Bearer \(token.reveal())"
    }

    /// Called as soon as a request fails with 401 (token rejected). The app uses
    /// it to switch back to the setup screen automatically, instead of just
    /// showing an error in the middle of the library.
    var onUnauthorized: (() -> Void)?
    /// Called when the server took a request with the access of the sign-in
    /// that still holds: a doubt raised before is over.
    var onAuthorized: (() -> Void)?

    /// ABS is a SOURCE like the others. Without a signed-in server it
    /// is simply unavailable (tab hidden, search fan-out skips it) instead of
    /// a forced empty library.
    /// Also gated by the effective ABS-audiobooks activation
    /// (audiobooks tab ∧ ABS-audiobooks toggle). Off → tab hidden, library
    /// load and search fan-out skip it, so no audiobooks server calls fire.
    var isAvailable: Bool { AppStorageKeys.absAudiobooksActive && holdsAccess }
    /// Whether a server is signed in, whatever its sources are set to.
    var holdsAccess: Bool { token?.isEmpty == false }

    /// Set by the sign-in state while the stored access could not be read
    /// (`AuthViewModel.accessUnknown`); the client then has no token.
    var accessUnknown = false

    init(baseURL: URL, token: Secret? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    func updateBaseURL(_ url: URL) {
        self.baseURL = url
        signIn += 1
    }

    func updateToken(_ token: Secret) {
        self.token = token
        signIn += 1
    }

    /// Where a renewed access and the next renewal token are kept.
    var renewalDoor: TokenRenewal.Door = .keychain

    /// The renewal token of the access this client holds; nil for an
    /// access that does not expire (`SignInTokens.of`).
    private(set) var renewal: Secret?
    /// The renewal token the server refused: it is not asked again, and
    /// it stays where it is kept (only a sign-in replaces it, only the
    /// sign-out deletes it).
    private var refusedRenewal: Secret?
    /// What a request may do after its 401. Only `refused` says something
    /// about the sign-in.
    enum AccessAnswer: Sendable {
        /// Ask again with this authorization.
        case renewed(String)
        /// The server refused the renewal, or the access has none.
        case refused
        /// The renewal got no usable answer, or its token cannot be read
        /// now: nothing is known, the next request renews.
        case unanswered
        /// The request belongs to a sign-in that no longer holds: neither
        /// its access nor its refusal concerns the one that does.
        case otherSignIn
    }

    /// The renewal that runs and the sign-in it runs for; a second refused
    /// request of that sign-in waits for it.
    private var renewing: (signIn: Int, task: Task<AccessAnswer, Never>)?
    /// Counts the changes of the sign-in this client holds (address,
    /// token, renewal token, sign-out): a renewal that answers after one
    /// keeps nothing, and a request sent before one is never asked again.
    private var signIn = 0

    /// Whether the renewal token could not be read when it was asked for
    /// (a keychain before the first unlock): unknown, not none. A refused
    /// access that needs it reads the door again.
    private var renewalUnread = false

    /// The renewal token of the access this client holds; nil for an
    /// access that does not expire.
    func updateRenewal(_ renewal: Secret?) {
        hold(renewal)
        signIn += 1
    }

    /// The renewal token held from now on; the sign-in stays the same.
    private func hold(_ renewal: Secret?) {
        self.renewal = renewal.flatMap { $0.isEmpty ? nil : $0 }
        renewalUnread = false
        refusedRenewal = nil
    }

    /// The renewal token as its door read it: a token, none, or unknown
    /// for now, which is kept apart from none (`renewalUnread`).
    func updateRenewal(read: KeychainRead) {
        switch read {
        case .value(let value):
            updateRenewal(value)
        case .missing, .undecodable:
            updateRenewal(nil)
        case .unreadable:
            updateRenewal(nil)
            renewalUnread = true
        }
    }

    /// Logout empties the client of the whole sign-in: the access, the
    /// renewal token and a refused one. `isAvailable` flips with it.
    func clearToken() {
        self.token = nil
        renewal = nil
        refusedRenewal = nil
        renewalUnread = false
        signIn += 1
    }

    /// What a refused request sent under the sign-in `started` may do now.
    /// A request sent before a renewal that has since run takes the renewed
    /// access; one renewal serves every request refused while it runs. The
    /// renewal goes to the server of the sign-in (`TokenRenewal.ask`); what
    /// it brings is kept only while the sign-in it ran for still holds.
    private func renewedAccess(sentWith sent: String?, in started: Int) async -> AccessAnswer {
        guard signIn == started else { return .otherSignIn }
        if let sent, let current = authorization, sent != current { return .renewed(current) }
        if let renewing, renewing.signIn == started { return await renewing.task.value }
        // A renewal token that could not be read is read again now; still
        // unreadable, the access is not renewed and nothing is refused.
        if renewal == nil, renewalUnread {
            switch renewalDoor.read() {
            case .unreadable:
                Logger.library.notice("AUTH renewal token still unreadable: not renewed now")
                return .unanswered
            case .value(let value):
                hold(value)
            case .missing, .undecodable:
                hold(nil)
            }
        }
        guard let renewal, renewal != refusedRenewal else { return .refused }
        let base = baseURL, door = renewalDoor
        let task = Task { [weak self] () -> AccessAnswer in
            let outcome = await TokenRenewal.ask(base: base, renewal: renewal)
            guard let self else { return .otherSignIn }
            if self.renewing?.signIn == started { self.renewing = nil }
            guard self.signIn == started else {
                Logger.library.notice("AUTH renewal answer kept nothing: the sign-in changed while it ran")
                return .otherSignIn
            }
            switch outcome {
            case .renewed(let tokens):
                self.token = tokens.access
                // An answer without a renewal token leaves the one it holds,
                // in the client and in the door.
                let kept = TokenRenewal.kept(old: self.renewal, answered: tokens.renewal)
                self.renewal = kept
                // The renewal token first: the server no longer takes the one
                // before, and the access before is renewed again with the new.
                if let next = tokens.renewal { door.saveRenewal(next) }
                door.saveAccess(tokens.access)
                guard let renewed = self.authorization else { return .refused }
                return .renewed(renewed)
            case .refused:
                self.refusedRenewal = renewal
                return .refused
            case .failed:
                return .unanswered
            }
        }
        renewing = (started, task)
        return await task.value
    }

    // MARK: Login

    /// Exchanges username/password for the tokens of the answer (POST /login,
    /// at the root, not under /api), by the one rule of `SignInTokens.of`:
    /// the long-lived legacy token while it comes, else the expiring
    /// `accessToken` with its renewal token.
    ///
    /// The server sets a cookie with a renewal token unless the request asks
    /// for its tokens in the answer (`x-return-tokens: true`). The request
    /// asks, and it runs in a session of its own (`HTTP.SignInFlow`), so a
    /// cookie the server sets anyway ends with it and never reaches the
    /// store of the app's other requests. Redirects are followed on the
    /// server's own host only, never down to http: the body carries the
    /// password and goes along with a 307 or 308. A failed answer is asked again, as on every other request
    /// (`HTTP.SignInFlow.retryingData`, `RequestRetryPolicy`): a server that
    /// restarts answers 502 or 503 for a moment, and the sign-in creates
    /// nothing on the server that a second try would double.
    func login(username: String, password: String) async throws -> SignInTokens {
        guard !accessUnknown else { throw APIError.accessUnknown }
        // The password goes to a public plain address only with the
        // person's consent, at this door too, not only in the form before it.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else {
            throw CleartextRefusal(host: baseURL.host ?? "")
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("true", forHTTPHeaderField: "x-return-tokens")
        request.httpBody = try Self.jsonBody(["username": username, "password": password])
        let flow = HTTP.SignInFlow(followsRedirects: true)
        defer { flow.close() }
        let redirects = RedirectGuard.sameHost(as: baseURL)
        let (data, http) = try await flow.retryingData(for: request, redirects: redirects)
        if let foreign = redirects.foreignRedirect(of: baseURL) {
            // The path of the sign-in is one a sign-in page has too, so the
            // open `/status` says whether the server moved. An answer that is
            // no redirect leaves what the first said.
            do {
                _ = try await fetchSignInMethods()
            } catch {
                if case APIError.redirected = error { throw error }
                Logger.library.notice("AUTH the status says nothing about the redirect: \(FailureReason.of(error), privacy: .public)")
            }
            throw APIError.redirected(foreign)
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let response = try await decode(LoginResponse.self, from: data)
        guard let tokens = SignInTokens.of(response.user) else {
            // The answer reads as an Audiobookshelf sign-in, only without a
            // token: not the sentence for an address with no such server.
            Logger.library.error("AUTH the sign-in answer carries no token")
            throw APIError.invalidResponse
        }
        return tokens
    }

    /// The ways of signing in the server offers (`GET /status`, at the root,
    /// asked without a token).
    func fetchSignInMethods() async throws -> ABSSignInMethods {
        let data = try await get(path: "status")
        return try ABSSignInMethods.from(statusBody: data)
    }

    // MARK: Libraries

    func fetchLibraries() async throws -> [ABSLibrary] {
        let data = try await get(path: "api/libraries")
        return try await decode(LibrariesResponse.self, from: data).libraries
    }

    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        // minified=1: much smaller payload (the list only needs the slim
        // metadata; details/tracks are fetched per book anyway). Defensive
        // fallback to the full payload in case a server version ships a
        // minified shape our decoding chokes on.
        try await fetchItems(libraryId: libraryId, query: []).results
    }

    /// The items of a library, minified first; the full payload when the
    /// minified shape does not decode.
    private func fetchItems(libraryId: String, query: [URLQueryItem]) async throws -> LibraryItemsResponse {
        do {
            let data = try await get(path: "api/libraries/\(libraryId)/items",
                                     query: query + [URLQueryItem(name: "minified", value: "1")])
            return try await decode(LibraryItemsResponse.self, from: data)
        } catch APIError.decoding {
            let data = try await get(path: "api/libraries/\(libraryId)/items", query: query)
            return try await decode(LibraryItemsResponse.self, from: data)
        }
    }

    /// One page of the library list (server paging). Basis for progressive
    /// loading: page 0 appears immediately, the rest is fetched in the
    /// background. Also returns the total count so the caller knows when
    /// everything is loaded.
    func fetchLibraryItemsPage(libraryId: String, limit: Int, page: Int) async throws
        -> (items: [LibraryItem], total: Int) {
        let response = try await fetchItems(libraryId: libraryId, query: [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "page", value: String(page)),
        ])
        // A server that names no total is not one whose first page is all
        // of it: the load pages on until a page comes back short.
        return (response.results, response.total ?? LibraryCompleteness.unknownTotal)
    }

    /// "Continue Listening" + "Recently Added" from the ABS `personalized` view
    /// in ONE small request. So the top rows are complete immediately, even
    /// while the full list still loads progressively. Best effort: empty rows on
    /// an unexpected shape (the progressive full load fills them anyway).
    func fetchLibrarySeed(libraryId: String) async throws -> LibrarySeed {
        let data = try await get(
            path: "api/libraries/\(libraryId)/personalized",
            query: [URLQueryItem(name: "minified", value: "1")]
        )
        let shelves: [PersonalizedShelf]
        do {
            shelves = try await decode([PersonalizedShelf].self, from: data)
        } catch {
            // Best effort: the start rows come from the pages, which the
            // progressive full load fills anyway.
            Logger.library.notice("LIBRARY start rows of another shape, rows from the pages: \(FailureReason.of(error), privacy: .public)")
            return LibrarySeed()
        }
        func entities(_ id: String) -> [LibraryItem] {
            shelves.first { $0.id == id }?.entities ?? []
        }
        return LibrarySeed(continueListening: entities("continue-listening"),
                           recentlyAdded: entities("recently-added"))
    }

    /// The id of the signed-in user (`api/me`); nil when the answer names none.
    func fetchUserId() async throws -> String? {
        let data = try await get(path: "api/me")
        return try await decode(MeIdentity.self, from: data).id
    }

    /// All of the user's progress entries at once. Lets the whole library list
    /// be annotated with bars/status without a per-book request.
    func fetchAllProgress() async throws -> [String: BookProgress] {
        let data = try await get(path: "api/me")
        let me = try await decode(MeResponse.self, from: data)
        var map: [String: BookProgress] = [:]
        for entry in me.mediaProgress ?? [] {
            map[entry.libraryItemId] = entry.bookProgress
        }
        return map
    }

    // MARK: Bookmarks

    /// Bookmarks live on the user object. Filtered here per book.
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] {
        let data = try await get(path: "api/me")
        let me = try await decode(MeResponse.self, from: data)
        return (me.bookmarks ?? [])
            .filter { $0.libraryItemId == itemId }
            .sorted { $0.time < $1.time }
    }

    /// ABS stores bookmark times as whole seconds. They double as the key
    /// for deletion.
    /// A time the device cannot count names no bookmark: nothing is sent,
    /// and the line says so.
    func createBookmark(itemId: String, time: Double, title: String) async throws {
        guard let seconds = WholeNumber.of(time) else {
            Logger.library.notice("BOOKMARK create skipped: the time is no whole number")
            return
        }
        _ = try await send(
            method: "POST",
            path: "api/me/item/\(itemId)/bookmark",
            body: ["time": seconds, "title": title]
        )
    }

    func deleteBookmark(itemId: String, time: Double) async throws {
        guard let seconds = WholeNumber.of(time) else {
            Logger.library.notice("BOOKMARK delete skipped: the time is no whole number")
            return
        }
        _ = try await send(method: "DELETE", path: "api/me/item/\(itemId)/bookmark/\(seconds)")
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        #if DEBUG
        if UITestSeed.isActive, let seeded = UITestSeed.seededDetails[itemId] { return seeded }   // seeded stock, no server
        #endif
        let data = try await get(
            path: "api/items/\(itemId)",
            query: [
                URLQueryItem(name: "expanded", value: "1"),
                URLQueryItem(name: "include", value: "progress")
            ]
        )
        return try await decode(LibraryItemDetail.self, from: data)
    }

    // MARK: Progress

    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        let stand = AudiobookshelfStand(position: currentTime, isFinished: isFinished)
        _ = try await patch(path: "api/me/progress/\(itemId)", body: stand.body(duration: duration))
    }

    // MARK: Podcast (episode level)

    /// Podcast libraries (mediaType == "podcast").
    func fetchPodcastLibraries() async throws -> [ABSLibrary] {
        try await fetchLibraries().filter(\.isPodcast)
    }

    /// Episode progress of all podcasts, keyed on
    /// `abspod:<libraryItemId>:<episodeId>` (matches the provider namespace).
    func fetchPodcastEpisodeProgress() async throws -> [String: BookProgress] {
        let data = try await get(path: "api/me")
        let me = try await decode(MeResponse.self, from: data)
        var map: [String: BookProgress] = [:]
        for entry in me.mediaProgress ?? [] {
            guard let episodeId = entry.episodeId else { continue }
            map["abspod:\(entry.libraryItemId):\(episodeId)"] = entry.bookProgress
        }
        return map
    }

    /// The progress the server holds of one episode; nil when it holds none,
    /// which it says with a 404.
    func fetchEpisodeProgress(libraryItemId: String, episodeId: String) async throws -> MediaProgress? {
        do {
            let data = try await get(path: "api/me/progress/\(libraryItemId)/\(episodeId)")
            return try await decode(MediaProgress.self, from: data)
        } catch APIError.http(404, _) {
            // bearable, because a server without progress for the episode answers with a 404
            return nil
        }
    }

    /// Write episode progress (PATCH to the episode endpoint).
    func updateEpisodeProgress(libraryItemId: String, episodeId: String,
                               currentTime: Double, duration: Double, isFinished: Bool) async throws {
        let stand = AudiobookshelfStand(position: currentTime, isFinished: isFinished)
        _ = try await patch(path: "api/me/progress/\(libraryItemId)/\(episodeId)", body: stand.body(duration: duration))
    }

    // MARK: Podcast management (create/remove subscription)

    /// Parse a feed server-side (metadata for a new subscription).
    func fetchPodcastFeed(rssFeed: String) async throws -> PodcastFeedMetadata {
        let data = try await send(method: "POST", path: "api/podcasts/feed", body: ["rssFeed": rssFeed])
        return try await decode(PodcastFeedResponse.self, from: data).podcast.metadata
    }

    /// Folders of a library (target path for a new subscription). The detail
    /// endpoint returns the library object directly (folders at the top level).
    func fetchLibraryFolders(libraryId: String) async throws -> [ABSFolder] {
        let data = try await get(path: "api/libraries/\(libraryId)")
        return (try await decode(LibraryWithFolders.self, from: data).folders) ?? []
    }

    /// Create a podcast server-side (POST /api/podcasts). Needs upload rights.
    func createPodcast(libraryId: String, folderId: String, path: String,
                       metadata: PodcastFeedMetadata, autoDownload: Bool) async throws {
        let meta: [String: Any] = [
            "title": metadata.title ?? "",
            "author": metadata.author ?? "",
            "description": metadata.description ?? "",
            "feedUrl": metadata.feedUrl ?? "",
            "imageUrl": metadata.image ?? ""
        ]
        let body: [String: Any] = [
            "path": path,
            "folderId": folderId,
            "libraryId": libraryId,
            "media": ["metadata": meta, "autoDownloadEpisodes": autoDownload]
        ]
        // A second create would make a second podcast: sent once.
        _ = try await send(method: "POST", path: "api/podcasts", body: body, repeatable: false)
    }

    /// Set an item's cover server-side from a URL (ABS downloads the image
    /// itself). For high-resolution feed covers (itunes:image) that ABS
    /// sometimes replaces with the small RSS `<image>` on creation.
    func updateItemCover(itemId: String, coverURL: String) async throws {
        _ = try await send(method: "POST", path: "api/items/\(itemId)/cover",
                           body: ["url": coverURL])
    }

    /// Delete a library item (podcast show) server-side. Needs delete rights.
    func deleteLibraryItem(itemId: String) async throws {
        _ = try await send(method: "DELETE", path: "api/items/\(itemId)")
    }

    /// All episodes of a feed (raw, so they can be passed 1:1 to
    /// `download-episodes`. The server expects its own feed format).
    func fetchFeedEpisodes(rssFeed: String) async throws -> [[String: Any]] {
        let data = try await send(method: "POST", path: "api/podcasts/feed", body: ["rssFeed": rssFeed])
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let podcast = obj["podcast"] as? [String: Any],
              let episodes = podcast["episodes"] as? [[String: Any]] else {
            // Not an empty list: the caller would say that every episode is
            // on the server.
            Logger.rss.error("PODCAST feed episodes: the server answered another shape")
            throw APIError.invalidResponse
        }
        return episodes
    }

    /// Have selected feed episodes downloaded server-side.
    func downloadEpisodes(libraryItemId: String, episodes: [[String: Any]]) async throws {
        // Each arrival queues the downloads again: sent once.
        _ = try await sendJSON(method: "POST",
                               path: "api/podcasts/\(libraryItemId)/download-episodes",
                               json: episodes, repeatable: false)
    }

    // MARK: URLs for cover and streaming

    /// The query name the server takes a session token under. No address of
    /// this client carries it; one kept from an earlier build may, and it
    /// names no picture, so no cover file name carries it
    /// (`ImageCache.signInQueryNames`).
    nonisolated static let mediaTokenName = "token"
    /// The query name that asks for a cover as the server keeps it, unscaled.
    nonisolated static let coverOriginalName = "raw"
    /// The query name and value that ask for a cover scaled to the grid's
    /// width. Measured 26.10. on the demo server: podcast originals up to
    /// 4 MB, at this width 2 to 30 kB; the grid shows at most this many
    /// pixels (`ImageCache.defaultThumbnailPixel`).
    nonisolated static let coverWidthName = "width"
    nonisolated static let coverGridWidth = 400

    /// Whether a path is one of this client's image addresses: an item's
    /// cover (`api/items/<id>/cover`) or an author's image
    /// (`api/authors/<id>/image`).
    nonisolated static func buildsImage(path: String) -> Bool {
        ServerPicturePath.isAudiobookshelf(path)
    }

    /// Cover image URL, without the token: the server gives its pictures to
    /// everyone. One behind a guard that refuses gets the token as a header
    /// (`imageAuthorization`).
    ///
    /// The grid and the rows ask the cover at their width
    /// (`coverGridWidth`); the large views ask it as the server keeps it
    /// (`largeCoverURL`). Without either the server scales every cover to 400
    /// pixels wide (`CacheManager`, `options.width || 400`), and a detail
    /// page, the full player and the lock screen showed that enlarged. Both
    /// forms are part of the cover's name in the cache.
    func coverURL(forItemId itemId: String) -> URL? {
        coverAddress(itemId, form: URLQueryItem(name: Self.coverWidthName, value: String(Self.coverGridWidth)))
    }

    /// The cover as the server keeps it, unscaled, for the large views; the
    /// app brings it to the size it shows (`ImageCache.displaySized`).
    func largeCoverURL(forItemId itemId: String) -> URL? {
        coverAddress(itemId, form: URLQueryItem(name: Self.coverOriginalName, value: "1"))
    }

    private func coverAddress(_ itemId: String, form: URLQueryItem) -> URL? {
        imageAddress("api/items/\(itemId)/cover", form: [form])
    }

    /// The access for a picture this server refused without it, for the
    /// `Authorization` header; nil for an address on another host or path,
    /// for one that is no picture, without a token, and for a public plain
    /// address without the consent.
    func imageAuthorization(for url: URL) -> String? {
        guard Self.buildsImage(path: url.path), ServerHeaderRule.lies(url, on: baseURL),
              CleartextConsent.mayReach(baseURL.absoluteString) else { return nil }
        return authorization
    }

    /// The address of a picture of the server; none to a public plain
    /// address without the consent, since the token may follow as a header.
    private func imageAddress(_ path: String, form: [URLQueryItem]) -> URL? {
        guard CleartextConsent.mayReach(baseURL.absoluteString) else { return nil }
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { return nil }
        let items = (components.queryItems ?? []) + form
        if !items.isEmpty { components.setQuery(items) }
        return components.url
    }

    /// The server's author image (only some authors have one). Signed in
    /// like the covers, cached through the shared cover infrastructure
    /// (ImageCache), no cache path of its own.
    func authorImageURL(authorId: String) -> URL? {
        imageAddress("api/authors/\(authorId)/image", form: [])
    }

    /// Absolute URL for an audio track. The stream authenticates through the
    /// Authorization header the player sets on its asset
    /// (`streamAuthHeaders`, `AVURLAssetHTTPHeaderFieldsKey`), not through a
    /// query parameter.
    func streamURL(forContentPath contentPath: String) -> URL? {
        #if DEBUG
        // The seeded books play a silence file on the device.
        if UITestSeed.isActive, contentPath.hasPrefix("file://") { return URL(string: contentPath) }
        #endif
        // The player sets the sign-in on the stream's request: no stream of
        // a public plain address without the consent.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else { return nil }
        // Some server configurations already return absolute URLs.
        if contentPath.hasPrefix("http://") || contentPath.hasPrefix("https://") {
            return URL(string: contentPath)
        }
        let cleanPath = contentPath.hasPrefix("/") ? String(contentPath.dropFirst()) : contentPath
        return baseURL.appendingPathComponent(cleanPath)
    }

    /// One file of an upload, by name and place.
    nonisolated struct UploadFile: Sendable {
        let filename: String
        let url: URL
    }

    /// A file name in the header of its part, as it stands between the
    /// quotes: the quote and the line breaks percent-encoded, as browsers
    /// send them (HTML form encoding), so a name like `a"b.mp3` no longer
    /// ends the header early. Pure.
    nonisolated static func quotedFilename(_ name: String) -> String {
        name.replacingOccurrences(of: "\"", with: "%22")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }

    /// The body of an upload, written to `url` part by part: the fields,
    /// then each file with its type by extension. The heavy part of an
    /// upload (books run 100 to 500 MB), off the main actor the client
    /// lives on.
    @concurrent nonisolated static func writeUploadBody(to url: URL, boundary: String, fields: [(String, String)],
                                            files: [UploadFile]) async throws {
        OffMainProbe.note("writeUploadBody")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        // bearable, because a second close of a closed handle changes nothing
        defer { try? handle.close() }
        for (name, value) in fields {
            try handle.write(contentsOf: Data(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        for (index, file) in files.enumerated() {
            // The cover file rides in the same upload. Content
            // type by extension (jpg/png), everything else stays MP3.
            let ext = (file.filename as NSString).pathExtension.lowercased()
            let contentType = ext == "jpg" || ext == "jpeg" ? "image/jpeg"
                : ext == "png" ? "image/png" : "audio/mpeg"
            try handle.write(contentsOf: Data(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(index)\"; filename=\"\(quotedFilename(file.filename))\"\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
            let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
            try handle.write(contentsOf: data)
            try handle.write(contentsOf: Data("\r\n".utf8))
        }
        try handle.write(contentsOf: Data("--\(boundary)--\r\n".utf8))
        try handle.close()
    }

    /// Uploads a complete audiobook (`POST /api/upload`, multipart). The body
    /// is written to a file, never held in memory, and stays there for the
    /// second try after a renewed access. The files are pairs of name and
    /// place; the metadata rides as form fields. Throws on any answer that
    /// is no 2xx.
    func uploadAudiobook(libraryId: String, folderId: String,
                         title: String, author: String?, description: String?,
                         files: [(filename: String, url: URL)]) async throws {
        // The access goes to a public plain address only with the person's
        // consent; asked before the body is written, not only in `perform`.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else {
            throw CleartextRefusal(host: baseURL.host ?? "")
        }
        let boundary = "maer-upload-\(UUID().uuidString)"
        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("upload-\(UUID().uuidString).body")
        defer { try? FileManager.default.removeItem(at: bodyURL) }
        var fields: [(String, String)] = [("title", title)]
        if let author { fields.append(("author", author)) }
        if let description { fields.append(("description", description)) }
        fields += [("library", libraryId), ("folder", folderId)]
        try await Self.writeUploadBody(to: bodyURL, boundary: boundary, fields: fields,
                                       files: files.map { UploadFile(filename: $0.filename, url: $0.url) })

        var request = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        request.httpMethod = "POST"
        request.timeoutInterval = 3600
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        // The one path of every request, so an access that expired while the
        // book was prepared is renewed and the file sent again.
        _ = try await perform(request) { try await HTTP.upload(for: $0, fromFile: bodyURL) }
    }

    // MARK: - The requests

    private func get(path: String, query: [URLQueryItem] = []) async throws -> Data {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { throw APIError.invalidURL }
        components.setQuery(query.isEmpty ? nil : query)
        guard let url = components.url else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        return try await perform(request)
    }

    /// The probe behind the SUSPECT session state. It separates
    /// "server not there yet" (the homeserver restart window) from "server
    /// there and says no". Deliberately a plain, cheap authorized request
    /// WITHOUT the retry/`onUnauthorized` machinery: this is the question
    /// itself, not a request that may ask it again.
    enum AuthorizationProbe { case authorized, rejected, unreachable }

    /// An access that expired is renewed first: its 401 is no answer about
    /// the sign-in, only a refused renewal is.
    func probeAuthorization() async -> AuthorizationProbe {
        guard let sent = authorization else { return .rejected }
        let started = signIn
        let first = await probe(with: sent)
        guard first == .rejected else { return first }
        switch await renewedAccess(sentWith: sent, in: started) {
        case .renewed(let next):
            guard signIn == started else { return .unreachable }
            let second = await probe(with: next)
            // A switch while it was asked: the refusal is not the next one's.
            return second == .rejected && signIn != started ? .unreachable : second
        case .refused: return .rejected
        case .unanswered, .otherSignIn: return .unreachable
        }
    }

    private func probe(with authorization: String) async -> AuthorizationProbe {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/me"))
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        // Nothing goes to a public plain address without the consent.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else { return .unreachable }
        let http: HTTPURLResponse?
        do {
            (_, http) = try await HTTP.data(for: request, lane: .stream, redirects: .sameHost(as: baseURL))
        } catch {
            Logger.library.notice("AUTH probe without an answer reason=\(FailureReason.of(error), privacy: .public)")
            return .unreachable
        }
        guard let http else { return .unreachable }
        if (200...299).contains(http.statusCode) { return .authorized }
        if http.statusCode == 401 { return .rejected }
        // 502/503/504 are the proxy still coming up. Not an answer about us.
        Logger.library.notice("AUTH probe says nothing about the sign-in status=\(http.statusCode)")
        return .unreachable
    }

    /// Whether the access held is one without an expiry: no renewal token
    /// came with it, and none is waiting to be read.
    var holdsLongLivedAccess: Bool { authorization != nil && renewal == nil && !renewalUnread }

    /// The version the server names at `/status`, asked without an access;
    /// nil when it does not answer or names none.
    func serverVersion() async -> String? {
        struct Status: Decodable { let serverVersion: String? }
        var request = URLRequest(url: baseURL.appendingPathComponent("status"))
        request.timeoutInterval = 5
        guard CleartextConsent.mayReach(baseURL.absoluteString) else { return nil }
        do {
            let (data, http) = try await HTTP.data(for: request, lane: .stream, redirects: .sameHost(as: baseURL))
            guard http?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(Status.self, from: data).serverVersion
        } catch {
            Logger.library.notice("AUTH server version unknown reason=\(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// ONE request path with the self-healing policy. A 401 is probed
    /// once more before the logout fires (outage gateways answer 401
    /// spuriously), transient failures (429/5xx/timeouts/connection drops)
    /// back off briefly instead of surfacing straight away.
    /// `sending` is the way out of the request; nil takes the lane of the
    /// API, an upload brings its own.
    private func perform(_ request: URLRequest, repeatable: Bool = true, sending: Sending? = nil) async throws -> Data {
        // While the access could not be read the request would leave
        // without a token, the server would answer 401, and the doubt and
        // its probe would end in a sign-in that nothing called for.
        guard !accessUnknown else { throw APIError.accessUnknown }
        // The sign-in this request belongs to: it was built just now, with
        // no wait between.
        let started = signIn
        do {
            return try await answer(to: request, in: started, repeatable: repeatable, sending: sending)
        } catch {
            // Whatever ended it: with another sign-in in its place the
            // caller must not keep for that one what this request carried.
            // After a sign-out alone nobody took the place.
            guard signIn != started, authorization != nil else { throw error }
            Logger.library.notice("AUTH a request of a sign-in that was replaced ended reason=\(FailureReason.of(error), privacy: .public)")
            throw SignInLeft()
        }
    }

    private typealias Sending = (URLRequest) async throws -> (Data, HTTPURLResponse?)

    /// The answer to a request sent under the sign-in `started`.
    private func answer(to request: URLRequest, in started: Int, repeatable: Bool, sending: Sending?) async throws -> Data {
        // Nothing goes to a public plain address without the consent: no
        // sign-in, no request in the background.
        guard CleartextConsent.mayReach(baseURL.absoluteString) else {
            throw CleartextRefusal(host: baseURL.host ?? "")
        }
        let sent = request.value(forHTTPHeaderField: "Authorization")
        // The door runs the policy (401 probed once, 429 and 5xx backed off
        // twice, transient URL errors likewise) and hands back the LAST
        // response; the logout hook stays here, at the one place that
        // knows what a confirmed 401 means for this client.
        // Another host is not asked: its 401 would raise doubt about a
        // sign-in it never saw.
        let base = baseURL, redirects = RedirectGuard.sameHost(as: base)
        let ask: Sending = sending ?? { request in
            let answer: (Data, HTTPURLResponse?)
            do {
                answer = try await HTTP.data(for: request, lane: .api, repeatable: repeatable, redirects: redirects)
            } catch {
                if !error.isCancellation { RedirectFindings.shared.note(nil, server: base) }
                throw error
            }
            let foreign = redirects.foreignRedirect(of: base)
            RedirectFindings.shared.note(foreign, server: base)
            if let foreign { throw APIError.redirected(foreign) }
            return answer
        }
        let (data, http) = try await ask(request)
        guard let http else { throw APIError.invalidResponse }
        if (200...299).contains(http.statusCode) {
            noteTaken(request, in: started)
            return data
        }
        guard http.statusCode == 401 else {
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        // A confirmed 401 of an access that expires is renewed once and the
        // request asked again with the new access: the server stored
        // nothing for a refused request, so a write is asked again too.
        // Without a token in the request there is nothing to renew.
        let answer: AccessAnswer = sent == nil
            ? (signIn == started ? .refused : .otherSignIn)
            : await renewedAccess(sentWith: sent, in: started)
        switch answer {
        case .renewed(let renewed):
            var again = request
            again.setValue(renewed, forHTTPHeaderField: "Authorization")
            let (againData, againHTTP) = try await ask(again)
            guard let againHTTP else { throw APIError.invalidResponse }
            if (200...299).contains(againHTTP.statusCode) {
                noteTaken(again, in: started)
                return againData
            }
            if againHTTP.statusCode == 401, signIn == started { onUnauthorized?() }
            throw APIError.http(againHTTP.statusCode, String(data: againData, encoding: .utf8) ?? "")
        case .refused:
            // Only a CONFIRMED 401 (survived the probe retry) raises doubt.
            onUnauthorized?()
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        case .unanswered:
            throw APIError.accessNotRenewed
        case .otherSignIn:
            Logger.library.notice("AUTH a refusal of a sign-in that no longer holds: not asked again")
            throw CancellationError()
        }
    }

    /// The server took this request with an access of the sign-in that
    /// still holds. Only the paths that need one say so: `/status` answers
    /// everybody.
    private func noteTaken(_ request: URLRequest, in started: Int) {
        guard signIn == started, request.value(forHTTPHeaderField: "Authorization") != nil,
              request.url?.path.contains("/api/") == true else { return }
        onAuthorized?()
    }

    private func patch(path: String, body: [String: Any]) async throws -> Data {
        try await send(method: "PATCH", path: path, body: body)
    }

    private func send(method: String, path: String, body: [String: Any]? = nil,
                      repeatable: Bool = true) async throws -> Data {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.jsonBody(body)
        }
        return try await perform(request, repeatable: repeatable)
    }

    /// Like `send`, but with an arbitrary JSON body (dict OR array). For
    /// endpoints like `download-episodes` that expect a JSON list.
    private func sendJSON(method: String, path: String, json: Any, repeatable: Bool = true) async throws -> Data {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.jsonBody(json)
        return try await perform(request, repeatable: repeatable)
    }

    /// Decode OFF the main actor. APIClient is MainActor-isolated by project
    /// default, so the big payloads (all-progress, library pages, podcast
    /// details) used to be parsed on the UI thread and caused visible hitches
    /// during the silent cache refresh. Same pattern as ImageCache.
    private func decode<T: Decodable & Sendable>(_ type: T.Type, from data: Data) async throws -> T {
        do {
            // detached because the decode is CPU work and the client is MainActor by default
            return try await Task.detached(priority: .userInitiated) {
                // Regression guard: JSON decode stays off the main actor.
                #if DEBUG
                dispatchPrecondition(condition: .notOnQueue(.main))
                #endif
                return try JSONDecoder().decode(T.self, from: data)
            }.value
        } catch let DecodingError.keyNotFound(key, _) {
            throw APIError.decoding("Field '\(key.stringValue)' missing in the response")
        } catch let DecodingError.typeMismatch(_, context) {
            throw APIError.decoding(context.debugDescription)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

}

// MARK: - Global search (SearchableProvider)

/// Lenient decode of `GET api/libraries/{id}/search`. Only what the results
/// need.
nonisolated private struct ABSSearchResponse: Decodable {
    struct BookHit: Decodable { let libraryItem: LibraryItem? }
    struct AuthorHit: Decodable { let id: String?; let name: String? }
    struct SeriesHit: Decodable {
        struct Series: Decodable { let id: String?; let name: String? }
        let series: Series?
    }
    let book: [BookHit]?
    let authors: [AuthorHit]?
    let series: [SeriesHit]?
}

extension APIClient: SearchableProvider {
    @MainActor
    func search(query: String) async throws -> [SearchResult] {
        #if DEBUG
        if UITestSeed.isActive { return offlineSearch(query) }   // seeded stock, no server
        #endif
        guard await Reachability.isConnected() else { return offlineSearch(query) }
        guard let libraryId = resolvedLibraryId() else { return offlineSearch(query) }
        let data = try await get(
            path: "api/libraries/\(libraryId)/search",
            query: [URLQueryItem(name: "q", value: query),
                    URLQueryItem(name: "limit", value: "10")]
        )
        let response = try await decode(ABSSearchResponse.self, from: data)
        var out: [SearchResult] = []
        for hit in response.book ?? [] {
            guard let item = hit.libraryItem else { continue }
            out.append(SearchResult(
                id: item.id, kind: .book, title: item.title,
                subtitle: item.author, coverURL: coverURL(forItemId: item.id)))
        }
        for hit in response.authors ?? [] {
            guard let name = hit.name, !name.isEmpty else { continue }
            out.append(SearchResult(id: "author:\(name)", kind: .author, title: name))
        }
        for hit in response.series ?? [] {
            guard let name = hit.series?.name, !name.isEmpty else { continue }
            out.append(SearchResult(id: "series:\(name)", kind: .series, title: name))
        }
        return out
    }

    /// The stored library id (settings picker), else the last id the library
    /// actually loaded. Nil only before any library ever loaded.
    private func resolvedLibraryId() -> String? {
        let stored = AppStorageKeys.string(AppStorageKeys.selectedLibraryId)
        return (stored?.isEmpty == false) ? stored : LibraryViewModel.lastKnownLibraryId
    }

    /// Offline: search the cached library stock (the entries the offline cache
    /// serves). Books plus matching author/series groups.
    private func offlineSearch(_ query: String) -> [SearchResult] {
        let entries = AppSession.shared.libraryViewModel.entries
        var out: [SearchResult] = []
        for entry in entries {
            let meta = entry.item.media?.metadata
            let fields = [entry.item.title, meta?.authorName, meta?.narratorName, meta?.seriesName]
            guard fields.contains(where: { $0.map { PodcastLocalSearch.matches($0, query) } ?? false })
            else { continue }
            out.append(SearchResult(
                id: entry.id, kind: .book, title: entry.item.title,
                subtitle: entry.item.author, coverURL: coverURL(forItemId: entry.id),
                isPlayableNow: DownloadManager.shared.isDownloaded(itemId: entry.id)))
        }
        let authors = Set(entries.compactMap(\.item.author)).filter { PodcastLocalSearch.matches($0, query) }
        out += authors.sorted().map { SearchResult(id: "author:\($0)", kind: .author, title: $0) }
        let series = Set(entries.compactMap { LibraryViewModel.baseSeriesName($0.item.media?.metadata?.seriesName) })
            .filter { PodcastLocalSearch.matches($0, query) }
        out += series.sorted().map { SearchResult(id: "series:\($0)", kind: .series, title: $0) }
        return out
    }
}
