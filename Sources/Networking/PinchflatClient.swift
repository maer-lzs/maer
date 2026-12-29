// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The SERVER is the source of the FEED LIST, not a new playback provider.
/// Its per-channel feeds are plain RSS and ride the existing `rss:` path, so
/// there is no new namespace and no router entry.
///
/// What the server contributes: (a) the list (`/sources/opml` instead of
/// hand-adding channels) and (b) the provenance per feed.
///
/// Hard rules: the `route_token` lives in the KEYCHAIN and is
/// NEVER logged. Log lines carry the host only, never a URL with the token
/// query. Verified at the live test stand: the OPML's xmlUrls come WITHOUT
/// the token; the feeds themselves authenticate via Basic Auth.
@MainActor
enum PinchflatClient {
    // MARK: - Keychain (host-scoped)

    private static func tokenKey(_ host: String) -> String { "pinchflat.routeToken.\(host)" }
    private static func loginKey(_ host: String) -> String { "pinchflat.login.\(host)" }
    private static let serverDefaultsKey = AppStorageKeys.pinchflatServerURL

    /// The configured server base URL (UserDefaults. It is an address, not a
    /// secret; the secrets live in the keychain).
    static var serverURL: URL? {
        get { AppStorageKeys.string(serverDefaultsKey).flatMap(URL.init) }
    }

    /// Whether a Pinchflat server is set up: an address with a host. The one
    /// answer to that question; an address without a host is none.
    static var isConfigured: Bool { isConfigured(serverURL) }

    nonisolated static func isConfigured(_ url: URL?) -> Bool { url?.host != nil }

    /// A typed address by the one reading of the forms
    /// (`ServerAddressSwitch.address(of:)`): trimmed, without a scheme as
    /// https (`tube.x.y` parses host-less in Foundation, which used to make
    /// saving a silent no-op); nil without a host or with an empty scheme.
    nonisolated static func normalizedServerURL(from raw: String) -> URL? { ServerAddressSwitch.address(of: raw) }

    /// Saving and removing are TWO paths. A bad NEW entry can
    /// never land in a delete branch and destroy the existing configuration.
    /// Callers validate via `normalizedServerURL` and show a visible form
    /// error instead.
    /// What a former server was given goes first (`keepsAccess(at:)`); a
    /// keychain that keeps it keeps the server, or it would go to the next.
    /// Returns whether the keychain took what was typed; the form says the
    /// sentence of `KeychainStore.notStoredSentence` when not.
    @discardableResult
    static func setServer(url: URL, routeToken: String?, user: String?, password: String?) -> Bool {
        guard let host = url.host else { return true }
        let (address, inAddress) = split(url)
        let typed = (user ?? "").isEmpty ? inAddress : (user: user ?? "", password: password ?? "")
        if let former = serverURL?.host, !keepsAccess(at: address) {
            let isGone = [tokenKey(former), loginKey(former)].map { KeychainStore.delete(forKey: $0) }
            guard !isGone.contains(false) else {
                Logger.rss.error("PINCHFLAT server not changed: the keychain keeps the access of the former one")
                return false
            }
        }
        if let former = serverURL?.absoluteString { ServerLeaving.forgetConsent(former, for: address.absoluteString) }
        AppStorageKeys.set(address.absoluteString, for: serverDefaultsKey)
        var kept = true
        if let routeToken, !routeToken.isEmpty {
            kept = KeychainStore.save(routeToken, forKey: tokenKey(host)) && kept
        }
        if let typed {
            kept = KeychainStore.save(CredentialLine.line(user: typed.user, password: typed.password), forKey: loginKey(host)) && kept
        }
        return kept
    }

    /// Whether an address is the server that is set up, so what is kept may
    /// go there: another port or path is another server, and what was given
    /// under https does not go in the open.
    static func keepsAccess(at address: URL) -> Bool {
        guard let former = serverURL?.absoluteString, !former.isEmpty else { return false }
        return !ServerAddressSwitch.isSwitch(from: former, to: address.absoluteString)
            && !ServerAddressSwitch.dropsEncryption(from: former, to: address.absoluteString)
    }

    /// An address without the login written into it
    /// (`https://name:secret@host`), and that login: the settings hold the
    /// address, the keychain the login.
    static func split(_ url: URL) -> (address: URL, login: (user: String, password: String)?) {
        let user = url.user(percentEncoded: false) ?? "", password = url.password(percentEncoded: false) ?? ""
        guard !user.isEmpty || !password.isEmpty else { return (url, nil) }
        let bare = URL(string: KnownServers.withoutSignIn(url.absoluteString)) ?? url
        return (bare, (user: user, password: password))
    }

    /// An address an earlier build stored with the login written into it
    /// loses it at the start: into the keychain first, unless a login is
    /// kept there already (that one rides in the requests), then out of the
    /// address. A keychain that does not read or does not take it changes
    /// nothing, and the next start tries again.
    static func takeLoginFromAddress() {
        guard let stored = serverURL, let host = stored.host else { return }
        let (address, login) = split(stored)
        guard let login else { return }
        switch KeychainStore.read(forKey: loginKey(host)) {
        case .value: break
        case .missing, .undecodable:
            guard KeychainStore.save(CredentialLine.line(user: login.user, password: login.password), forKey: loginKey(host)) else {
                Logger.rss.error("PINCHFLAT the login stays in the address: the keychain did not take it")
                return
            }
        case .unreadable:
            Logger.rss.notice("PINCHFLAT the login stays in the address: the keychain does not read")
            return
        }
        AppStorageKeys.set(address.absoluteString, for: serverDefaultsKey)
        Logger.rss.notice("PINCHFLAT a login taken out of the stored address")
    }

    /// Asks with what was typed first, a field left empty with what this
    /// server already keeps (`keepsAccess(at:)`): nothing is stored before the server answered with
    /// a channel list. Returns what `setServer` returns; a server that did
    /// not answer so throws. What is stored is what the server was asked with.
    /// Disconnected or signed in again meanwhile (`SignInTurns`), it stores
    /// nothing and ends as a cancel.
    static func signIn(url: URL, typedToken: String, typedUser: String, password: String) async throws -> Bool {
        let turns = SignInTurns.of(.pinchflat), turn = turns.begin()
        let host = url.host ?? ""
        // A name typed without a password never empties the one kept here.
        let (address, inAddress) = split(url)
        let isSame = keepsAccess(at: address), kept = isSame ? credentials(host: host) : nil
        let password = password.isEmpty ? kept?.password ?? "" : password
        let token = !typedToken.isEmpty ? typedToken : isSame ? routeToken(host: host) : nil
        let login = typedUser.isEmpty ? inAddress ?? kept
                                      : (user: typedUser, password: password)
        do {
            _ = try await fetchFeedURLs(base: address, token: token, login: login)
        } catch {
            throw turns.holds(turn) ? error : CancellationError()
        }
        guard turns.holds(turn) else {
            Logger.rss.notice("PINCHFLAT sign-in answer kept nothing: disconnected or signed in again while it ran")
            throw CancellationError()
        }
        return setServer(url: url, routeToken: typedToken, user: typedUser, password: password)
    }

    /// The keys a sign-in at `url` lives under, for the sentence of a write
    /// that failed.
    static func signInKeys(for url: URL) -> [String] {
        guard let host = url.host else { return [] }
        return [tokenKey(host), loginKey(host)]
    }

    /// The explicit remove path of the management surface.
    static func disconnect() {
        // A sign-in that still waits for its server is over.
        SignInTurns.of(.pinchflat).end()
        if let address = serverURL?.absoluteString { ServerLeaving.forgetConsent(address) }
        if let old = serverURL?.host {
            KeychainStore.delete(forKey: tokenKey(old))
            KeychainStore.delete(forKey: loginKey(old))
        }
        AppStorageKeys.remove(serverDefaultsKey)
    }

    static func credentials(host: String) -> (user: String, password: String)? {
        guard let raw = KeychainStore.load(forKey: loginKey(host))?.reveal() else { return nil }
        return CredentialLine.split(raw)
    }

    static func routeToken(host: String) -> String? {
        KeychainStore.load(forKey: tokenKey(host))?.reveal()
    }

    // MARK: - OPML

    enum FetchError: Error, SaysForeignRedirect {
        /// 401. Token or login wrong. Its own case so the surface can say so.
        case unauthorized
        /// Anything transport-shaped. For a mesh-only server this is a NORMAL
        /// state (unterwegs), not an app defect. Surfaces word it that way.
        case unreachable
        case badAnswer
        /// The server redirects to another host, which was not asked: the
        /// token and the login stay with the server.
        case redirected(ForeignRedirect)

        nonisolated var foreignRedirect: ForeignRedirect? {
            if case .redirected(let redirect) = self { redirect } else { nil }
        }
    }

    /// The channel list. Verified shape: `<outline type="rss" text="…"
    /// xmlUrl="https://host/sources/<uuid>/feed.xml" />`. Parsed by the ONE
    /// existing OPML parser.
    static func fetchFeedURLs() async throws -> [String] {
        guard let base = serverURL, let host = base.host else { throw FetchError.unreachable }
        return try await fetchFeedURLs(base: base, token: routeToken(host: host), login: credentials(host: host))
    }

    /// The same list asked with values handed in, so the form tries what was
    /// typed before it stores anything.
    static func fetchFeedURLs(base: URL, token: String?,
                              login: (user: String, password: String)?) async throws -> [String] {
        guard let host = base.host else { throw FetchError.unreachable }
        // Nothing goes to a public plain address without the consent: the
        // route token and the feeds' login ride in the request.
        guard CleartextConsent.mayReach(base.absoluteString) else { throw CleartextRefusal(host: host) }
        var comp = URLComponents(url: base.appendingPathComponent("sources/opml"),
                                 resolvingAgainstBaseURL: false)
        if let token, !token.isEmpty {
            comp?.setQuery([URLQueryItem(name: "route_token", value: token)])
        }
        guard let url = comp?.url else { throw FetchError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: 15)
        if let login {
            let raw = Data("\(login.user):\(login.password)".utf8).base64EncodedString()
            request.setValue("Basic \(raw)", forHTTPHeaderField: "Authorization")
        }
        let redirects = RedirectGuard { SignInReach.mayCarry(own: base, target: $0) }
        let (data, response): (Data, HTTPURLResponse?)
        do {
            (data, response) = try await HTTP.data(for: request, lane: .api, redirects: redirects)
        } catch {
            // Host only. Never the URL (it carries the token query).
            Logger.rss.notice("PINCHFLAT opml unreachable host=\(host, privacy: .public)")
            throw FetchError.unreachable
        }
        if let foreign = redirects.foreignRedirect(of: base) {
            Logger.rss.notice("PINCHFLAT opml redirect to another host not followed host=\(host, privacy: .public)")
            throw FetchError.redirected(foreign)
        }
        if let http = response, http.statusCode == 401 {
            Logger.rss.notice("PINCHFLAT opml 401 host=\(host, privacy: .public)")
            throw FetchError.unauthorized
        }
        guard let urls = PodcastImport.parseOPML(data), !urls.isEmpty else {
            Logger.rss.notice("PINCHFLAT opml empty/bad host=\(host, privacy: .public)")
            throw FetchError.badAnswer
        }
        Logger.rss.notice("PINCHFLAT opml host=\(host, privacy: .public) feeds=\(urls.count)")
        return urls
    }
}


/// The mirror run. Connect = done, server = source of truth.
/// The APP-START mirror fails SILENTLY (a mesh-only
/// server being away is normal); visible errors belong to the manual
/// gesture (connect / refresh) only.
@MainActor
enum PinchflatSync {
    private static let hiddenKey = "pinchflatHiddenFeeds"
    /// Remembered titles for the hidden list. The management
    /// surface shows channel names, not opaque feed UUIDs.
    private static let hiddenTitlesKey = "pinchflatHiddenTitles"
    private static var subscriptions: PodcastSubscriptions { PodcastSubscriptions.shared }

    /// The shows the silent pass of this session ran for, by their turn
    /// (`PodcastSubscriptions.stockTurn`). A witness sets it back.
    static var silentPassTurn: Int?

    static func hiddenFeeds() -> Set<String> {
        Set(AppStorageKeys.stringArray(hiddenKey) ?? [])
    }

    private static var hiddenTitles: [String: String] {
        get { AppStorageKeys.dictionary(hiddenTitlesKey) as? [String: String] ?? [:] }
        set {
            CorruptStore.setAsideUnlessTable(of: String.self, defaultsKey: hiddenTitlesKey,
                                             defaults: AppStorageKeys.store, label: "PINCHFLAT hidden titles")
            AppStorageKeys.set(newValue, for: hiddenTitlesKey)
        }
    }

    /// Hidden channels with their remembered display titles (management list).
    static func hiddenEntries() -> [(feedURL: String, title: String)] {
        let titles = hiddenTitles
        return hiddenFeeds().sorted().map { ($0, titles[$0] ?? $0) }
    }

    /// The opt-out exception: hidden survives mirror runs.
    /// The visible GESTURE calls this from the context menu on the
    /// group tile / grid cell.
    static func hide(feedURL: String, title: String? = nil) {
        let subs = subscriptions
        guard subs.takesActs() else { return }
        staysHidden(feedURL: feedURL, title: title)
        // The person's act: it may empty the list, the pass may not. A
        // channel followed by hand is no tile of the group and stays.
        guard subs.isMirrored(feedURL: feedURL) else { return }
        subs.hideMirrored(feedURL: feedURL)
    }

    /// The channel stands on the hidden list, whoever is signed in: the list
    /// is this device's. The shows are not touched.
    static func staysHidden(feedURL: String, title: String?) {
        var set = hiddenFeeds(); set.insert(feedURL)
        AppStorageKeys.set(Array(set).sorted(), for: hiddenKey)
        guard let title else { return }
        var titles = hiddenTitles
        titles[feedURL] = title
        hiddenTitles = titles
    }

    /// Un-hide re-admits the channel; the next mirror pass re-subscribes it
    /// (server = source of truth), so the caller kicks one.
    /// False when the act ended before it changed anything.
    static func unhide(feedURL: String, in subs: PodcastSubscriptions) -> Bool {
        guard subs.takesActs() else { return false }
        var set = hiddenFeeds(); set.remove(feedURL)
        AppStorageKeys.set(Array(set).sorted(), for: hiddenKey)
        var titles = hiddenTitles
        titles.removeValue(forKey: feedURL)
        hiddenTitles = titles
        return true
    }

    /// How many feeds the last mirror took without their login, because
    /// their origin had no consent and the answer was no or nobody asked.
    private(set) static var lastWithoutLogin = 0

    /// One mirror pass. Returns the mirrored-group size on success.
    /// `asking` puts the question once per origin without the consent; the
    /// silent pass asks nobody and takes such feeds without their login.
    /// Asked after every wait, right before each write: disconnected, set to
    /// another server, switched off or with another account signed in
    /// meanwhile, the pass follows, signs in and removes nothing more and
    /// ends as a cancel.
    @discardableResult
    static func mirror(asking: ((String) async -> Bool)? = nil) async throws -> Int {
        lastWithoutLogin = 0
        // The switch acts HERE. Off means no requests, not merely a hidden
        // surface, the same line as with every other source.
        guard AppStorageKeys.pinchflatActive else { return 0 }
        guard let server = PinchflatClient.serverURL, let host = server.host else { return 0 }
        // Before the round is counted: the hold counted the change already,
        // so a pass begun under it would not see the hand-over.
        guard let subs = await settledStock() else { throw CancellationError() }
        let round = AccountRound()
        let membership = PodcastSubscriptions.MirrorMembership(origin: PinchflatMirror.originTag(host: host)) {
            AppStorageKeys.pinchflatActive && PinchflatClient.serverURL == server && round.holds
        }
        func goOn() throws {
            guard !membership.stillRuns() else { return }
            Logger.rss.notice("PINCHFLAT mirror ends: its server or its account changed while it ran")
            throw CancellationError()
        }
        let serverFeeds: [String]
        do {
            serverFeeds = try await PinchflatClient.fetchFeedURLs()
        } catch {
            try goOn()
            throw error
        }
        let tag = membership.origin
        try goOn()
        let mirrored = Set(subs.shows.filter { $0.origin == tag }.map(\.feedURL))
        // A channel mirrored under a former address of the server is not
        // among them: it joins the group of this one.
        // One the person follows that could not be followed here yet is
        // theirs too: its own sign-in may be on its way.
        let own = Set(subs.shows.filter { $0.origin == nil }.map(\.feedURL))
            .union(subs.feedsNotFollowed.values.map(\.feedURL).filter { subs.waitsToBeFollowed(feedURL: $0) })
        var diff = PinchflatMirror.diff(serverFeeds: serverFeeds, mirrored: mirrored, own: own, hidden: hiddenFeeds())
        if subs.stockRead != .whole, !diff.toSubscribe.isEmpty {
            // One of the person's may be among the rows not read: nothing
            // new comes in beside them and no sign-in is written, a later
            // pass asks again.
            Logger.rss.notice("PINCHFLAT mirror follows nothing: the subscriptions here are not read whole, waiting=\(diff.toSubscribe.count)")
            diff.leftAlone += diff.toSubscribe
            diff.toSubscribe = []
        }
        // The feeds authenticate via Basic Auth (verified at the stand). A
        // feed of the group on the server's own host INHERITS the server
        // login before the fetch, the ones mirrored before too, so a changed
        // password reaches them; a feed the list names on another host gets
        // none. Written only where it differs: each write travels.
        if PinchflatClient.credentials(host: host) != nil {
            let taking = PinchflatMirror.feedsTakingLogin(serverFeeds: serverFeeds, diff: diff) { feedURL in
                PodcastFeedAddress.requestURL(feedURL).map {
                    SignInReach.mayCarry(own: PinchflatClient.serverURL, target: $0)
                } ?? false
            }
            // The login goes to a public http origin only with its consent:
            // one question per origin, a no takes its feeds without it.
            let plan = PinchflatMirror.loginPlan(feeds: taking) { CleartextConsent.feedLoginMayGo($0) }
            var yes: Set<String> = []
            if let asking {
                for origin in plan.asks where await asking(origin) { yes.insert(origin) }
            }
            try goOn()
            let settled = plan.answered(yes: yes)
            lastWithoutLogin = settled.withoutLogin.count
            // Read after the questions: the login of now.
            for feedURL in settled.withLogin {
                guard let login = PinchflatClient.credentials(host: host) else { break }
                // Followed by hand while a question was open, or waiting to
                // be: it keeps the sign-in the person gave it.
                if subs.isFollowedByHand(feedURL: feedURL) || subs.waitsToBeFollowed(feedURL: feedURL) { continue }
                let key = PodcastIdentity.feedKey(feedURL)
                switch PodcastFeedAuth.access(feedKey: key) {
                case .present(login.user, login.password):
                    continue
                case .unknown:
                    // Not readable now (before the first unlock): nothing is
                    // written over what may already be right; the next
                    // mirror asks again.
                    continue
                case .present, .absent:
                    // A login the keychain did not take is no failure of the
                    // mirror: it is logged, and the next mirror writes again.
                    if !PodcastFeedAuth.set(feedKey: key, user: login.user, password: login.password) {
                        Logger.rss.error("PINCHFLAT feed login not stored f=\(LogAddress.of(feedURL), privacy: .public)")
                    }
                }
            }
        }
        var joined = 0
        for feedURL in diff.toSubscribe {
            // A mirror is mechanics: it never notes a travelling choice.
            let answer = await subs.subscribeUnlessOnServer(urlString: feedURL, notesCloud: false, isSingleUserAct: false,
                                                            mirror: membership)
            try goOn()
            if answer == .subscribed, subs.isMirrored(feedURL: feedURL) { joined += 1 }
        }
        for feedURL in diff.toUnsubscribe where subs.shows.contains(where: { $0.feedURL == feedURL && $0.origin == tag }) {
            // Progress stays. The row simply leaves the group. Server-driven,
            // so NOT the user-unsubscribe (gpodder user-intent stays clean).
            subs.removeMirrored(feedURL: feedURL)
        }
        Logger.rss.notice("PINCHFLAT mirror host=\(host, privacy: .public) +\(joined) of \(diff.toSubscribe.count) -\(diff.toUnsubscribe.count)")
        return subs.shows.filter { $0.origin == tag }.count
    }

    /// App-start pass: once each time the shows here change hands, and once
    /// before; an account that comes back gets another. SILENT on every
    /// failure. After a change of the account it waits until what that one
    /// follows elsewhere and its sign-ins of feeds are here (`account`; a
    /// witness hands in its own): a pass before that would take a channel it
    /// follows by hand into the group and write the server's login for it. A
    /// pass that ends as a cancel is not spent: the tab asks again the next
    /// time it is chosen.
    static func mirrorSilentlyOnce(whenRead account: @escaping @MainActor () async -> Bool = { await FeedAuthSync.shared.accountIsRead() }) async {
        guard AppStorageKeys.pinchflatActive, PinchflatClient.isConfigured else { return }
        // Under a held hand-over nothing is spent either.
        guard let subs = await settledStock(), silentPassTurn != subs.stockTurn else { return }
        let turn = subs.stockTurn
        silentPassTurn = turn
        // In a task of its own: the tab asks anew when the shows change
        // hands, and its task before goes with that, as it does with the page.
        await Task {
            do {
                guard await account() else { throw CancellationError() }
                await subs.adoptionsSettled()
                // Nothing for the account that came while it waited.
                guard subs.stockTurn == turn, AppStorageKeys.pinchflatActive else { throw CancellationError() }
                try await mirror()
            } catch is CancellationError {
                // bearable, because the pass is not spent. The next
                // account's mark may stand here by now.
                if silentPassTurn == turn { silentPassTurn = nil }
            } catch {
                // bearable, because this pass is silent; the mirror wrote its line.
            }
        }.value
    }

    /// The subscriptions once they are read and no hand-over is held; nil
    /// while one is, they are the account's before then.
    private static func settledStock() async -> PodcastSubscriptions? {
        let subs = subscriptions
        await subs.ensureLoaded()
        if subs.settledTurn() != nil { return subs }
        Logger.rss.notice("PINCHFLAT mirror not begun: the hand-over of the subscriptions is held")
        return nil
    }
}
