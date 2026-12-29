// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// An app password this app fetched itself, with the account it is for, as
/// one item of the keychain. Only such a one is given back at a sign-out; one
/// the person made and typed is theirs.
nonisolated struct NextcloudAccess: Codable, Equatable, Sendable {
    let address: String
    let user: String
    let password: Secret
    /// Whether it may go back to its address: read while the consent stands,
    /// it holds for the way back also after the consent went with the
    /// account. Always for an address that needs no consent.
    let isAgreed: Bool
    /// The same, kept with the access of an account another one replaced.
    private var agreedAtLeaving: Bool?

    init(address: String, user: String, password: Secret) {
        self.address = address
        self.user = user
        self.password = password
        isAgreed = CleartextConsent.mayReach(address)
    }

    static func == (one: Self, other: Self) -> Bool {
        one.address == other.address && one.user == other.user && one.password == other.password
    }

    private enum CodingKeys: String, CodingKey { case address, user, password, agreedAtLeaving }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        address = try fields.decode(String.self, forKey: .address)
        user = try fields.decode(String.self, forKey: .user)
        password = Secret(try fields.decode(String.self, forKey: .password))
        agreedAtLeaving = try fields.decodeIfPresent(Bool.self, forKey: .agreedAtLeaving)
        isAgreed = agreedAtLeaving == true || CleartextConsent.mayReach(address)
    }

    /// The password comes out here, into the one item of the keychain.
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(address, forKey: .address)
        try fields.encode(user, forKey: .user)
        try fields.encode(password.reveal(), forKey: .password)
        try fields.encodeIfPresent(agreedAtLeaving, forKey: .agreedAtLeaving)
    }

    /// Asked before the consent of an account that is replaced goes: its
    /// access goes back only once the next one is stored (`settle`). Where
    /// the keychain does not take the note, the access stays unreturned.
    static func keepAgreement(at address: String) {
        guard var access = stored, access.isAgreed, CleartextAddress.reach(of: access.address) == .public,
              CleartextConsent.key(of: access.address) == CleartextConsent.key(of: address) else { return }
        access.agreedAtLeaving = true
        if !access.store() { Logger.gpodder.error("GPODDER the keychain did not note the consent of the access that goes back") }
    }

    /// The one kept here; nil when there is none or it does not read.
    static var stored: NextcloudAccess? {
        guard let item = KeychainStore.load(forKey: KeychainKey.gpodderAccess) else { return nil }
        do {
            return try JSONDecoder().decode(NextcloudAccess.self, from: Data(item.reveal().utf8))
        } catch {
            Logger.gpodder.error("GPODDER the fetched access does not read: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// Says whether the keychain took it.
    func store() -> Bool {
        do {
            return KeychainStore.save(String(decoding: try JSONEncoder().encode(self), as: UTF8.self), forKey: KeychainKey.gpodderAccess)
        } catch {
            Logger.gpodder.error("GPODDER the fetched access does not encode: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// Takes it out of the keychain; says whether it is gone.
    @discardableResult
    static func forget() -> Bool {
        guard KeychainStore.delete(forKey: KeychainKey.gpodderAccess) else {
            Logger.gpodder.error("GPODDER the keychain keeps the fetched access")
            return false
        }
        return true
    }
}

/// The sign-in at a Nextcloud in the browser: the server names a page, the
/// person allows the access there, and the app fetches an app password.
@MainActor
enum NextcloudSignIn {
    enum Outcome: Equatable {
        case signedIn
        case cancelled
        case failed(String)
    }

    /// The whole way at the address the person typed. `open` shows the page,
    /// `keep` stores the account as the form does and says whether the
    /// keychain took it.
    static func run(at typed: URL, open: (URL) -> Void,
                    keep: (_ address: String, _ user: String, _ password: String) -> Bool,
                    now: () -> Date = { Date() },
                    wait: () async throws -> Void = { try await JellyfinQuickConnect.waitBetweenLooks() }) async -> Outcome {
        let client = GPodderClient(config: GPodderConfig(baseURL: typed, username: "", password: nil, deviceId: ""), byPerson: true)
        do {
            let start = try await client.startInBrowser()
            try Task.checkCancellation()
            open(start.page)
            return await store(try await client.grant(after: start, now: now, wait: wait), typed: typed, keep: keep)
        } catch {
            return error.isCancellation ? .cancelled : .failed(ErrorSentence.of(error))
        }
    }

    /// Keeps an access that arrived. The keychain comes before everything
    /// else. What it does not take goes back to the server, and so does an
    /// access the person cancelled while it was on its way: the server hands
    /// it out once, and nobody would know of it.
    private static func store(_ grant: NextcloudLogin.Grant, typed: URL, keep: (String, String, String) -> Bool) async -> Outcome {
        let address = NextcloudLogin.address(named: grant.server, typed: typed)
        let access = NextcloudAccess(address: address, user: grant.user, password: grant.password)
        guard !Task.isCancelled else {
            await giveBack(access)
            return .cancelled
        }
        let before = NextcloudAccess.stored
        guard access.store() else {
            let sentence = ErrorSentence.notStored(status: KeychainStore.failedStatus(forKey: KeychainKey.gpodderAccess))
            await giveBack(access)
            return .failed(sentence)
        }
        guard keep(address, grant.user, grant.password.reveal()) else {
            let sentence = ErrorSentence.notStored(status: KeychainStore.failedStatus(forKey: KeychainKey.gpodderPassword))
            // The account before may still stand, with its own access.
            if before?.store() != true { NextcloudAccess.forget() }
            await giveBack(access)
            return .failed(sentence)
        }
        if let kept = GPodderSync.baseURL(from: AppStorageKeys.gpodderServerURLValue) {
            AppStorageKeys.set(kept.absoluteString, for: AppStorageKeys.gpodderNextcloudAddress)
        }
        Logger.gpodder.notice("GPODDER signed in at a Nextcloud in the browser")
        // The one it takes the place of is nobody's any more.
        if let before, before != access { Task { await giveBack(before) } }
        return .signedIn
    }

    /// Gives an access back to its server, which then takes it no more; false
    /// when the server could not be told. A cancel does not tear it off.
    @discardableResult
    static func giveBack(_ access: NextcloudAccess) async -> Bool {
        guard let address = GPodderSync.baseURL(from: access.address) else { return false }
        let client = GPodderClient(config: GPodderConfig(baseURL: address, username: access.user, password: access.password, deviceId: ""),
                                   isAgreed: access.isAgreed)
        return await Task { await client.giveBackAppPassword() }.value
    }

    /// After a sign-out on this device: gives back what the account was
    /// signed in with, if this app fetched it. The sentence for a server that
    /// could not be told, else nil.
    static func signedOut(with access: NextcloudAccess?) async -> String? {
        guard let access, await !giveBack(access) else { return nil }
        return String(localized: "You are signed out here. Your Nextcloud still lists Mär. You can remove Mär there under Security.")
    }

    /// Asked after an account was stored: a fetched access that is no longer
    /// what signs in, because another account or a password of the person's
    /// own took its place, goes from the keychain and back to its server as
    /// far as that answers. A keychain that does not read says nothing.
    /// Answers the way back while there is one.
    @discardableResult
    static func settle() -> Task<Void, Never>? {
        guard let access = NextcloudAccess.stored else { return nil }
        switch KeychainStore.read(forKey: KeychainKey.gpodderPassword) {
        case .value(let password): if password == access.password { return nil }
        case .missing: break
        case .undecodable, .unreadable: return nil
        }
        NextcloudAccess.forget()
        return Task { _ = await giveBack(access) }
    }
}

extension GPodderClient {
    /// Begins a sign-in in the browser. The name the person reads there is
    /// the one this request names itself with.
    func startInBrowser() async throws -> NextcloudLogin.Start {
        guard let isOne = try await recognisesNextcloud(remembers: false) else { throw GPodderError.network }
        guard isOne, let url = Self.address(base: config.baseURL, path: NextcloudLogin.startPath) else { throw GPodderError.noBrowserSignIn }
        var asked = Self.browserRequest(url)
        AppUserAgent.show(on: &asked)
        let (body, answer) = try await askedOnce(asked)
        switch answer {
        case 200:
            switch NextcloudLogin.offer(body, typed: config.baseURL) {
            case .start(let start): return start
            case .elsewhere: throw GPodderError.signInElsewhere
            case .unreadable: throw GPodderError.badPayload
            }
        case 404, 405: throw GPodderError.noBrowserSignIn
        case 429: throw GPodderError.tooManyAttempts
        default: throw GPodderError.status(answer)
        }
    }

    /// Looks until the person allowed the access. The device may sleep or
    /// lose its network while they are in the browser, so a look that fails
    /// is no end; the server's own limit is.
    func grant(after start: NextcloudLogin.Start, now: () -> Date, wait: () async throws -> Void) async throws -> NextcloudLogin.Grant {
        let end = now().addingTimeInterval(NextcloudLogin.limit)
        while true {
            switch await look(start) {
            case .granted(let grant): return grant
            case .lockedOut: throw GPodderError.tooManyAttempts
            case .waiting: break
            }
            guard now() < end else { throw GPodderError.signInRanOut }
            try await wait()
        }
    }

    /// One look, in a task of its own: torn off by a cancel, it would lose an
    /// access the server hands out once.
    private func look(_ start: NextcloudLogin.Start) async -> NextcloudLogin.Look {
        var asked = Self.browserRequest(start.endpoint)
        var form = URLComponents()
        form.setQuery([URLQueryItem(name: "token", value: start.word.reveal())])
        asked.httpBody = form.percentEncodedQuery.map { Data($0.utf8) }
        asked.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let request = asked
        return await Task {
            do {
                let (body, status) = try await self.askedOnce(request)
                return NextcloudLogin.look(status: status, body: body)
            } catch {
                Logger.gpodder.notice("GPODDER a look at the sign-in in the browser failed: \(FailureReason.of(error), privacy: .public)")
                return .waiting
            }
        }.value
    }

    /// Gives this sign-in's app password back; one the server no longer
    /// takes is gone already.
    func giveBackAppPassword() async -> Bool {
        do {
            var asked = try request(NextcloudLogin.givingBackPath, method: "DELETE", query: [URLQueryItem(name: "format", value: "json")])
            asked.httpShouldHandleCookies = false
            asked.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
            let (_, status) = try await askedOnce(asked)
            let isGone = (200..<300).contains(status) || status == 401
            Logger.gpodder.notice("GPODDER app password given back=\(isGone) status=\(status)")
            return isGone
        } catch {
            Logger.gpodder.notice("GPODDER app password not given back: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    private static func browserRequest(_ url: URL) -> URLRequest {
        var asked = URLRequest(url: url)
        asked.httpMethod = "POST"
        asked.httpShouldHandleCookies = false
        return asked
    }

    /// Asked once: an access is handed out and given back only once.
    private func askedOnce(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (body, answer) = try await exchange(request)
            guard let answer else { throw GPodderError.network }
            return (body, answer.statusCode)
        } catch {
            throw Self.doorFailure(error)
        }
    }
}
