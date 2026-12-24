// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Security

/// The sign-in to a Mär sync service. The address is checked for its
/// shape before anything is sent, the service's key is met BEFORE the
/// password goes anywhere, the password is traded for a device token once,
/// and what the person typed is stored only when the service said yes. The
/// view shows the outcome; it decides nothing.
///
/// **The meeting comes first, and it is the point of this file now.** The
/// sign-in is the one moment a person is looking at the screen, so it is
/// the moment a service's key is met and held, and the moment a DIFFERENT
/// key is shown as an event instead of being trusted in a background round
/// nobody watches. A changed key stops the sign-in before the secret is
/// sent: sending it first and asking afterwards would hand the account to
/// whoever answered.
@MainActor
enum MaerSyncSignIn {
    enum Outcome: Equatable {
        /// The access the service granted, the account name as it goes into
        /// the settings, and the key of the private feeds from this
        /// password. Nothing of it is kept yet: `store` keeps it together.
        case signedIn(MaerSyncAccess, account: String, feed: Data)
        case missing
        case badAddress
        case refused
        /// A 403 from the proxy: the service answered, but not from this
        /// network. A self-hosted service reachable only over LAN, mesh or
        /// VPN gives this when the device is outside the tunnel, and
        /// "did not answer" would send the person to the wrong end.
        case blockedHere
        /// The service answered, with a status that is no refusal of its
        /// own name (404, 500, 502, 503). An answer, not silence: the person
        /// looks at the service, not at their network.
        case answeredWithError(status: Int)
        /// The service answered, but the answer did not read. An answer too.
        case answerUnreadable
        case unreachable(String)
        /// iOS refused the plain http address before a byte left the
        /// device (App Transport Security, URLError -1022). The service was
        /// never asked, so "did not answer" would send the person to the
        /// service when the remedy is the address or the app's transport
        /// rule.
        case plainAddressRefused
        /// The service offers a different key than the one this device
        /// holds for that address. Nothing was sent, nothing was stored;
        /// the person decides, with both fingerprints in front of them.
        case keyChanged(held: String, offered: String)
        /// The service is there and has not made its key yet. Its operator
        /// ends this by starting the service once with a key.
        case serviceHasNoKey
        /// The key this device holds for the service cannot be read now (a
        /// locked device, a keychain error): unknown, not absent. Nothing
        /// was sent and nothing held over it.
        case keyPinUnreadable
        /// The first meeting of a key the keychain did not take, with the
        /// status it reported. Nothing is held, so nothing of the password
        /// was derived or sent and no token asked for.
        case keyPinNotStored(status: OSStatus?)
        /// The service does not know the key path at all: it is older than
        /// this app. A named case, because "did not answer" would send the
        /// person to their network when the remedy is an update.
        case serviceIsOlder
        /// The service speaks a newer contract than this app. Said before
        /// anything of the password is derived or sent.
        case serviceIsNewer(Int)
        /// The service knows this account's password (not moved yet, or set
        /// by the operator): it must be changed before a sign-in. Nothing
        /// of the password was sent.
        case needsNewPassword
        /// Too many failed attempts; `retryAfter` in seconds when the
        /// service said. Never retried by itself.
        case tooManyAttempts(retryAfter: Int?)
        /// The service asked for a stretching this app does not accept (too
        /// few or too many rounds, a salt of the wrong size). Nothing was sent.
        case unsafeParameters
        /// The new password misses the rule by this many characters.
        /// Checked before anything is asked.
        case newPasswordTooShort(missing: Int)
        /// The new password is the one in force; the service has seen it.
        case newPasswordSameAsCurrent
        /// The new password and its repetition differ.
        case newPasswordRepeatDiffers
        /// This device could not prepare the new password (no randomness
        /// for its salt). Nothing was sent.
        case localFailure
        /// The person signed out or signed in again while the service still
        /// answered (`SignInTurns`): nothing is kept and nothing is said.
        case overtaken
    }

    enum Reach: Equatable {
        case reached
        case badAddress
        /// The same case the sign-in already tells apart: the service
        /// answered with a refusal from outside its network, which is a
        /// different end of the line than a service that says nothing.
        case blockedHere
        /// The same answer the sign-in tells apart: a status that is no
        /// refusal of its own name.
        case answeredWithError(status: Int)
        /// The same answer the sign-in tells apart: it did not read.
        case answerUnreadable
        case silent
        /// The same refusal the sign-in tells apart: the platform, not the
        /// service, said no, and nothing was asked.
        case plainAddressRefused
    }

    /// Whether a transport error is the platform refusing a plain http
    /// address: App Transport Security answers with URLError -1022 before
    /// any byte leaves the device. Telling that apart from silence matters
    /// because the service was never asked.
    nonisolated static func isPlatformRefusal(_ error: Error) -> Bool {
        (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection
    }

    /// The outcome of a failure without a name of its own on the sign-in:
    /// a status and an answer that did not read are answers, the
    /// platform's refusal keeps its name, and only a throw of the transport
    /// is silence, with its reason. The salt, the token and the key step
    /// all end here, so none of them calls a 502 of the proxy silence.
    nonisolated static func outcome(forTransportError error: Error) -> Outcome {
        switch error as? MaerSyncFailure {
        case .status(let status)?: return .answeredWithError(status: status)
        case .unreadable?: return .answerUnreadable
        default: break
        }
        return isPlatformRefusal(error) ? .plainAddressRefused : .unreachable(MaerSyncFailure.reason(of: error))
    }

    /// What a status on the health route means. Pure, so the sentence the
    /// test button shows is decided in one place and can be driven by a
    /// case instead of by a server.
    ///
    /// The rule behind it: an answer that refuses is not silence. A
    /// self-hosted service behind a proxy that only serves LAN, mesh or
    /// VPN gives 403 to a device outside the tunnel, and telling that
    /// person "the service did not answer" sends them to the wrong end,
    /// where they will look at the service instead of at their network.
    /// Every other status is an answer too, with an error: a 502 of the
    /// proxy is no silence. Only no response at all is.
    nonisolated static func reach(forStatus status: Int?) -> Reach {
        switch status {
        case 200: return .reached
        case 403: return .blockedHere
        case let status?: return .answeredWithError(status: status)
        case nil: return .silent
        }
    }

    /// The sentence both buttons show for a status that is an answer, with
    /// the status behind it. Pure, so the two buttons cannot tell two
    /// stories about one status.
    nonisolated static func sentence(answeredWithError status: Int) -> String {
        // The usual 404 is an address where no Mär Sync runs, such as a
        // web page; the sentence leads to checking the address.
        if status == 404 {
            return ErrorSentence.with(String(localized: "No Mär Sync service answers at this address."), code: status)
        }
        return ErrorSentence.with(String(localized: "The service answered with an error."), code: status)
    }

    /// The line of the page while the service keeps failing: since when, and
    /// the status it answered with, if it answered.
    nonisolated static func sentence(failingWith status: Int?, since: Date) -> String {
        ErrorSentence.with(String(localized: "The service has not answered properly since \(since.formatted(date: .abbreviated, time: .shortened))."), code: status)
    }

    /// The sentence both buttons show for an answer that did not read: the
    /// app's sentence for that class, without a bracket, since nothing
    /// reported a number.
    nonisolated static func sentenceForUnreadableAnswer() -> String {
        String(localized: "The server response could not be read.")
    }

    /// `acceptingKey` is the person's answer to a `keyChanged` event: the
    /// fingerprint they accepted, from the event itself. It is compared with
    /// what the service offers NOW, not taken on trust: a key that changed
    /// between the event and the answer is a new event, because the person
    /// accepted one key and not "whatever comes next".
    ///
    /// Contract version 6: the key, then the salt, then only the proof. An
    /// account the service reports in form `secret` does not sign in at all;
    /// its password reached the service and must be changed first, so the
    /// sign-in stops there and nothing of the password travels.
    static func perform(address: String, owner: String, password: String,
                        acceptingKey: String? = nil,
                        device: String = SyncHistoryStore.deviceIdForSignIn(),
                        transport: any MaerSyncTransport = MaerSyncHTTP(),
                        pinAdding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) async -> Outcome {
        let account = SourcePageWrite.typed(owner)
        guard !SourcePageWrite.typed(address).isEmpty, !account.isEmpty, !password.isEmpty else {
            return .missing
        }
        guard let base = MaerSyncPaths.normalized(address) else { return .badAddress }
        let turns = SignInTurns.of(.maerSync), turn = turns.begin()
        if let stop = await meet(base, acceptingKey: acceptingKey, transport: transport, pinAdding: pinAdding) { return stop }
        let salt: MaerSyncSalt
        do {
            salt = try await transport.salt(owner: account, at: base)
        } catch {
            return Self.outcome(forSignInError: error, host: base.host, step: .signInSalt)
        }
        guard salt.form == .proof else {
            Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the account needs a new password first; nothing was sent")
            return .needsNewPassword
        }
        let keys: SignInDerivation.Keys
        do {
            keys = try await SignInDerivation.derived(password: password, salt: salt.salt, rounds: salt.rounds,
                                                      purpose: .signin)
        } catch {
            Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=\(MaerSyncFailure.reason(of: error), privacy: .public)")
            return .unsafeParameters
        }
        do {
            // Only the proof travels. The feed value stays on this device:
            // this password only ever travelled as its proof.
            let token = try await transport.token(owner: account, proof: Secret(keys.proofBase64), device: device, at: base)
            guard turns.holds(turn) else {
                Logger.library.notice("MAERSYNC sign-in answer kept nothing host=\(base.host ?? "-", privacy: .public): signed out or signed in again while it ran")
                return .overtaken
            }
            Logger.library.notice("MAERSYNC signed in host=\(base.host ?? "-", privacy: .public)")
            return .signedIn(MaerSyncAccess(baseURL: base, token: token), account: account, feed: keys.feed)
        } catch {
            return Self.outcome(forSignInError: error, host: base.host, step: .signInToken)
        }
    }

    /// A new password for an account, and a token for this device.
    ///
    /// Two cases, told apart by the service's own answer on `/v1/salt`:
    /// - **form `secret`**, the service knows the password in force (the
    ///   account has not moved, or its operator set a one-time password):
    ///   that password travels ONCE, as `current.secret`, and never again;
    /// - **form `proof`**, an ordinary change: the password in force travels
    ///   only as its proof.
    ///
    /// The new password travels only as its proof, under a salt this device
    /// picks, and `feed` comes from it alone, never from a password that
    /// reached the service. Its rule is checked before anything is asked.
    static func changePassword(address: String, owner: String, current currentPassword: String,
                               new newPassword: String, repeated: String, acceptingKey: String? = nil,
                               device: String = SyncHistoryStore.deviceIdForSignIn(),
                               transport: any MaerSyncTransport = MaerSyncHTTP(),
                               freshSalt: () -> Data? = SignInDerivation.freshSalt,
                               pinAdding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) async -> Outcome {
        let account = SourcePageWrite.typed(owner)
        guard !SourcePageWrite.typed(address).isEmpty, !account.isEmpty,
              !currentPassword.isEmpty, !newPassword.isEmpty else { return .missing }
        switch PasswordRule.check(new: newPassword, repeated: repeated, current: currentPassword) {
        case .repeatDiffers: return .newPasswordRepeatDiffers
        case .tooShort(let missing): return .newPasswordTooShort(missing: missing)
        case .sameAsCurrent: return .newPasswordSameAsCurrent
        case .acceptable: break
        }
        guard let base = MaerSyncPaths.normalized(address) else { return .badAddress }
        let turns = SignInTurns.of(.maerSync), turn = turns.begin()
        if let stop = await meet(base, acceptingKey: acceptingKey, transport: transport, pinAdding: pinAdding) { return stop }
        let salt: MaerSyncSalt
        do {
            salt = try await transport.salt(owner: account, at: base)
        } catch {
            return Self.outcome(forSignInError: error, host: base.host, step: .changeSalt)
        }
        guard let newSalt = freshSalt(), newSalt.count == SignInDerivation.saltBytes else {
            Logger.library.error("MAERSYNC password change stopped host=\(base.host ?? "-", privacy: .public) reason=no randomness for a new salt; nothing was sent")
            return .localFailure
        }
        let current: MaerSyncCurrent
        let fresh: SignInDerivation.Keys
        do {
            switch salt.form {
            case .secret: current = .secret(Secret(currentPassword))
            case .proof:
                current = .proof(Secret(try await SignInDerivation.derived(password: currentPassword, salt: salt.salt,
                                                                            rounds: salt.rounds, purpose: .current).proofBase64))
            }
            fresh = try await SignInDerivation.derived(password: newPassword, salt: newSalt,
                                                       rounds: SignInDerivation.minimumRounds, purpose: .new)
        } catch {
            Logger.library.notice("MAERSYNC password change stopped host=\(base.host ?? "-", privacy: .public) reason=\(MaerSyncFailure.reason(of: error), privacy: .public)")
            return .unsafeParameters
        }
        do {
            let token = try await transport.changePassword(
                owner: account, device: device, current: current,
                new: MaerSyncNewPassword(proof: Secret(fresh.proofBase64), salt: newSalt, rounds: SignInDerivation.minimumRounds),
                at: base)
            guard turns.holds(turn) else {
                Logger.library.notice("MAERSYNC password changed, its token kept nowhere host=\(base.host ?? "-", privacy: .public): signed out or signed in again while it ran")
                return .overtaken
            }
            Logger.library.notice("MAERSYNC password changed host=\(base.host ?? "-", privacy: .public) form=\(salt.form.rawValue, privacy: .public)")
            return .signedIn(MaerSyncAccess(baseURL: base, token: token), account: account, feed: fresh.feed)
        } catch {
            return Self.outcome(forSignInError: error, host: base.host, step: .change)
        }
    }

    /// The meeting with the service's key, before anything of a password is
    /// derived or sent: a newer contract is said, a changed key stops as an
    /// event, a first key is held. nil when the sign-in may go on.
    private static func meet(_ base: URL, acceptingKey: String?,
                             transport: any MaerSyncTransport,
                             pinAdding: (CFDictionary) -> OSStatus) async -> Outcome? {
        let offered: String
        do {
            // Computed from the BYTES here, whatever the transport says the
            // fingerprint is: the value that decides hangs on the key, so
            // a transport that handed on a label with somebody else's bytes
            // could not make a change look like no change.
            let service = try await transport.serviceKey(at: base)
            if let spoken = service.contract, spoken > contractVersion {
                Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the service speaks contract \(spoken, privacy: .public), this app \(contractVersion, privacy: .public)")
                return .serviceIsNewer(spoken)
            }
            guard let computed = ServiceKeyFingerprint.written(for: service.key) else { throw MaerSyncFailure.unreadable }
            offered = computed
        } catch let failure as MaerSyncFailure where failure == .serviceHasNoKey {
            return .serviceHasNoKey
        } catch let failure as MaerSyncFailure where failure == .serviceIsOlder {
            Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the key path answers 426 or its own 401; the service is older than this app")
            return .serviceIsOlder
        } catch let failure as MaerSyncFailure where failure == .status(403) {
            return .blockedHere
        } catch {
            let reason = MaerSyncFailure.reason(of: error)
            Logger.library.notice("MAERSYNC sign-in failed host=\(base.host ?? "-", privacy: .public) reason=\(reason, privacy: .public)")
            return Self.outcome(forTransportError: error)
        }
        switch ServiceKeyTrust.meeting(pin: ServiceKeyPin.read(for: base), offered: offered, accepting: acceptingKey) {
        case .stopUnreadable:
            Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the held key cannot be read now")
            return .keyPinUnreadable
        case .ask(let held, let offeredKey):
            Logger.library.notice("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the service offers a different key than the one held, or the held one is damaged")
            return .keyChanged(held: held, offered: offeredKey)
        case .hold(let key):
            // Held at the MEETING, before the secret travels: the token goes
            // through the tunnel, and the tunnel opens only against a held key
            // that is this one. A refused password afterwards does not unhold
            // it; this device did meet the service it talked to. A key the
            // keychain did not take is not held, and the sign-in stops here,
            // before anything of the password is derived or sent.
            guard ServiceKeyPin.hold(key, for: base, adding: pinAdding) else {
                let code = ServiceKeyPin.failedStatus(for: base)
                Logger.library.error("MAERSYNC sign-in stopped host=\(base.host ?? "-", privacy: .public) reason=the key could not be stored, status=\(code.map(String.init) ?? "-", privacy: .public); nothing was sent")
                return .keyPinNotStored(status: code)
            }
        case .proceed:
            break
        }
        return nil
    }

    /// The contract version this app speaks.
    nonisolated static let contractVersion = 6

    /// Where on the way a failure happened, for its log line.
    enum Step: String, Sendable {
        case signInSalt = "sign-in salt"
        case signInToken = "sign-in token"
        case changeSalt = "password change salt"
        case change = "password change"
    }

    /// What a failure on the salt or the token way means for the person.
    /// EVERY failure says itself in the log, with its step: a refused
    /// password (401), a password the operator set (428) and too many tries
    /// (429) used to leave no line, and a failed change after the stretch was
    /// only visible at the service.
    nonisolated static func outcome(forSignInError error: Error, host: String?, step: Step) -> Outcome {
        Logger.library.notice("MAERSYNC \(step.rawValue, privacy: .public) failed host=\(host ?? "-", privacy: .public) reason=\(MaerSyncFailure.reason(of: error), privacy: .public)")
        switch error as? MaerSyncFailure {
        case .unauthorized?, .passwordChanged?:
            return .refused
        case .operatorSetPassword?:
            return .needsNewPassword
        case .tooManyAttempts(let seconds)?:
            return .tooManyAttempts(retryAfter: seconds)
        case .status(403)?:
            return .blockedHere
        case .serviceIsOlder?:
            return .serviceIsOlder
        default:
            return outcome(forTransportError: error)
        }
    }

    /// Whether the service answers at the address, without a token, and
    /// HOW it answered. A throw of the transport is the only real silence;
    /// a status is an answer and goes through the rule, and so is an
    /// answer that did not read.
    static func test(address: String, transport: any MaerSyncTransport = MaerSyncHTTP()) async -> Reach {
        guard let base = MaerSyncPaths.normalized(address) else { return .badAddress }
        do {
            let status = try await transport.health(at: base)
            let reach = Self.reach(forStatus: status)
            switch reach {
            case .blockedHere:
                Logger.library.notice("MAERSYNC test blocked host=\(base.host ?? "-", privacy: .public) status=403; not reachable from this network")
            case .answeredWithError(let status):
                Logger.library.notice("MAERSYNC test answered with an error host=\(base.host ?? "-", privacy: .public) status=\(status, privacy: .public)")
            default:
                break
            }
            return reach
        } catch MaerSyncFailure.unreadable {
            Logger.library.notice("MAERSYNC test answer unreadable host=\(base.host ?? "-", privacy: .public)")
            return .answerUnreadable
        } catch {
            Logger.library.notice("MAERSYNC test silent host=\(base.host ?? "-", privacy: .public) reason=\(MaerSyncFailure.reason(of: error), privacy: .public)")
            return Self.isPlatformRefusal(error) ? .plainAddressRefused : .silent
        }
    }

    /// The sentence of a token the keychain did not take, or nil. Here,
    /// beside `store`, so the key is named only where the access is written
    /// (fence `AccessFollowersTests.theSeam`).
    static var notStoredSentence: String? {
        KeychainStore.notStoredSentence(forKeys: [KeychainKey.maerSyncAccess, KeychainKey.maerSyncToken])
    }

    /// Stores what the service accepted, tells the session, and moves every
    /// runner built so far onto the service at once. Together with
    /// `signOut` the only place that writes the access (fence
    /// `AccessFollowersTests`).
    /// The keychain comes first, in two writes: the one item
    /// `maerSyncAccess` (address, account and token together, what is read
    /// from here on), then the bare token for older builds. Only when the
    /// keychain took both do address, account and every step after follow.
    /// When the item is refused nothing changes; when the bare token is
    /// refused the item goes back to what it was. Either way the former
    /// sign-in stands whole, and the page says the sentence instead of
    /// „Signed in.“. Returns whether the keychain took both.
    /// `feed`, the key of the private feeds, is written behind them: a
    /// sign-in not stored leaves the key of the former one. A random mark in
    /// the item and beside the key ties the two, so the former key does not
    /// count beside the new access when the app ends in between or the
    /// keychain does not take the new one (`FeedKeyStore.held`). The app
    /// always passes it.
    /// `keepAccess` and `keepToken` are the writes themselves, handed in so
    /// a witness can let either fail; the app passes nothing.
    @discardableResult
    static func store(_ access: MaerSyncAccess, owner: String, feed: Data? = nil,
                      keepAccess: (MaerSyncStoredAccess?) -> Bool = { AppStorageKeys.setMaerSyncAccess($0) },
                      keepToken: (String) -> Bool = { AppStorageKeys.setMaerSyncToken($0) }) -> Bool {
        // The one item first, in one write: what is read from here on.
        let before = MaerSyncStoredAccess.of(AppStorageKeys.maerSyncAccessRead)
        let feedMark = feed.map { _ in UUID().uuidString }
        let itemKept = keepAccess(MaerSyncStoredAccess(url: access.baseURL.absoluteString, owner: owner, token: access.token,
                                                       feedMark: feedMark))
        guard itemKept else {
            Logger.library.error("MAERSYNC sign-in not stored: the keychain did not take the access, the former sign-in stays")
            return false
        }
        // The bare token for older builds; without it the item goes back to
        // what it was, so the former sign-in stays whole in both forms.
        let kept = keepToken(access.token.reveal())
        guard kept else {
            _ = keepAccess(before)
            Logger.library.error("MAERSYNC sign-in not stored: the keychain did not take the token, the former sign-in stays")
            return false
        }
        if let feed { FeedKeyStore.keep(feed, for: access.baseURL, mark: feedMark) }
        AppStorageKeys.maerSyncURLValue = access.baseURL.absoluteString
        AppStorageKeys.maerSyncOwnerValue = owner
        // Only a sign-in lifts a sign-out at its address.
        MaerSyncSignedOutMark.lift(access.baseURL)
        MaerSyncCarriers.session.reloadAccess()
        // The feed credentials change their way with the access: from
        // here on they travel with the service, so the twins that sat in
        // Apple's iCloud keychain are written again as local items.
        PodcastFeedAuth.rewriteAll(by: "sign-in")
        AccessFollowers.followAll(by: "sign-in")
        // After the runners followed: on a change of account the address
        // belongs to the new account's register, not to the one that rests.
        rememberAddress(access)
        // Feeds that waited for a sign-in get one fresh attempt now.
        NotificationCenter.default.post(name: FeedAdoptionPending.accessArrived, object: nil,
                                        userInfo: ["by": "maer-sync sign-in"])
        return true
    }

    /// The address and account of the page follow the one item of the
    /// access when a crash left them behind it (`MaerSyncAccess.read`).
    nonisolated static func followTheItem(_ item: MaerSyncStoredAccess) {
        guard item.url != AppStorageKeys.maerSyncURLValue || item.owner != AppStorageKeys.maerSyncOwnerValue else { return }
        AppStorageKeys.maerSyncURLValue = item.url
        AppStorageKeys.maerSyncOwnerValue = item.owner
        Logger.library.notice("MAERSYNC the page's address and account follow the one item of the access")
    }

    /// A sign-in that worked puts the ADDRESS into the register of known
    /// servers, so the next device is offered it under its field instead of
    /// having it typed by hand. Only the address: the
    /// token and the password never enter the register. It travels with the
    /// choices, which follow the sign-in and carry it over the service.
    nonisolated static func rememberAddress(_ access: MaerSyncAccess,
                                            defaults: UserDefaults = AppStorageKeys.store) {
        KnownServers.remember(access.baseURL.absoluteString, service: .maerSync, defaults: defaults)
    }

    /// The fingerprint this device holds for the service at an address, for
    /// the settings page to show: a held key nobody can read cannot be
    /// compared with what the service prints about itself.
    static func heldKeyRead(forAddress address: String) -> ServiceKeyPin.PinRead {
        guard let base = MaerSyncPaths.normalized(address) else { return .none }
        return ServiceKeyPin.read(for: base)
    }

    /// The status the keychain gave the last hold for the service at an
    /// address that failed, for the sentence of the page; nil once one held.
    static func keyNotStoredStatus(forAddress address: String) -> OSStatus? {
        guard let base = MaerSyncPaths.normalized(address) else { return nil }
        return ServiceKeyPin.failedStatus(for: base)
    }

    /// The person's answer to a changed key on a device that is already
    /// signed in: hold the offered key and let the rounds run again. The
    /// offered fingerprint comes from the event, so what is held is what
    /// was looked at.
    ///
    /// Says whether the key is held; `pinAdding` as at the sign-in. A key
    /// not held carries nothing over: the account, the runners and the
    /// event stay as they are, and the next handshake asks again.
    static func acceptKey(_ offered: String, forAddress address: String,
                          pinAdding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) -> Bool {
        guard let base = MaerSyncPaths.normalized(address) else { return false }
        guard ServiceKeyPin.hold(offered, for: base, adding: pinAdding) else {
            Logger.library.error("MAERSYNC the new key of \(base.host ?? "-", privacy: .public) could not be stored; nothing carried over")
            return false
        }
        // The same account under the service's new key: its state and the
        // runners' remembered account move along, nothing starts over.
        if let next = MaerSyncIdentity.stored() {
            MaerSyncCarriers.session.carryIdentity(to: next)
            AccessFollowers.carry(to: next)
        }
        MaerSyncCarriers.session.reloadAccess()
        return true
    }

    /// The token leaves the keychain; the address and the account stay
    /// in the form for the next sign-in. The held key stays too: a sign
    /// out is not a reason to forget whom this device has met. The feed key
    /// goes: the next sign-in derives it again from the password, and a
    /// device signed out holds nothing that opens a sealed block.
    ///
    /// The mark comes first: from then on no session takes a token at this
    /// address, also one the keychain kept, also after a restart. Both keys
    /// go once each through `delete` and are read back into the log line
    /// and the result; a token that stayed is named, never deleted a second
    /// time behind the seam.
    @discardableResult
    static func signOut(delete: @escaping (String) -> Void = { KeychainStore.delete(forKey: $0) }) -> MaerSyncSignOutReadBack {
        // A sign-in that still waits for the service is over.
        SignInTurns.of(.maerSync).end()
        // The root of an address stored with a path too: the feed key lives
        // under host and port, and the next sign-in signs in there.
        let base = MaerSyncPaths.signOutBase(AppStorageKeys.maerSyncURLValue)
        if let base { MaerSyncSignedOutMark.set(base) }
        let readBack = deleteAndReadBack(at: base, delete: delete, by: "sign-out")
        MaerSyncCarriers.session.reloadAccess()
        // The way back: without the service the switch decides again, and
        // with the switch on the credentials return to the iCloud keychain.
        PodcastFeedAuth.rewriteAll(by: "sign-out")
        AccessFollowers.followAll(by: "sign-out")
        return readBack
    }

    /// At the start: under a sign-out mark at the stored address, a token
    /// or feed key still standing is deleted again and read back. Nil when
    /// no sign-out is marked there; nothing is deleted when both are gone.
    @discardableResult
    static func repeatSignOutAtStart(delete: @escaping (String) -> Void = { KeychainStore.delete(forKey: $0) }) -> MaerSyncSignOutReadBack? {
        guard let base = MaerSyncPaths.signOutBase(AppStorageKeys.maerSyncURLValue),
              MaerSyncSignedOutMark.isSet(base) else { return nil }
        let now = readBack(at: base)
        guard now != MaerSyncSignOutReadBack(token: .gone, feedKey: .gone) else { return now }
        return deleteAndReadBack(at: base, delete: delete, by: "start")
    }

    private static func deleteAndReadBack(at base: URL?, delete: (String) -> Void, by: String) -> MaerSyncSignOutReadBack {
        delete(KeychainKey.maerSyncAccess)
        delete(KeychainKey.maerSyncToken)
        if let account = base.flatMap(FeedKeyStore.account(for:)) { delete(account) }
        if let mark = base.flatMap(FeedKeyStore.markAccount(for:)) { delete(mark) }
        let back = readBack(at: base)
        Logger.library.notice("MAERSYNC sign-out read back by=\(by, privacy: .public) token=\(back.token.rawValue, privacy: .public) feedKey=\(back.feedKey.rawValue, privacy: .public) access=\(back.access.rawValue, privacy: .public)")
        return back
    }

    private static func readBack(at base: URL?) -> MaerSyncSignOutReadBack {
        let feed = base.flatMap(FeedKeyStore.account(for:)).map { MaerSyncKeyReadBack.of(KeychainStore.read(forKey: $0)) }
        return MaerSyncSignOutReadBack(token: .of(AppStorageKeys.maerSyncTokenRead), feedKey: feed ?? .gone,
                                       access: .of(AppStorageKeys.maerSyncAccessRead))
    }
}

/// What a sign-out reads back of one key: gone, still standing, or not
/// readable now (a locked device), which is not gone.
nonisolated enum MaerSyncKeyReadBack: String, Equatable, Sendable {
    case gone, stands, unknown

    /// An item that is there but does not decode still stands.
    static func of(_ read: KeychainRead) -> MaerSyncKeyReadBack {
        switch read {
        case .missing: return .gone
        case .unreadable: return .unknown
        case .value, .undecodable: return .stands
        }
    }
}

/// What a sign-out read back of the token and the feed key.
nonisolated struct MaerSyncSignOutReadBack: Equatable, Sendable {
    var token: MaerSyncKeyReadBack
    var feedKey: MaerSyncKeyReadBack
    /// The one item of the access (`maerSyncAccess`).
    var access: MaerSyncKeyReadBack = .gone
}

/// That this device signed out of the service at an address: while it
/// stands, no session takes a token still standing there, and only a
/// sign-in lifts it.
/// Kept per device beside the address, behind the door
/// (`AppStorageKeys.maerSyncSignedOutValue`; `UserChoiceCatalog`, class
/// device), as the normalized addresses.
nonisolated enum MaerSyncSignedOutMark {
    static func isSet(_ base: URL) -> Bool {
        marks.contains(name(of: base))
    }

    /// One spelling per address: the sign-in hands its own URL, the
    /// sign-out the normalized stored one, and both must meet.
    private static func name(of base: URL) -> String {
        (MaerSyncPaths.normalized(base.absoluteString) ?? base).absoluteString
    }

    static func set(_ base: URL) {
        var marks = marks
        guard marks.insert(name(of: base)).inserted else { return }
        AppStorageKeys.maerSyncSignedOutValue = marks.sorted()
        Logger.library.notice("MAERSYNC signed out mark set host=\(base.host ?? "-", privacy: .public)")
    }

    static func lift(_ base: URL) {
        var marks = marks
        guard marks.remove(name(of: base)) != nil else { return }
        AppStorageKeys.maerSyncSignedOutValue = marks.sorted()
        Logger.library.notice("MAERSYNC signed out mark lifted host=\(base.host ?? "-", privacy: .public)")
    }

    private static var marks: Set<String> { Set(AppStorageKeys.maerSyncSignedOutValue) }
}
