// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// A runner that holds a carrier chosen from the sync service's access, and
/// takes the carrier of the moment when the access changes.
@MainActor
protocol AccessFollower: AnyObject {
    /// The family's name in the log line of a change.
    var followerName: String { get }
    /// Asks the factory again; a carrier that travels another way than the
    /// held one replaces it, and a runner that runs starts it as at a cold
    /// start. `signedIn` is read once, at the register, so the runners stay
    /// blind to the service and all of them follow the same moment.
    /// `identityChanged`: signed in before and now, but with another
    /// account; the runner starts again as on a change of way.
    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String)
    /// Hands the family's stock to the account signed in now, whatever the
    /// sync switch says: a change of account is one, synced or not.
    /// `previous`: the owner of the device's stock before this account
    /// (`StockOwner`), the holder where the family names none yet.
    func followOwner(previous: String?)
}

extension AccessFollower {
    /// A runner without a stock of its own on the shelf hands nothing over.
    func followOwner(previous: String?) {}

    /// A change of way alone, the account staying what it was.
    func followAccess(signedIn: Bool, by caller: String) {
        followAccess(signedIn: signedIn, identityChanged: false, by: caller)
    }
}

/// The runners built in this process, so a sign-in or a sign-out reaches
/// every one of them while the app runs. Before, each runner chose its
/// carrier once, when it was built, and a family that was in use before the
/// sign-in kept iCloud until the next start (measured on a device: the
/// subscriptions came only after a restart).
///
/// Only the shared runners enroll, where they are built: asking for a
/// runner would build it, and a test's own runner must never be switched to
/// the app's carrier by somebody else's sign-in. Entries are weak.
@MainActor
enum AccessFollowers {
    /// The account signed in now, nil when none is: the session's, by the
    /// name its stock goes by (`StockService`), which a new key of the
    /// service does not change. THE one answer for every family.
    static var identity: String? { MaerSyncCarriers.session.identity.flatMap(stockName) }

    /// The last name told: it is asked with every note, and what it is made
    /// from lies in the settings and the keychain.
    private static var told: (identity: MaerSyncIdentity, store: ObjectIdentifier, name: String)?

    private static func stockName(of identity: MaerSyncIdentity) -> String? {
        let defaults = AppStorageKeys.store
        if let told, told.identity == identity, told.store == ObjectIdentifier(defaults) { return told.name }
        let name = StockService.name(of: identity, in: defaults, shelf: AppStorageKeys.identityShelf(for: defaults))
        told = name.map { (identity, ObjectIdentifier(defaults), $0) }
        return name
    }

    /// The app's register; the account it follows is the session's. A
    /// change of account ends the player before the stock passes on.
    private static let register = AccessRegister(identity: { identity }, onSwitch: {
        AppSession.shared.playerCoordinator.endForAnotherAccount()
    })

    /// Enrolls a shared runner as it is built and hands it back.
    static func enrolled<Follower: AccessFollower>(_ follower: Follower) -> Follower {
        register.enroll(follower)
    }

    /// The names of the enrolled runners, for the witness.
    static var names: [String] { register.names }

    /// Every enrolled runner follows the access of this moment. Called where
    /// the access is written, after the session read it again.
    static func followAll(by caller: String, restart: Bool = false) {
        register.followAll(by: caller, restart: restart)
    }

    /// The start of the app, before anything plays or syncs: a sign-in whose
    /// hand-over the end of the app cut off is made up for
    /// (`AccessRegister.makesUpAtStart`).
    static func makeUpAtStart() {
        register.makesUpAtStart(known: MaerSyncCarriers.session.knowsItsAccount) {
            // The subscriptions join the choices where they are built.
            _ = PodcastSubscriptions.shared
            let runners: [any AccessFollower] = [
                UserChoiceCloudSync.shared, PodcastCloudSync.shared, MaerPlaylistCloudSync.shared, PlaybackClaimSync.shared,
                ListeningStatsStore.shared, FeedAuthSync.shared, PodcastListenLog.shared, ListenHistory.shared, EstimatedPlace.shared,
            ]
            Logger.library.notice("MAERSYNC a sign-in without its hand-over is made up for runners=\(runners.count)")
        }
    }

    /// A sync token unreadable at start is read again; once it reads, the
    /// session goes on as after a sign-in and every runner starts again
    /// (`restart`). While it is unknown the families stay with the service
    /// and nothing goes to iCloud (`MaerSyncAccessRead.servesFamilies`).
    /// Answers whether the access became known now.
    @discardableResult
    static func followOnceTheAccessReads(by caller: String) -> Bool {
        guard MaerSyncCarriers.session.rereadIfUnknown() else { return false }
        register.followAll(by: caller, restart: true)
        return true
    }

    /// An accepted key change names the same account: the runners keep
    /// their carriers, only the remembered identity moves along.
    static func carry(to identity: MaerSyncIdentity) {
        guard let name = stockName(of: identity) else { return }
        register.carry(to: name)
    }
}

/// The runners of one process and the account they hold. Which account is
/// signed in has ONE answer, the session's identity; the register only
/// remembers which one its runners took. It takes that when the first
/// runner enrolls, so the first change of account in a process is seen
/// as one: read later, at the first `followAll`, it already named the new
/// account and no runner changed.
@MainActor
final class AccessRegister {
    private struct Entry {
        weak var follower: (any AccessFollower)?
    }
    private var entries: [Entry] = []
    private let identity: () -> String?
    /// Where the owner of the device's stock is kept (`StockOwner`): it
    /// outlives a sign-out and a restart, so a change of account counts
    /// however it happened.
    private let defaults: UserDefaults
    /// Runs once per change of account, before any family hands its stock
    /// to the new account: what still plays under the account before is
    /// recorded there, and the title goes with its person
    /// (`PlayerCoordinator.endForAnotherAccount`). Not for the same account
    /// again, nor for the first one of the device.
    private let onSwitch: () -> Void

    init(identity: @escaping () -> String?, defaults: UserDefaults = .standard, shelf: IdentityShelf? = nil,
         onSwitch: @escaping () -> Void = {}) {
        self.identity = identity
        self.defaults = defaults
        self.shelf = shelf ?? AppStorageKeys.identityShelf(for: defaults)
        self.onSwitch = onSwitch
    }

    /// The owner's second place, the keychain only for the app's own store.
    private let shelf: IdentityShelf

    func enroll<Follower: AccessFollower>(_ follower: Follower) -> Follower {
        entries.removeAll { $0.follower == nil || $0.follower === follower }
        entries.append(Entry(follower: follower))
        // A device signed in before the owner was kept: its stock is the
        // account's it is signed in with, no switch. Only when no owner is
        // kept in either place: an owner that does not read now is held.
        if StockOwner.read(in: defaults, shelf: shelf) == .none, let now = identity() {
            StockOwner.setOwner(now, in: defaults, shelf: shelf)
        }
        return follower
    }

    var names: [String] {
        entries.compactMap { $0.follower?.followerName }
    }

    /// `restart`: the access became known after it could not be read. The
    /// runners already hold the service's carrier, and what they wrote
    /// meanwhile was dropped (`MaerSyncSession.rereadIfUnknown`), so a
    /// signed-in runner starts again as on a change of account and reads
    /// before it writes its own store.
    func followAll(by caller: String, restart: Bool = false) {
        entries.removeAll { $0.follower == nil }
        let now = identity()
        let signedIn = now != nil
        // Against the stock's owner, not against the last account seen:
        // A, signed out, then B is a switch too. An owner that does not read
        // now judges nothing: the stock of A would go to B without a switch.
        // The access is unreadable then as well, and the restart at the
        // first unlock follows again.
        let read = StockOwner.read(in: defaults, shelf: shelf)
        if read == .held {
            Logger.library.notice("MAERSYNC access change held by=\(caller, privacy: .public): the stock owner reads nowhere now")
            return
        }
        let previous: String? = if case .owner(let owner) = read { owner } else { nil }
        let change = StockOwner.change(owner: previous, now: now)
        let identityChanged = (restart && signedIn) || change.isSwitch
        // Before the stock moves: the stand of what plays lands in the
        // account it was played in, and nothing of it reaches the next.
        if change.isSwitch { onSwitch() }
        if let now { StockOwner.setOwner(now, in: defaults, shelf: shelf) }
        // The stock follows the account before any carrier starts again,
        // with the sync switch off as well; in the order the runners
        // enrolled, the subscriptions inside the choices, before them.
        if signedIn {
            for entry in entries { entry.follower?.followOwner(previous: previous) }
        }
        Logger.library.notice("MAERSYNC access changed by=\(caller, privacy: .public) signedIn=\(signedIn) identityChanged=\(identityChanged) stock=\(String(describing: change), privacy: .public) runners=\(self.names.joined(separator: ","), privacy: .public)")
        for entry in entries {
            entry.follower?.followAccess(signedIn: signedIn, identityChanged: identityChanged, by: caller)
        }
    }

    /// The access of a sign-in is stored before the stock moves. When the app
    /// ended in between, the owner of the stock stayed the account before:
    /// with the sync off its stands stayed too, and its return was no change,
    /// so the title of the one in between stayed in the player. The next
    /// start makes up for it, once, as the sign-in would have. `build` makes
    /// the runners first, so every family hears it. `known` is false while
    /// the access or its account does not read: that is no change, and
    /// neither is a device signed out, or one without an owner that reads.
    func makesUpAtStart(known: Bool, build: () -> Void = {}) {
        guard known, let now = identity(), case .owner(let owner) = StockOwner.read(in: defaults, shelf: shelf),
              owner != now else { return }
        build()
        followAll(by: "start")
    }

    /// An accepted key change names the same account: the stock moves
    /// with it, no switch.
    func carry(to scope: String) {
        StockOwner.setOwner(scope, in: defaults, shelf: shelf)
    }
}

/// Whether a runner holds the service, and whether it must change its
/// carrier for the access of the moment. Pure, so the decision has a witness.
nonisolated enum CarrierWay {
    /// A carrier of the service names itself with the service's stem.
    static func isService(carrierName: String) -> Bool {
        carrierName.hasPrefix(MaerSyncCarriers.carrierNameStem)
    }

    /// Signed in means the service carries; signed out means iCloud or this
    /// device alone. A runner on the right way keeps its carrier, so a second
    /// sign-in to the same account changes nothing; a sign-in with another
    /// account starts the runner again, so it reads the new account first.
    static func mustChange(holdsService: Bool, signedIn: Bool, identityChanged: Bool = false) -> Bool {
        holdsService != signedIn || (signedIn && identityChanged)
    }
}

/// A runner's carrier and its generation. Every change of carrier opens a
/// new generation, and a callback of an older one does nothing: a round the
/// old carrier still had running when the access changed may come back
/// later and must neither apply what it found nor make the runner write.
@MainActor
struct CarrierGeneration {
    private(set) var current = 0

    /// A new carrier was taken.
    mutating func advance() { current += 1 }

    /// Wraps `body` so it runs only while the generation it was made in is
    /// still the current one.
    func guarded(_ owner: @escaping @MainActor () -> CarrierGeneration?,
                 _ body: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let made = current
        return {
            guard owner()?.current == made else { return }
            body()
        }
    }
}
