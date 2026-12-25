// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Combine

/// Carries the feed credentials over the Mär sync service, sealed.
///
/// **There is deliberately no carrier seam here**, unlike the pot, the
/// claim, the statistics, the playlists and the choices. Those have three
/// transports and therefore a protocol. This class has exactly one and will
/// never have a second: the whole point of it is that these credentials stop
/// travelling through Apple, so a second carrier would be the thing being
/// removed. A protocol with one conformance would be a fence around nothing.
///
/// What it does on every round: read every device's sealed block, open the
/// ones this device's code opens, merge them with what is held here, write
/// the merged state back into the keychain, and put this device's own block
/// up if it differs. What it never does is decide anything about feeds; that
/// lives in `FeedAuthMerge` and `FeedAuthStanding`, pure.
@MainActor
final class FeedAuthSync: ObservableObject {
    static let shared = AccessFollowers.enrolled(FeedAuthSync(
        identity: { AccessFollowers.identity }, shelf: MaerDatabase.restingShelf))

    private var session: MaerSyncSession?
    private(set) var started = false
    /// Rounds that ran past the switch since the start, for the witness that
    /// the runner really runs: a runner nobody starts counts none, and a
    /// runner under a switch that is off counts none either.
    private(set) var rounds = 0
    /// The ONE switch, asked at the start AND on every round, like the six
    /// other runners ask it: read once at the start it held the runner on
    /// (off → on after the start never started it, on → off after the start
    /// kept it writing, because the session's own gate is the access).
    private let syncEnabled: () -> Bool

    /// What the page shows, recomputed on every round; published, so the
    /// page observes the runner instead of mirroring one reading of it.
    @Published private(set) var block: FeedAuthStanding.Block = .none
    /// Whether the choices hold sealed feed addresses and this device opens
    /// none of them, told by their round.
    @Published private(set) var sealedFeedsNeedPassword = false

    func noteSealedFeeds(needPassword: Bool) {
        // Only a change is published: a round of the choices runs often.
        if sealedFeedsNeedPassword != needPassword { sealedFeedsNeedPassword = needPassword }
    }

    /// Where the runner reads its keys and the credentials, and where it
    /// writes them back. The device's keychain in the app (`device`); a
    /// witness with two devices against one service hands in two of its own.
    struct Keys {
        var code: () -> String?
        var forgetCode: () -> Void
        var feed: (URL) -> Data?
        var mine: () -> [String: FeedAuthBlock.Entry]?
        var apply: (_ merged: [String: FeedAuthBlock.Entry], _ mine: [String: FeedAuthBlock.Entry]) -> Void
        /// Whether a round lists the device's keychain off the main thread
        /// (`listedOffMain`); otherwise it reads `mine` there (a witness's
        /// keychain in memory costs nothing).
        var listsOffMain = false
        /// Lays the credentials down for an account and reads them back;
        /// false when one did not land.
        var rest: (_ scope: String, _ entries: [String: FeedAuthBlock.Entry]) -> Bool = { _, _ in false }
        /// The resting credentials of an account; nil when one is missing.
        var rested: (_ scope: String, _ feedKeys: [String]) -> PodcastFeedAuth.Rested? = { _, _ in nil }
        /// The new account's credentials replace the live ones, the
        /// account before's leave; false when one did not land. A set of
        /// keys without them never hands over: its runner holds.
        var replace: (_ incoming: [String: FeedAuthBlock.Entry], _ leaving: Set<String>) -> Bool = { _, _ in false }
        /// The resting copies of an account whose credentials are live again.
        var clearRest: (_ scope: String, _ feedKeys: [String]) -> Void = { _, _ in }
        /// A server's own headers this device carries for an account
        /// (`ServerHeaders.travelling`); nil while they cannot be read.
        var headers: (_ owner: String) -> [String: ServerHeaderTravel.Entry]? = { _ in [:] }
        /// Lays down the newer headers of other devices (`ServerHeaders.arrive`).
        var arriveHeaders: (_ entries: [String: ServerHeaderTravel.Entry]) -> Void = { _ in }
        /// The sign-ins the person removed on this device, with the moment
        /// (`PodcastFeedAuth.removals`), and the ones another account brings.
        var removals: () -> [String: Double] = { [:] }
        var setRemovals: (_ removals: [String: Double]) -> Void = { _ in }
        /// What says at the runner's `center` that a sign-in changed on
        /// this device; nil says nothing.
        var changed: Notification.Name?

        static let device = Keys(
            code: { DeviceLinkCodeStore.current() },
            forgetCode: { DeviceLinkCodeStore.forget() },
            feed: { FeedKeyStore.held(for: $0) },
            mine: { PodcastFeedAuth.all() },
            apply: { PodcastFeedAuth.apply($0, mine: $1) },
            listsOffMain: true,
            rest: { PodcastFeedAuth.rest($1, for: $0) },
            rested: { PodcastFeedAuth.rested($1, of: $0) },
            replace: { PodcastFeedAuth.replaceForNewOwner(with: $0, leaving: $1) },
            clearRest: { PodcastFeedAuth.clearRest(of: $0, feedKeys: $1) },
            headers: { ServerHeaders.travelling(owner: $0) },
            arriveHeaders: { ServerHeaders.arrive($0) },
            removals: { PodcastFeedAuth.removals() },
            setRemovals: { PodcastFeedAuth.setRemovals($0) },
            changed: PodcastFeedAuth.changedNotification)
    }
    private let keys: Keys
    /// Where an arrived access is told; a witness listens at its own.
    var center: NotificationCenter = .default
    /// The envelope of the last block this runner put up, so the code is
    /// forgotten only after a block sealed with the feed key went out.
    private var lastPutUp: Int?

    /// The account signed in now (`AccessFollowers.identity`), nil when
    /// none is, and where the names and moments of another account's
    /// credentials rest. Only the app's runner has them.
    private let identity: () -> String?
    /// The family's way through the shelf (`ShelfFollower`); nil without one.
    private let follower: ShelfFollower?
    private static let shelfFamily = "feedAuth"

    init(syncEnabled: @escaping () -> Bool = { AppStorageKeys.syncAcrossDevicesEnabled },
         keys: Keys = .device,
         identity: @escaping () -> String? = { nil },
         shelf: RestingShelf? = nil) {
        self.syncEnabled = syncEnabled
        self.keys = keys
        self.identity = identity
        self.follower = shelf.map { ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "FEEDAUTH") }
    }

    /// What rests on the shelf for an account: the feed keys (hashes) with
    /// the moments, never a user, a password or an address. The credentials
    /// rest in the keychain (`Keys.rest`).
    nonisolated struct Resting: Codable, Equatable {
        var moments: [String: Double]
        /// The sign-ins removed under the account, by feed key with the
        /// moment; none in a rest laid down before they were noted.
        var removed: [String: Double]?
    }

    struct NotRested: Error {}
    /// The keychain could not be listed; the hand-over holds.
    struct NotListable: Error {}

    /// Whether the credentials on this device belong to the account signed
    /// in now, handing them over first by the shelf's one rule
    /// (`RestingShelf.handOver`): the holder's credentials rest in the
    /// keychain under its name and are read back, their names and moments
    /// rest on the shelf, and only then the account's own replace them.
    /// False while that cannot happen (the keychain not listable, one
    /// credential not laid or not read back); the round then holds, since
    /// it would seal the holder's credentials for the account.
    private func followsTheAccount(previous: String? = nil) -> Bool {
        guard let follower, let scope = identity() else { return true }
        let keys = self.keys
        // Read at the moment of use, once each: a replacement of a run
        // before may have changed what lives here.
        func live() throws -> [String: FeedAuthBlock.Entry] {
            guard let mine = keys.mine() else { throw NotListable() }
            return mine
        }
        guard let step = follower.follow(
            to: scope, previous: previous, unread: false, landing: .now,
            before: { holder in
                guard keys.rest(holder, try live()) else { throw NotRested() }
            },
            current: { Resting(moments: try live().mapValues(\.at), removed: keys.removals()) },
            replace: { rest, owner, _ in
                let moments = rest?.moments ?? [:]
                guard let back = keys.rested(owner, Array(moments.keys)) else { throw NotRested() }
                if !back.missing.isEmpty {
                    // Not there at all: those credentials are entered again;
                    // their names leave the shelf, the hand-over goes on.
                    Logger.library.notice("FEEDAUTH rest missing count=\(back.missing.count), those credentials need a new sign-in")
                    var kept = moments
                    for feedKey in back.missing { kept[feedKey] = nil }
                    try follower.shelf.lay(Resting(moments: kept, removed: rest?.removed), of: Self.shelfFamily, owner: owner)
                }
                var incoming: [String: FeedAuthBlock.Entry] = [:]
                for (feedKey, credentials) in back.credentials {
                    incoming[feedKey] = FeedAuthBlock.Entry(credentials: credentials, at: moments[feedKey] ?? 0)
                }
                guard keys.replace(incoming, Set(try live().keys)) else { throw NotRested() }
                keys.setRemovals(rest?.removed ?? [:])
            },
            settled: { [follower] owner in
                // Live again and settled: the resting copies go.
                do {
                    let names = try follower.shelf.rest(Resting.self, of: Self.shelfFamily, owner: owner)?.moments.keys
                    keys.clearRest(owner, Array(names ?? [String: Double]().keys))
                } catch {
                    Logger.library.error("FEEDAUTH resting copies kept, rest unread reason=\(String(describing: error), privacy: .public)")
                }
            }) else {
            handOverHeld = true
            return false
        }
        handOverHeld = false
        if step != .kept {
            Logger.library.notice("FEEDAUTH owner \(String(describing: step), privacy: .public)")
        }
        return true
    }

    /// The start from the housekeeping and from the switch, beside the
    /// other six runners and under their switch. The session knows whether
    /// there is an access to run on; without one the runner gets no session
    /// and does nothing (invariant 4 below). Measured before this existed:
    /// nobody started the runner, so no device ever put a block up or read
    /// one, and the page showed a code that carried nothing.
    func startIfConfigured(session: MaerSyncSession = MaerSyncCarriers.session, by caller: String) {
        guard syncEnabled() else { return }
        start(session: session.access == nil ? nil : session, by: caller)
    }

    /// Starts carrying, if there is a service to carry over. A second start
    /// nudges a round instead of doing nothing, like the six others: the
    /// switch turned on again is such a second start.
    ///
    /// Without a service this does nothing at all, which is invariant 4: with
    /// iCloud and no service everything stays exactly as it was before any of
    /// this existed.
    func start(session: MaerSyncSession?, by caller: String) {
        guard let session else { return }
        guard !started else { reconcile(by: caller); return }
        started = true
        self.session = session
        session.feedAuthFamily.onChange = { [weak self] in self?.reconcile(by: "change") }
        if let changed = keys.changed {
            localChanges = center.addObserver(forName: changed, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor [weak self] in self?.noteChanged() }
            }
        }
        // Whether this device seals with the account's key or still with its
        // code; no value, only the fact.
        let held = session.access.flatMap { keys.feed($0.baseURL) } != nil
        Logger.library.notice("FEEDKEY held=\(held ? "yes" : "no", privacy: .public)")
        session.start()
        reconcile(by: caller)
    }

    /// The observer of the changes on this device, once the runner started.
    private var localChanges: (any NSObjectProtocol)?
    private var changeWaits = false
    /// The last hand-over to the account signed in now did not go through.
    private var handOverHeld = false

    /// A sign-in was set or removed on this device: one round for all the
    /// changes of one go (a mirror sets one per feed). What a round itself
    /// laid down asks for one more, which finds its block standing. None
    /// while a hand-over is held: its own try says a change as well, and a
    /// keychain that refuses would be asked without end. The next occasion
    /// (a start, a nudge of the session, an edit) tries again.
    private func noteChanged() {
        guard !changeWaits, !handOverHeld else { return }
        changeWaits = true
        Task {
            await settled()
            changeWaits = false
            reconcile(by: "sign-in changed")
        }
    }

    /// A local edit happened: put it up.
    @discardableResult
    func noteLocalChange(by caller: String) async -> FeedAuthStanding.Block {
        guard started else { return block }
        reconcile(by: caller)
        // The new standing comes back with the action instead of being
        // fetched afterwards: the call waits for its round. A caller that
        // had to ask again would be two reaches for one question, and the
        // second one could see a state from between two rounds.
        await settled()
        return block
    }

    /// The credentials of this device from the keychain, off the main
    /// thread: the listing of the round, its larger part (17 ms for 200).
    @concurrent nonisolated static func listedOffMain() async -> [String: FeedAuthBlock.Entry]? {
        OffMainProbe.note("listedOffMain")
        return PodcastFeedAuth.all()
    }

    /// The blocks of the other devices, each opened with the code or the
    /// feed key, and the entries of those that read. A decryption per
    /// device, off the main thread.
    @concurrent nonisolated static func openedBodies(_ bodies: [String: Data], except own: String, code: String?,
                                                     feed: Data?) async
        -> (openings: [FeedAuthBlock.Opening], theirs: [[String: FeedAuthBlock.Entry]],
            headers: [[String: ServerHeaderTravel.Entry]]) {
        OffMainProbe.note("openedBodies")
        var openings: [FeedAuthBlock.Opening] = []
        var theirs: [[String: FeedAuthBlock.Entry]] = []
        var headers: [[String: ServerHeaderTravel.Entry]] = []
        for (device, body) in bodies where device != own {
            let opening = FeedAuthCrypto.open(body, code: code, feed: feed)
            guard FeedAuthRound.counts(envelope: FeedAuthCrypto.version(of: body), opening: opening,
                                       hasFeed: feed != nil) else { continue }
            openings.append(opening)
            guard case .plaintext(let plain) = opening else { continue }
            // A server's own headers stand in the same block (`ServerHeaderTravel`).
            if case .entries(let travelling) = ServerHeaderTravel.decode(plain) { headers.append(travelling) }
            guard case .entries(let entries) = FeedAuthBlock.decode(plain) else { continue }
            theirs.append(entries)
        }
        return (openings, theirs, headers)
    }

    private func reconcile(by caller: String) {
        let signpost = PerfSignpost.syncRound(.feedAuth, .maerSync)
        defer { signpost.end() }
        // The switch is asked on every round, not only at the start: off
        // means nothing travels, and the session's own gate (an access)
        // would let this runner write on after the person said no.
        guard syncEnabled() else {
            Logger.library.notice("FEEDAUTH switch off, round skipped by=\(caller, privacy: .public)")
            return
        }
        rounds += 1
        guard let session else { return }
        guard followsTheAccount() else {
            Logger.library.notice("FEEDAUTH round held: the credentials wait for their owner by=\(caller, privacy: .public)")
            return
        }
        // The account's feed key when this device signed in with the
        // password; the device code only where there is no feed key yet.
        let feed = session.access.flatMap { keys.feed($0.baseURL) }
        var code = keys.code()
        // Once the own block sealed with the feed key stands, the code has
        // nothing left to open for this device, and it goes.
        if FeedAuthRound.mayForgetCode(hasFeed: feed != nil, hasCode: code != nil,
                                       ownFeedBlockStands: lastPutUp == FeedAuthRound.feedEnvelope
                                           && session.feedAuthOwnBlockStands) {
            keys.forgetCode()
            code = nil
            Logger.library.notice("FEEDAUTH code forgotten: the own block sealed with the feed key stands")
        }
        guard feed != nil || code != nil else {
            Logger.library.notice("FEEDAUTH round ends: neither a feed key nor a code stands")
            return
        }
        // The listing of the keychain and the opening of the other devices'
        // blocks are the heavy part (measured 07.12.2026: 200 sign-ins, three
        // devices, about 21 ms a round), so they run off the main thread and
        // the round ends there. Numbered: a round that a newer one overtook
        // writes nothing.
        roundNumber += 1
        let number = roundNumber
        let account = identity()
        let bodies = session.feedAuthBodies
        let offMain = keys.listsOffMain
        let listedNow = offMain ? nil : keys.mine()
        roundTask = Task { [weak self] in
            let mine = offMain ? await Self.listedOffMain() : listedNow
            await self?.finishRound(number: number, account: account, mine: mine, bodies: bodies, code: code, feed: feed, caller: caller)
        }
    }

    /// The number of the last round started, and its task.
    private var roundNumber = 0
    private var roundTask: Task<Void, Never>?

    /// Returns once the rounds started so far have ended. For a caller that
    /// reads what a round decided (the page after an edit, a witness).
    func settled() async {
        while let task = roundTask {
            await task.value
            if roundTask == task { return }
        }
    }

    /// Returns once the choices and the feed sign-ins of the account signed
    /// in now were read and the sign-ins laid down here; for a pass that must
    /// not go before them. At once with the switch off, without a sign-in,
    /// and where no account came in this run. False when the account left
    /// first. `read` is the session's own wait; a witness hands in its own.
    func accountIsRead(
        by read: @MainActor (_ needed: () -> Bool) async -> Bool = { await MaerSyncCarriers.session.accountIsRead(needed: $0) }
    ) async -> Bool {
        guard syncEnabled() else { return true }
        guard await read(syncEnabled) else { return false }
        await settled()
        return true
    }

    /// Whether a round still counts after a wait: no newer one overtook it,
    /// and the account it began for is signed in. The number alone does not
    /// say the second: the round of the next account can end before it takes
    /// one, its hand-over held or without a key.
    private func stillCounts(_ number: Int, for account: String?, by caller: String) -> Bool {
        guard number == roundNumber else { return false }
        guard account == identity() else {
            Logger.library.notice("FEEDAUTH the account changed during the round, nothing written by=\(caller, privacy: .public)")
            return false
        }
        return true
    }

    private func finishRound(number: Int, account: String?, mine: [String: FeedAuthBlock.Entry]?, bodies: [String: Data],
                             code: String?, feed: Data?, caller: String) async {
        guard stillCounts(number, for: account, by: caller), let session else { return }
        // A keychain that could not be listed is NOT an empty keychain. The
        // difference decides whether this device may contribute at all: an
        // empty reading would put up a block that says "no credentials" and
        // the other devices would merge that silence with their own.
        guard let mine else {
            Logger.library.notice("FEEDAUTH keychain not listable, round skipped by=\(caller, privacy: .public)")
            return
        }
        // The block stands under the lasting device id only; without it the
        // round waits, and the id's arrival starts the next one.
        guard let own = session.ownDeviceId else {
            Logger.library.notice("FEEDAUTH round held: no lasting device id by=\(caller, privacy: .public)")
            return
        }
        let (openings, theirs, theirHeaders) = await Self.openedBodies(bodies, except: own, code: code, feed: feed)
        guard stillCounts(number, for: account, by: caller) else { return }
        // The switch is asked again where the round ends: it ends off the
        // main thread, and a round begun while the switch was on would
        // otherwise write after the person turned it off.
        guard syncEnabled() else {
            Logger.library.notice("FEEDAUTH switch turned off during the round, nothing written by=\(caller, privacy: .public)")
            return
        }

        // Everything that could lose a credential is decided in there, pure.
        let plan = FeedAuthRound.plan(mine: mine, theirs: theirs, openings: openings,
                                      removed: keys.removals(), listed: session.feedAuthListed)
        block = plan.block
        if let apply = plan.apply {
            keys.apply(apply, mine)
            // Another device's credentials arrived or changed: feeds that
            // waited for a sign-in get one fresh attempt.
            if FeedAuthRound.accessArrived(apply: apply, mine: mine) {
                center.post(name: FeedAdoptionPending.accessArrived, object: nil,
                            userInfo: ["by": "feed access arrived"])
            }
        }
        guard let putUp = plan.putUp else {
            let reason = plan.hold?.logReason ?? "-"
            Logger.library.notice("FEEDAUTH holding back, \(reason, privacy: .public) by=\(caller, privacy: .public)")
            return
        }
        // A server's own headers travel only under the account they were set
        // or arrived under; without an account none travel.
        var headers: [String: ServerHeaderTravel.Entry] = [:]
        if let owner = identity() {
            ServerHeaders.follow(account: owner)
            // A keychain that cannot be read is not one without headers:
            // this round puts nothing up, and a missing entry is never a
            // tombstone, so nothing is lost.
            guard let mine = keys.headers(owner) else {
                Logger.library.notice("FEEDAUTH headers unreadable, nothing put up by=\(caller, privacy: .public)")
                return
            }
            headers = ServerHeaderTravel.merged(own: mine, theirs: theirHeaders)
            let newer = headers.filter { mine[$0.key] != $0.value }
            if !newer.isEmpty { keys.arriveHeaders(newer) }
        }
        let envelope = FeedAuthRound.writes(hasFeed: feed != nil)
        // What stands for this device already, opened with the same keys.
        // A round whose block would say the same writes nothing: a fresh
        // seal of the same content is new bytes, and the other device
        // answered every new version with one of its own (build 42).
        let ownBody = session.feedAuthBodies[own]
        var standing: [String: FeedAuthBlock.Entry]?
        var standingHeaders: [String: ServerHeaderTravel.Entry] = [:]
        if let ownBody, case .plaintext(let plain) = FeedAuthCrypto.open(ownBody, code: code, feed: feed),
           case .entries(let entries) = FeedAuthBlock.decode(plain) {
            standing = entries
            if case .entries(let travelling) = ServerHeaderTravel.decode(plain) { standingHeaders = travelling }
        }
        guard FeedAuthRound.mustPutUp(putUp, envelope: envelope, standing: standing,
                                      standingEnvelope: ownBody.flatMap(FeedAuthCrypto.version(of:)))
                || standingHeaders != headers else {
            // The block of this envelope stands, so the code may go as if
            // this round had written it.
            lastPutUp = envelope
            // Said, so a round that held back is told apart from no round:
            // on the device, the silence alone proved neither.
            Logger.library.notice("FEEDAUTH unchanged, nothing put up envelope=\(envelope) by=\(caller, privacy: .public)")
            return
        }
        let plain = FeedAuthBlock.encode(putUp, headers: headers)
        let sealed: Data?
        if let feed {
            sealed = plain.flatMap { FeedAuthCrypto.seal($0, feed: feed) }
        } else {
            sealed = both(plain, code).flatMap { FeedAuthCrypto.seal($0, code: $1) }
        }
        guard let sealed else {
            Logger.library.error("FEEDAUTH could not seal by=\(caller, privacy: .public)")
            return
        }
        // Counting entries, never naming one: the log says how much travels
        // and nothing about whose feed it is.
        Logger.library.log("FEEDAUTH put up entries=\(putUp.count) headers=\(headers.count) envelope=\(envelope) by=\(caller, privacy: .public)")
        session.writeFeedAuth(sealed, deviceId: own, by: caller)
        lastPutUp = envelope
    }
}

/// Both optionals, or nil when either is missing.
private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

extension FeedAuthSync: AccessFollower {
    var followerName: String { "feed access" }

    /// The runner rides the session, which reads the access itself; a runner
    /// that found no access at its start starts now. Signing out needs
    /// nothing here: every round of the session ends at its missing access.
    /// The stock follows a change of account at the moment of the change,
    /// with the sync switch off as well (`AccessFollower.followOwner`).
    func followOwner(previous: String?) {
        // A server's headers set from now on belong to the account now.
        ServerHeaders.follow(account: identity())
        _ = followsTheAccount(previous: previous)
    }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        guard signedIn else { return }
        startIfConfigured(by: caller)
    }
}
