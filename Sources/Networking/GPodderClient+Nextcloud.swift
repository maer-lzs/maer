// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The second tongue of the client: the app "GPodder Sync" of a Nextcloud.
/// It knows no device and no sign-in of its own, keeps one stand per episode
/// (the one written last, whatever its moment), and answers 200 also for what
/// it did not keep. A Nextcloud locks an address out after ten refused
/// sign-ins, so a refusal is never followed by a second try.
extension GPodderClient {
    // MARK: Which tongue

    /// Asks by the paths of the gpodder API, and by those of a Nextcloud
    /// where nothing answers the first and the server turns out to be one.
    func spoken<T: Sendable>(api: () async throws -> T, nextcloud: () async throws -> T) async throws -> T {
        if !isNextcloud {
            do {
                let answer = try await api()
                answersAPI = true
                return answer
            } catch GPodderError.status(404) where !answersAPI {
                guard try await recognisesNextcloud() == true else { throw GPodderError.status(404) }
            }
        }
        return try await nextcloud()
    }

    /// Asks the server's open page whether it is a Nextcloud, without the
    /// sign-in; nil when no answer came. A yes is remembered for the address,
    /// a no is not: a login page in front of the server answers so too.
    /// `remembers: false` asks for an address that is only typed yet, and
    /// says where that server redirects to.
    func recognisesNextcloud(remembers: Bool = true) async throws -> Bool? {
        guard !isGpodderNet, let url = Self.address(base: config.baseURL, path: NextcloudServer.statusPath) else { return false }
        var asked = URLRequest(url: url)
        asked.httpShouldHandleCookies = false
        do {
            let (body, answer) = try await exchange(asked)
            guard let answer else { return nil }
            guard answer.statusCode == 200, NextcloudServer.isStatus(body) else {
                return answer.statusCode < 500 ? false : nil
            }
        } catch {
            if error.isCancellation { throw error }
            if !remembers, case GPodderError.redirected = error { throw error }
            Logger.gpodder.notice("GPODDER not known whether the server is a Nextcloud: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
        if !isNextcloud { Logger.gpodder.notice("GPODDER the server is a Nextcloud") }
        isNextcloud = true
        if remembers { AppStorageKeys.set(config.baseURL.absoluteString, for: AppStorageKeys.gpodderNextcloudAddress) }
        return true
    }

    /// Whether the address was a Nextcloud when it was asked last.
    static func isKnownNextcloud(_ address: URL) -> Bool {
        AppStorageKeys.string(AppStorageKeys.gpodderNextcloudAddress) == address.absoluteString
    }

    // MARK: A refused sign-in

    /// Whether the Nextcloud refused this sign-in and nobody signed in anew
    /// since. Until then only what the person starts asks again.
    static func isRefused(_ config: GPodderConfig) -> Bool { refusal(of: config) != nil }

    /// The word of the refusal; nil where none stands.
    private static func refusal(of config: GPodderConfig) -> String? {
        guard let kept = AppStorageKeys.stringArray(AppStorageKeys.gpodderRefusedSignIn), kept.count == 3,
              kept[0] == config.baseURL.absoluteString, kept[1] == config.username else { return nil }
        return kept[2]
    }

    private static func refusalError(_ message: String) -> GPodderError {
        NextcloudServer.isDisabled(message) ? .accountDisabled : .signIn(401)
    }

    /// Whether another password is stored for this sign-in by now: a late
    /// answer to the one before says nothing about it.
    private var isReplaced: Bool {
        guard GPodderSync.baseURL(from: AppStorageKeys.gpodderServerURLValue) == config.baseURL,
              AppStorageKeys.gpodderUsernameValue == config.username,
              let stored = AppStorageKeys.gpodderStoredPassword else { return false }
        return stored != config.password
    }

    /// Keeps a refusal, unless it is of a password replaced meanwhile, and
    /// answers what it is said as.
    func refused(with body: Data) -> GPodderError {
        let message = NextcloudServer.message(body) ?? ""
        guard !isReplaced else { return Self.refusalError(message) }
        AppStorageKeys.set([config.baseURL.absoluteString, config.username, message], for: AppStorageKeys.gpodderRefusedSignIn)
        return Self.refusalError(message)
    }

    // MARK: The four ways

    /// The subscriptions; `since` in the server's seconds. Some servers
    /// answer everything whatever `since` says, so it narrows and is no proof.
    func nextcloudSubscriptions(since: Int? = nil) async throws -> Data {
        try await askNextcloud("subscriptions", query: since.map { [URLQueryItem(name: "since", value: String($0))] } ?? [])
    }

    /// Both lists always go along, an empty one too: without one of them the
    /// app takes nothing.
    func changeNextcloudSubscriptions(add: [String], remove: [String]) async throws {
        _ = try await askNextcloud("subscription_change/create", method: "POST", body: JSONBody.data(["add": add, "remove": remove]))
    }

    /// The one stand of each episode heard after `since`. The app compares
    /// with the moment of listening, not of the upload, so a round asks from
    /// zero: what another device heard without a network and sent later
    /// would be missing behind any other moment.
    func nextcloudActions(since: Int = 0) async throws -> [GPodderEpisodeAction] {
        let body = try await askNextcloud("episode_action", query: [URLQueryItem(name: "since", value: String(since))])
        return try Self.decodeActions(body).actions.map { action in
            GPodderEpisodeAction(podcast: action.podcast, episode: action.episode, action: action.action, timestamp: action.timestamp,
                                 position: NextcloudServer.named(action.position), total: NextcloudServer.named(action.total),
                                 started: NextcloudServer.named(action.started))
        }
    }

    func uploadNextcloudActions(_ actions: [[String: Any]]) async throws {
        let body = try JSONBody.data(actions.map { action in
            var action = action
            action["device"] = nil
            if let moment = action["timestamp"] as? String { action["timestamp"] = NextcloudServer.zoned(moment) }
            return action
        })
        _ = try await askNextcloud("episode_action/create", method: "POST", body: body, repeatable: false)
    }

    /// Sends one stand unless the server holds one as new. Asked from just
    /// before its moment, so the answer names only the few heard since.
    /// `stillCounts` is asked after that answer: a stand overtaken meanwhile
    /// could be written behind the newer one, and the last written stays.
    func uploadNextcloudStand(_ action: [String: Any], heardAtMs: Double, stillCounts: () -> Bool) async throws {
        let episode = PodcastSubscriptions.normalizeEnclosure(action["episode"] as? String ?? "")
        let since = max(0, (WholeNumber.of((heardAtMs / 1000).rounded(.down)) ?? 0) - 1)
        let there = try await nextcloudActions(since: since)
            .filter { $0.episode.map(PodcastSubscriptions.normalizeEnclosure) == episode }
        guard stillCounts() else {
            Logger.gpodder.notice("GPODDER stand not sent: a later one is on its way, or the account was left")
            return
        }
        guard GPodderPushRules.goesOverNow(heardAtMs, at: action["position"] as? Int, held: Self.moments(of: there)[episode],
                                           heldPlace: there.last?.position) else {
            Logger.gpodder.notice("GPODDER stand not sent: the server holds one as new")
            return
        }
        try await uploadNextcloudActions([action])
    }

    /// The moment (ms) of the stand held for each episode, by its compared
    /// address. One whose moment does not read counts as the newest: nobody
    /// knows what would be written over.
    static func moments(of actions: [GPodderEpisodeAction]) -> [String: Double] {
        Dictionary(actions.compactMap { action in
            action.episode.map { (PodcastSubscriptions.normalizeEnclosure($0), GPodderSync.parseTimestamp(action.timestamp) ?? .infinity) }
        }, uniquingKeysWith: max)
    }

    // MARK: One question

    /// One question to the app. A lost connection and a failing server are
    /// asked again by the shared policy, a refusal and a lock-out never.
    /// No cookie travels: the session of a cookie would answer for a
    /// password that is no longer right.
    private func askNextcloud(_ way: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
                              repeatable: Bool = true) async throws -> Data {
        if !byPerson, let message = Self.refusal(of: config) { throw Self.refusalError(message) }
        var asked = try request(NextcloudServer.appPath + way, method: method, query: query, body: body)
        asked.httpShouldHandleCookies = false
        var attempt = 0
        while true {
            let status: Int, answer: Data
            do {
                let (data, http) = try await exchange(asked)
                guard let http else { throw GPodderError.network }
                (status, answer) = (http.statusCode, data)
            } catch {
                guard case .retry(let ms) = RequestRetryPolicy.decide(status: nil, urlErrorCode: (error as? URLError)?.code.rawValue,
                                                                      attempt: attempt, repeatable: repeatable) else { throw Self.doorFailure(error) }
                attempt += 1
                try await Self.pause(ms: ms)
                continue
            }
            if status >= 500, case .retry(let ms) = RequestRetryPolicy.decide(status: status, urlErrorCode: nil, attempt: attempt, repeatable: repeatable) {
                attempt += 1
                try await Self.pause(ms: ms)
                continue
            }
            return try await read(answer, status: status)
        }
    }

    /// What an answer of the app says.
    private func read(_ body: Data, status: Int) async throws -> Data {
        switch status {
        case 200..<300:
            if Self.isRefused(config) { AppStorageKeys.remove(AppStorageKeys.gpodderRefusedSignIn) }
            return body
        case 401: throw refused(with: body)
        case 404:
            // The app is missing, or another server stands here by now.
            switch try await recognisesNextcloud() {
            case true?: throw GPodderError.appMissing
            case nil: break
            case false?:
                isNextcloud = false
                AppStorageKeys.remove(AppStorageKeys.gpodderNextcloudAddress)
            }
            throw GPodderError.status(404)
        case 429: throw GPodderError.tooManyAttempts
        case 403: throw GPodderError.signIn(403)
        default: throw GPodderError.status(status)
        }
    }
}
