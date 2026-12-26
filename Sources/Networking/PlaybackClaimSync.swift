// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// The runner of the playback claim (see `PlaybackClaim`): it writes the
/// own claim, reads every device's, and asks the ONE rule which foreign
/// claim counts. The transport is a `ClaimCarrier`; the key-value store
/// is the first, with the ONE iCloud switch and the ONE `CloudQuotaWatch`
/// for the change reason. Best-effort by design: there is deliberately
/// no channel that can refuse a play.
@MainActor
final class PlaybackClaimSync: ObservableObject {
    static let shared = AccessFollowers.enrolled(PlaybackClaimSync())

    /// How long a device's key may sit unrefreshed before another device
    /// removes it: an orphan of a device that is gone.
    static let orphanSeconds: Double = 7 * 86_400

    /// A short, stable name for one object instance, for the log lines that
    /// have to say whether two sites talk about the same view model. The
    /// address is the tag; it is never dereferenced.
    nonisolated static func instanceTag(_ object: AnyObject) -> String {
        let address = UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque())
        return String(address, radix: 16).suffix(6).description
    }

    /// The latest known claim, aged or not: the stand for the takeover
    /// start (`PlaybackClaimRules.takeoverPosition`) outlives the hint.
    @Published private(set) var current: PlaybackClaim?

    /// The claim the standby surfaces SHOW: `current` through the hint
    /// rule at the runner's clock, resolved once per poll and once per
    /// own write. A surface that resolved it at render time with its own
    /// `Date()` kept an aged hint on screen, because nothing re-rendered
    /// it when the freshness ran out; here the poll is the timekeeper and
    /// the hint falls within one poll interval without any new claim.
    @Published private(set) var hint: PlaybackClaim?

    /// Set by the coordinator: called (on main) when a foreign claim arrives.
    var onForeignClaim: ((PlaybackClaim) -> Void)?

    /// The claim THIS device wrote last, and who wrote it. `current` is
    /// overwritten by a foreign claim before the hook fires, so the own
    /// side of the takeover has to be remembered separately. Cleared by
    /// the own release.
    private(set) var lastOwnClaim: PlaybackClaim?
    private(set) weak var lastWriter: AnyObject?

    private var carrier: any ClaimCarrier
    private var generation = CarrierGeneration()
    /// The beat's length is the carrier's.
    var heartbeatSeconds: Double { carrier.heartbeatSeconds }
    /// Which way the claims go, for the measuring point only; the carrier
    /// names it, the runner stays blind to the way.
    private var signpostCarrier: PerfSignpost.Carrier { carrier.signpostCarrier }
    /// When the own claim was last written, for the heartbeat gate. Held
    /// here and not in the player: the runner knows the carrier's beat,
    /// the player only knows that it plays.
    private(set) var lastClaimAtMs: Double = 0
    /// The lasting device id, nil while the keychain does not give it out:
    /// then no claim is written, since one under an id for this process
    /// would stand as another device's until it ages out.
    private let deviceId: () -> String?
    /// The id that tells own claims from foreign ones.
    private var ownDeviceId: String { deviceId() ?? SyncHistoryStore.deviceId }
    private let deviceName: () -> String
    private let now: () -> Double
    /// The owner epoch of the stock now (`ListeningStore.ownerEpoch`); a
    /// witness hands in its own stock's.
    private let ownerEpoch: () -> Int
    private var didStart = false
    /// Whether the last poll gave no verdict for want of the lasting id,
    /// so that each state is said once and not at every poll.
    private var verdictHeld = false
    /// The line of each of the two states; a witness counts them.
    var saysHeld: (Bool) -> Void = { held in
        if held {
            Logger.player.notice("CLAIM verdict held: no lasting device id")
        } else {
            Logger.player.notice("CLAIM verdict under the lasting id")
        }
    }
    /// The highest foreign claim this device has seen of each title, for
    /// the hybrid stamp of its own stands and claims.
    private var seenForeignMs: [String: Double] = [:]
    /// When this device first saw the latest claim of each device and
    /// title, with that claim's stamp: the age of its position counts from
    /// here, not from the other device's clock. One entry per pair.
    private var arrivals: [String: (t: Double, at: Double)] = [:]
    /// The other devices a claim was read of in this run: only a claim that
    /// follows one of theirs is seen as it arrives.
    private var knownDevices: Set<String> = []

    /// Everything this device has seen of a title: the stamp of its stand
    /// in the store, where every adoption (pot, Mär Sync, CloudKit,
    /// gpodder, Audiobookshelf) writes, and the highest foreign claim.
    func seenStampMs(_ itemId: String) -> Double? {
        [ListeningStore.mark(itemId)?.updatedAtMs, seenForeignMs[itemId]].compactMap { $0 }.max()
    }

    /// The stamp of an own stand or claim of a title (`SyncRules.hybridStamp`).
    func stampMs(_ itemId: String) -> Double {
        SyncRules.hybridStamp(nowMs: now(), seenMs: seenStampMs(itemId))
    }

    /// When this device received this claim, nil when it never saw it. A
    /// claim that already stood there at the first read of its device in
    /// this run arrived at a moment nobody knows: it is as old as its own
    /// stamp says, never fresher.
    func arrivalMs(of claim: PlaybackClaim) -> Double? {
        guard let arrival = arrivals["\(claim.deviceId)|\(claim.itemId)"], arrival.t == claim.t else { return nil }
        return arrival.at
    }

    /// Notes what a read of the claims showed: the highest stamp of each
    /// title, and the arrival of a claim not seen before.
    private func note(seen claims: [PlaybackClaim], at nowMs: Double) {
        let known = knownDevices
        for claim in claims where claim.deviceId != ownDeviceId {
            seenForeignMs[claim.itemId] = max(seenForeignMs[claim.itemId] ?? claim.t, claim.t)
            let key = "\(claim.deviceId)|\(claim.itemId)"
            if arrivals[key]?.t != claim.t {
                arrivals[key] = (claim.t, known.contains(claim.deviceId) ? nowMs : min(nowMs, claim.t))
            }
            knownDevices.insert(claim.deviceId)
        }
    }

    /// The episodes an outward name of a claim is matched against; a witness
    /// hands in its own.
    var episodes = KnownEpisodes.app

    init(carrier: any ClaimCarrier = ClaimCarriers.make(),
         deviceId: @escaping () -> String? = { SyncHistoryStore.lastingDeviceId },
         deviceName: @escaping () -> String = { DeviceIdentity.name },
         now: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 },
         ownerEpoch: @escaping () -> Int = { ListeningStore.ownerEpoch() }) {
        self.carrier = carrier
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.now = now
        self.ownerEpoch = ownerEpoch
    }

    #if DEBUG
    /// Same rule as the choice family: the unit-test HOST and the harness
    /// must not write the simulator's real KVS (test-poisons-real-store
    /// class). Injected test instances stay fully live.
    private var sharedMustStaySilent: Bool {
        self === Self.shared && TestProcess.isUnderTest
    }
    #else
    private var sharedMustStaySilent: Bool { false }
    #endif

    func start() {
        if sharedMustStaySilent { return }
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        guard !didStart else { poll(); return }
        didStart = true
        // The lasting device id arriving: the claims are judged again
        // under it, and the next play writes the own one. So are they when
        // it is known who is signed in: whose claim it is hangs on that.
        for news in [SyncHistoryStore.deviceIdArrived, StandPerson.becameKnown] {
            NotificationCenter.default.addObserver(forName: news, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
        startCarrier(by: "start")
        poll()
    }

    private func startCarrier(by caller: String) {
        Logger.player.notice("CLAIM carrier=\(self.carrier.name, privacy: .public) by=\(caller, privacy: .public)")
        carrier.start(onChange: generation.guarded({ [weak self] in self?.generation }) { [weak self] in
            self?.poll()
        })
    }

    /// The carrier the access of this moment asks for, when it travels
    /// another way than the held one; see `PodcastCloudSync.follow`.
    func follow(_ next: @autoclosure () -> any ClaimCarrier, signedIn: Bool, identityChanged: Bool = false, by caller: String) {
        let held = carrier
        guard CarrierFollow.change(&carrier, to: next, name: held.name, stop: { held.stop() },
                                   generation: &generation, signedIn: signedIn, identityChanged: identityChanged) else { return }
        guard didStart else { return }
        startCarrier(by: caller)
        poll()
    }

    /// The claim when the heartbeat is due or an event forces it: at once on
    /// play, jump and chapter change, otherwise not within the carrier's
    /// beat. The player calls this and knows no cadence.
    func claimIfDue(itemId: String, from writer: AnyObject? = nil,
                    position: Double? = nil, duration: Double? = nil, title: String? = nil,
                    playAt: Double? = nil, person: Double?, epoch: Int?, forced: Bool) {
        // A playback that began under the account before claims nothing at
        // the account now (`ListeningStore.ownerEpoch`).
        if let epoch, epoch != ownerEpoch() { return }
        let nowMs = now()
        guard PlaybackClaimRules.shouldRefreshClaim(lastClaimAtMs: lastClaimAtMs, nowMs: nowMs,
                                                    forced: forced, heartbeatSeconds: carrier.heartbeatSeconds)
        else { return }
        // The beat counts from a claim that was written: one held by the
        // switch or a missing device id made the next wait a whole beat.
        if claim(itemId: itemId, from: writer, position: position, duration: duration, title: title, playAt: playAt, person: person) {
            lastClaimAtMs = nowMs
        }
    }

    /// Publishes/refreshes this device's claim. Called on play start and on
    /// every 30-s sync tick while playing. A claim that stops growing IS the
    /// "stopped playing" signal, so no release marker is needed. Answers
    /// whether the claim was written.
    @discardableResult
    func claim(itemId: String, from writer: AnyObject? = nil,
               position: Double? = nil, duration: Double? = nil, title: String? = nil,
               playAt: Double? = nil, person: Double? = nil) -> Bool {
        if sharedMustStaySilent { return false }
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return false }
        guard let lasting = deviceId() else {
            Logger.player.notice("CLAIM held: no lasting device id")
            return false
        }
        let signpost = PerfSignpost.syncRound(.claim, signpostCarrier)
        defer { signpost.end() }
        let claim = PlaybackClaim(deviceId: lasting, itemId: itemId, t: stampMs(itemId),
                                  position: Self.goingPlace(position, of: itemId, person: person), duration: duration, title: title,
                                  playAt: playAt, deviceName: deviceName(), person: person)
        // The write is the witness of the takeover chain: the other
        // device's log names the same item, or the chain broke here. The
        // writer's instance tag pairs with the one the coordinator's seen
        // line names, so the log says whether the view model that claims
        // is the one the coordinator holds.
        let tag = writer.map { Self.instanceTag($0) } ?? "-"
        if current?.itemId != itemId || current?.deviceId != claim.deviceId {
            Logger.player.notice("CLAIM write item=\(itemId, privacy: .private(mask: .hash)) vm=\(tag, privacy: .public)")
        } else {
            Logger.player.notice("CLAIM refresh item=\(itemId, privacy: .private(mask: .hash)) vm=\(tag, privacy: .public)")
        }
        // The writer is the witness that THIS device plays: a claim is
        // only written while playing. A takeover therefore pauses the
        // writer, whatever the coordinator happens to hold at that moment.
        // Measured: a long-running process answered every foreign claim
        // with "not playing" while its view model kept writing claims.
        lastOwnClaim = claim
        lastWriter = writer
        current = claim
        refreshHint()
        carrier.write(claim)
        return true
    }

    /// The place a claim carries: none while nobody can say who is signed in
    /// at Audiobookshelf. A device that cannot tell whose it is would start
    /// its own person there; what plays here it learns all the same.
    private static func goingPlace(_ position: Double?, of itemId: String, person: Double?) -> Double? {
        person == nil && StandPerson.isOpen(for: itemId) ? nil : position
    }

    /// Active withdrawal on pause: the hint on the other device
    /// dies in delivery seconds instead of the 90-s ageing (which stays the
    /// fallback for crash/dead-zone/app-kill). Only the OWN key is written;
    /// another device's claim lives in its own key and is never touched.
    func release(itemId: String, position: Double? = nil, duration: Double? = nil, person: Double?, epoch: Int?) {
        if sharedMustStaySilent { return }
        guard epoch == nil || epoch == ownerEpoch() else { return }
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        lastOwnClaim = nil
        lastWriter = nil
        guard let lasting = deviceId() else { return }
        // The release carries the final stand: the taking-over device
        // catches up to it when it arrives after playback started there.
        let claim = PlaybackClaim(deviceId: lasting, itemId: itemId,
                                  t: stampMs(itemId), released: true,
                                  position: Self.goingPlace(position, of: itemId, person: person), duration: duration, person: person)
        current = claim
        refreshHint()
        carrier.write(claim)
    }

    /// The switch went off while this device claims: the claim is taken back
    /// once, or the other devices see this one play on until it ages.
    /// Without a network it ages, and nothing is sent later. What another
    /// device said goes too: nobody asks again while the switch is off, so
    /// its title would stay in the bar and a start would go to its place.
    func withdrawAtSwitchOff() {
        if sharedMustStaySilent { return }
        let own = lastOwnClaim
        lastOwnClaim = nil
        lastWriter = nil
        current = nil
        refreshHint()
        guard let own, let lasting = deviceId() else { return }
        carrier.withdraw(PlaybackClaim(deviceId: lasting, itemId: own.itemId, t: stampMs(own.itemId), released: true,
                                       position: own.position, duration: own.duration, person: own.person))
    }

    /// Every claim the carrier holds: one per device, plus what the
    /// builds before that wrote. Orphans of devices that are gone are
    /// removed on the way.
    func allClaims() -> [PlaybackClaim] {
        let nowMs = now()
        var claims: [PlaybackClaim] = []
        let held = carrier.claims()
        // The title under the id of this device before anything is compared;
        // one it does not know keeps the name.
        let names = episodes.names(in: held.map(\.itemId), device: [lastOwnClaim?.itemId].compactMap { $0 }, family: "claim") { [weak self] in
            self?.poll()
        }
        for stated in held {
            var claim = stated
            claim.itemId = names.own(stated.itemId)
            // Without the lasting id the own claim from before would look
            // foreign: nothing is removed then.
            if let own = deviceId(), claim.deviceId != own, nowMs - claim.t > Self.orphanSeconds * 1000 {
                carrier.remove(deviceId: claim.deviceId)
                continue
            }
            claims.append(claim)
        }
        return claims
    }

    /// Re-reads every claim and fires the hook for the dominant foreign one.
    /// The hook decides (via the pure rules) whether the running playback
    /// stands down.
    func poll() {
        if sharedMustStaySilent { return }
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        let signpost = PerfSignpost.syncRound(.claimPoll, signpostCarrier)
        defer { signpost.end() }
        let claims = allClaims()
        // Without the lasting id a fresh claim of an earlier process of
        // this device cannot be told from another device's: no verdict,
        // nothing noted as seen, the hint stays. The arrival polls again.
        guard let own = deviceId() else {
            if !verdictHeld { saysHeld(true) }
            verdictHeld = true
            return
        }
        if verdictHeld { saysHeld(false) }
        verdictHeld = false
        note(seen: claims, at: now())
        // Another person at the same account hears for themselves: their
        // claim stops nothing here, shows no title and hides no claim of the
        // person's own other device.
        let counted = claims.filter { !StandPerson.isAnothers($0.person) }
        if counted.count < claims.count {
            Logger.player.notice("CLAIM left out, of another person count=\(claims.count - counted.count)")
        }
        let foreign = PlaybackClaimRules.dominantForeign(claims: counted, ownDeviceId: own, nowMs: now())
        if let foreign, !PlaybackClaimRules.takesRelease(foreign, heldStandMs: ListeningStore.mark(foreign.itemId)?.updatedAtMs) {
            // An old release never moves this device back.
            Logger.player.notice("CLAIM release older than the held stand, not taken item=\(foreign.itemId, privacy: .private(mask: .hash))")
        } else if let foreign {
            if foreign != current { current = foreign }
            onForeignClaim?(foreign)
        } else if current?.deviceId != own {
            current = nil
        }
        refreshHint()
    }

    /// Publishes only a change, so a quiet poll costs no render.
    private func refreshHint() {
        let resolved = PlaybackClaimRules.hintClaim(claim: current, ownDeviceId: ownDeviceId,
                                                    ownLast: lastOwnClaim, nowMs: now())
        if resolved != hint { hint = resolved }
    }
}

extension PlaybackClaimSync: AccessFollower {
    var followerName: String { "claim" }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        follow(ClaimCarriers.make(), signedIn: signedIn, identityChanged: identityChanged, by: caller)
    }
}
