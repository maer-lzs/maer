// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The person's consent to send to a public address over plain http, kept
/// per exact address on this device. Without it nothing goes to such an
/// address, no sign-in and no request in the background; the consent is
/// given only through the question before a sign-in, a changed address asks
/// anew, and signing out forgets it, but for a feed that sends its login to
/// the same origin (`ServerLeaving.forgetConsent`).
nonisolated enum CleartextConsent {
    /// The key of an address: scheme, host without case, port and path,
    /// without a trailing slash. Nil for an address that does not read.
    static func key(of address: String) -> String? {
        guard let url = ServerAddressSwitch.address(of: address), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else { return nil }
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        return "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")\(path)"
    }

    private static func given(_ defaults: UserDefaults) -> [String] {
        AppStorageKeys.stringArray(AppStorageKeys.cleartextConsents, defaults: defaults) ?? []
    }

    static func isGiven(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard let key = key(of: address) else { return false }
        return given(defaults).contains(key)
    }

    static func give(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let key = key(of: address), !given(defaults).contains(key) else { return }
        defaults.set(given(defaults) + [key], forKey: AppStorageKeys.cleartextConsents)
    }

    static func forget(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let key = key(of: address), given(defaults).contains(key) else { return }
        defaults.set(given(defaults).filter { $0 != key }, forKey: AppStorageKeys.cleartextConsents)
    }

    /// A source that leaves its server for another one forgets the consent
    /// to the address it left. The same address under another user keeps
    /// it: the question before that sign-in has just given it.
    static func forgetLeft(_ former: String, for new: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard key(of: former) != key(of: new) else { return }
        forget(former, defaults: defaults)
    }

    /// Whether a request may go to this address now.
    static func mayReach(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        CleartextAddress.reach(of: address) != .public || isGiven(address, defaults: defaults)
    }

    /// Whether committing this address in a source's field asks the
    /// question: a public plain address without the consent.
    static func asksOnCommit(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        !mayReach(address, defaults: defaults)
    }

    /// The step of the update: a source signed in over public http before
    /// this build has the consent, once, so nothing breaks off.
    static func seedFromConfigured(_ addresses: [String], defaults: UserDefaults = AppStorageKeys.store) {
        guard !defaults.bool(forKey: AppStorageKeys.cleartextConsentsSeeded) else { return }
        for address in addresses where CleartextAddress.reach(of: address) == .public {
            give(address, defaults: defaults)
        }
        defaults.set(true, forKey: AppStorageKeys.cleartextConsentsSeeded)
    }

    /// The second step of the update, once under a mark of its own: a build
    /// whose first step did not know the Audiobookshelf server of the
    /// keychain left it without the consent. `address` is the server this
    /// device is signed in to now, nil when it is signed in to none; whoever
    /// signs in later is asked.
    static func seedSignedInServer(_ address: String?, defaults: UserDefaults = AppStorageKeys.store) {
        guard !defaults.bool(forKey: AppStorageKeys.cleartextSignedInServerSeeded) else { return }
        if let address, CleartextAddress.reach(of: address) == .public { give(address, defaults: defaults) }
        defaults.set(true, forKey: AppStorageKeys.cleartextSignedInServerSeeded)
    }
}

// MARK: - The login of a private feed

/// A feed's login goes to a public http address only with the consent of
/// its origin (scheme, host and port): the consent a server got at its
/// sign-in covers the feeds it serves, a feed on another origin asks once.
nonisolated extension CleartextConsent {
    /// The origin of an address: scheme, host without case and port, no path.
    static func origin(of address: String) -> String? {
        guard let url = ServerAddressSwitch.address(of: address), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")"
    }

    /// Whether a consent given for any address of this origin covers it.
    static func coversOrigin(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard let wanted = origin(of: address) else { return false }
        return given(defaults).contains { origin(of: $0) == wanted }
    }

    /// Whether a feed's login may go to this address now.
    static func feedLoginMayGo(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        CleartextAddress.reach(of: address) != .public || coversOrigin(address, defaults: defaults)
    }

    /// Whether saving this login for this feed asks first.
    static func feedAsksBeforeLogin(_ address: String, user: String, password: String,
                                    defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        !(user.isEmpty && password.isEmpty) && !feedLoginMayGo(address, defaults: defaults)
    }

    /// Gives the consent to the origin of an address. Only the question gives it.
    static func giveOrigin(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let origin = origin(of: address) else { return }
        give(origin, defaults: defaults)
    }

    /// Forgets the consent of a server, but for its origin: a feed there
    /// needs what the question before the server's sign-in gave. An address
    /// without the consent leaves none.
    static func forgetAllButOrigin(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let key = key(of: address), let origin = origin(of: address), given(defaults).contains(key) else { return }
        defaults.set(given(defaults).filter { $0 != key && $0 != origin } + [origin], forKey: AppStorageKeys.cleartextConsents)
    }

    /// Forgets the consent the question gave an address's origin: a feed's
    /// login removed. A server's own consent stays, also when its address is
    /// the origin itself; its sign-out forgets it.
    static func forgetOrigin(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let origin = origin(of: address),
              !KnownServers.configuredAddresses().contains(where: { key(of: $0.url) == origin }) else { return }
        forget(origin, defaults: defaults)
    }

    /// The step of the update for feeds: a feed that had its login at a
    /// public http address before this build has the consent of its origin, once.
    static func seedFeedLogins(_ feedAddresses: [String], made: (String) -> Made?,
                               defaults: UserDefaults = AppStorageKeys.store) {
        guard !defaults.bool(forKey: AppStorageKeys.cleartextFeedConsentsSeeded) else { return }
        for address in feedAddresses { seedFeedLogin(address, made: made(address), defaults: defaults) }
        defaults.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded)
    }

    /// How the keychain entry of a feed's login was made: when, and whether
    /// it lives in the iCloud keychain.
    struct Made: Equatable {
        var created: Date?
        var synchronizable: Bool

        /// The entries of one key taken together (twins, local and in the
        /// iCloud keychain, while a move between them runs): in the iCloud
        /// keychain once one is, made at the latest date, of unknown age once
        /// one is or none was read. So the old form needs every entry local and old.
        static func merged(_ entries: [Made]) -> Made {
            let dates = entries.map(\.created)
            let created: Date? = dates.isEmpty || dates.contains(nil) ? nil : dates.compactMap { $0 }.max()
            return Made(created: created, synchronizable: entries.contains { $0.synchronizable })
        }
    }

    /// The first start of this build, written once and never moved by a
    /// later start: what this device stored before it is the old form.
    static func noteBuildStart(_ now: Date = Date(), defaults: UserDefaults = AppStorageKeys.store) {
        guard defaults.object(forKey: AppStorageKeys.cleartextFeedStepSince) == nil else { return }
        defaults.set(now, forKey: AppStorageKeys.cleartextFeedStepSince)
    }

    static func buildStart(defaults: UserDefaults = AppStorageKeys.store) -> Date? {
        defaults.object(forKey: AppStorageKeys.cleartextFeedStepSince) as? Date
    }

    /// Whether a login is of the old form: stored on this device before the
    /// first start of this build, both times known. An entry of the iCloud
    /// keychain may carry the date of another device, so it never is.
    static func isOldForm(created: Date?, since: Date?, synchronizable: Bool) -> Bool {
        guard !synchronizable, let created, let since else { return false }
        return created < since
    }

    /// The part of the step for one feed with its login, the one hand that
    /// gives the old form its consent: while the step has not run, the public
    /// http origin of a login this device stored before the build
    /// (`isOldForm`) gets it; a login stored after asks like every new one.
    /// The whole step and the gate of a request call it, so a fetch before
    /// the step carries the login as before. Whether it gave.
    @discardableResult
    static func seedFeedLogin(_ address: String, made: Made? = nil, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard !defaults.bool(forKey: AppStorageKeys.cleartextFeedConsentsSeeded),
              CleartextAddress.reach(of: address) == .public, let made,
              isOldForm(created: made.created, since: buildStart(defaults: defaults), synchronizable: made.synchronizable)
        else { return false }
        giveOrigin(address, defaults: defaults)
        return true
    }

    /// The step over the stored shows with the feeds that hold a login, nil
    /// while the keychain is locked. Whether it ran.
    @discardableResult
    static func seedFeedLogins(shows feeds: [String], made: [String: Made]?, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        // Locked: no mark, so the step runs again when the keychain opens.
        guard let made else { return false }
        seedFeedLogins(feeds.filter { made[PodcastIdentity.feedKey($0)] != nil },
                       made: { made[PodcastIdentity.feedKey($0)] }, defaults: defaults)
        return true
    }
}

/// A request to a public http address without the person's consent, not sent.
nonisolated struct CleartextRefusal: Error, Equatable {
    let host: String
}
