// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The renewal of an expiring access to an Audiobookshelf server, measured
/// at 2.37.2: the access lasts an hour, the renewal token thirty days;
/// `POST /auth/refresh` takes the renewal token only in the header
/// `x-refresh-token`, answers with both tokens in the body when asked by
/// `x-return-tokens`, and turns the renewal token over each time. An access
/// that expired is known only by its 401.
///
/// A server that still gives the long-lived `token` needs none of this
/// (`SignInTokens.of`): the renewal runs only for an access that expires.
nonisolated enum TokenRenewal {
    /// Where the renewal token and a renewed access are kept: the one door
    /// of the renewal token into the keychain, a seam for the witness.
    struct Door: Sendable {
        /// The read as the keychain answers it: a keychain that cannot be
        /// read now is unknown, never „no renewal token“.
        var read: @Sendable () -> KeychainRead
        var saveRenewal: @Sendable (Secret) -> Void
        var deleteRenewal: @Sendable () -> Void
        var saveAccess: @Sendable (Secret) -> Void
        /// The keychain's number when it kept a token it was to delete.
        var keptStatus: @Sendable () -> OSStatus? = { nil }

        /// Each step changes the one item of the sign-in first
        /// (`ABSStoredAccess`), then the single item.
        static let keychain = Door(
            read: {
                switch ABSStoredAccess.standing() {
                case .counts(let item), .unfinished(let item, _):
                    guard let renewal = item.renewal else { return .missing }
                    return .value(renewal)
                case .unread:
                    return .unreadable
                case .bare:
                    return TokenRenewal.stored
                case .outdated(let item):
                    // Of a sign-in before the older build's: it goes nowhere.
                    guard case .value(let renewal) = TokenRenewal.stored,
                          renewal == item.renewal || renewal == item.former?.renewal else { return TokenRenewal.stored }
                    return .missing
                }
            },
            saveRenewal: { renewal in
                ABSStoredAccess.change(making: true) { $0.renewal = renewal }
                _ = TokenRenewal.storeRenewal(renewal)
            },
            deleteRenewal: {
                ABSStoredAccess.change(making: false) { $0.renewal = nil }
                _ = TokenRenewal.storeRenewal(nil)
            },
            saveAccess: { access in
                ABSStoredAccess.change(making: true) {
                    $0.former = .init(address: $0.address, access: $0.access, renewal: $0.renewal)
                    $0.access = access
                }
                if TokenRenewal.storeAccess(access) == .new { ABSStoredAccess.finish() }
            },
            keptStatus: { KeychainStore.failedStatus(forKey: KeychainKey.apiRefreshToken) })
    }

    /// The single item of the renewal token.
    private static var stored: KeychainRead { KeychainStore.read(forKey: KeychainKey.apiRefreshToken) }

    /// Writes the single item of the renewal token, or deletes it for none.
    /// Says whether it holds.
    static func storeRenewal(_ renewal: Secret?) -> Bool {
        guard let renewal else { return KeychainStore.delete(forKey: KeychainKey.apiRefreshToken) }
        return KeychainStore.save(renewal.reveal(), forKey: KeychainKey.apiRefreshToken)
    }

    /// Writes the single item of the access and reads it back.
    static func storeAccess(_ access: Secret) -> TokenStore.Outcome {
        TokenStore.store(access.reveal(), save: { KeychainStore.save($0, forKey: KeychainKey.apiToken) },
                         read: { KeychainStore.read(forKey: KeychainKey.apiToken) })
    }

    /// Deletes the single item while it still holds `renewal`, which a
    /// sign-in that is over left behind. Says whether it no longer stands.
    static func dropStored(_ renewal: Secret?) -> Bool {
        guard let renewal else { return true }
        switch stored {
        case .value(let value) where value == renewal: return storeRenewal(nil)
        case .unreadable: return false
        case .value, .missing, .undecodable: return true
        }
    }

    /// What a renewal brought: new tokens, a refusal of the renewal token
    /// (it expired or was revoked), or no answer to go by.
    enum Outcome: Equatable, Sendable {
        case renewed(SignInTokens)
        case refused
        case failed
    }

    /// The request of a renewal: to the server of the sign-in, the renewal
    /// token in its header, no body. Nil for a public plain address without
    /// the person's consent: the renewal token goes there as little as the
    /// access does (`CleartextConsent`).
    static func request(base: URL, renewal: Secret) -> URLRequest? {
        guard CleartextConsent.mayReach(base.absoluteString) else { return nil }
        var request = URLRequest(url: base.appendingPathComponent("auth/refresh"))
        request.httpMethod = "POST"
        request.setValue(renewal.reveal(), forHTTPHeaderField: "x-refresh-token")
        request.setValue("true", forHTTPHeaderField: "x-return-tokens")
        request.timeoutInterval = 15
        return request
    }

    /// The renewal token held after a renewal: the one the answer brought,
    /// else the old one, which an answer without a renewal token leaves as
    /// it was. A later refusal of it goes the way of `.refused`. Pure.
    static func kept(old: Secret?, answered: Secret?) -> Secret? {
        answered ?? old
    }

    /// The outcome of the server's answer. A refusal by sign-in (the one
    /// rule of a status, `StatusMeaning`) refuses the renewal token; a
    /// redirect is no answer, it is not followed; an answer that does not
    /// read renews nothing. Pure.
    static func outcome(status: Int, body: Data) -> Outcome {
        if (200...299).contains(status) {
            let user: LoginUser
            do {
                user = try JSONDecoder().decode(LoginResponse.self, from: body).user
            } catch {
                return .failed
            }
            guard let tokens = SignInTokens.of(user) else { return .failed }
            return .renewed(tokens)
        }
        return StatusMeaning.from(status: status) == .signIn ? .refused : .failed
    }

    /// Asks the server of the sign-in for new tokens, in a session of its
    /// own that keeps no cookie and follows no redirect: the renewal token
    /// reaches only this host.
    static func ask(base: URL, renewal: Secret) async -> Outcome {
        let host = base.host ?? "-"
        // The door is asked where the request is sent, as at every way out,
        // and again where it is built, so no other sender of it passes.
        guard CleartextConsent.mayReach(base.absoluteString),
              let built = Self.request(base: base, renewal: renewal) else {
            Logger.library.notice("AUTH renewal host=\(host, privacy: .public) outcome=failed reason=noCleartextConsent")
            return .failed
        }
        let flow = HTTP.SignInFlow(followsRedirects: false)
        defer { flow.close() }
        do {
            let (data, http) = try await flow.data(for: built)
            let outcome = outcome(status: http.statusCode, body: data)
            Logger.library.notice("AUTH renewal host=\(host, privacy: .public) status=\(http.statusCode) outcome=\(outcome.word, privacy: .public)")
            return outcome
        } catch {
            Logger.library.notice("AUTH renewal host=\(host, privacy: .public) outcome=failed reason=\(FailureReason.of(error), privacy: .public)")
            return .failed
        }
    }
}

nonisolated extension TokenRenewal.Outcome {
    /// The outcome in a word for the log line; never a token.
    var word: String {
        switch self {
        case .renewed(let tokens): tokens.renewal == nil ? "renewed without renewal token" : "renewed"
        case .refused: "refused"
        case .failed: "failed"
        }
    }
}
