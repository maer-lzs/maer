// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Per-feed HTTP Basic auth for private/premium podcasts (user/password in the
/// keychain, bound to the stable `feedKey`). Provides the `Authorization`
/// header for feed fetch, streaming and download. Nonisolated. Usable from the
/// parser (background), the providers and the player.
nonisolated enum PodcastFeedAuth {
    private static func key(_ feedKey: String) -> String { "\(prefix)\(feedKey)" }

    /// What this device knows of a feed's sign-in now. `unknown` is a
    /// stored item the keychain cannot give out at the moment (the device
    /// not unlocked since it started): it is not the same as none, so a
    /// writer that would keep something from "no sign-in" waits instead.
    enum Access: Equatable, Sendable {
        case present(user: String, password: String)
        case absent
        case unknown
    }

    /// What a feed request carries of the device's sign-in.
    enum RequestAccess: Equatable, Sendable {
        /// The Basic header with the stored sign-in.
        case header(String)
        /// No header.
        case none
        /// No request: the stored sign-in cannot be read now.
        case wait
    }

    /// The request's part of a feed's sign-in. `sendsAccess` false is a
    /// request on behalf of an address someone else handed over (a shared
    /// link): it carries nothing of this device and does not wait for it.
    static func requestAccess(_ access: Access, sendsAccess: Bool) -> RequestAccess {
        guard sendsAccess else { return .none }
        switch access {
        case .present(let user, let password):
            return .header("Basic " + Data("\(user):\(password)".utf8).base64EncodedString())
        case .absent:
            return .none
        case .unknown:
            return .wait
        }
    }

    #if DEBUG
    /// A witness's keychain for the live items of this class: the read it
    /// sets answers per feed key in place of the keychain, for the task
    /// that set it and the tasks that task starts.
    @TaskLocal static var reading: (@Sendable (String) -> KeychainRead)?
    #endif

    /// The ONE read of a feed's live sign-in. Every reader of the access
    /// goes through here, so a locked keychain reads as `unknown` at every
    /// place and never as "none" at one of them.
    static func access(feedKey: String) -> Access {
        #if DEBUG
        if let reading { return access(from: reading(feedKey)) }
        #endif
        return access(from: KeychainStore.read(forKey: key(feedKey)))
    }

    /// The three answers from one read of the keychain, pure. Bytes that do
    /// not decode, or a value without its separator, are no sign-in: reading
    /// them again gives the same, so waiting for them would wait for ever.
    static func access(from read: KeychainRead) -> Access {
        switch read {
        case .unreadable:
            return .unknown
        case .missing, .undecodable:
            return .absent
        case .value(let secret):
            let raw = secret.reveal()
            guard let pair = CredentialLine.split(raw) else { return .absent }
            return .present(user: pair.user, password: pair.password)
        }
    }

    static func credentials(feedKey: String) -> (user: String, password: String)? {
        guard case .present(let user, let password) = access(feedKey: feedKey) else { return nil }
        return (user, password)
    }

    /// Feed credentials travel over exactly one way: the service when a
    /// service access is stored, else the iCloud KEYCHAIN when the switch is
    /// on, else nowhere (`travelsOverApple`). This is the class gpodder
    /// cannot carry (a URL without its credentials would be half a state,
    /// and the token class travels the other way).
    /// `writing` is the keychain write, handed in so a witness can let it
    /// fail; the app passes nothing.
    /// Answers whether the sign-in landed: a removal always does, a write
    /// only when the keychain took it.
    @discardableResult
    static func set(feedKey: String, user: String, password: String,
                    now: Date = Date(), defaults: UserDefaults = AppStorageKeys.store,
                    writing: (String, String, String) -> Bool = write,
                    deleting: (String) -> Void = { KeychainStore.delete(forKey: $0) }) -> Bool {
        if user.isEmpty && password.isEmpty {
            // The person removes the sign-in of the account signed in now,
            // the live item alone. What rests belongs to another account,
            // whose shelf still names it: removing it would hold that
            // account's hand-over for ever (and the account's own copies
            // are cleared once they are live again, `clearRest`).
            deleting(key(feedKey))
            stamp(feedKey: feedKey, at: nil, defaults: defaults)
            // Noted, or the next round takes it back from another device.
            noteRemoval(feedKey: feedKey, atMs: now.timeIntervalSince1970 * 1000, defaults: defaults)
            changed()
            return true
        }
        // The moment, beside the secret and never inside it. Two devices
        // decide per feed by it, and it is the only field of this class that
        // may be read by anything that is not the keychain. It is booked
        // only for a write that landed: a moment without its secret would
        // let the old secret win every merge from now on.
        guard writing(feedKey, user, password) else { return false }
        stamp(feedKey: feedKey, at: now, defaults: defaults)
        noteRemoval(feedKey: feedKey, atMs: nil, defaults: defaults)
        changed()
        return true
    }

    /// Takes back the sign-in of a failed add of a feed that had none. That
    /// is no removal by the person: only a removal noted before the add
    /// (`removedAtMs`) stands again.
    static func takeBack(feedKey: String, removedAtMs: Double?, defaults: UserDefaults = AppStorageKeys.store,
                         deleting: (String) -> Void = { KeychainStore.delete(forKey: $0) }) {
        deleting(key(feedKey))
        stamp(feedKey: feedKey, atMs: nil, defaults: defaults)
        noteRemoval(feedKey: feedKey, atMs: removedAtMs, defaults: defaults)
        changed()
    }

    /// The sign-ins the person removed on this device under the account
    /// signed in now, by feed key (a hash) with the moment (ms), until they
    /// are entered again.
    static let removedKey = "feedAuthRemoved"

    static func removals(defaults: UserDefaults = AppStorageKeys.store) -> [String: Double] {
        (defaults.dictionary(forKey: removedKey) as? [String: Double]) ?? [:]
    }

    /// The removals of another account take their place with its sign-ins.
    static func setRemovals(_ removals: [String: Double], defaults: UserDefaults = AppStorageKeys.store) {
        defaults.set(removals.isEmpty ? nil : removals, forKey: removedKey)
    }

    private static func noteRemoval(feedKey: String, atMs: Double?, defaults: UserDefaults) {
        var removals = removals(defaults: defaults)
        guard removals[feedKey] != atMs else { return }
        removals[feedKey] = atMs
        setRemovals(removals, defaults: defaults)
    }

    /// The sentence of a sign-in of this feed the keychain did not take,
    /// with the status of its last failed write.
    static func notStoredSentence(feedKey: String) -> String {
        ErrorSentence.notStored(status: KeychainStore.failedStatus(forKey: key(feedKey)))
    }

    /// Stores the sign-in a person typed for a feed: nil when it landed, the
    /// sentence for the form when the keychain did not take it.
    static func refusal(storing feedKey: String, user: String, password: String) -> String? {
        guard set(feedKey: feedKey, user: user, password: password) else { return notStoredSentence(feedKey: feedKey) }
        return nil
    }

    /// Puts back a sign-in that stood before a failed add, with the moment
    /// it had: stamped now, it would win every merge against a newer sign-in
    /// of another device. Booked only for a write that landed, as `set`.
    static func putBack(feedKey: String, user: String, password: String, momentMs: Double?,
                        defaults: UserDefaults,
                        writing: (String, String, String) -> Bool = write) {
        guard writing(feedKey, user, password) else { return }
        stamp(feedKey: feedKey, atMs: momentMs, defaults: defaults)
        changed()
    }

    // MARK: - The whole class, for the carrier

    /// Where the moments live. Not a secret, so not in the keychain: a
    /// timestamp in the keychain would be a second item per feed with the
    /// same travel question and no reason to have it.
    static let stampsKey = "feedAuthStamps"

    /// When this feed's sign-in was last written on this device (ms), nil
    /// when it has none. Only the moment, never the secret.
    static func moment(feedKey: String, defaults: UserDefaults = AppStorageKeys.store) -> Double? {
        ((defaults.dictionary(forKey: stampsKey) as? [String: Double]) ?? [:])[feedKey]
    }

    /// Every credential this device holds, with its moment.
    ///
    /// **Nil when the keychain could not be listed**, which a caller must
    /// keep apart from "this person has none": writing a block from the
    /// second reading would delete every credential the other devices hold.
    static func all(defaults: UserDefaults = AppStorageKeys.store) -> [String: FeedAuthBlock.Entry]? {
        guard let items = KeychainStore.values(withPrefix: prefix) else { return nil }
        let stamps = (defaults.dictionary(forKey: stampsKey) as? [String: Double]) ?? [:]
        var out: [String: FeedAuthBlock.Entry] = [:]
        for (account, raw) in items {
            let feedKey = String(account.dropFirst(prefix.count))
            guard let split = CredentialLine.split(raw) else { continue }
            let pair = FeedAuthBlock.Credentials(user: split.user, password: Secret(split.password))
            out[feedKey] = FeedAuthBlock.Entry(credentials: pair, at: stamps[feedKey] ?? 0)
        }
        return out
    }

    /// Apply a merged state. Writes what differs and leaves the rest alone.
    ///
    /// **It never deletes.** The merge rule says a removal does not travel
    /// in this format, so nothing that arrives can be a reason to drop a
    /// credential; a person removes one on the device they are holding.
    ///
    /// `mine` is what this device holds, as the caller listed it for the
    /// round. **Nil means the keychain could not be listed, and then nothing
    /// is done:** an apply that does not know its own stock would write
    /// every entry, and each write that failed on the locked keychain would
    /// still have been stamped with the newer moment, so the old secret
    /// would win every merge from then on. A moment is booked only for a
    /// write that landed. `writing` is the keychain write, handed in so a
    /// witness can let it fail; the runner passes nothing.
    static func apply(_ entries: [String: FeedAuthBlock.Entry],
                      mine: [String: FeedAuthBlock.Entry]?,
                      defaults: UserDefaults = AppStorageKeys.store,
                      writing: (String, FeedAuthBlock.Credentials) -> Bool = { write(feedKey: $0, credentials: $1) }) {
        guard let mine else { return }
        var wrote = false
        for (feedKey, entry) in entries where mine[feedKey]?.credentials != entry.credentials {
            guard writing(feedKey, entry.credentials) else { continue }
            stamp(feedKey: feedKey, atMs: entry.at, defaults: defaults)
            noteRemoval(feedKey: feedKey, atMs: nil, defaults: defaults)
            wrote = true
        }
        if wrote { changed() }
    }

    private static let prefix = "feedAuth."

    /// The way of the moment, the same question the five carrier factories
    /// ask: with a service access nothing of this class travels over Apple
    /// (the service replaces Apple, and a credential that went both ways
    /// would sit sealed with the service AND in Apple's iCloud keychain);
    /// without one the switch decides, on for the iCloud keychain, off for
    /// this device alone. Pure, so the choice has a witness; the app passes
    /// nothing.
    static func travelsOverApple(syncEnabled: Bool = AppStorageKeys.podcastICloudSyncEnabled,
                                 serviceAccess: Bool = MaerSyncAccess.read().servesFamilies) -> Bool {
        syncEnabled && !serviceAccess
    }

    /// The ONE place in this file that names the Apple channel. Both the
    /// user's own edit and an adopted block go through here, so the question
    /// "which way does this class travel" has one answer and not two that
    /// can drift. Says whether the write landed.
    private static func write(feedKey: String, user: String, password: String) -> Bool {
        write(feedKey: feedKey, credentials: FeedAuthBlock.Credentials(user: user, password: Secret(password)))
    }

    /// The same write for credentials that are already a pair: the line
    /// comes from `keychainLine`, the one door of the password.
    private static func write(feedKey: String, credentials: FeedAuthBlock.Credentials) -> Bool {
        save(key(feedKey), credentials.keychainLine, travelsOverApple())
    }

    /// The one keychain write of this class: name, value and place. The
    /// live item and the resting one go through it, so both carry the same
    /// attributes (`KeychainStore.save`'s accessibility, the place the way of
    /// the moment gives).
    static func save(_ account: String, _ value: String, _ synchronizable: Bool) -> Bool {
        KeychainStore.save(value, forKey: account, synchronizable: synchronizable)
    }

    // MARK: - The owner of the credentials

    /// Where the credentials of an account that no longer owns the device
    /// rest: in the keychain, under a name per account. The name carries
    /// the account's short scope (a hash) and the feed key (a hash), never
    /// an address or a mail; the value is the same pair as the live item.
    private static let restPrefix = "feedAuthRest."
    private static func restKey(_ scope: String, _ feedKey: String) -> String { "\(restPrefix)\(scope).\(feedKey)" }

    /// Lays the credentials down for `scope`, each under its resting name,
    /// on this device only (a resting credential never travels, whatever way
    /// the live ones take), and reads every one back. False when one did not
    /// land as written: then nothing may be replaced.
    static func rest(_ entries: [String: FeedAuthBlock.Entry], for scope: String,
                     saving: (String, String, Bool) -> Bool = save,
                     loading: (String) -> String? = { KeychainStore.load(forKey: $0)?.reveal() }) -> Bool {
        for (feedKey, entry) in entries {
            let value = entry.credentials.keychainLine
            let account = restKey(scope, feedKey)
            guard saving(account, value, false), loading(account) == value else { return false }
        }
        return true
    }

    /// What rests for an account, as the keychain gave it: the credentials
    /// read, and the names of those that are not there at all.
    struct Rested: Equatable {
        var credentials: [String: FeedAuthBlock.Credentials] = [:]
        var missing: [String] = []
    }

    /// The resting credentials of `scope` for `feedKeys`; nil when one of
    /// them cannot be read (the device locked since it started), so the
    /// hand-over holds. One that is not there is named in `missing`: holding
    /// for it would hold for ever.
    static func rested(_ feedKeys: [String], of scope: String,
                       reading: (String) -> KeychainRead = KeychainStore.read(forKey:)) -> Rested? {
        var out = Rested()
        for feedKey in feedKeys {
            switch reading(restKey(scope, feedKey)) {
            case .unreadable:
                return nil
            case .missing, .undecodable:
                // Bytes that do not decode are no credentials, and holding
                // for them would hold for ever, as for one not there.
                out.missing.append(feedKey)
            case .value(let secret):
                let raw = secret.reveal()
                guard let split = CredentialLine.split(raw) else { out.missing.append(feedKey); continue }
                out.credentials[feedKey] = FeedAuthBlock.Credentials(user: split.user, password: Secret(split.password))
            }
        }
        return out
    }

    /// The resting copies of `scope` for `feedKeys` leave once its own
    /// credentials are live again and the shelf says the replacement
    /// landed: a copy kept beyond that would be a second secret on the
    /// device that nothing uses.
    static func clearRest(of scope: String, feedKeys: [String],
                          deleting: (String) -> Void = { KeychainStore.delete(forKey: $0) }) {
        for feedKey in feedKeys { deleting(restKey(scope, feedKey)) }
    }

    /// THE SECOND removal beside the person's own (`set` with nothing,
    /// `remove`): another account owns the device. Its credentials replace
    /// the live ones, each read back, and only then the live items of the
    /// account before leave (`leaving`), which rest under its name already.
    /// False when one did not land; the next round tries again. The reads
    /// back tell "not there" from "not readable", as `rested` does.
    static func replaceForNewOwner(with incoming: [String: FeedAuthBlock.Entry], leaving: Set<String>,
                                   defaults: UserDefaults = AppStorageKeys.store,
                                   saving: (String, String, Bool) -> Bool = save,
                                   reading: (String) -> KeychainRead = KeychainStore.read(forKey:),
                                   deleting: (String) -> Void = { KeychainStore.delete(forKey: $0) }) -> Bool {
        // A hand-over can stop part way; what landed before is a change.
        defer { changed() }
        for (feedKey, entry) in incoming {
            let value = entry.credentials.keychainLine
            guard saving(key(feedKey), value, travelsOverApple()), reading(key(feedKey)) == .value(Secret(value)) else { return false }
            stamp(feedKey: feedKey, atMs: entry.at, defaults: defaults)
        }
        for feedKey in leaving where incoming[feedKey] == nil {
            deleting(key(feedKey))
            // Read back like every write: a credential of the account before
            // that stayed would be sealed for this one, and one that cannot
            // be read may still be there. Only "not there" has left.
            guard reading(key(feedKey)) == .missing else {
                Logger.library.notice("FEEDAUTH removal not read back as gone")
                return false
            }
            stamp(feedKey: feedKey, atMs: nil, defaults: defaults)
        }
        return true
    }

    /// Every credential written again with the way of the moment. Called
    /// where the service access is stored, where it is removed, and where
    /// the switch flips, so no twin stays behind on the way that is no
    /// longer taken (the save puts the item at its new place before it
    /// clears the other world, so a failed write leaves the old item
    /// standing and `failed` counts an item that stayed, never one that is
    /// lost). The moments stay untouched: the secret is the same, only its
    /// place moved. Nil from the listing means the keychain could not be
    /// read, and then nothing is done; the next occasion tries again.
    @discardableResult
    static func rewriteAll(by caller: String,
                           entries: [String: String]? = KeychainStore.values(withPrefix: prefix),
                           writing: (String, String, String) -> Bool = write) -> (rewritten: Int, failed: Int) {
        guard let entries else {
            Logger.library.error("FEEDAUTH rewrite by=\(caller, privacy: .public): the keychain could not be listed, nothing rewritten")
            return (0, 0)
        }
        var rewritten = 0, failed = 0
        defer { changed() }
        for (account, raw) in entries {
            guard let split = CredentialLine.split(raw) else { continue }
            let feedKey = String(account.dropFirst(prefix.count))
            if writing(feedKey, split.user, split.password) { rewritten += 1 } else { failed += 1 }
        }
        Logger.library.notice("FEEDAUTH rewrite by=\(caller, privacy: .public) apple=\(travelsOverApple()) rewritten=\(rewritten) failed=\(failed)")
        return (rewritten, failed)
    }

    private static func stamp(feedKey: String, at moment: Date?,
                              defaults: UserDefaults) {
        stamp(feedKey: feedKey,
              atMs: moment.map { $0.timeIntervalSince1970 * 1000 },
              defaults: defaults)
    }

    private static func stamp(feedKey: String, atMs: Double?,
                              defaults: UserDefaults) {
        var stamps = (defaults.dictionary(forKey: stampsKey) as? [String: Double]) ?? [:]
        if let atMs { stamps[feedKey] = atMs } else { stamps[feedKey] = nil }
        CorruptStore.setAsideUnlessTable(of: Double.self, defaultsKey: stampsKey, defaults: defaults, label: "FEEDAUTH stamps")
        defaults.set(stamps, forKey: stampsKey)
    }

    /// Remove stored credentials (tests + explicit disconnects).
    static func remove(feedKey: String) {
        KeychainStore.delete(forKey: key(feedKey))
        changed()
    }

    /// The signal that the feed sign-ins in the keychain changed.
    static let changedNotification = Notification.Name("PodcastFeedAuth.changed")

    /// The one door after a change of the feed sign-ins: every way that
    /// writes or removes one under `prefix` ends here, and the store of the
    /// subscriptions renews the index of the locks on it
    /// (`PodcastSubscriptions.renewLockIndex`). A fence holds every such way
    /// to it.
    static func changed() {
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    /// The feed keys with a sign-in in the keychain, by the rule of `access`
    /// (a value that splits into user and password); nil when the keychain
    /// could not be listed. One listing, not one read per feed.
    static func signedInFeedKeys() -> Set<String>? {
        guard let items = KeychainStore.values(withPrefix: prefix) else { return nil }
        return Set(items.compactMap { account, raw in
            CredentialLine.split(raw) == nil ? nil : String(account.dropFirst(prefix.count))
        })
    }

    /// How the entries of the feeds that hold a login were made, by feed
    /// key; nil when the keychain could not be listed.
    static func loginsMade() -> [String: CleartextConsent.Made]? {
        guard let keys = signedInFeedKeys(), let made = KeychainStore.made(withPrefix: prefix) else { return nil }
        return Dictionary(uniqueKeysWithValues: keys.compactMap { feedKey in
            made[key(feedKey)].map { twins in
                (feedKey, CleartextConsent.Made.merged(twins.map { CleartextConsent.Made(created: $0.created, synchronizable: $0.synchronizable) }))
            }
        })
    }

    /// How the entry of one feed's login was made; nil when none is read.
    /// Read only while the step of the update has not run.
    static func loginCreated(feedKey: String) -> CleartextConsent.Made? {
        KeychainStore.made(withPrefix: key(feedKey))?[key(feedKey)].map { twins in
            CleartextConsent.Made.merged(twins.map { CleartextConsent.Made(created: $0.created, synchronizable: $0.synchronizable) })
        }
    }

    /// Whether a sign-in is stored for the feed: yes, no, or nil while it
    /// cannot be read now (before the first unlock). The three answers of
    /// `access(feedKey:)` for a caller that needs no password; each caller
    /// says what it does with nil, none takes it for no.
    static func signInHeld(feedKey: String) -> Bool? {
        switch access(feedKey: feedKey) {
        case .present: return true
        case .absent: return false
        case .unknown: return nil
        }
    }

    /// The stream and download headers of an `rss:<feedKey>:<guid>` item
    /// id from the three answers: `Authorization: Basic …` with a sign-in,
    /// empty without one (and for any other id), nil while it cannot be
    /// read now, so the request waits instead of going out without it.
    static func streamHeaders(forItemId id: String) -> [String: String]? {
        let parts = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0] == "rss" else { return [:] }
        return headers(for: access(feedKey: String(parts[1])))
    }

    /// Whether a feed's sign-in may travel to `target`: the one rule of
    /// every source (`SignInReach`), with the feed's address as its own.
    nonisolated static func mayCarry(feed: URL?, target: URL) -> Bool {
        SignInReach.mayCarry(own: feed, target: target)
    }

    /// The headers of an `rss:` item for ONE address: the sign-in only
    /// where `mayCarry` lets it travel, empty for every other address, nil
    /// while the sign-in an own address needs cannot be read now.
    static func streamHeaders(forItemId id: String, feed: URL?, to target: URL) -> [String: String]? {
        guard mayCarry(feed: feed, target: target) else { return [:] }
        // A login goes to a public http address only with the consent of
        // its origin; without it the stream and the download carry none.
        guard let headers = streamHeaders(forItemId: id) else { return nil }
        // The entry of the login is the feed's, not the address of the stream.
        let made = { feed.flatMap { PodcastFeedAuth.loginCreated(feedKey: PodcastIdentity.feedKey($0.absoluteString)) } }
        return loginMayGo(headers: headers, to: target, made: made) ? headers : [:]
    }

    /// Whether an answer of the access may travel to `url` as a login: none
    /// and an unreadable one carry nothing, a present one goes to a public
    /// http address only with the consent of its origin.
    static func loginMayGo(_ access: Access, to url: URL, defaults: UserDefaults = AppStorageKeys.store,
                           made: (() -> CleartextConsent.Made?)? = nil) -> Bool {
        guard case .present = access else { return true }
        // A login of the old form goes before the step ran, through its part;
        // how its entry was made is read only then.
        return CleartextConsent.feedLoginMayGo(url.absoluteString, defaults: defaults)
            || CleartextConsent.seedFeedLogin(url.absoluteString,
                                              made: (made ?? { PodcastFeedAuth.loginCreated(feedKey: PodcastIdentity.feedKey(url.absoluteString)) })(),
                                              defaults: defaults)
    }

    /// Whether built headers may travel to `url`: without a login always,
    /// with one by the same rule as the access.
    static func loginMayGo(headers: [String: String], to url: URL, defaults: UserDefaults = AppStorageKeys.store,
                           made: (() -> CleartextConsent.Made?)? = nil) -> Bool {
        headers["Authorization"] == nil || CleartextConsent.feedLoginMayGo(url.absoluteString, defaults: defaults)
            || CleartextConsent.seedFeedLogin(url.absoluteString,
                                              made: (made ?? { PodcastFeedAuth.loginCreated(feedKey: PodcastIdentity.feedKey(url.absoluteString)) })(),
                                              defaults: defaults)
    }

    /// The headers for one answer of the access, pure; the header itself is
    /// built by `requestAccess`.
    static func headers(for access: Access) -> [String: String]? {
        switch requestAccess(access, sendsAccess: true) {
        case .header(let value):
            return ["Authorization": value]
        case .none:
            return [:]
        case .wait:
            return nil
        }
    }
}
