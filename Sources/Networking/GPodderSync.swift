// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The questions the subscription round asks the server, so a witness
/// can stand in for gpodder with a list in memory.
@MainActor
protocol GPodderSubscriptionTransport: AnyObject {
    func subscriptions() async throws -> [String]
    func uploadSubscriptions(add: [String], remove: [String]) async throws
    var answersForEveryDevice: Bool { get }
    func subscriptionChanges(since: Int) async throws -> GPodderSubscriptionChanges
    /// What an upload answered with yes did not change, in the compared form.
    func notKept(add: [String], remove: [String]) async throws -> (add: Set<String>, remove: Set<String>)
}

extension GPodderClient: GPodderSubscriptionTransport {}

/// Reconciles podcast subscriptions (and later the listening history) with a
/// gpodder-compatible server (oPodSync, Nextcloud GPodder, gpodder.net). On par
/// with iCloud and ABS. Feeds/playback/downloads still go through the
/// `RSSProvider`; this service only syncs the subscription list + `localPosition`.
@MainActor
final class GPodderSync {
    /// The app's one runner; a witness builds its own.
    static let shared = GPodderSync()

    struct Report: Equatable, Codable {
        var addedLocally = 0        // newly subscribed from the server
        var pushedToServer = 0      // local subscriptions pushed to the server
        var historyPulled = 0       // episode positions pulled from the server
        var historyPushed = 0       // episode positions pushed to the server
        /// Subscriptions this run actually REMOVED (possible-data-loss trail).
        var removedLocally = 0      // local unsubscribes applied
        var removedFromServer = 0   // dropped from the server
        /// Human-readable "title — url" of every removed feed (both sides), so
        /// the history entry can name exactly what disappeared.
        var removedFeeds: [String] = []
        var error: String?
        /// Set when the mass-delete guard skipped implausible removes.
        var warning: String?
    }

    /// The last sync outcome, persisted so the settings screen can show it
    /// after an app restart. The mass-delete guard `warning` is STICKY. It
    /// survives until a later CLEAN sync (no warning, no error) clears it, so a
    /// one-off guard trip is not lost the moment the tab is reopened.
    struct StoredReport: Equatable, Codable {
        var date: Date
        var report: Report
        var warning: String?        // sticky guard warning (independent of report.warning)
        var warningDate: Date?
    }

    /// The persisted last sync outcome (loaded once at launch).
    private(set) var storedReport: StoredReport? = StoredReport.load()

    /// One round at a time; an occasion during a round runs once after it.
    private var roundGate = GPodderRoundGate()
    private static var didAutoReconcile = false

    /// Pure sticky-warning decision (testable): a new warning replaces the old;
    /// a clean sync (no warning, no error) clears it; a failed sync (error, no
    /// warning) keeps the previous warning rather than pretending it's resolved.
    static func stickyWarning(new: Report, previous: StoredReport?, now: Date = Date())
        -> (warning: String?, date: Date?) {
        if let w = new.warning { return (w, now) }
        if new.error == nil { return (nil, nil) }              // clean sync clears it
        return (previous?.warning, previous?.warningDate)      // failed sync keeps it
    }

    /// Persist the outcome of a sync that actually ran.
    private func persist(_ report: Report) {
        let sticky = Self.stickyWarning(new: report, previous: storedReport)
        let stored = StoredReport(date: Date(), report: report,
                                  warning: sticky.warning, warningDate: sticky.date)
        storedReport = stored
        stored.save()
    }

    /// The last report, its warning and the way to resolve it belong to the
    /// account that is left.
    private func forgetReport() {
        storedReport = nil
        StoredReport.forget()
    }

    /// Counts the changes of the account this device runs gpodder for, and
    /// of the account whose subscriptions stand here: the sign-in at gpodder
    /// is the device's and stays, the subscriptions are the next account's.
    /// A round takes it once, at its start, and asks it before each feed; a
    /// round that started before a change writes nothing after it.
    static var accountTurn: Int { signInTurn + PodcastSubscriptions.shared.stockTurn }
    private static var signInTurn = 0

    /// The server of a stored gpodder address, or nil when none can be read:
    /// the one reading of the forms, without a scheme as https.
    nonisolated static func baseURL(from stored: String) -> URL? { ServerAddressSwitch.address(of: stored) }

    /// What a request says when no config can be built: an address that
    /// stands but names no server gets the sentence of `SourceReadiness`,
    /// as on the Subsonic and Jellyfin pages; anything else asks for the
    /// fields as before.
    nonisolated static func notReadySentence(address: String, username: String) -> String {
        let missing = SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true,
                                              address: address, username: username)
        if missing == .unreadableAddress { return SourceReadiness.unreadableAddress.sentence }
        return String(localized: "Please fill in server, username and password.")
    }

    /// Build the config from the stored credentials (nil if incomplete, or
    /// while the device id reads nowhere).
    private var config: GPodderConfig? {
        guard AppStorageKeys.gpodderConfigured,
              let url = Self.baseURL(from: AppStorageKeys.gpodderServerURLValue),
              let password = AppStorageKeys.gpodderStoredPassword,
              let deviceId = AppStorageKeys.gpodderDeviceIdValue else { return nil }
        return GPodderConfig(
            baseURL: url,
            username: AppStorageKeys.gpodderUsernameValue,
            password: password,
            deviceId: deviceId
        )
    }

    /// Check credentials only (login). Returns `nil` on success, else an error text.
    func testConnection() async -> String? {
        guard let config else {
            return Self.notReadySentence(address: AppStorageKeys.gpodderServerURLValue, username: AppStorageKeys.gpodderUsernameValue)
        }
        let turn = Self.accountTurn
        defer { Self.forgetLateCookies(of: config, begunIn: turn) }
        do { try await GPodderClient(config: config, byPerson: true).login(); return nil }
        catch { return ErrorSentence.of(error) }
    }

    /// The line the history keeps of a show the server removed here: its
    /// title, or for a show without one its shown address, beside its shown
    /// address (`PodcastIdentity.shownFeedAddress`), never the access.
    nonisolated static func removedLine(title: String, feedURL: String) -> String {
        let shown = PodcastIdentity.shownFeedAddress(feedURL)
        return "\(title.isEmpty ? shown : title) · \(shown)"
    }

    // MARK: - Manual conflict resolution (guard-blocked divergence)

    /// A fetched local↔server picture for the resolution screen. Normalized keys
    /// (for the pure `GPodderConflictResolution`) + the raw URLs to apply with.
    struct ConflictSnapshot {
        let localNorms: Set<String>
        let serverNorms: Set<String>
        let localRaw: [String: String]    // form → raw local feed URL
        let serverRaw: [String: String]   // form → raw server feed URL
        /// form → every spelling the server holds of a feed it lists twice.
        var serverSpellings: [String: [String]] = [:]
        /// The feeds the server holds and this device holds back: out of
        /// the comparison, their place in the synced state kept.
        var unseenOnServer: Set<String> = []
        /// The accounts the page compares: a decision made on it is theirs,
        /// also when the page stands open across a change.
        var round = AccountRound(.gpodder)
    }

    /// The addresses to take from the server for these feeds, by their form:
    /// each podcast in every spelling the server holds, or the one left
    /// behind brings the feed back. The form can stand for another podcast,
    /// so only those `places` names go (`GPodderAddresses.sameFeed`). A form
    /// with none of them is `unclear` and loses nothing: a podcast that comes
    /// back is less than one gone.
    nonisolated static func leaving(_ norms: Set<String>, in held: [String: [String]], known: [String: String],
                                    places: [String: Set<String>]) -> (addresses: [String: [String]], unclear: Set<String>) {
        var addresses: [String: [String]] = [:], unclear: Set<String> = []
        for norm in norms {
            let meant = GPodderAddresses.sameFeed(held[norm] ?? known[norm].map { [$0] } ?? [], places: places[norm] ?? [])
            if meant.isEmpty { unclear.insert(norm) } else { addresses[norm] = meant }
        }
        return (addresses, unclear)
    }

    /// Register this device once per deviceId (gpodder API; stricter servers
    /// PodFetch, Pinepods and Nextcloud answer 404 for unknown ids, oPodSync creates them
    /// implicitly). Tolerant in BOTH directions: a failing registration
    /// (server without a devices endpoint) never blocks the sync. Logged,
    /// not silent; success is remembered per deviceId so existing
    /// users keep their id (never re-rolled) and the call stays one-shot.
    /// `round`: the accounts `client` signed in for; once they were left,
    /// nothing is registered or remembered.
    static func ensureDeviceRegistered(_ client: GPodderClient, config: GPodderConfig, round: AccountRound) async {
        let key = AppStorageKeys.gpodderDeviceRegisteredFor
        guard AppStorageKeys.string(key) != config.deviceId else { return }
        do {
            try round.check()
            try await client.registerDevice(caption: Self.deviceCaption())
            try round.check()
            AppStorageKeys.set(config.deviceId, for: key)
            Logger.gpodder.notice("gpodder device registered (id kept)")
        } catch {
            // Server without a devices endpoint (or transient). Sync must
            // proceed; retry naturally on the next run.
            Logger.gpodder.error("gpodder device registration failed (sync continues): \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The registration caption: the name the other devices see.
    static func deviceCaption(deviceName: @escaping () -> String = { DeviceIdentity.name }) -> String {
        let name = deviceName()
        return name.isEmpty ? "Maer" : name
    }

    /// What loading the resolution page came to: the snapshot, no gpodder
    /// set up, or the failure with its cause.
    enum ConflictLoad {
        case ready(ConflictSnapshot)
        case notConfigured
        case failed(any Error)
    }

    /// The page's sentence for a load: none for a snapshot, the sentence of
    /// the cause for a failure (sign-in, offline, server), the general one
    /// without a gpodder set up.
    nonisolated static func loadSentence(_ load: ConflictLoad) -> String? {
        switch load {
        case .ready: return nil
        case .failed(let error): return ErrorSentence.of(error)
        case .notConfigured: return String(localized: "Couldn't reach the gpodder server.")
        }
    }

    /// Fetch the current server + local subscriptions for the resolution UI,
    /// with the cause when it cannot.
    func conflictLoad() async -> ConflictLoad {
        guard let config else { return .notConfigured }
        let turn = Self.accountTurn, round = AccountRound(.gpodder)
        defer { Self.forgetLateCookies(of: config, begunIn: turn) }
        let client = GPodderClient(config: config)
        do {
            try await client.login()
            let serverURLs = try await client.subscriptions()
            try round.check()
            let visible = GPodderVisibleSubscriptions.current()
            let localRaw = visible.byNorm
            return .ready(Self.conflictSnapshot(serverURLs: serverURLs, localRaw: localRaw, local: visible,
                                                premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled,
                                                leftOnServer: GPodderVisibleSubscriptions.currentLeftOnServer(local: Set(localRaw.keys))))
        } catch {
            Logger.gpodder.error("gpodder conflict load failed: \(FailureReason.of(error), privacy: .public)")
            return .failed(error)
        }
    }

    /// What Apply comes to on the state loaded anew: the sentence of a load
    /// that failed, the question before subscriptions leave this device
    /// (`removed` of them), or the actions at once.
    enum ApplyStep {
        case failed(String?)
        case asks(GPodderConflictResolution.Actions, ConflictSnapshot, removed: Int)
        case applies(GPodderConflictResolution.Actions, ConflictSnapshot)
    }

    static func applyStep(on load: ConflictLoad, keep: [String: Bool]) -> ApplyStep {
        guard case .ready(let s) = load else { return .failed(loadSentence(load)) }
        let actions = GPodderConflictResolution.resolve(
            local: s.localNorms, server: s.serverNorms,
            choices: GPodderConflictResolution.choices(keep: keep, local: s.localNorms, server: s.serverNorms))
        let removed = GPodderConflictResolution.removedHere(actions)
        guard removed == 0 else { return .asks(actions, s, removed: removed) }
        return .applies(actions, s)
    }

    /// The same on the state as it is now: the page may have stood open
    /// while this device or the server changed. `keep` is read after the
    /// load, so a switch set meanwhile counts.
    func applyStep(keep: () -> [String: Bool]) async -> ApplyStep {
        let load = await conflictLoad()
        return Self.applyStep(on: load, keep: keep())
    }

    /// The snapshot from the server's list: the server side through the
    /// same visibility as the round (`visibleServerURLs`), so the sheet sees
    /// neither the feeds left on the server nor those that stay home.
    static func conflictSnapshot(serverURLs: [String], localRaw: [String: String],
                                 local: GPodderVisibleSubscriptions.Result = .init(byNorm: [:], hiddenNorms: []),
                                 premiumOptIn: Bool, leftOnServer: Set<String>,
                                 reason: (String) -> PodcastSubscriptions.HomeReason? = GPodderVisibleSubscriptions.homeQuestion()) -> ConflictSnapshot {
        let spellings = Dictionary(grouping: serverURLs, by: GPodderVisibleSubscriptions.form)
        let serverByNorm = spellings.compactMapValues(\.first)
        let serverRaw = GPodderVisibleSubscriptions.visibleServerURLs(
            serverByNorm, premiumOptIn: premiumOptIn, leftOnServer: leftOnServer, local: local, reason: reason)
        return ConflictSnapshot(localNorms: Set(localRaw.keys), serverNorms: Set(serverRaw.keys),
                                localRaw: localRaw, serverRaw: serverRaw, serverSpellings: spellings,
                                unseenOnServer: Set(serverByNorm.keys).subtracting(serverRaw.keys)
                                    .filter { !GPodderVisibleSubscriptions.isHeldInOtherForm($0, local: local) })
    }

    /// Apply the user's resolution via the EXISTING building blocks (no parallel
    /// sync path): push/remove on the server, subscribe/unsubscribe locally, set
    /// the converged `gpodderLastSyncedFeeds`, and CLEAR the sticky guard warning
    /// so the next `reconcile()` doesn't immediately re-fire it for feeds the
    /// user just resolved. Returns an error text or nil.
    func applyConflictResolution(_ actions: GPodderConflictResolution.Actions, snapshot: ConflictSnapshot,
                                 rest: GPodderRest = GPodderSync.rest(on: MaerDatabase.restingShelf)) async -> String? {
        guard let config else {
            return Self.notReadySentence(address: AppStorageKeys.gpodderServerURLValue, username: AppStorageKeys.gpodderUsernameValue)
        }
        let turn = Self.accountTurn
        defer { Self.forgetLateCookies(of: config, begunIn: turn) }
        return await applyConflictResolution(actions, snapshot: snapshot, rest: rest) { add, remove in
            let client = GPodderClient(config: config)
            try await client.login()
            try await client.uploadSubscriptions(add: add, remove: remove)
            let notKept = try await client.notKept(add: add, remove: remove)
            guard notKept.add.isEmpty, notKept.remove.isEmpty else { throw GPodderError.notKept }
        }
    }

    /// The same, with the server's one request as a seam. While gpodder
    /// rests it changes nothing and says why: resolving would take the
    /// feeds of the account before into this one, or remove them.
    func applyConflictResolution(_ actions: GPodderConflictResolution.Actions, snapshot: ConflictSnapshot,
                                 rest: GPodderRest = GPodderSync.rest(on: MaerDatabase.restingShelf),
                                 upload: (_ add: [String], _ remove: [String]) async throws -> Void) async -> String? {
        if let sentence = rest.sentence { return sentence }
        do { try snapshot.round.check() } catch { return ErrorSentence.of(error) }
        let subs = PodcastSubscriptions.shared
        // Server side (one request): push kept local-only, remove dropped server-only.
        let add = actions.addToServer.compactMap { snapshot.localRaw[$0] }
        // The person dropped the address the page shows.
        let remove = Self.leaving(actions.removeFromServer, in: snapshot.serverSpellings, known: snapshot.serverRaw,
                                  places: snapshot.serverRaw.mapValues { [GPodderUnsubscribe.place(of: $0)] })
            .addresses.sorted { $0.key < $1.key }.flatMap(\.value)
        if !add.isEmpty || !remove.isEmpty {
            do {
                try await upload(add, remove)
                try snapshot.round.check()
            } catch { return ErrorSentence.of(error) }
        }
        // Sent: kept, an unsubscribe from before would take the feed once
        // more after another client subscribed it again.
        PodcastSubscriptions.consumeUserRemovedFeeds(actions.removeFromServer)
        // Local side. Only a show subscribed here counts as synced, as in
        // the ordinary round: one set out, held on Audiobookshelf or not
        // subscribed is not here, and counted as synced its absence would
        // read as a removal toward the server next round.
        var subscribed: Set<String> = []
        var setOut = 0
        var failed = 0
        // The person has just chosen these feeds: an unsubscribe from before
        // takes none of them from the server, also when one cannot be
        // subscribed here now.
        PodcastSubscriptions.consumeUserRemovedFeeds(actions.subscribeLocally)
        for norm in actions.subscribeLocally.sorted() {
            // The person resolved the conflict, and what stays is noted to
            // the family like every other applied change of the round.
            guard let raw = snapshot.serverRaw[norm] else { continue }
            guard !Self.isHere(raw, in: subs) else { continue }
            switch await subs.subscribeUnlessOnServer(urlString: raw, notesCloud: true, isSingleUserAct: false) {
            case .subscribed, .subscribedUnchecked: subscribed.insert(norm)
            case .setOut: setOut += 1
            case .notSubscribed, .notReached: failed += 1
            case .onServer, .keptApart, .accountChanged: break
            }
            // Another account took the place meanwhile: the rest of the
            // feeds is not its own, and its state is not this one's.
            do { try snapshot.round.check() } catch { return ErrorSentence.of(error) }
        }
        // Audiobookshelf could not be read: those shows were not added here,
        // and the person hears it through the one notice the badge uses.
        if setOut > 0 {
            Logger.rss.notice("GPODDER resolution: subscriptions set out, Audiobookshelf unread count=\(setOut)")
            subs.serverUnreadNotice = true
        }
        let notHere = actions.subscribeLocally.count - subscribed.count
        if notHere > 0 {
            Logger.rss.notice("GPODDER resolution: taken from the server but not subscribed here count=\(notHere), not counted as synced")
        }
        for norm in actions.unsubscribeLocally {
            if let show = subs.shows.first(where: { GPodderVisibleSubscriptions.form($0.feedURL) == norm }) {
                // A server drop travels as the person's unsubscribe made on
                // another client; the feed's stands stay.
                subs.unsubscribe(id: show.id, notesCloud: true)
            }
        }
        // The server does not hold these, as in the ordinary round.
        PodcastSubscriptions.consumeUserRemovedFeeds(actions.unsubscribeLocally)
        // A feed the page does not show keeps its place in the state, as in
        // the ordinary round (`syncedState`).
        let unseen = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) ?? []).intersection(snapshot.unseenOnServer)
        AppStorageKeys.set(Array(GPodderConflictResolution.synced(actions, subscribed: subscribed).union(unseen)),
                           for: AppStorageKeys.gpodderLastSyncedFeeds)
        // A feed the person chose and that is not here is no success: the
        // page stays with its sentence, and the warning with it.
        guard failed == 0 else { return Self.notAllSubscribedSentence }
        clearGuardWarning()
        return nil
    }

    /// Whether this device follows the feed, under whichever address: one
    /// that is here is not followed again under its other one, which would
    /// take the place of the first.
    private static func isHere(_ feedURL: String, in subs: PodcastSubscriptions) -> Bool {
        let key = PodcastIdentity.feedKey(feedURL)
        return subs.shows.contains { PodcastIdentity.feedKey($0.feedURL) == key }
    }

    static var notAllSubscribedSentence: String {
        String(localized: "Not every chosen feed could be subscribed. Check your connection and try again.")
    }

    /// Drop the sticky guard warning (keeps the last-sync counts/date).
    func clearGuardWarning() {
        guard let stored = storedReport, stored.warning != nil else { return }
        let cleared = StoredReport(date: stored.date, report: stored.report, warning: nil, warningDate: nil)
        storedReport = cleared
        cleared.save()
    }

    /// Where the settings offer to disconnect gpodder: in the section of the
    /// rest while gpodder rests after an account switch, signed in or not,
    /// as before; signed in without that rest, in a section of its own at the
    /// end of the page; else nowhere. Never twice.
    nonisolated static func disconnectPlace(signedIn: Bool, rest: GPodderRest) -> GPodderDisconnectPlace? {
        if rest == .restsAfterSwitch { return .inRest }
        return signedIn ? .atBottom : nil
    }

    /// The same place, read from what is stored, not from the typed fields.
    static func storedDisconnectPlace(rest: GPodderRest) -> GPodderDisconnectPlace? {
        disconnectPlace(signedIn: isSignedIn(address: AppStorageKeys.gpodderServerURLValue, name: AppStorageKeys.gpodderUsernameValue),
                        rest: rest)
    }

    /// Whether this device is signed in to gpodder: address and name are
    /// stored. The caller passes the stored values, not the typed fields.
    nonisolated static func isSignedIn(address: String, name: String) -> Bool {
        !address.isEmpty && !name.isEmpty
    }

    /// Whether gpodder may run (`GPodderRest.runs`).
    static func followsTheSubscriptions(on shelf: RestingShelf?, quietly: Bool = false) -> Bool {
        rest(on: shelf, quietly: quietly) == .runs
    }

    /// Whether gpodder runs or rests, and why: its account belongs to the
    /// device, not to the sync account. After a change of account its round
    /// would take the feeds of the account before from its server into the
    /// new account's subscriptions, so it rests while another account holds
    /// them than the one it ran for (`RestingShelf.follows`), until the
    /// person goes on with this account or disconnects gpodder. It rests as
    /// well while a hand-over is held, of the subscriptions or of the
    /// stands: the round would carry the stock of one account to the other's
    /// server. `account` is the one signed in now. A shelf that
    /// cannot be read rests it too. The player asks on every tick, so the
    /// line of an unreadable shelf comes once per state (`GPodderRestLog`),
    /// not once per question.
    static func rest(on shelf: RestingShelf?, quietly: Bool = false,
                     account: String? = AccessFollowers.identity, stands: PodcastCloudSync? = nil) -> GPodderRest {
        guard let shelf else {
            _ = restLog.due(.runs)
            return .runs
        }
        do {
            guard try !awaitsHandOver(account: account, stands: stands),
                  try shelf.follows(shelfFamily, holderOf: PodcastSubscriptions.shelfFamily) else {
                if !quietly {
                    Logger.gpodder.notice("GPODDER rests: the subscriptions belong to another account than the one it ran for")
                }
                _ = restLog.due(.restsAfterSwitch)
                return .restsAfterSwitch
            }
            _ = restLog.due(.runs)
            return .runs
        } catch {
            if restLog.due(.ownerUnreadable) {
                Logger.gpodder.error("GPODDER rests: owner unreadable reason=\(String(describing: error), privacy: .public)")
            }
            return .ownerUnreadable
        }
    }

    /// Whether the subscriptions or the stands here still wait to be handed
    /// to the account signed in now. The two change hands apart.
    private static func awaitsHandOver(account: String?, stands: PodcastCloudSync?) throws -> Bool {
        if try PodcastSubscriptions.shared.awaitsHandOver(to: account) { return true }
        guard account != nil else { return false }
        return try (stands ?? .shared).awaitsHandOver()
    }

    /// Tries a held hand-over again, before a round and before the person
    /// goes on with this account: with the sync switch off nobody else asks
    /// for it. True when one was held and none is any more.
    @discardableResult
    static func takeUpHandOver(account: String? = AccessFollowers.identity, stands: PodcastCloudSync? = nil) -> Bool {
        guard let account else { return false }
        let subs = PodcastSubscriptions.shared, stands = stands ?? .shared
        do {
            let (heldSubs, heldStands) = (try subs.awaitsHandOver(to: account), try stands.awaitsHandOver())
            guard heldSubs || heldStands else { return false }
            if heldSubs { subs.takeUpHandOver(to: account) }
            if heldStands { stands.followOwner(previous: nil) }
            let held = try awaitsHandOver(account: account, stands: stands)
            Logger.gpodder.notice("GPODDER hand-over tried again subscriptions=\(heldSubs) stands=\(heldStands) stillHeld=\(held)")
            return !held
        } catch {
            Logger.gpodder.error("GPODDER hand-over not tried again, a holder does not read reason=\(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// What `rest(on:quietly:)` last answered, for the one line of an
    /// unreadable shelf.
    private(set) static var restLog = GPodderRestLog()

    #if DEBUG
    /// Witnesses start from a gpodder that runs.
    static func testResetRestLog() { restLog = GPodderRestLog() }
    #endif

    /// gpodder's name on the shelf, where it follows the subscriptions.
    static let shelfFamily = "gpodder"

    /// Goes on with the account that holds the subscriptions now. The feeds
    /// only on the gpodder server came from the account before: they stay
    /// there, never taken into this account and never removed from the
    /// server (`GPodderVisibleSubscriptions.withoutLeftOnServer`). The
    /// prior state becomes what both sides share, so this account's own
    /// feeds go to the server on the next round. gpodder follows the holder
    /// only once that is written; an error leaves the rest standing.
    /// A password the keychain did not take holds it like the page's other
    /// buttons: the round would run with the one from before.
    func continueWithThisAccount() async -> String? {
        if let sentence = FormSecret.gpodder.notStoredSentence { return sentence }
        guard let config else {
            return Self.notReadySentence(address: AppStorageKeys.gpodderServerURLValue, username: AppStorageKeys.gpodderUsernameValue)
        }
        // The account gpodder follows may be back with that: nothing is left
        // to go on with then.
        if Self.takeUpHandOver(), Self.rest(on: MaerDatabase.restingShelf, quietly: true) == .runs { return nil }
        let round = AccountRound(.gpodder)
        let client = GPodderClient(config: config)
        do {
            try await client.login()
            let serverURLs = try await client.subscriptions()
            try round.check()
            return continueWithThisAccount(serverURLs: serverURLs, shelf: MaerDatabase.restingShelf)
        } catch {
            return ErrorSentence.of(error)
        }
    }

    /// The same, with the server's list handed in.
    func continueWithThisAccount(serverURLs: [String], shelf: RestingShelf?,
                                 account: String? = AccessFollowers.identity, stands: PodcastCloudSync? = nil) -> String? {
        // Over a stock that still waits for its account gpodder would follow
        // the wrong one.
        do {
            guard try !Self.awaitsHandOver(account: account, stands: stands) else { return GPodderRest.ownerUnreadable.sentence }
        } catch {
            Logger.gpodder.error("GPODDER continue: holder not read reason=\(FailureReason.of(error), privacy: .public)")
            return GPodderRest.ownerUnreadable.sentence
        }
        let server = Set(serverURLs.map(GPodderVisibleSubscriptions.form))
        let local = Set(GPodderVisibleSubscriptions.current().byNorm.keys)
        let left = GPodderVisibleSubscriptions.leftOnServer(server: server, local: local)
        // The holder first: it can fail, the keys cannot. A failed holder
        // leaves gpodder resting with the state of the account before, so a
        // return of that account goes on with its own state.
        do {
            try shelf?.adopt(Self.shelfFamily, holderOf: PodcastSubscriptions.shelfFamily)
        } catch {
            Logger.gpodder.error("GPODDER continue: holder not written reason=\(String(describing: error), privacy: .public)")
            return ErrorSentence.of(error)
        }
        Self.signInTurn += 1
        forgetReport()
        AppStorageKeys.set(Array(left), for: AppStorageKeys.gpodderLeftOnServer)
        AppStorageKeys.set(Array(local.intersection(server)), for: AppStorageKeys.gpodderLastSyncedFeeds)
        AppStorageKeys.remove(AppStorageKeys.gpodderPendingRemoveLocal)
        AppStorageKeys.remove(AppStorageKeys.gpodderPendingRemoveServer)
        GPodderAddresses.forget()
        // So are the unsubscribes from before: they were another account's.
        AppStorageKeys.remove(AppStorageKeys.gpodderUnsubscribes)
        // The stock is another account's now: its stands before the push
        // marker would never go out, and the pull asks the history again.
        for key in Self.historyPointerKeys { AppStorageKeys.remove(key) }
        Logger.gpodder.notice("GPODDER continues with this account: left on the server=\(left.count) shared=\(local.intersection(server).count)")
        return nil
    }

    /// Before new settings are stored: another server or another user is
    /// another account (`ServerAddressSwitch.isAccountSwitch`), the same
    /// rule as for Jellyfin and Subsonic. The stored password goes with the
    /// stored account, and so does the state of its rounds (what its server
    /// knows of this device), so the next sign-in starts as a first one and
    /// sends nothing of the old account to the new host. The subscriptions
    /// stay on the device. Answers the password field: emptied when it
    /// still shows the stored password, kept when one was typed.
    /// The same account at an address no longer encrypted forgets only the
    /// password (`ServerAddressSwitch.dropsEncryption`): it would ride in
    /// the `Basic` header in clear text. The rounds' state stays, it is the
    /// same server; every round builds from the stored config and finds no
    /// password until the person types one.
    static func forgetAccessOnSwitch(to newURL: String, user newUser: String, typed: String, isTyped: Bool = false) -> String {
        let after = ServerAddressSwitch.password(typed: typed, stored: AppStorageKeys.gpodderStoredPassword,
                                                 from: AppStorageKeys.gpodderServerURLValue, to: newURL,
                                                 fromUser: AppStorageKeys.gpodderUsernameValue, toUser: newUser, isTyped: isTyped)
        guard after.forgetsStored else { return after.field }
        // A keychain that keeps the password keeps the account: the page
        // stores no other address beside it (`FormSecret.outlives`).
        guard AppStorageKeys.setGpodderPassword("") else {
            Logger.gpodder.error("GPODDER account not changed: the keychain keeps the password of the one before")
            return after.field
        }
        guard ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.gpodderServerURLValue,
                                                  fromUser: AppStorageKeys.gpodderUsernameValue,
                                                  toAddress: newURL, toUser: newUser) else {
            Logger.gpodder.notice("GPODDER address drops encryption: the stored password is forgotten")
            return after.field
        }
        NextcloudAccess.keepAgreement(at: AppStorageKeys.gpodderServerURLValue)
        ServerLeaving.forgetConsent(AppStorageKeys.gpodderServerURLValue, for: newURL)
        leaveAccount(at: AppStorageKeys.gpodderServerURLValue)
        for key in [AppStorageKeys.gpodderLastSyncedFeeds, AppStorageKeys.gpodderPendingRemoveLocal,
                    AppStorageKeys.gpodderPendingRemoveServer, AppStorageKeys.gpodderLeftOnServer,
                    AppStorageKeys.gpodderDeviceRegisteredFor, AppStorageKeys.gpodderNextcloudAddress,
                    AppStorageKeys.gpodderRefusedSignIn] + historyPointerKeys {
            AppStorageKeys.remove(key)
        }
        GPodderAddresses.forget()
        Logger.gpodder.notice("GPODDER account switch: the password and the round state of the stored account are forgotten")
        return after.field
    }

    /// Once, before the first round of a build whose state names the kind of
    /// a feed's address (`GPodderVisibleSubscriptions.form`) and that sends
    /// an unsubscribe also for a feed outside the state. An earlier build
    /// wrote an open and a private address of one feed alike and never spent
    /// an unsubscribe it had not sent, so neither list says what this device
    /// held: only the entries that show their access themselves stay, and of
    /// the unsubscribes those the state still names and that say which
    /// account they were made for, which an earlier build's do not. The
    /// feeds may come back once: sent on a guess, such an unsubscribe would
    /// take a feed from every device. The first round is then
    /// a union that removes nothing and writes the state anew. A feed left
    /// on the server is left under both addresses.
    private static func settleEarlierState() {
        guard !AppStorageKeys.store.bool(forKey: AppStorageKeys.gpodderUnsubscribesSpent) else { return }
        let before = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) ?? [])
        let synced = GPodderVisibleSubscriptions.knownForms(before)
        if synced != before { AppStorageKeys.set(Array(synced), for: AppStorageKeys.gpodderLastSyncedFeeds) }
        let nameless = AppStorageKeys.stringArray(AppStorageKeys.gpodderUserRemovedFeeds)?.count ?? 0
        let earlier = PodcastSubscriptions.userRemovedFeeds().subtracting(synced)
        PodcastSubscriptions.consumeUserRemovedFeeds(earlier)
        if let left = AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer), !left.isEmpty {
            AppStorageKeys.set(Array(Set(left).union(left.compactMap(GPodderVisibleSubscriptions.otherForm))), for: AppStorageKeys.gpodderLeftOnServer)
        }
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
        if synced != before || !earlier.isEmpty || nameless > 0 {
            Logger.gpodder.notice("GPODDER state of an earlier build: unknown entries=\(before.count - synced.count) unsubscribes not sent=\(earlier.count + nameless)")
        }
    }

    /// An address an earlier build stored with a login written into it loses
    /// it at the start. The login becomes the sign-in only where none stands
    /// (a name and a password); a standing one is what every request
    /// carries. The keychain comes first: one that does not read or does not
    /// take it changes nothing, and the next start tries again. An address
    /// that does not read stays for the form.
    static func takeLoginFromAddress() {
        let stored = AppStorageKeys.gpodderServerURLValue
        guard let url = ServerAddressSwitch.address(of: stored), let login = PinchflatClient.split(url).login else { return }
        let read = KeychainStore.read(forKey: KeychainKey.gpodderPassword)
        guard read != .unreadable else {
            Logger.gpodder.notice("GPODDER the login stays in the address: the keychain does not read")
            return
        }
        let stands = read.secret != nil && !AppStorageKeys.gpodderUsernameValue.isEmpty
        if !stands, !login.password.isEmpty {
            guard AppStorageKeys.setGpodderPassword(login.password) else {
                Logger.gpodder.error("GPODDER the login stays in the address: the keychain did not take it")
                return
            }
            if !login.user.isEmpty { AppStorageKeys.gpodderUsernameValue = login.user }
        }
        AppStorageKeys.gpodderServerURLValue = KnownServers.withoutSignIn(stored)
        Logger.gpodder.notice("GPODDER a login taken out of the stored address")
    }

    /// What a disconnect and a change of account both leave behind: a round
    /// under way writes nothing more, the last report goes, and so does the
    /// cookie the server set for the account.
    private static func leaveAccount(at address: String) {
        signInTurn += 1
        shared.forgetReport()
        if let server = baseURL(from: address) { GPodderClient.forgetCookies(of: server) }
    }

    /// An ask that was under way when its account was left may have set the
    /// server's cookie again behind `leaveAccount`, so each one drops it at
    /// its own end. Another account at the same server signs in by itself
    /// and loses nothing.
    private static func forgetLateCookies(of config: GPodderConfig, begunIn turn: Int) {
        guard turn != accountTurn else { return }
        GPodderClient.forgetCookies(of: config.baseURL)
    }

    /// The two markers of the listening history (where the pull asks from,
    /// up to when this device pushed) and the actions parked between
    /// rounds. They belong to one account's history on one server: signing
    /// out, another account and going on with this account after the
    /// device's own account changed start them again from zero.
    /// Parked actions that did not read and were set aside go too.
    static let historyPointerKeys = [AppStorageKeys.gpodderEpisodeSince, AppStorageKeys.gpodderLastEpisodePush,
                                     AppStorageKeys.gpodderSentServerStands,
                                     AppStorageKeys.gpodderParkedActions,
                                     CorruptStore.asideKey(AppStorageKeys.gpodderParkedActions)]

    /// Signs this device out of gpodder: address, name, password and the
    /// state of the rounds go; nothing changes on the gpodder server. gpodder
    /// then follows the account that holds the subscriptions, so a new
    /// sign-in starts as a first one. An access this app fetched itself is
    /// given back by the page afterwards (`NextcloudSignIn.signedOut`). Answers
    /// false when the keychain keeps the password: then nothing is changed,
    /// or it would go to the next server that is signed in to.
    @discardableResult
    func disconnect(shelf: RestingShelf? = MaerDatabase.restingShelf) -> Bool {
        guard AppStorageKeys.setGpodderPassword("") else {
            Logger.gpodder.error("GPODDER not disconnected: the keychain keeps the password")
            return false
        }
        NextcloudAccess.forget()
        // Disconnecting forgets the consent to send to a plain public address,
        // but for a private feed that has its login there.
        ServerLeaving.forgetConsent(AppStorageKeys.gpodderServerURLValue)
        Self.leaveAccount(at: AppStorageKeys.gpodderServerURLValue)
        forgetReport()
        for key in [AppStorageKeys.gpodderServerURL, AppStorageKeys.gpodderUsername,
                    AppStorageKeys.gpodderLastSyncedFeeds, AppStorageKeys.gpodderPendingRemoveLocal,
                    AppStorageKeys.gpodderPendingRemoveServer, AppStorageKeys.gpodderLeftOnServer,
                    AppStorageKeys.gpodderDeviceRegisteredFor, AppStorageKeys.gpodderNextcloudAddress,
                    AppStorageKeys.gpodderRefusedSignIn] + Self.historyPointerKeys {
            AppStorageKeys.remove(key)
        }
        GPodderAddresses.forget()
        do {
            try shelf?.adopt(Self.shelfFamily, holderOf: PodcastSubscriptions.shelfFamily)
        } catch {
            Logger.gpodder.error("GPODDER disconnect: holder not written reason=\(String(describing: error), privacy: .public)")
        }
        Logger.gpodder.notice("GPODDER disconnected on this device, the server unchanged")
        return true
    }

    /// Reconcile subscriptions (and history – part 2). Idempotent, never two at once.
    /// `byPerson`: from the page of the account, where a sign-in a Nextcloud
    /// refused is tried again.
    @discardableResult
    func reconcile(byPerson: Bool = false) async -> Report {
        var report = Report()
        if AppStorageKeys.gpodderEnabledValue { Self.takeUpHandOver() }
        guard AppStorageKeys.gpodderEnabledValue, let config else { return report }
        guard Self.followsTheSubscriptions(on: MaerDatabase.restingShelf) else { return report }
        guard roundGate.begin() else {
            Logger.gpodder.notice("gpodder occasion during a round: one more round after it")
            return report
        }
        let signpost = PerfSignpost.syncRound(.gpodder, .server)
        defer { signpost.end() }
        defer {
            // Read in the same step as the gate opens (the main actor runs
            // this without a pause), so no occasion falls between the two.
            if roundGate.end() {
                Task { _ = await self.reconcile() }
            }
        }
        let syncStarted = Date()
        let turn = Self.accountTurn, round = AccountRound(.gpodder)
        defer { Self.forgetLateCookies(of: config, begunIn: turn) }

        let client = GPodderClient(config: config, byPerson: byPerson)
        do {
            try await client.login()
            try round.check()
            // A Nextcloud knows no devices.
            if !client.isNextcloud { await Self.ensureDeviceRegistered(client, config: config, round: round) }
            do {
                report = try await syncSubscriptions(client, round: round)
            } catch where !client.isNextcloud && Self.mayBeUnknownDevice(error) {
                // A device-scoped endpoint rejecting the id (strict server,
                // registration lost): register once and retry. Never report
                // the sync as broken for a recoverable device state.
                try round.check()
                Logger.gpodder.notice("gpodder sync retry after device (re)registration")
                AppStorageKeys.remove(AppStorageKeys.gpodderDeviceRegisteredFor)
                await Self.ensureDeviceRegistered(client, config: config, round: round)
                report = try await syncSubscriptions(client, round: round)
            }
            let hist = try await syncEpisodeActions(client, round: round)
            // Its last waits ask only where something is sent.
            try round.check()
            report.historyPulled = hist.pulled
            report.historyPushed = hist.pushed
        } catch {
            // The report of an account that was left is nobody's.
            guard round.holds else {
                Logger.gpodder.notice("GPODDER round ended: the account it ran for was left")
                return Report()
            }
            report.error = ErrorSentence.of(error)
        }
        persist(report)   // survive an app restart + keep a guard warning sticky
        // A run that CHANGED something, failed or tripped a guard lands
        // as a ring entry (a guard becomes a PERMANENT marked entry); a clean
        // no-op run only bumps the "last checked" stamp, so the ring stays
        // meaningful.
        // A removal (even a single "plausible" one) MUST create a visible entry.
        // That was the silent data-loss gap. Removals count as "changed".
        let changed = report.addedLocally > 0 || report.pushedToServer > 0
            || report.historyPulled > 0 || report.historyPushed > 0
            || report.removedLocally > 0 || report.removedFromServer > 0
        SyncHistoryStore.shared.record(SyncHistory.entry(
            service: .gpodder, direction: .both,
            counters: [.init(key: .subscriptionsDown, value: report.addedLocally),
                       .init(key: .subscriptionsUp, value: report.pushedToServer),
                       .init(key: .subscriptionsRemovedLocally, value: report.removedLocally),
                       .init(key: .subscriptionsRemovedFromServer, value: report.removedFromServer),
                       .init(key: .positionsDown, value: report.historyPulled),
                       .init(key: .positionsUp, value: report.historyPushed)],
            duration: Date().timeIntervalSince(syncStarted),
            error: report.error, guardNote: report.warning,
            removedFeeds: report.removedFeeds,
            deviceId: SyncHistoryStore.entryDeviceId, startedAt: syncStarted),
            moved: changed || report.error != nil || report.warning != nil)
        return report
    }

    /// Whether a failed round may mean that the server does not know this
    /// device: it answered and refused the request as such. No answer, a
    /// refused sign-in, a pause it asks for and its own failure say nothing
    /// about the device, and registering again would not help.
    nonisolated static func mayBeUnknownDevice(_ error: Error) -> Bool {
        guard case GPodderError.status(let code) = error else { return false }
        return (400..<500).contains(code) && StatusMeaning.from(status: code) != .throttled
    }

    /// Once per app session automatically, if enabled & configured.
    func autoReconcileIfNeeded() async {
        guard !Self.didAutoReconcile, AppStorageKeys.gpodderEnabledValue, config != nil else { return }
        Self.didAutoReconcile = true
        await reconcile()
    }

    // MARK: - Subscription sync (union merge, non-destructive)

    /// 3-way merge server ↔ local ↔ last-synced state: add new feeds on both
    /// sides AND propagate unsubscribes. The last-synced state (normalised URLs)
    /// distinguishes "newly subscribed" from "unsubscribed". First run (empty
    /// prior state) = non-destructive union. `round`: the accounts the round
    /// runs for (`AccountRound`), the one of now without it; once it is left,
    /// the round throws and writes nothing more.
    func syncSubscriptions(_ client: any GPodderSubscriptionTransport, round: AccountRound? = nil) async throws -> Report {
        let round = round ?? AccountRound(.gpodder)
        var report = Report()
        let subs = PodcastSubscriptions.shared

        let serverURLs = try await client.subscriptions()
        try round.check()
        Self.settleEarlierState()
        let premiumOptIn = AppStorageKeys.gpodderSyncsPremiumFeedsEnabled
        let serverSpellings = Dictionary(grouping: serverURLs, by: GPodderVisibleSubscriptions.form)
        let serverByNorm = serverSpellings.compactMapValues(\.first)
        // The ONE source of "which local subscriptions does gpodder see"
        // (see GPodderVisibleSubscriptions): this comparison set used to
        // carry only HALF the rule. The mirror exclusion its own comment
        // promised was missing, so every capsule-carrying device pushed the
        // mirror URLs and mesh-less devices inherited them as dead feeds.
        let visible = GPodderVisibleSubscriptions.current()
        let localByNorm = visible.byNorm
        // The SERVER side goes through the SAME visibility source.
        // A feed that stays home is invisible in both directions
        // (neither adopted nor cleaned up), otherwise the asymmetry becomes
        // a tug-of-war between two devices.
        let visibleServerByNorm = GPodderVisibleSubscriptions.visibleServerURLs(
            serverByNorm, premiumOptIn: premiumOptIn,
            leftOnServer: GPodderVisibleSubscriptions.currentLeftOnServer(local: Set(localByNorm.keys)),
            local: visible)
        // A feed held here under its other address now is no common state
        // any more. Written at once: a round that may not write the state
        // would leave it to one that no longer knows why.
        let kept = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) ?? [])
        let stored = kept.filter { !GPodderVisibleSubscriptions.isHeldInOtherForm($0, local: visible) }
        if stored != kept { AppStorageKeys.set(Array(stored), for: AppStorageKeys.gpodderLastSyncedFeeds) }
        let (prev, unseenPrev) = GPodderVisibleSubscriptions.syncedState(
            stored,
            server: Set(serverByNorm.keys), visibleServer: Set(visibleServerByNorm.keys), local: visible)
        // What was left while gpodder was off: a feed that stays is new again
        // on the server, one that waits is out of this round on both sides.
        let late = try await lateUnsubscribes(client, listed: Set(visibleServerByNorm.keys), local: Set(localByNorm.keys),
                                              isFirstRound: prev.isEmpty, round: round)
        try round.check()
        if !late.stay.isEmpty {
            // The state first: a removal over while the state still names its
            // feed would read as one more removal in the next round.
            AppStorageKeys.set(Array(stored.subtracting(late.stay)), for: AppStorageKeys.gpodderLastSyncedFeeds)
            PodcastSubscriptions.consumeUserRemovedFeeds(late.stay)
        }
        let decided = late.stay.union(late.wait)
        let unseenNow = unseenPrev.union(prev.intersection(late.wait))
        // 2–3-feed removals awaiting their second confirmation (from last run).
        let prevPendingLocal = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderPendingRemoveLocal) ?? [])
        let prevPendingServer = Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderPendingRemoveServer) ?? [])

        let local = Set(localByNorm.keys)
        let server = Set(visibleServerByNorm.keys).subtracting(late.wait)

        // Pure 3-way merge WITH mass-delete guard. An implausible server
        // answer must not wipe the local subscription list. 2–3-feed removals
        // additionally need a second consecutive confirmation before applying.
        let userRemoved = PodcastSubscriptions.userRemovedFeeds().subtracting(decided)
        let merge = GPodderSubscriptionMerge.compute(
            local: local, server: server, prev: prev.subtracting(decided),
            pendingRemoveLocally: prevPendingLocal, pendingRemoveFromServer: prevPendingServer,
            userRemovedLocally: userRemoved,
            hiddenLocally: visible.hiddenNorms,
            serverListIsEmpty: serverURLs.isEmpty)
        if merge.recoveredFromServer {
            Logger.gpodder.error("gpodder RECOVERY: local store empty, prev=\(prev.count) server=\(server.count) — adopting the server wholesale (pull only)")
        }
        for norm in merge.pendingRemoveLocally.union(merge.pendingRemoveFromServer) {
            Logger.gpodder.warning("gpodder removal PENDING (awaiting 2nd sync): url=\(LogAddress.of(norm), privacy: .public) side=\(merge.pendingRemoveLocally.contains(norm) ? "local" : "server", privacy: .public)")
        }
        if let warning = merge.warning {
            report.warning = warning
            Logger.gpodder.warning("subscription sync guard: \(warning, privacy: .public)")
        }

        // Log-First (possible data loss): record EVERY removal. Applied or
        // guard-blocked. With its normalised url, side and prior-state
        // membership, so a suspected subscription loss can be reconstructed.
        // The guard threshold is deliberately UNCHANGED here.
        for norm in merge.blockedRemoveLocally.union(merge.blockedRemoveFromServer) {
            Logger.gpodder.warning("gpodder removal BLOCKED (guard): url=\(LogAddress.of(norm), privacy: .public) side=\(merge.blockedRemoveLocally.contains(norm) ? "local" : "server", privacy: .public) inPrev=\(prev.contains(norm))")
        }

        // Server side: add + remove in one request. What the server does not
        // show afterwards counts as not sent: in the state, a feed it lost
        // would read as one removed there, and be removed here too.
        let leaving = Self.leaving(merge.removeFromServer, in: serverSpellings, known: visibleServerByNorm,
                                   places: GPodderAddresses.known(merge.removeFromServer, left: PodcastSubscriptions.userRemovedPlaces()))
        if !leaving.unclear.isEmpty {
            Logger.gpodder.notice("GPODDER removals=\(leaving.unclear.count) not sent: what the server holds under the compared address may be another podcast than the one that was left")
        }
        var added = merge.addToServer, dropped = merge.removeFromServer.subtracting(leaving.unclear)
        if !added.isEmpty || !dropped.isEmpty {
            let add = merge.addToServer.compactMap { localByNorm[$0] }
            let remove = leaving.addresses.sorted { $0.key < $1.key }.flatMap(\.value)
            try await client.uploadSubscriptions(add: add, remove: remove)
            let notKept = try await client.notKept(add: add, remove: remove)
            try round.check()
            added.subtract(notKept.add)
            dropped.subtract(notKept.remove)
            if !notKept.add.isEmpty || !notKept.remove.isEmpty {
                Logger.gpodder.error("GPODDER the server did not keep added=\(notKept.add.count) removed=\(notKept.remove.count), the next round sends them again")
            }
            report.pushedToServer = added.count
            for norm in dropped {
                let raw = leaving.addresses[norm]?.first ?? norm
                report.removedFromServer += 1
                report.removedFeeds.append(PodcastIdentity.shownFeedAddress(raw))
                Logger.gpodder.warning("gpodder removal APPLIED (server): url=\(LogAddress.of(raw), privacy: .public) inPrev=\(prev.contains(norm))")
            }
        }
        // What is unclear is settled as well: it leaves the state below, so
        // the next round follows it here again.
        PodcastSubscriptions.consumeUserRemovedFeeds(dropped.union(leaving.unclear).union(
            GPodderSubscriptionMerge.spentUnsubscribes(userRemoved, local: local, server: server, prev: prev, unseenPrev: unseenNow,
                                                       serverIsTrusted: merge.warning == nil)))
        // The held (not yet confirmed) removals for the next run, written
        // only after the upload went: a round whose upload failed is no
        // run, and its retry must read the removals of the run before as
        // pending, not its own, or a removal held once applies at once.
        AppStorageKeys.set(Array(merge.pendingRemoveLocally), for: AppStorageKeys.gpodderPendingRemoveLocal)
        AppStorageKeys.set(Array(merge.pendingRemoveFromServer), for: AppStorageKeys.gpodderPendingRemoveServer)
        // Local side: subscribe to new feeds, remove unsubscribed ones. Both
        // are NOTED to the account's family: what gpodder holds is what the
        // person decided on some client, and the family and the server say
        // the same thing (a device without a server follows the family, a
        // device with one applies the family and hands it to the server).
        // Left unnoted, a server drop came back through the family: the
        // statement of the subscription outlived the drop and was adopted
        // again on the next reconcile, then pushed to the server once more.
        var addedLocallyNorms = Set<String>()
        // In the order of the server's list: where it holds the open and the
        // private address of one feed, the first one is followed here.
        var asked = Set<String>()
        for norm in serverURLs.map(GPodderVisibleSubscriptions.form) where merge.addLocally.contains(norm) && asked.insert(norm).inserted {
            if let raw = visibleServerByNorm[norm], !Self.isHere(raw, in: subs),
               await subs.subscribeUnlessOnServer(urlString: raw, notesCloud: true, isSingleUserAct: false) == .subscribed {
                report.addedLocally += 1
                addedLocallyNorms.insert(norm)
            }
            try round.check()
        }
        for norm in merge.removeLocally {
            if GPodderAddresses.isApart(norm) {
                // Out of the common state, the one held here goes there next.
                Logger.gpodder.notice("gpodder removal NOT APPLIED (local): the server held another podcast under url=\(LogAddress.of(norm), privacy: .public)")
                continue
            }
            if let show = subs.shows.first(where: { GPodderVisibleSubscriptions.form($0.feedURL) == norm }) {
                report.removedLocally += 1
                report.removedFeeds.append(Self.removedLine(title: show.title, feedURL: show.feedURL))
                // The show's own title only: `title` falls back to the feed's
                // address, which may carry the access of a private feed.
                Logger.gpodder.warning("gpodder removal APPLIED (local): title=\(OutwardShowTitle.withoutAddress(show.title), privacy: .public) url=\(LogAddress.of(show.feedURL), privacy: .public) inPrev=\(prev.contains(norm))")
                // A server drop travels as the person's unsubscribe made on
                // another client; the feed's stands stay.
                subs.unsubscribe(id: show.id, notesCloud: true)
            }
        }
        // The server dropped these itself: nothing of them is left to send,
        // and kept, the unsubscribe would take the feed from the server once
        // the person subscribes it there again.
        PodcastSubscriptions.consumeUserRemovedFeeds(merge.removeLocally)

        // Converged state = present in both + additions on either side. Only
        // SUCCESSFULLY locally subscribed feeds count → failed ones are retried
        // on the next run. When the guard fired, the prior state stays UNTOUCHED
        // (updating it would re-push the survivors as "newly subscribed" and
        // hide the incident).
        if merge.mayUpdatePrevState {
            let converged = local.intersection(server).union(added).union(merge.removeFromServer.subtracting(dropped).subtracting(leaving.unclear))
                .union(addedLocallyNorms).union(unseenNow)
            AppStorageKeys.set(Array(converged), for: AppStorageKeys.gpodderLastSyncedFeeds)
        }
        GPodderAddresses.note(here: subs.shows.map(\.feedURL), server: serverSpellings,
                              state: Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) ?? []))
        return report
    }

    /// What becomes of the feeds left while gpodder was off
    /// (`GPodderLateUnsubscribe`), of those the server still lists: the ones
    /// that stay there, and the ones that wait for an answer. Every other one
    /// goes out with this round. Asked after the list, so nothing followed
    /// between the two is missed. A first round asks nothing: it takes what
    /// the server holds.
    private func lateUnsubscribes(_ client: any GPodderSubscriptionTransport, listed: Set<String>, local: Set<String>,
                                  isFirstRound: Bool, round: AccountRound) async throws -> (stay: Set<String>, wait: Set<String>) {
        let defaults = AppStorageKeys.store
        let late = GPodderUnsubscribe.waiting(in: defaults).filter {
            $0.leftOffMs != nil && $0.goesOut(in: defaults) && listed.contains($0.feed) && !local.contains($0.feed)
        }
        guard !late.isEmpty, !isFirstRound else { return ([], []) }
        guard client.answersForEveryDevice else {
            Logger.gpodder.notice("GPODDER late unsubscribes=\(late.count) stay on the server: it does not tell who follows them elsewhere")
            return (Set(late.map(\.feed)), [])
        }
        var stay: Set<String> = [], wait: Set<String> = []
        do {
            let clock = try await client.subscriptionChanges(since: WholeNumber.of(Date().timeIntervalSince1970) ?? 0)
            let receivedMs = Date().timeIntervalSince1970 * 1000
            try round.check()
            for entry in late {
                guard let since = GPodderLateUnsubscribe.since(leftMs: entry.leftOffMs ?? 0, serverSeconds: clock.timestamp,
                                                               receivedMs: receivedMs) else {
                    stay.insert(entry.feed)
                    continue
                }
                let changes = try await client.subscriptionChanges(since: since)
                try round.check()
                let names = { (list: [String]) in
                    list.contains { GPodderVisibleSubscriptions.form($0) == entry.feed }
                }
                switch GPodderLateUnsubscribe.step(added: names(changes.add), removed: names(changes.remove)) {
                case .goesOut: break
                case .stays: stay.insert(entry.feed)
                case .waits: wait.insert(entry.feed)
                }
            }
        } catch {
            try round.check()
            if error.isCancellation { throw error }
            Logger.gpodder.notice("GPODDER late unsubscribes wait, the server did not say what changed: \(FailureReason.of(error), privacy: .public)")
            return ([], Set(late.map(\.feed)))
        }
        Logger.gpodder.notice("GPODDER late unsubscribes=\(late.count) stay=\(stay.count) wait=\(wait.count)")
        return (stay, wait)
    }

    // MARK: - Real-time push (single episode on play/pause)

    /// Per-episode throttle for the real-time push: the rule's, so a failed
    /// push can take its mark back instead of eating the next one's window.
    private var realtimeThrottle = GPodderPushRules.Throttle()

    /// Knows which episode of a feed Audiobookshelf holds as well.
    private var bridge: ABSPodcastProvider { ABSPodcastProvider.shared }

    /// The moments of the stands heard through Audiobookshelf that went out.
    private static var sentServerStands: [String: Double] {
        AppStorageKeys.dictionary(AppStorageKeys.gpodderSentServerStands)?.compactMapValues { $0 as? Double } ?? [:]
    }

    private static func noteSentServerStands(_ sent: [String: Double]) {
        guard !sent.isEmpty else { return }
        CorruptStore.setAsideUnlessTable(of: Double.self, defaultsKey: AppStorageKeys.gpodderSentServerStands,
                                         defaults: AppStorageKeys.store, label: "GPODDER sent stands")
        AppStorageKeys.set(sentServerStands.merging(sent, uniquingKeysWith: max), for: AppStorageKeys.gpodderSentServerStands)
    }

    /// Called by the player whenever a podcast episode writes progress
    /// (periodically + on pause/stop/seek). Pushes a single play action to the
    /// server. Best effort, does not block playback. `abspod:` episodes are
    /// mapped to their `rss:` counterpart via the feed `guid` bridge (only
    /// possible when the same feed is also subscribed as RSS/gpodder).
    /// `epoch`: the count of account changes the playback began under, as for
    /// the pot (`PodcastCloudSync.sendState`): heard under the account before,
    /// it says nothing to the gpodder of the next one.
    func notePlayback(itemId: String, position: Double, duration: Double, epoch: Int? = nil) {
        guard AppStorageKeys.gpodderEnabledValue, config != nil else { return }
        // The same rest as the round: a playback under another account than
        // the one gpodder ran for pushes nothing to its server. Quiet, the
        // player asks on every tick.
        guard Self.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true) else { return }
        if let epoch, epoch != ListeningStore.ownerEpoch() { return }
        // A tick is no reason to try a refused sign-in again.
        if let config, GPodderClient.isRefused(config) { return }
        let rssId: String?
        if ItemNamespace.isRSS(itemId) {
            rssId = itemId
        } else if ItemNamespace.isABSPodcast(itemId) {
            rssId = bridge.equivalentIds(itemId).first(where: ItemNamespace.isRSS)
        } else {
            rssId = nil
        }
        guard let rssId else { return }
        // Coalesce: skip if the same episode was just pushed at a near-identical
        // position (rapid ticks/seeks). The periodic reconcile still catches any
        // dropped update via the last-push cursor, so nothing is lost.
        let nowMs = Date().timeIntervalSince1970 * 1000
        // A position the device cannot count is pushed by nobody.
        guard let posInt = WholeNumber.of(position) else {
            Logger.library.notice("GPODDER realtime push skipped: the position is no whole number")
            return
        }
        guard realtimeThrottle.shouldPush(rssId, position: posInt, nowMs: nowMs) else { return }
        realtimeThrottle.noteAttempt(rssId, position: posInt, nowMs: nowMs)
        let round = AccountRound(.gpodder)
        Task { await pushSingle(rssItemId: rssId, heardAs: itemId, position: position, duration: duration, attemptedAtMs: nowMs, round: round) }
    }

    private func pushSingle(rssItemId: String, heardAs itemId: String, position: Double, duration: Double,
                            attemptedAtMs: Double, round: AccountRound) async {
        guard round.holds else {
            Logger.library.notice("GPODDER action not sent: the account it was heard under was left")
            return
        }
        guard let config,
              let found = PodcastSubscriptions.shared.episode(guid: rssItemId) else { return }
        guard GPodderVisibleSubscriptions.mayCarryActions(feedURL: found.show.feedURL,
                                                          premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled) else {
            Logger.library.notice("GPODDER action not sent: the feed stays home")
            return
        }
        guard !GPodderVisibleSubscriptions.holdsBack(found.episode.audioURL,
                                                     premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled) else {
            Logger.library.notice("GPODDER action not sent: the audio address stays home")
            return
        }
        let total = GPodderPushRules.length(at: position, own: duration, feed: found.episode.duration)
        // The action carries the EVENT's timestamp (the stored
        // entry's), not the push moment. The batch push further down has
        // always done it this way; this single push was the exception. And a
        // push-time stamp is how old knowledge travels dressed as new: any
        // re-push of an old position would outvote a younger finished mark on
        // every other device. During real playback the entry was written
        // moments ago, so nothing changes there. The entry is the one of the
        // id that plays: beside an episode of Audiobookshelf the feed's own
        // can be from long before.
        let entryTs = ProgressMark.timestamp(ListeningStore.backup(itemId))
            ?? Date().timeIntervalSince1970 * 1000
        guard let wholePosition = WholeNumber.of(position) else {
            Logger.library.notice("GPODDER single push skipped: the position is no whole number")
            return
        }
        let action: [String: Any] = [
            "podcast": found.show.feedURL,
            "episode": found.episode.audioURL,
            "device": config.deviceId,
            "action": "play",
            "timestamp": Self.isoTimestamp(entryTs),
            "started": 0,
            "position": wholePosition,
            // A length the device cannot count is sent as unknown.
            "total": WholeNumber.of(total) ?? 0
        ]
        let turn = Self.accountTurn
        defer { Self.forgetLateCookies(of: config, begunIn: turn) }
        do {
            try await GPodderClient(config: config).uploadStand(action, heardAtMs: entryTs) {
                round.holds && realtimeThrottle.isNewest(rssItemId, atMs: attemptedAtMs)
            }
            if ItemNamespace.isABSPodcast(itemId), round.holds { Self.noteSentServerStands([itemId: entryTs]) }
        } catch {
            // Not silent: the position is not lost (the batch push carries
            // it after the cursor), but a failure that leaves no line is how
            // a dead server goes unnoticed for weeks. And the attempt's mark
            // is taken back, so the next tick is not held for a push that
            // never landed.
            // Its kind only: a refused certificate arrives as the system's
            // own error, and that one names the address.
            Logger.library.notice("GPODDER realtime push failed reason=\(FailureReason.of(error), privacy: .public); the batch carries it")
            realtimeThrottle.noteFailure(rssItemId, position: wholePosition, nowMs: attemptedAtMs)
        }
    }

    // MARK: - History sync (episode actions ↔ localPosition)

    /// Adopt server play actions into `localPosition` (newer timestamp wins) and
    /// conversely upload positions changed since the last push as play actions.
    /// Matching runs via the (normalised) enclosure URL.
    /// `round` as in `syncSubscriptions`.
    private func syncEpisodeActions(_ client: GPodderClient, round: AccountRound) async throws -> (pulled: Int, pushed: Int) {
        try round.check()
        let subs = PodcastSubscriptions.shared

        // Enclosure URL → (rss id, feed URL, duration) across all subscribed episodes.
        var byEnclosure: [String: (id: String, feed: String, duration: Double)] = [:]
        for (show, ep) in subs.allEpisodes() {
            byEnclosure[PodcastSubscriptions.normalizeEnclosure(ep.audioURL)] =
                (ep.guid, show.feedURL, ep.duration)
        }

        // --- Pull: server → local ---
        // The stands this round writes for, just asked (`round.check`), for
        // the merge off the main actor: a change of account while the
        // actions load or merge leaves this round writing nothing into the
        // new account's stock.
        let epoch = ListeningStore.ownerEpoch()
        let since = AppStorageKeys.int(AppStorageKeys.gpodderEpisodeSince) ?? 0
        let (fetched, newSince) = try await client.episodeActions(since: since)
        try round.check()
        // The actions parked by earlier rounds come again with the fetched
        let followed = Set(subs.shows.map { PodcastIdentity.feedKey($0.feedURL) })
        // ones: an episode unknown then may be known now. A Nextcloud brings
        // everything each time, so nothing of it is parked.
        let bringsAll = client.isNextcloud
        let split = GPodderParking.split(
            (bringsAll ? [] : GPodderParking.load()) + fetched,
            isKnownEpisode: { byEnclosure[PodcastSubscriptions.normalizeEnclosure($0)] != nil },
            isFollowedFeed: { followed.contains(PodcastIdentity.feedKey($0)) })
        let actions = split.matched
        // Cheap main-actor pass first: matching over the index and the
        // timestamp parse (the shared formatters live on this actor).
        // No store access here.
        let plays: [(guid: String, pos: Int, tsMs: Double, total: Double)] =
            actions.compactMap { a in
                guard a.action?.lowercased() == "play",
                      let enc = a.episode, let pos = a.position,
                      let match = byEnclosure[PodcastSubscriptions.normalizeEnclosure(enc)],
                      let tsMs = Self.parseTimestamp(a.timestamp) else { return nil }
                return (match.id, pos, tsMs, Double(a.total ?? 0))
            }
        // The store loop runs OFF the main actor. A fresh sign-in replays
        // the WHOLE action history, and per action this touches the
        // defaults store several times; on main those reads and writes,
        // plus the pending KVO delivery they queue, were exactly where the
        // watchdog found the app after ten seconds. ListeningStore and
        // ProgressMark are nonisolated by design; the stores' UI
        // notifications hop back afterwards, once.
        // A detached task keeps no store of the task that began it.
        let settings = AppStorageKeys.storeOfThisTask
        // detached because the merge is CPU work off the MainActor
        let outcome = await Task.detached(priority: .userInitiated) {
            () -> (pulledGuids: [String], before: [String: [Double]], supplemented: Int, accountChanged: Bool) in
            var pulledGuids: [String] = []
            // Each adopted guid's entry before its first adoption in this
            // round: only an episode that became played leaves Up Next.
            var before: [String: [Double]] = [:]
            var adopted: Set<String> = []
            var supplemented = 0
            for play in plays {
                if ListeningStore.ownerEpoch(in: settings()) != epoch { return (pulledGuids, before, supplemented, true) }
                // Read and write as one under the stock's lock: a position
                // the player writes meanwhile is the entry the rule decides on.
                var path: GPodderMergePath?
                var held: [Double]?
                ListeningStore.merge(play.guid, epoch: epoch, in: settings()) { localArr in
                    held = localArr
                    path = GPodderMergePath.of(local: localArr, serverTsMs: play.tsMs, serverTotal: play.total,
                                               word: RunningPlay.word(on: [Double(play.pos), play.tsMs], of: play.guid, epoch: epoch))
                    switch path {
                    case .adopt:
                        // PATH 1. ADOPTION: the server is newer, its state wins.
                        // `advancing` rather than `entry`: when the server reports
                        // no `total`, the existing reference point must NOT die.
                        // That is how a background sync replaced good three-value
                        // marks with two-value ones. In the worst case with a
                        // device's own echo, because the push stamps the moment of
                        // pushing.
                        return ProgressMark.advancing(localArr, position: Double(play.pos),
                                                      duration: play.total, nowMs: play.tsMs)
                    case .supplement(let healed):
                        // PATH 2. SUPPLEMENT: the local entry is correct, it only
                        // lacks its reference point. This is NOT an adoption, so it
                        // has nothing to do with timestamps. For the affected
                        // episodes both sides stem from the SAME event and the
                        // server is never newer. Only the duration is added;
                        // position and timestamp stay untouched, and no entry is
                        // ever created from nothing.
                        return healed
                    case nil:
                        return nil
                    }
                }
                switch path {
                case .adopt:
                    if adopted.insert(play.guid).inserted, let held { before[play.guid] = held }
                    pulledGuids.append(play.guid)
                case .supplement: supplemented += 1
                case nil: break
                }
            }
            return (pulledGuids, before, supplemented, ListeningStore.ownerEpoch(in: settings()) != epoch)
        }.value
        if outcome.accountChanged {
            Logger.rss.notice("GPODDER round stopped writing: the account changed while it ran, applied=\(outcome.pulledGuids.count + outcome.supplemented) of=\(plays.count)")
            throw SignInLeft()
        }
        try round.check()
        let pulled = outcome.pulledGuids.count
        // The marker moves on only with what it passed parked: a play of a
        // followed feed whose episode is not known yet waits for a round
        // that knows it.
        GPodderParking.save(bringsAll ? [] : split.parked)
        if !bringsAll, !split.parked.isEmpty {
            Logger.gpodder.notice("GPODDER parked \(split.parked.count) plays whose episode is not known yet")
        }
        AppStorageKeys.set(newSince, for: AppStorageKeys.gpodderEpisodeSince)
        if outcome.supplemented > 0 {
            Logger.rss.notice("GPODDER supplemented \(outcome.supplemented) entries with the duration they were written against")
        }
        if pulled > 0 {
            PodcastProgressStore.shared.reload()   // trigger UI + iCloud reconcile
            PodcastCloudSync.shared.reconcile()
            // The person's log: gpodder-applied transitions feed it,
            // gathered ONCE and chunked so the main actor breathes between
            // chunks instead of standing for the whole history.
            await PodcastListenLog.shared.noteReconciled(batched: outcome.pulledGuids, before: outcome.before) { round.holds }
        }

        // --- Push: local → server (only changed since the last push) ---
        // At a Nextcloud no cursor says what is there: each stand is held
        // against the one it holds, so an older one never goes over a newer
        // one, and what it did not keep goes out again.
        let lastPush = bringsAll ? 0 : AppStorageKeys.double(AppStorageKeys.gpodderLastEpisodePush) ?? 0
        let sentServerStands = bringsAll ? [:] : Self.sentServerStands
        let held = bringsAll ? GPodderClient.moments(of: fetched) : [:]
        // The moment the batch is GATHERED is where the cursor goes after
        // the push, not the moment of writing it: a position written while
        // the batch was on its way used to fall between the two and was
        // never after the cursor again.
        let gatheredAt = Date().timeIntervalSince1970
        // Same split as the pull: the store reads over EVERY episode leave
        // the main actor (a big library pays one defaults read per episode
        // here), the candidates come back as values, and the payload
        // assembly with the actor-bound formatter stays on main; the few
        // survivors of the threshold cost microseconds to format.
        // No action of a feed that stays home (`mayCarryActions`), asked once
        // per show: the answer reads the keychain.
        let premiumOptIn = AppStorageKeys.gpodderSyncsPremiumFeedsEnabled
        let whyHome = GPodderVisibleSubscriptions.homeQuestion()
        let bridge = self.bridge
        let candidates: [(feed: String, audioURL: String, guid: String, serverId: String?, duration: Double)] =
            subs.shows
                .filter { show in
                    GPodderVisibleSubscriptions.mayCarryActions(feedURL: show.feedURL, premiumOptIn: premiumOptIn, reason: whyHome)
                }
                .flatMap { show in
                    show.episodes.map { (feed: show.feedURL, audioURL: $0.audioURL, guid: $0.guid,
                                         serverId: bridge.bridgedABSId(forRSS: $0.guid), duration: $0.duration) }
                }
        // detached because the match is CPU work off the MainActor
        let changed = await Task.detached(priority: .userInitiated) {
            () -> [(feed: String, audioURL: String, pos: Double, tsMs: Double, duration: Double, serverId: String?)] in
            return candidates.compactMap { c in
                guard let (arr, isTheServers) = GPodderPushRules.due(
                          feed: ListeningStore.backup(c.guid, in: settings()),
                          server: c.serverId.flatMap { ListeningStore.backup($0, in: settings()) },
                          feedCursor: lastPush, sentMs: c.serverId.flatMap { sentServerStands[$0] }),
                      GPodderPushRules.goesOver(arr[1], held: held[PodcastSubscriptions.normalizeEnclosure(c.audioURL)]),
                      !GPodderVisibleSubscriptions.holdsBack(c.audioURL, premiumOptIn: premiumOptIn) else { return nil }
                return (c.feed, c.audioURL, arr[0], arr[1],
                        GPodderPushRules.length(at: arr[0], own: ProgressMark.markedDuration(arr) ?? 0, feed: c.duration), isTheServers ? c.serverId : nil)
            }
        }.value
        var out: [[String: Any]] = []
        for entry in changed {
            // A stored position the device cannot count goes to nobody.
            guard let position = WholeNumber.of(entry.pos) else { continue }
            out.append([
                "podcast": entry.feed,
                "episode": entry.audioURL,
                "device": config?.deviceId ?? "",
                "action": "play",
                "timestamp": Self.isoTimestamp(entry.tsMs),
                "started": 0,
                "position": position,
                "total": GPodderPushRules.total(entry.duration)
            ])
        }
        if !out.isEmpty {
            // Another account may hold the device since the pull.
            try round.check()
            _ = try await client.uploadEpisodeActions(out)
            try round.check()
            if bringsAll {
                let kept = GPodderClient.moments(of: try await client.episodeActions(since: 0).actions)
                try round.check()
                let sent = changed.count { !GPodderPushRules.goesOver($0.tsMs, held: kept[PodcastSubscriptions.normalizeEnclosure($0.audioURL)]) }
                if sent < changed.count {
                    Logger.gpodder.error("GPODDER the server did not keep stands=\(changed.count - sent) of=\(changed.count), the next round sends them again")
                }
                return (pulled, sent)
            }
            AppStorageKeys.set(GPodderPushRules.cursorAfterPush(gatheredAtSeconds: gatheredAt),
                               for: AppStorageKeys.gpodderLastEpisodePush)
            Self.noteSentServerStands(Dictionary(changed.compactMap { entry in entry.serverId.map { ($0, entry.tsMs) } },
                                                 uniquingKeysWith: max))
        }
        return (pulled, out.count)
    }

    // MARK: - Timestamps (gpodder uses ISO 8601 without time zone, UTC)

    private static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso8601 = ISO8601DateFormatter()

    /// "2009-12-12T09:00:00" → ms since 1970 (UTC). Returns nil when the timestamp
    /// is missing or unparseable. The caller then SKIPS the action rather than
    /// assuming "now", which would wrongly beat a newer local position and clobber
    /// real progress. Also tolerates fractional seconds and explicit zone offsets.
    static func parseTimestamp(_ s: String?) -> Double? {
        guard let s, !s.isEmpty else { return nil }
        let hasZone = s.hasSuffix("Z")
            || s.range(of: #"[+-]\d\d:?\d\d$"#, options: .regularExpression) != nil
        let normalized = hasZone ? s : s + "Z"
        if let d = isoFractional.date(from: normalized) { return d.timeIntervalSince1970 * 1000 }
        if let d = iso8601.date(from: normalized) { return d.timeIntervalSince1970 * 1000 }
        // Legacy fixed formatter (no zone designator).
        let clean = s.hasSuffix("Z") ? String(s.dropLast()) : s
        if let d = iso.date(from: clean) { return d.timeIntervalSince1970 * 1000 }
        return nil
    }

    private static func isoTimestamp(_ ms: Double) -> String {
        iso.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
}

extension GPodderSync.StoredReport {
    private static let key = "gpodderLastReport"

    static func forget() { AppStorageKeys.remove(key) }

    static func load() -> GPodderSync.StoredReport? {
        guard let data = AppStorageKeys.data(key) else { return nil }
        do {
            return try JSONDecoder().decode(GPodderSync.StoredReport.self, from: data)
        } catch {
            Logger.gpodder.error("GPODDER stored report does not read: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    func save() {
        do {
            AppStorageKeys.set(try JSONEncoder().encode(self), for: Self.key)
        } catch {
            Logger.gpodder.error("GPODDER report not stored: \(FailureReason.of(error), privacy: .public)")
        }
    }
}

/// What a pulled play action does to the local entry: the server is newer
/// and wins (adopt), or the local entry is right and only lacks the
/// duration it was written against (supplement), or nothing. Decided from
/// the entry as it stands, inside `ListeningStore.merge`.
nonisolated enum GPodderMergePath: Equatable, Sendable {
    case adopt
    case supplement([Double])

    /// `word` is that of the title that plays (`RunningPlay`).
    static func of(local: [Double]?, serverTsMs: Double, serverTotal: Double, word: RunningPlay.Word = .usual) -> GPodderMergePath? {
        let localTs = (local?.count ?? 0) >= 2 ? local![1] : -1
        if word == .takes ? serverTsMs != localTs : serverTsMs > localTs && word != .leaves { return .adopt }
        if let local, let healed = ProgressMark.supplementing(local, duration: serverTotal) { return .supplement(healed) }
        return nil
    }
}

/// Where the settings of gpodder offer to disconnect it.
nonisolated enum GPodderDisconnectPlace: Equatable, Sendable {
    /// In the section of the rest after an account switch.
    case inRest
    /// In a section of its own at the end of the page.
    case atBottom
}

/// Whether gpodder runs, and if not, why. Read at one place
/// (`GPodderSync.rest`); the round, the playback push, the conflict path and
/// the settings ask it.
nonisolated enum GPodderRest: Equatable, Sendable {
    case runs
    /// Another account holds the subscriptions than the one gpodder ran for.
    case restsAfterSwitch
    /// Whose the subscriptions are cannot be read.
    case ownerUnreadable

    /// What the person reads while gpodder rests; nil while it runs.
    var sentence: String? {
        switch self {
        case .runs:
            return nil
        case .restsAfterSwitch:
            return String(localized: "gpodder is paused: your subscriptions now belong to a different account. This device is still signed in to the same gpodder account as before.")
        case .ownerUnreadable:
            return String(localized: "gpodder is paused: it cannot be read which account the subscriptions belong to.")
        }
    }
}

/// When the line of an unreadable shelf is due: when the answer before was
/// another. Ten ticks over a shelf that stays unreadable write one line; a
/// shelf that reads again and then fails again writes the next.
nonisolated struct GPodderRestLog: Equatable, Sendable {
    private(set) var last: GPodderRest = .runs
    /// How many unreadable lines came due, for the witnesses.
    private(set) var lines = 0

    /// Remembers `state`; true when it is an unreadable shelf after another
    /// answer, the moment its line is written.
    mutating func due(_ state: GPodderRest) -> Bool {
        defer { last = state }
        guard state == .ownerUnreadable, last != .ownerUnreadable else { return false }
        lines += 1
        return true
    }
}

extension GPodderSync.Report {
    /// The counts of a run in one line, or the line of a run with nothing
    /// to do. Without the warning and the error: the persisted last run.
    var countsLine: String {
        var parts: [String] = []
        if addedLocally > 0 { parts.append(String(localized: "\(addedLocally) added from server")) }
        if pushedToServer > 0 { parts.append(String(localized: "\(pushedToServer) pushed to server")) }
        if historyPulled > 0 { parts.append(String(localized: "\(historyPulled) positions received")) }
        if historyPushed > 0 { parts.append(String(localized: "\(historyPushed) positions sent")) }
        return parts.isEmpty ? String(localized: "Already in sync.") : parts.joined(separator: " · ")
    }

    /// The line of a run: its error, else the warning of the mass-delete
    /// guard, else its counts.
    var summaryLine: String { error ?? warning ?? countsLine }
}
