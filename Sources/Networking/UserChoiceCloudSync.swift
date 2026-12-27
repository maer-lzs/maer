// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

extension Notification.Name {
    /// Posted after a reconcile adopted foreign statements. userInfo["keys"]
    /// carries the touched defaults-level keys plus family markers
    /// ("radioFavorites", "recentSearches", "continueHiddenMarkers",
    /// "premiumClassification"). Observed sources re-read on it.
    static let userChoicesAdopted = Notification.Name("userChoicesAdopted")
}

/// Carries the travelling user choices between a person's devices. ONE
/// mechanism for every family member (sorts/filters, browse choices, standby
/// pointer, favorites, per-show settings, per-title tempo, searches, content
/// markers) instead of one hand-built sync per key.
///
/// Same channel discipline as the other cloud services: the ONE iCloud
/// switch, the shared KVS budget, the ONE quota watch. Storage is ONE blob
/// (`cloudKey → {v, t, d}`) behind the `ChoiceCarrier` seam; the key-value
/// carrier keeps it under one key, clear of the store's 1024-key limit.
///
/// Semantics:
/// - Per key the last USER action wins, stamped with its EVENT time. Writes
///   caused by mechanics (restore, cleanup, seeding) never note and never
///   stamp, so old knowledge cannot be re-stamped as new (the reviver class).
/// - "Never set" is the absence of an entry and beats nothing; a deliberate
///   clear is a TOMBSTONE with the clear's event time.
/// - Pre-family stock travels at t = 0: it loses against every real action
///   and wins only against devices that know nothing.
/// - Adoption writes the plain defaults keys (readers stay untouched) and
///   posts ONE notification for the observed sources.
@MainActor
final class UserChoiceCloudSync {
    static let shared = AccessFollowers.enrolled(UserChoiceCloudSync(
        carrier: ChoiceCarriers.make(),
        identity: { AccessFollowers.identity },
        serviceAddress: { MaerSyncCarriers.session.access?.baseURL.absoluteString },
        shelf: MaerDatabase.restingShelf,
        feedKey: {
            let session = MaerSyncCarriers.session
            guard let access = session.access else { return session.accessUnknown ? .unreadable : .missing }
            return FeedKeyStore.answer(for: access.baseURL)
        },
        sealedFeedsRead: { FeedAuthSync.shared.noteSealedFeeds(needPassword: $0) }))

    /// The blob's key belongs to the key-value carrier; kept here by name
    /// for the witnesses that read the fake store directly.
    static let blobKey = KeyValueChoiceCarrier.blobKey
    static let stampsKey = "userChoiceStamps"
    /// Unsubscribes made while the sync was off. See `SubscriptionRemovalRecord`.
    static let removalRecordKey = "userChoiceSubscriptionRemovals"

    private let defaults: UserDefaults
    /// The transport. It holds and delivers the blob; every rule of the
    /// merge stays here.
    private var carrier: any ChoiceCarrier
    private var generation = CarrierGeneration()
    private let syncEnabled: () -> Bool
    /// Event clock in ms. Injectable so merge ordering is deterministic in
    /// tests.
    private let now: () -> Double
    /// An item id in the form the music server answers to (Navidrome's new
    /// ids); the identity where the rule does not hold. Injectable so two
    /// devices on different builds can share one document in a witness.
    private let itemIdMap: (String) -> String
    /// The account signed in now (`MaerSyncIdentity.scope`), nil when none
    /// is, and where the choices of another account rest. Only the app's
    /// runner has them; a witness hands in its own, every other one keeps
    /// no owner and never touches a shelf.
    private let identity: () -> String?
    /// The address of the sync service signed in now; it stays known across
    /// a switch.
    private let serviceAddress: () -> String?
    /// The family's way through the shelf (`ShelfFollower`); nil without a
    /// shelf, which is the case of every witness that does not hand one in.
    private let follower: ShelfFollower?
    /// The stamps, in rows with their owner in the key: the account whose
    /// choices lie on the device (`""` before any). Another account's stamps
    /// stay under its own name in the rows and are never read for these
    /// choices, so no account dates its choices with another's moments, not
    /// even after a run that died in the middle of a hand-over.
    private let stampRows: ChoiceStampRows
    private var stampOwner: String
    /// Counts how often the choices of another account took the place of
    /// the ones here (`replaceChoices`).
    private(set) var ownerTurn = 0
    /// A round waits while the stamps could not be read: without them every
    /// choice here would date from nothing and the cloud would win over it.
    private var roundWaitsForStamps = false
    /// Whether statements that carry the music server's ids may travel
    /// (`SubsonicProvider.idFormSettled`).
    private let idFormSettled: () -> Bool
    /// The feed key of the account signed in now, asked when the document
    /// holds a sealed address (`SealedFeedAddress`).
    private let feedKey: () -> FeedKeyStore.Answer
    /// Hears after every round whether sealed addresses wait for the
    /// password they were sealed with.
    private let sealedFeedsRead: (Bool) -> Void
    private var didStart = false
    /// The keys with a login in them that this run took out of the document.
    /// A device on an earlier build puts its own back; each goes once per
    /// run, or the two would answer each other without end.
    private var loginKeysGone: Set<String> = []
    /// True while adoption results are being applied/announced. A note that
    /// fires as an echo of adoption must align stamps, never re-stamp "now".
    private(set) var isAdopting = false
    /// The local subscriptions as the family sees them: feed key ⇒ feed
    /// address, or nil while the store has not loaded (then the family says
    /// nothing, and above all writes no tombstones).
    var localSubscriptions: () -> [String: String]? = { nil }
    /// Applies adopted subscription statements: feeds to follow (with the
    /// moment of subscribing) and feed keys to leave. Set by the store.
    var subscriptionAdopter: ((_ added: [(feedURL: String, t: Double)], _ removed: [String]) -> Void)?
    /// Hands the subscriptions to an account (`PodcastSubscriptions.follow`),
    /// false while it cannot. Set by the store; the choices follow only
    /// after the subscriptions did.
    var subscriptionsFollow: (_ scope: String, _ previous: String?) -> Bool = { _, _ in true }
    /// Tells the subscriptions that nobody is signed in any more
    /// (`PodcastSubscriptions.signedOut`). Set by the store.
    var subscriptionsSignedOut: () -> Void = {}
    /// The one door of the sources, taken when an adoption changed a tab or
    /// source switch (`UserChoiceCatalog.touchesSources`), as a change here
    /// takes it: the clients are built and the sources signal goes out.
    var sourcesAdopted: @MainActor () -> Void = { AppSession.shared.reconfigureSources() }
    /// Keys a later build makes travel, for a witness that plays the update;
    /// the app knows only its catalogue.
    private let alsoTravels: (String) -> Bool
    /// Collected during one reconcile, handed to the adopter once at its end.
    private var pendingSubscriptionsAdded: [(feedURL: String, t: Double)] = []
    private var pendingSubscriptionsRemoved: [String] = []

    /// The episodes an outward name of the document is matched against; a
    /// witness hands in its own.
    var episodes = KnownEpisodes.app

    init(defaults: UserDefaults = .standard,
         cloud: any UserChoiceCloudStore = CloudKeyValue.store,
         carrier: (any ChoiceCarrier)? = nil,
         syncEnabled: @escaping () -> Bool = { AppStorageKeys.syncAcrossDevicesEnabled },
         now: @escaping () -> Double = { Date().timeIntervalSince1970 * 1000 },
         itemIdMap: @escaping (String) -> String = { SubsonicProvider.canonicalItemId($0) },
         identity: @escaping () -> String? = { nil },
         serviceAddress: @escaping () -> String? = { nil },
         shelf: RestingShelf? = nil,
         stamps: ChoiceStampRows? = nil,
         idFormSettled: @escaping () -> Bool = { SubsonicProvider.idFormSettled() },
         feedKey: @escaping () -> FeedKeyStore.Answer = { .missing },
         sealedFeedsRead: @escaping (Bool) -> Void = { _ in },
         alsoTravels: @escaping (String) -> Bool = { _ in false }) {
        self.defaults = defaults
        self.alsoTravels = alsoTravels
        self.itemIdMap = itemIdMap
        self.identity = identity
        self.serviceAddress = serviceAddress
        self.follower = shelf.map { ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "CHOICE") }
        let stampRows = stamps ?? ChoiceStampRows.matching(defaults)
        self.stampRows = stampRows
        // bearable, because an unreadable holding names no owner yet; the hand-over reads it again and holds the round while it cannot
        let holder = (try? shelf?.holding(of: Self.shelfFamily))??.owner ?? ""
        self.stampOwner = holder
        // The blob of the stamps moved under its own name; it dates the
        // choices that lie here, so it goes to their holder.
        if stampRows.holds(ChoiceStampRows.legacyOwner) {
            let moved = stampRows.rows(ChoiceStampRows.legacyOwner)
            stampRows.set(holder, moved.merging(stampRows.rows(holder)) { _, rows in rows })
            stampRows.set(ChoiceStampRows.legacyOwner, [:])
        }
        self.idFormSettled = idFormSettled
        self.feedKey = feedKey
        self.sealedFeedsRead = sealedFeedsRead
        // A carrier handed in wins. Else the store given (a test's dictionary
        // fake, or the door) becomes the key-value carrier, so every witness
        // that reads its fake directly keeps seeing the same blob.
        self.carrier = carrier ?? KeyValueChoiceCarrier(store: cloud)
        self.syncEnabled = syncEnabled
        self.now = now
    }

    #if DEBUG
    /// The unit-test HOST must not touch the real KVS: other suites drive
    /// production write paths (sorts, rates, favorites) through the shared
    /// instance, and their notes would accumulate in the simulator's store
    /// across runs. Every later host start would adopt that junk back
    /// (test-poisons-real-store class). Injected test instances carry their
    /// own fake cloud and stay fully live.
    private var sharedMustStaySilent: Bool {
        self === Self.shared && TestProcess.isUnderTest
    }
    #else
    private var sharedMustStaySilent: Bool { false }
    #endif

    func start() {
        if sharedMustStaySilent { return }
        // The moment a list was heard reaches the one sync of the app; a
        // witness's own sync never takes the store's hook.
        if self === Self.shared {
            hearPlaylistPlays()
        }
        forgetRetired()
        // With iCloud off too: the lists of the device keep no sign-in.
        StationAccess.takeOut(defaults: defaults) { restateStation($1, prefix: $0) }
        guard syncEnabled() else { return }
        guard !didStart else { reconcile(); return }
        didStart = true
        startCarrier(by: "start")
        NotificationCenter.default.addObserver(
            self, selector: #selector(knownServersChanged),
            name: KnownServers.didChange, object: nil)
        reconcile()
    }

    /// From now on a moment noted in the store travels with this sync.
    func hearPlaylistPlays() {
        PlaylistPlaysStore.onNoted = { [weak self] id in self?.notePlaylistPlay(id: id) }
    }

    /// The carrier delivers: it flushes once on start and wakes the
    /// reconcile whenever the far side moved.
    private func startCarrier(by caller: String) {
        Logger.library.notice("CHOICE carrier=\(self.carrier.name, privacy: .public) by=\(caller, privacy: .public)")
        carrier.start(onChange: generation.guarded({ [weak self] in self?.generation }) { [weak self] in
            self?.reconcile()
        })
    }

    /// The carrier the access of this moment asks for, when it travels
    /// another way than the held one; see `PodcastCloudSync.follow`. The
    /// subscriptions and the known servers are choices, so they arrive with
    /// the first reconcile over the new carrier.
    func follow(_ next: @autoclosure () -> any ChoiceCarrier, signedIn: Bool, identityChanged: Bool = false, by caller: String) {
        let held = carrier
        guard CarrierFollow.change(&carrier, to: next, name: held.name, stop: { held.stop() },
                                   generation: &generation, signedIn: signedIn, identityChanged: identityChanged) else { return }
        guard didStart else { return }
        startCarrier(by: caller)
        reconcile()
    }

    /// A retired choice goes from this device, whether it syncs or not.
    /// Removed without a note: its feature is gone, so there is no choice to
    /// tell the other devices about.
    func forgetRetired() {
        let walk = PerfSignpost.walkRetiredChoices()
        let walkStarted = ContinuousClock.now
        let domain = defaults.dictionaryRepresentation()
        let local = domain.keys.filter(UserChoiceCatalog.isRetired)
        walk.end()
        // The number of keys is the measure of the domain, never a key or a value.
        Logger.library.notice("STARTUP walk=retiredChoices ms=\(Int((ContinuousClock.now - walkStarted) / .milliseconds(1))) keys=\(domain.count)")
        for key in local { defaults.removeObject(forKey: key) }
        if !local.isEmpty {
            Logger.library.notice("CHOICE retired local=\(local.count)")
        }
    }

    /// The register of known addresses changed on this device: every entry
    /// travels as its own statement, a removed one as a tombstone.
    @objc private nonisolated func knownServersChanged(_ note: Notification) {
        let removed = note.userInfo?["removed"] as? String
        // Whose address was forgotten is known now, not when the task runs.
        let turn = Thread.isMainThread ? MainActor.assumeIsolated { ownerTurn } : nil
        Task { @MainActor in self.noteKnownServers(removed: removed, turn: turn) }
    }

    /// Every entry travels as a value. A tombstone comes ONLY from a forget
    /// on this device (`removed`): an entry that is absent here may simply
    /// not have been adopted yet, and reading absence as deletion once
    /// raced a fresh sign-in against an arriving address.
    ///
    /// The register is read after a hand-over still owed: the first note
    /// would hand over, and the rest of the holder's addresses would be said
    /// for the account now. `turn` is the one of the forgetting: an address
    /// the account before forgot is no word of this one.
    func noteKnownServers(removed: String? = nil, turn: Int? = nil) {
        let turn = turn ?? ownerTurn
        guard settles() else { return }
        for entry in KnownServers.all(defaults: defaults) {
            note(cloudKey: UserChoiceCatalog.knownServerPrefix + entry.id, value: .double(entry.lastSuccessAt))
        }
        if let removed, turn == ownerTurn {
            note(cloudKey: UserChoiceCatalog.knownServerPrefix + removed, value: nil)
        }
    }

    // MARK: - Notes (the user-action entry points)

    /// A user set (or with `value == nil` deliberately cleared) a scalar
    /// choice. Stamps always (event times survive an off switch); the cloud
    /// write is gated on the switch.
    func noteScalar(key: String, value: Any?) {
        let read = UserChoiceValue.read(plist: value)
        // A value of a kind the choices cannot carry is no clear: noted as
        // nil it would travel as a tombstone and clear the other devices.
        guard !read.unknown else {
            Logger.library.error("CHOICE local value of an unknown kind not noted key=\(LogId.of(key), privacy: .public)")
            return
        }
        note(cloudKey: key, value: read.value)
    }

    /// The one encoding of a station among the choices.
    nonisolated static func encodeStation(_ station: RadioStation) throws -> Data {
        try JSONEncoder().encode(station)
    }

    /// The encoding the three ways by hand and the round use; the witnesses
    /// set one that refuses or one they can recognise.
    var stationEncode: (RadioStation) throws -> Data = UserChoiceCloudSync.encodeStation

    /// A station's value, or nil with a line when it does not encode. A
    /// caller makes no statement of nil: with a stamp it would go out as a
    /// tombstone and clear the station on every device.
    nonisolated static func stationValue(_ station: RadioStation,
                                         encode: (RadioStation) throws -> Data = encodeStation) -> UserChoiceValue? {
        do {
            // A sign-in in the address never travels.
            return .data(try encode(StationSignIn.bare(station)))
        } catch {
            Logger.library.error("CHOICE station kept out, it does not encode: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// A present station's statement, or none when it does not encode; a
    /// removal is the tombstone.
    private func noteStation(_ station: RadioStation, present: Bool, prefix: String, isAnAct: Bool = false) {
        if present {
            guard let value = Self.stationValue(station, encode: stationEncode) else { return }
            note(cloudKey: prefix + station.id, value: value, isAnAct: isAnAct)
        } else {
            note(cloudKey: prefix + station.id, value: nil)
        }
    }

    func noteFavorite(_ station: RadioStation, added: Bool) {
        noteStation(station, present: added, prefix: UserChoiceCatalog.favoritePrefix)
    }

    /// A station entered by hand: the statement carries the station, a
    /// removal is its tombstone. Same shape as the favourites.
    func noteManualStation(_ station: RadioStation, removed: Bool) {
        noteStation(station, present: !removed, prefix: UserChoiceCatalog.manualStationPrefix)
    }

    /// A station whose statement went out with a sign-in in its address says
    /// the same again without it, right after what stands there: a removal
    /// stays one, and the play keeps its place among the others.
    func restateStation(_ station: RadioStation, prefix: String) {
        guard let value = Self.stationValue(station, encode: stationEncode) else { return }
        note(cloudKey: prefix + station.id, value: value, restates: true)
    }

    /// A chosen stream variant of a station; nil means the choice was
    /// cleared and the station follows the catalogue's best again.
    func noteVariant(key: String, streamURL: String?) {
        note(cloudKey: UserChoiceCatalog.variantPrefix + key,
             value: streamURL.map(UserChoiceValue.string))
    }

    /// A list heard: the statement carries its moment, its time is that
    /// moment.
    func notePlaylistPlay(id: String) {
        guard let moment = PlaylistPlaysStore.moments(defaults: defaults)[id] else { return }
        note(cloudKey: UserChoiceCatalog.playlistPlayPrefix + id, value: .double(moment))
    }

    /// A station played: the statement carries the station, its time is the
    /// play moment. Removal from "Listen Again" is the tombstone.
    func noteRecentStation(_ station: RadioStation, removed: Bool) {
        noteStation(station, present: !removed, prefix: UserChoiceCatalog.recentStationPrefix, isAnAct: true)
    }

    func noteSearch(_ term: String, removed: Bool) {
        note(cloudKey: UserChoiceCatalog.searchPrefix + term,
             value: removed ? nil : .bool(true), isAnAct: !removed)
    }

    /// The person cleared the searches: every term said so far goes, not
    /// only the listed ones. A term the cap pushed off the list still stands
    /// in the document, and the next merge would list it again.
    func noteSearchesCleared(_ terms: [String]) {
        if sharedMustStaySilent { return }
        let turn = ownerTurn
        guard followsTheAccount() else { return }
        guard turn == ownerTurn else {
            // The list was the holder's: its terms are nobody else's to hear.
            Logger.library.notice("CHOICE searches cleared for the account before, nothing said for this one")
            return
        }
        var said = Array((localStamps() ?? stampsOfThisRun()).keys)
        if syncEnabled() {
            // The document as it stands now, another device's terms included.
            blobCache = nil
            said += cloudBlob().keys
        }
        let prefix = UserChoiceCatalog.searchPrefix
        let older = said.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        for term in Set(terms + older).sorted() { noteSearch(term, removed: true) }
    }

    /// Hiding writes the marker VALUE (the progress stamp it was hidden at);
    /// an explicit un-hide is a tombstone. The derived return (newer progress
    /// re-shows the title) is mechanics and never notes.
    func noteHidden(id: String, marker: Double?) {
        note(cloudKey: UserChoiceCatalog.hiddenPrefix + id,
             value: marker.map(UserChoiceValue.double))
    }

    func notePremiumMark(_ feedKey: String, marked: Bool) {
        note(cloudKey: UserChoiceCatalog.premiumMarkPrefix + feedKey,
             value: marked ? .bool(true) : nil)
    }

    /// A person subscribed (the feed address travels) or unsubscribed (a
    /// tombstone). An import is a person acting too; mechanics (a server
    /// pull, a mirror) never note.
    func noteSubscription(feedURL: String, subscribed: Bool) {
        let feedKey = PodcastIdentity.feedKey(feedURL)
        // Subscribing again is the newer statement about the same feed. The
        // record of the older removal goes now, not at the next reconcile:
        // both happening while the sync is off would otherwise leave two
        // statements about one feed with nothing to order them.
        if subscribed {
            var recorded = removalRecords()
            if recorded.removeValue(forKey: feedKey) != nil { saveRemovalRecords(recorded) }
        }
        note(cloudKey: UserChoiceCatalog.subscriptionPrefix + feedKey,
             value: subscribed ? .string(feedURL) : nil)
    }

    func noteFeedBlock(_ feedKey: String) {
        note(cloudKey: UserChoiceCatalog.feedBlockPrefix + feedKey, value: .bool(true))
    }

    /// The person hid a co-listened show, already in the list here: a
    /// statement of its own, and the whole list for builds without the
    /// statements, joined first with what such a build wrote there.
    func noteHiddenShow(_ feedKey: String) {
        note(cloudKey: UserChoiceCatalog.hiddenShowPrefix + feedKey, value: .bool(true))
        if !sharedMustStaySilent, syncEnabled(), followsTheAccount() { joinHiddenShows(listedIn: cloudBlob()) }
        noteScalar(key: AppStorageKeys.coListenedHidden, value: CoListenedHiddenStore.feedKeys(defaults: defaults).sorted())
    }

    /// Takes over the shows the document's whole list names: a build without
    /// the statements hid them. True when the list here grew.
    @discardableResult
    private func joinHiddenShows(listedIn blob: [String: Any]) -> Bool {
        guard case .stringList(let listed)? = UserChoiceEntry.from(plist: blob[AppStorageKeys.coListenedHidden])?.value else { return false }
        let joined = UserChoiceMerge.hiddenShows(here: CoListenedHiddenStore.feedKeys(defaults: defaults), listed: listed,
                                                 statement: { UserChoiceEntry.from(plist: blob[UserChoiceCatalog.hiddenShowPrefix + $0]) })
        return CoListenedHiddenStore.set(joined, defaults: defaults)
    }

    /// The feed's block mark went (`FeedBlockMark.clear`): its removal
    /// travels like the mark did.
    func noteFeedUnblock(_ feedKey: String) {
        note(cloudKey: UserChoiceCatalog.feedBlockPrefix + feedKey, value: nil)
    }

    /// `restates`: the same statement in another form, stamped right after
    /// the one that stands there; nothing where none stands.
    /// `isAnAct` marks what a person did again, a station heard or a term
    /// searched: its moment is the statement, also where the value is the
    /// one that stands there.
    private func note(cloudKey: String, value: UserChoiceValue?, restates: Bool = false, isAnAct: Bool = false) {
        if sharedMustStaySilent { return }
        guard !UserChoiceCatalog.carriesLogin(cloudKey: cloudKey) else { return }
        // A note right after a switch (the known servers of the sign-in)
        // hands the choices over first, or it would stamp the holder's.
        guard followsTheAccount() else { return }
        // Over stamps not read yet a note still stamps its own choice, on top
        // of what this run stamped before: its moment is the newest, and the
        // rows read later join without losing one (the run wins only where
        // it wrote).
        var stamps = localStamps() ?? stampsOfThisRun()
        var now = now()
        /// The statement kept for a later round: its event time survives,
        /// and a subscription removal is recorded.
        func keepForLater() {
            stamps[cloudKey] = now
            saveStamps(stamps)
            // For every other family the statement can be rebuilt from local
            // state when the switch goes on. A subscription REMOVAL cannot:
            // the reconcile refuses to derive one, on purpose. So it is
            // recorded here, or it is lost.
            if value == nil, cloudKey.hasPrefix(UserChoiceCatalog.subscriptionPrefix) {
                var recorded = removalRecords()
                recorded[String(cloudKey.dropFirst(UserChoiceCatalog.subscriptionPrefix.count))] = now
                saveRemovalRecords(recorded)
            }
        }
        guard syncEnabled() else {
            if !restates { keepForLater() }
            return
        }
        var blob = cloudBlob()
        // The document may hold the episode under its outward name; then the
        // statement is compared with it and written there.
        let names = episodeNames(of: cloudKey, value, in: blob)
        let documentKey = names.written(choice: cloudKey)
        var said: [String: UserChoiceEntry] = [:]
        // A sealed address is compared as what it opens to.
        let sealed = SealedFeedAddress.document(blob.filter { $0.key == cloudKey }, key: feedKey).opened
        for key in [cloudKey, documentKey] { said[key] = UserChoiceEntry.from(plist: sealed[key] ?? blob[key]) }
        let existing = names.choices(said) { $0 }[cloudKey]
        // An entry of an unknown kind is never "the same statement", also
        // not as a clear: the newer local statement replaces it.
        if let existing, !existing.unknownKind, existing.value == value, !isAnAct {
            // Same statement already in the cloud (adoption echo, or a
            // re-select of the same value): align the stamp, write nothing.
            // A fresh "now" here would re-stamp foreign knowledge as new.
            stamps[cloudKey] = max(stamps[cloudKey] ?? 0, existing.t)
            saveStamps(stamps)
            return
        }
        if restates {
            guard let existing, existing.value != nil else { return }
            now = max(stamps[cloudKey] ?? 0, existing.t) + 1
        }
        guard !isAdopting else {
            // A group echo during adoption (value differs only because the
            // echo raced the write): never stamp mechanics.
            return
        }
        // A statement that names an item of the music server waits for the
        // form like a round does, behind the echo and the adoption, which
        // stamp nothing: it is stamped here and travels with the first round
        // after the wait, rekeyed. Written now it would stand in the old
        // form, and nothing folds it later. The form is asked only when the
        // statement names such an item, so no other statement starts the
        // wait's clock.
        if Self.namesServerMusic(cloudKey: cloudKey, value: value), !idFormSettled() {
            Logger.library.notice("CHOICE note held: the music server's id form is not settled yet")
            keepForLater()
            return
        }
        stamps[cloudKey] = now
        saveStamps(stamps)
        blob[documentKey] = UserChoiceEntry(value: names.written(value, at: cloudKey), t: now).plist
        // The cap must hold on the PUSH path too. A foregrounded device can
        // note hundreds of rates without ever reconciling in between.
        if cloudKey.hasPrefix(AppStorageKeys.playbackRatePrefix) {
            pruneOverflow(&blob, itemIdMap)
        }
        saveBlob(blob)
    }

    // MARK: - The owner of the choices

    private static let shelfFamily = "choices"

    /// What rests for an account: the stored value of every key the family
    /// keeps (`restingKeys`) as property-list data, the recorded removals
    /// included. The stamps rest in their rows under the account's name
    /// (`stampRows`); a rest laid by an earlier build still carries them as
    /// a key, and they go to the rows when it comes back. Without the stamps
    /// the next round would derive the holder's keys as removals into the
    /// new account's document.
    nonisolated struct Resting: Codable, Equatable {
        var values: [String: Data]
    }

    /// Every key the family keeps on this device: the travelling scalars,
    /// the keys of the travelling families, the element-wise stores and the
    /// bookkeeping; and the title heard last and the stations heard most,
    /// which stay on this device but are one person's. The subscriptions are
    /// rows and follow on their own.
    func restingKeys() -> [String] {
        let stores = [RadioStore.favoritesKey, RadioStore.manualKey, RadioStore.recentsKey,
                      RadioStore.recentTimesKey, RadioStore.variantSelectionKey,
                      RadioStore.mostPlayedKey, RadioStore.playCountsKey, RecentSearches.storageKey,
                      AppStorageKeys.continueHiddenMarkers, AppStorageKeys.premiumMarkedFeeds,
                      AppStorageKeys.blockedFeedKeys, KnownServers.storeKey,
                      AppStorageKeys.playlistPlays, AppStorageKeys.heardLastItemId, Self.removalRecordKey]
        let families = defaults.dictionaryRepresentation().keys.filter { key in
            UserChoiceCatalog.travelingPrefixes.contains { key.hasPrefix($0) }
        }
        return Array(Set(UserChoiceCatalog.travelingScalars + stores + families)).sorted()
    }

    /// The choices as they lie, for the shelf.
    func restingChoices() throws -> Resting {
        var values: [String: Data] = [:]
        for key in restingKeys() {
            guard let raw = defaults.object(forKey: key) else { continue }
            values[key] = try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
        }
        return Resting(values: values)
    }

    /// Whether the choices belong to the account signed in now, handing
    /// them over first by the shelf's one rule (`RestingShelf.handOver`).
    /// False while they cannot be handed over; nothing then is noted or
    /// sent, since it would carry the holder's choices to the account.
    private func followsTheAccount(previous: String? = nil) -> Bool {
        guard let follower, let scope = identity() else { return true }
        if scope != follower.handedTo {
            // The document read before is the one of the account before: a
            // note must not compare against it, nor write it on.
            blobCache = nil
            // The subscriptions are rows of their store and read by this
            // family: they move first, or the round would read the holder's.
            guard subscriptionsFollow(scope, previous) else { return false }
        }
        guard let step = follower.follow(
            to: scope, previous: previous, unread: false, landing: .now,
            current: { try restingChoices() },
            replace: { rest, owner, _ in
                // The stamps of the owner coming in are its own rows; set
                // before the choices land, so an echo of the adoption aligns
                // against them.
                stampOwner = owner
                try replaceChoices(with: rest)
            }) else { return false }
        if step == .first, stampOwner != scope {
            // The first account takes the stock that is here, its stamps too.
            let here = stampRows.rows(stampOwner)
            stampRows.set(scope, here.merging(stampRows.rows(scope)) { _, own in own })
            stampRows.set(stampOwner, [:])
        }
        if step != .unread { stampOwner = scope }
        if step != .kept {
            Logger.library.notice("CHOICE owner \(String(describing: step), privacy: .public) keys=\(self.restingKeys().count)")
        }
        return true
    }

    /// The turn after a hand-over still owed: whoever takes a statement
    /// back asks here first, or the note would carry it to the new account.
    func settledOwnerTurn() -> Int {
        _ = settles()
        return ownerTurn
    }

    /// Settles a hand-over still owed. False while it cannot happen and the
    /// choices here are still those of another account. At a cold start the
    /// round only waits for the subscriptions to be read: the choices are
    /// the account's own then, and what the person does goes into them.
    func settles() -> Bool { sharedMustStaySilent || followsTheAccount() || holdsItsOwn() }

    /// Whether the choices here are the ones of the account signed in, or
    /// nobody's yet. A holder that does not read says no.
    private func holdsItsOwn() -> Bool {
        guard let follower, let scope = identity() else { return true }
        do {
            guard let holding = try follower.shelf.holding(of: follower.family) else { return true }
            return holding.owner == scope && !holding.replacing
        } catch {
            Logger.library.notice("CHOICE holder not read while held reason=\(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// The choices of the new owner replace the ones here, without a note:
    /// every key of the family leaves, the rest of the owner is written (none:
    /// every choice at its default). The address of the sync service just
    /// signed in stays known, no other of the holder's.
    private func replaceChoices(with incoming: Resting?) throws {
        let service = serviceAddress()
        var restored: [(String, Any)] = []
        for (key, data) in incoming?.values ?? [:] {
            let raw = try PropertyListSerialization.propertyList(from: data, format: nil)
            if key == Self.stampsKey {
                // A rest an earlier build laid: its stamps go to the rows of
                // the owner coming in, under any its rows already hold.
                let laid = raw as? [String: Double] ?? [:]
                stampRows.set(stampOwner, laid.merging(stampRows.rows(stampOwner)) { _, own in own })
                continue
            }
            restored.append((key, raw))
        }
        // Every key that leaves is a change too: the announcement names the
        // keys before and after, or a surface of a key that left keeps it.
        // A key without a value on either side did not change, and naming it
        // told the sources and the stations at every switch.
        func held() -> [String] { restingKeys().filter { defaults.object(forKey: $0) != nil } }
        let before = held()
        ownerTurn += 1
        for key in before { defaults.removeObject(forKey: key) }
        for (key, raw) in restored { defaults.set(raw, forKey: key) }
        if let service {
            KnownServers.remember(service, service: .maerSync, defaults: defaults)
        }
        let keys = Array(Set(before).union(held())).sorted()
        isAdopting = true
        NotificationCenter.default.post(name: PlayedTail.didChange, object: nil)
        NotificationCenter.default.post(name: .continueHiddenChanged, object: nil)
        NotificationCenter.default.post(name: .userChoicesAdopted, object: nil, userInfo: ["keys": keys])
        if keys.contains(AppStorageKeys.coListenedHidden) { NotificationCenter.default.post(name: .coListenedChanged, object: self) }
        if UserChoiceCatalog.touchesSources(keys) { sourcesAdopted() }
        // The lists of stations were written here, not through
        // `RadioStore.save`: the car and Start hear it all the same.
        if UserChoiceCatalog.touchesStations(keys) { NotificationCenter.default.post(name: .radioStationsChanged, object: nil) }
        isAdopting = false
        // After the adoption: during it every statement is dropped, and the
        // turn-off must travel; a turn-off changes the sources, so they hear it.
        if settlePodcastServers() { sourcesAdopted() }
    }

    /// After an adoption: the two podcast servers travel one by one, so two
    /// devices that each turned one side on hold both on, and both would
    /// write progress for the same show. The side with the older stamp goes
    /// off (`PodcastServerExclusivity.afterSync`), and the turn-off travels as
    /// a statement of its own with a new stamp: it runs after the adoption
    /// ended, since `note` drops every statement during it. Over stamps that
    /// could not be read nothing is decided. True when a side was turned off:
    /// the caller then announces the sources.
    private func settlePodcastServers() -> Bool {
        let gpodder = defaults.bool(forKey: AppStorageKeys.gpodderEnabled)
        let abs = defaults.bool(forKey: AppStorageKeys.absPodcastsEnabled)
        guard gpodder, abs else { return false }
        guard let stamps = localStamps() else {
            Logger.library.notice("CHOICE podcast servers both on, stamps unread: nothing decided")
            return false
        }
        guard let off = PodcastServerExclusivity.afterSync(
            gpodder: gpodder, abs: abs,
            gpodderStamp: stamps[AppStorageKeys.gpodderEnabled],
            absStamp: stamps[AppStorageKeys.absPodcastsEnabled]) else { return false }
        let key = off == .gpodder ? AppStorageKeys.gpodderEnabled : AppStorageKeys.absPodcastsEnabled
        defaults.set(false, forKey: key)
        noteScalar(key: key, value: false)
        Logger.library.notice("CHOICE podcast servers settled: \(LogId.of(key), privacy: .public) off, the other side was turned on later")
        return true
    }

    // MARK: - Reconcile

    /// The keys a round adopted, in the order the line names them; empty
    /// when it adopted nothing, and then nothing is said. Own stations
    /// adopted from another device count like every other list. Pure.
    nonisolated static func adoptedKeys(scalar: [String], favorites: Bool, searches: Bool, manualStations: Bool,
                                        recents: Bool, plays: Bool, hidden: Bool, premium: Bool,
                                        blocked: Bool = false, hiddenShows: Bool = false) -> [String] {
        var keys = scalar
        if favorites { keys.append("radioFavorites") }
        if searches { keys.append("recentSearches") }
        if manualStations { keys.append(RadioStore.manualKey) }
        if recents { keys.append("radioRecents") }
        if plays { keys.append("playlistPlays") }
        if hidden { keys.append("continueHiddenMarkers") }
        if premium { keys.append("premiumClassification") }
        if blocked { keys.append(AppStorageKeys.blockedFeedKeys) }
        if hiddenShows { keys.append(AppStorageKeys.coListenedHidden) }
        return keys
    }

    func reconcile() {
        if sharedMustStaySilent { return }
        guard syncEnabled() else { return }
        // Stamps nobody could read are unknown, not empty: the round waits
        // for them and runs once they are read.
        guard localStamps() != nil else {
            waitForStamps(then: { $0.reconcile() }, line: "CHOICE round held: the stamps are not read")
            return
        }
        // Another account than the choices' owner: its choices replace the
        // owner's first, or the round would carry them to it.
        guard followsTheAccount() else {
            Logger.library.notice("CHOICE round held: the choices wait for their owner")
            return
        }
        let signpost = PerfSignpost.syncRound(.userChoices, .local)
        defer { signpost.end() }
        // A reconcile asks the CLOUD, never the mirror. A foreign device may
        // have written since the last read (the mirror only spares the notes).
        carrier.takeOutSecrets()
        blobCache = nil
        // Choices keyed by the music server's ids wait while the form of
        // those ids is undecided (a new address before its first answer),
        // or the old and the new form of one item would stand side by side.
        // The wait ends (`idFormSettled`); it is asked only when such ids
        // are here, so a round without them starts no clock.
        // The stored values are walked once per round and the walk handed
        // on; only a rekey that moved something makes a second one. A
        // round used to walk the whole store three times.
        var domain = defaults.dictionaryRepresentation()
        guard let holdsServerIds = holdsServerMusicIds(domain: domain) else { return }
        if holdsServerIds, !idFormSettled() {
            Logger.library.notice("CHOICE round held: the music server's id form is not settled yet")
            return
        }
        let names = episodeNames(in: cloudBlob(), domain: domain, stamps: localStamps() ?? [:])
        let form = itemIdMap
        let map: (String) -> String = { names.own(form($0)) }
        if let rekeyed = rekeyLocalChoices(map, domain: domain), rekeyed.changed > 0 {
            domain = defaults.dictionaryRepresentation()
        }
        var blob = cloudBlob()
        // Read above; a round never runs over stamps nobody read.
        guard var stamps = localStamps() else { return }
        // Stations held here that do not encode: they say nothing.
        var notEncoded: Set<String> = []
        // Before the local entries are read, so that they go up as statements.
        var hiddenShowsTouched = joinHiddenShows(listedIn: blob)
        let localEntries = collectLocalEntries(stamps: stamps, domain: domain, notEncoded: &notEncoded)
            .filter { !names.isUnknown(choice: $0.key) }
        // Sealed addresses are opened for the decisions alone; the document
        // keeps every envelope as it came.
        let sealed = SealedFeedAddress.document(blob, key: feedKey)
        SealedFeedAddress.say(sealed)
        sealedFeedsRead(sealed.needsPassword)
        // Counted as found, before the merge: whether a subscription is in
        // the document at all, whether this device follows it, and what the
        // merge decides for each one it does not follow.
        let count = UserChoiceMerge.subscriptionCount(local: localSubscriptions().map { Set($0.keys) },
                                                      localEntries: localEntries, blob: sealed.over(blob))
        Logger.library.notice("CHOICE subscriptions local=\(count.local.map(String.init) ?? "unknown", privacy: .public) document=\(count.document) removed=\(count.removed) unheld=\(count.unheld.map(String.init) ?? "unknown", privacy: .public) adopt=\(count.adopt) push=\(count.push) stampOnly=\(count.stampOnly) none=\(count.none)")

        var blobChanged = false
        // Retired choices leave the document and the stamps before anything
        // is decided, so none of them is adopted, pushed or tombstoned.
        let retired = blob.keys.filter(UserChoiceCatalog.isRetired)
        for key in retired { blob.removeValue(forKey: key) }
        if !retired.isEmpty {
            blobChanged = true
            Logger.library.notice("CHOICE retired document=\(retired.count)")
        }
        // So does a known server whose key holds a login, as a value or as a
        // removal. An earlier build that holds the entry keeps it: it does
        // not hear of a removal, and puts its key back until it updates.
        let logins = blob.keys.filter { UserChoiceCatalog.carriesLogin(cloudKey: $0) && !loginKeysGone.contains($0) }
        for key in logins { blob.removeValue(forKey: key) }
        if !logins.isEmpty {
            blobChanged = true
            Logger.library.notice("CHOICE known servers with a login taken out of the document count=\(logins.count)")
        }
        // A station another build or an update without sync left with its
        // sign-in: said again without it, right after what stands there, so
        // every device takes it. Each round looks, not only the update's own
        // step: the switch may have been off then, or another account here.
        let signedIn = StationStatement.bared(in: blob) { Self.stationValue($0, encode: stationEncode) }
        for (key, entry) in signedIn { blob[key] = UserChoiceEntry(value: entry.value, t: entry.t + 1).plist }
        if !signedIn.isEmpty {
            blobChanged = true
            Logger.library.notice("CHOICE stations with a sign-in said again without it count=\(signedIn.count)")
        }
        for key in stamps.keys where UserChoiceCatalog.isRetired(key) || UserChoiceCatalog.carriesLogin(cloudKey: key) {
            stamps.removeValue(forKey: key)
        }
        var adoptedScalarKeys: [String] = []
        var adoptedFavorites: [(station: RadioStation, t: Double)] = []
        var removedFavoriteIds: [String] = []
        var searchesTouched = false
        var manualStationsTouched = false
        var recentsTouched = false
        var hiddenTouched = false
        var premiumTouched = false
        var blockedTouched = false
        var playsTouched = false
        pendingSubscriptionsAdded = []
        pendingSubscriptionsRemoved = []

        // The document read with its item ids in the form this device keeps;
        // an old key stays in it untouched (see `NavidromeRekey.foldedChoices`).
        // An outward name is read as its episode, and one nobody knows here
        // is not seen (`EpisodeNames.choices`).
        let cloud = names.choices(sealed.over(blob).compactMapValues(UserChoiceEntry.from(plist:)), form)
        let allKeys = Set(cloud.keys).union(localEntries.keys)
        // Only what travels is taken. A statement under a key of this
        // device or of the machine, or of a family this build does not know
        // (a foreign or a later client), never takes the device's value and
        // never becomes a stamp; the document keeps it as it is, as it keeps
        // a statement of an unknown kind. The same check as the tombstones.
        var passedOver = 0
        for key in allKeys {
            guard isTravelingCloudKey(key) else {
                passedOver += 1
                continue
            }
            // Settled below, once the statements are taken.
            if key == AppStorageKeys.coListenedHidden { continue }
            let cloudEntry = cloud[key]
            // Only a statement newer than the station's own moment takes it.
            if notEncoded.contains(key), let cloudEntry, cloudEntry.t <= stamps[key] ?? 0 { continue }
            let decision = UserChoiceMerge.decide(local: localEntries[key], cloud: cloudEntry)
            // A pointer to an episode this device does not know waits in the
            // document; only a newer own one goes over it.
            if let cloudEntry, names.pointsToUnknown(cloudEntry, at: key) {
                guard case .push = decision else { continue }
            }
            switch decision {
            case .none:
                continue
            case .push(let t):
                let documentKey = names.written(choice: key)
                // Never over a newer statement under the outward name, also
                // when the episode could not be placed.
                if documentKey != key, let there = UserChoiceEntry.from(plist: blob[documentKey]), there.t > t { continue }
                blob[documentKey] = UserChoiceEntry(value: names.written(localEntries[key]?.value, at: key), t: t).plist
                blobChanged = true
            case .adoptStampOnly:
                if let cloudEntry { stamps[key] = cloudEntry.t }
            case .adopt:
                guard let cloudEntry else { continue }
                // A leftover of the test harness never becomes a person's
                // choice: dropped here, and its tombstone goes into THIS
                // round's document and stamps, so the other device loses it
                // too. Written beside them, it was saved over by the round's
                // own copy whenever the round wrote.
                if UserChoiceCatalog.isHarnessSeed(cloudKey: key) {
                    dropHarnessSeed(cloudKey: key, removedFavoriteIds: &removedFavoriteIds,
                                    recentsTouched: &recentsTouched)
                    let moment = now()
                    blob[key] = UserChoiceEntry(value: nil, t: moment).plist
                    stamps[key] = moment
                    blobChanged = true
                    continue
                }
                // A list's moment: the moments are built again from the
                // document below, as the stations are.
                if key.hasPrefix(UserChoiceCatalog.playlistPlayPrefix) {
                    playsTouched = true
                    stamps[key] = cloudEntry.t
                    continue
                }
                if apply(cloudEntry, forCloudKey: key,
                         adoptedScalarKeys: &adoptedScalarKeys,
                         adoptedFavorites: &adoptedFavorites,
                         removedFavoriteIds: &removedFavoriteIds,
                         searchesTouched: &searchesTouched,
                         manualStationsTouched: &manualStationsTouched,
                         recentsTouched: &recentsTouched,
                         hiddenTouched: &hiddenTouched,
                         premiumTouched: &premiumTouched,
                         blockedTouched: &blockedTouched,
                         hiddenShowsTouched: &hiddenShowsTouched) {
                    stamps[key] = cloudEntry.t
                    // A statement the document carries only under an older
                    // item id (folded above) gets its entry under this one,
                    // but the id is not laid open beside its outward name.
                    if blob[names.written(choice: key)] == nil {
                        blob[key] = cloudEntry.plist
                        blobChanged = true
                    }
                }
            }
        }

        // The whole list of the hidden shows repeats what the statements left.
        let hiddenList = AppStorageKeys.coListenedHidden
        let listHere = UserChoiceMerge.localEntry(value: UserChoiceValue.from(plist: defaults.object(forKey: hiddenList)),
                                                  stamp: stamps[hiddenList])
        switch UserChoiceMerge.decideRepeated(local: listHere, cloud: cloud[hiddenList]) {
        case .push(let t):
            blob[hiddenList] = UserChoiceEntry(value: listHere?.value, t: t).plist
            stamps[hiddenList] = t
            blobChanged = true
        case .adoptStampOnly:
            stamps[hiddenList] = cloud[hiddenList]?.t
        case .adopt, .none:
            break
        }

        // Apply the collected family effects in one pass each.
        if !adoptedFavorites.isEmpty || !removedFavoriteIds.isEmpty {
            var list = RadioStore.favorites(defaults: defaults)
            list.removeAll { removedFavoriteIds.contains($0.id) }
            list = UserChoiceMerge.favoritesAppending(local: list, adopted: adoptedFavorites)
            RadioStore.replaceFavorites(list, defaults: defaults)
        }
        if searchesTouched {
            rebuildSearchList(blob: blob)
        }
        if recentsTouched {
            rebuildRecentStations(blob: blob)
        }
        if playsTouched {
            let elements = blob.compactMap { key, raw -> (id: String, entry: UserChoiceEntry)? in
                guard key.hasPrefix(UserChoiceCatalog.playlistPlayPrefix),
                      let entry = UserChoiceEntry.from(plist: raw) else { return nil }
                return (String(key.dropFirst(UserChoiceCatalog.playlistPlayPrefix.count)), entry)
            }
            // A table of a later build's form stays as it is: written over,
            // that build would find its moments gone.
            if PlaylistPlays.isOfAnotherForm(defaults.object(forKey: AppStorageKeys.playlistPlays)) {
                Logger.library.error("PLAYS moments not adopted: the stored moments have a form this build does not read")
            } else {
                CorruptStore.setAsideUnlessTable(of: Double.self, defaultsKey: AppStorageKeys.playlistPlays, defaults: defaults, label: "PLAYLIST moments")
                defaults.set(PlaylistPlays.merged(elements: elements), forKey: AppStorageKeys.playlistPlays)
            }
        }
        // Subscriptions offered in this pass: handed over once, the store
        // follows the feeds in the background and writes the sync history
        // from what really happened (followed, removed, waiting for a
        // login), not from what was offered.
        let subscriptionsAdded = pendingSubscriptionsAdded
        let subscriptionsRemoved = pendingSubscriptionsRemoved
        pendingSubscriptionsAdded = []
        pendingSubscriptionsRemoved = []
        if !subscriptionsAdded.isEmpty || !subscriptionsRemoved.isEmpty {
            // Said, because a missing adopter drops the offer without a trace.
            Logger.library.notice("CHOICE subscriptions offered=\(subscriptionsAdded.count) left=\(subscriptionsRemoved.count) adopter=\(self.subscriptionAdopter == nil ? "none" : "set", privacy: .public)")
            subscriptionAdopter?(subscriptionsAdded, subscriptionsRemoved)
        }

        if passedOver > 0 {
            Logger.library.notice("CHOICE passed over document=\(passedOver): keys that do not travel")
        }
        let beforePrune = blob.count
        pruneOverflow(&blob, map)
        if blobChanged || blob.count != beforePrune {
            saveBlob(blob)
            carrier.flush()
        }
        if !logins.isEmpty {
            // Gone only where the carrier took it: before its first whole
            // fetch CloudKit removes nothing, and the next round asks again.
            let held = carrier.loadBlob()
            loginKeysGone.formUnion(logins.filter { held[$0] == nil })
        }
        saveStamps(stamps)
        // A recorded removal that the cloud now carries has been said. Kept
        // any longer it would be re-stated on every reconcile forever.
        let recorded = removalRecords()
        if !recorded.isEmpty {
            var cloudRemovalTimes: [String: Double] = [:]
            for (key, plist) in blob where key.hasPrefix(UserChoiceCatalog.subscriptionPrefix) {
                guard let entry = UserChoiceEntry.from(plist: plist), entry.value == nil,
                      !entry.unknownKind else { continue }
                cloudRemovalTimes[String(key.dropFirst(UserChoiceCatalog.subscriptionPrefix.count))] = entry.t
            }
            let settled = SubscriptionRemovalRecord.settled(recorded: recorded,
                                                            cloudRemovalTimes: cloudRemovalTimes)
            if !settled.isEmpty {
                saveRemovalRecords(recorded.filter { !settled.contains($0.key) })
            }
        }

        let keys = Self.adoptedKeys(scalar: adoptedScalarKeys,
                                    favorites: !adoptedFavorites.isEmpty || !removedFavoriteIds.isEmpty,
                                    searches: searchesTouched, manualStations: manualStationsTouched,
                                    recents: recentsTouched, plays: playsTouched, hidden: hiddenTouched,
                                    premium: premiumTouched, blocked: blockedTouched, hiddenShows: hiddenShowsTouched)
        if !keys.isEmpty {
            if keys.contains(where: { $0 == PlayedTail.generalKey || $0.hasPrefix(PlayedTail.prefix) }) {
                NotificationCenter.default.post(name: PlayedTail.didChange, object: nil)
            }
            Logger.library.notice("CHOICE sync adopted: \(keys.map(LogId.of).joined(separator: " "), privacy: .public)")
            isAdopting = true
            // The listening rows recompute on this notification; an adopted
            // station, list moment or removal in "Listen Again" is the same
            // class of change. Sent by this sync, so a witness can tell it.
            if hiddenTouched || recentsTouched || playsTouched {
                NotificationCenter.default.post(name: .continueHiddenChanged, object: self)
            }
            if hiddenShowsTouched { NotificationCenter.default.post(name: .coListenedChanged, object: self) }
            NotificationCenter.default.post(name: .userChoicesAdopted, object: nil,
                                            userInfo: ["keys": keys])
            if UserChoiceCatalog.touchesSources(keys) { sourcesAdopted() }
            isAdopting = false
            // After the adoption, so the turn-off travels (`note` drops
            // every statement while `isAdopting` holds); the sources hear it.
            if settlePodcastServers() { sourcesAdopted() }
        }
    }

    /// Applies one adopted statement. Returns false when the adoption is
    /// refused (the standby guard). The stamp must then stay untouched so
    /// the entry is re-judged on every reconcile.
    private func apply(_ entry: UserChoiceEntry, forCloudKey key: String,
                       adoptedScalarKeys: inout [String],
                       adoptedFavorites: inout [(station: RadioStation, t: Double)],
                       removedFavoriteIds: inout [String],
                       searchesTouched: inout Bool,
                       manualStationsTouched: inout Bool,
                       recentsTouched: inout Bool,
                       hiddenTouched: inout Bool,
                       premiumTouched: inout Bool,
                       blockedTouched: inout Bool,
                       hiddenShowsTouched: inout Bool) -> Bool {
        // A leftover of the test harness never comes here: the round drops
        // it and writes its tombstone into its own document first.
        if key.hasPrefix(UserChoiceCatalog.recentStationPrefix) {
            recentsTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.favoritePrefix) {
            let id = String(key.dropFirst(UserChoiceCatalog.favoritePrefix.count))
            switch StationStatement.read(entry.value) {
            case .station(let station): adoptedFavorites.append((station, entry.t))
            case .tombstone: removedFavoriteIds.append(id)
            case .unreadable:
                // Unreadable is never empty: the favourite stays as it is here.
                Logger.library.error("CHOICE favourite statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
            }
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.manualStationPrefix) {
            let id = String(key.dropFirst(UserChoiceCatalog.manualStationPrefix.count))
            switch StationStatement.read(entry.value) {
            case .station(let station): RadioStore.addManualAdopted(station, defaults: defaults)
            case .tombstone: RadioStore.removeManual(id, defaults: defaults)
            case .unreadable:
                // Unreadable is never empty: the station stays as it is here.
                Logger.library.error("CHOICE own station statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
                return true
            }
            manualStationsTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.variantPrefix) {
            let variantKey = String(key.dropFirst(UserChoiceCatalog.variantPrefix.count))
            // A chosen stream is a statement of one kind, text.
            switch ChoiceStatement.read(entry, \.text) {
            case .value(let url): RadioStore.setSelectedVariantAdopted(key: variantKey, streamURL: url, defaults: defaults)
            case .tombstone: RadioStore.setSelectedVariantAdopted(key: variantKey, streamURL: nil, defaults: defaults)
            case .unreadable:
                // Unreadable is never empty: the chosen stream stays as it is here.
                Logger.library.error("CHOICE chosen stream statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
            }
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.searchPrefix) {
            searchesTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.hiddenPrefix) {
            let id = String(key.dropFirst(UserChoiceCatalog.hiddenPrefix.count))
            var markers = ContinueHiddenStore.markers(defaults: defaults)
            switch ChoiceStatement.read(entry, \.number) {
            case .value(let marker): markers[id] = marker
            case .tombstone: markers.removeValue(forKey: id)
            case .unreadable:
                // Unreadable is never empty: the marker stays as it is here.
                Logger.library.error("CHOICE hidden marker statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
                return true
            }
            setMarkers(markers)
            hiddenTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.premiumMarkPrefix) {
            let feed = String(key.dropFirst(UserChoiceCatalog.premiumMarkPrefix.count))
            adoptMembership(feed, present: entry.value != nil,
                            listKey: AppStorageKeys.premiumMarkedFeeds)
            premiumTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.feedBlockPrefix) {
            let feed = String(key.dropFirst(UserChoiceCatalog.feedBlockPrefix.count))
            adoptMembership(feed, present: entry.value != nil,
                            listKey: AppStorageKeys.blockedFeedKeys)
            blockedTouched = true
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.hiddenShowPrefix) {
            let feed = String(key.dropFirst(UserChoiceCatalog.hiddenShowPrefix.count))
            var hidden = CoListenedHiddenStore.feedKeys(defaults: defaults)
            if entry.value != nil { hidden.insert(feed) } else { hidden.remove(feed) }
            if CoListenedHiddenStore.set(hidden, defaults: defaults) { hiddenShowsTouched = true }
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.subscriptionPrefix) {
            // A device with a podcast server applies the family too and
            // hands the change on to its server through the next gpodder
            // round; the family and the server say the same thing. The
            // refusal that stood here made the two drift: an unsubscribe on
            // the device without a server reached this one and was ignored,
            // so gpodder kept the feed while the other device had left it.
            let feedKey = String(key.dropFirst(UserChoiceCatalog.subscriptionPrefix.count))
            switch ChoiceStatement.read(entry, \.text) {
            case .value(let feedURL):
                // Offered to the store, which follows the feed later in the
                // background. NOT stamped here: a stamp means "this device
                // holds that statement", and it does not until the feed
                // loaded. Until then the statement is offered again on every
                // reconcile (the store skips what it already has or is
                // fetching), and a failed feed never turns into a stamp
                // without a value.
                pendingSubscriptionsAdded.append((feedURL, entry.t))
                return false
            case .tombstone:
                pendingSubscriptionsRemoved.append(feedKey)
            case .unreadable:
                // Unreadable is never empty: the subscription stays as it is here.
                Logger.library.error("CHOICE subscription statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
            }
            return true
        }
        if key.hasPrefix(UserChoiceCatalog.knownServerPrefix) {
            // `<service>|<url>` ⇒ the date it worked. The address is offered
            // under the field on this device; nothing connects until the
            // person signs in here.
            let id = String(key.dropFirst(UserChoiceCatalog.knownServerPrefix.count))
            guard let separator = id.firstIndex(of: "|"),
                  let service = KnownServer.Service(rawValue: String(id[..<separator])) else { return false }
            let url = String(id[id.index(after: separator)...])
            switch ChoiceStatement.read(entry, \.number) {
            case .value(let at):
                KnownServers.remember(url, service: service, now: at, defaults: defaults)
            case .tombstone:
                // The one forget of a removal by hand: the server's headers
                // leave the keychain with it, so none stays behind and the
                // header table does not bring the server back.
                // The tombstone takes the moment of the statement, as any
                // arrival does: headers set again after it stay.
                ServerHeaders.forget(KnownServer(url: url, service: service, lastSuccessAt: 0), defaults: defaults, at: entry.t)
            case .unreadable:
                // Unreadable is never empty: the server and its headers stay,
                // credentials leave only by the person's hand. The line names
                // the service, never the address.
                Logger.library.error("CHOICE known server statement unreadable, kept service=\(service.rawValue, privacy: .public)")
            }
            return true
        }
        // Scalar (static or dynamic-prefix) key.
        if key == AppStorageKeys.lastPlayedItemId, case .string(let id)? = entry.value,
           PlayerCoordinator.standbyCountsAsFinished(ListeningStore.mark(id, in: defaults)) {
            // Applied to adoption: a pointer that is finished by
            // local numbers is never adopted. And never stamps, so a later
            // un-finish re-offers it.
            return false
        }
        if let value = entry.value {
            defaults.set(value.plist, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        // The region's merged query names are a derived cache of the OLD
        // region. An adopted state must not query with them (the display
        // name works as fallback until the region is re-chosen).
        if key == AppStorageKeys.radioRegionState {
            defaults.removeObject(forKey: AppStorageKeys.radioRegionQueryNames)
        }
        adoptedScalarKeys.append(key)
        return true
    }

    /// Removes a seeded entry here; its tombstone the round writes into
    /// its own document. The station families are the ones a seed
    /// reached; the log names what went, never a value.
    private func dropHarnessSeed(cloudKey key: String,
                                 removedFavoriteIds: inout [String],
                                 recentsTouched: inout Bool) {
        if key.hasPrefix(UserChoiceCatalog.favoritePrefix) {
            removedFavoriteIds.append(String(key.dropFirst(UserChoiceCatalog.favoritePrefix.count)))
        } else if key.hasPrefix(UserChoiceCatalog.recentStationPrefix) {
            let id = String(key.dropFirst(UserChoiceCatalog.recentStationPrefix.count))
            RadioStore.removeRecent(id: id, defaults: defaults)
            recentsTouched = true
        }
        let manual = RadioStore.manualStations(defaults: defaults)
        for station in manual where UserChoiceCatalog.isHarnessSeed(id: station.id) {
            RadioStore.removeManual(station.id, defaults: defaults)
        }
        // The family only: the key can carry what a person entered.
        let family = UserChoiceCatalog.family(ofCloudKey: key) ?? "none"
        Logger.library.notice("CHOICE seed entry dropped family=\(family, privacy: .public)")
    }

    private func setMarkers(_ markers: [String: Double]) {
        let key = AppStorageKeys.continueHiddenMarkers
        CorruptStore.setAsideUnlessTable(of: Double.self, defaultsKey: key, defaults: defaults, label: "CONTINUE hidden")
        defaults.set(markers, forKey: key)
    }

    private func adoptMembership(_ element: String, present: Bool, listKey: String) {
        var set = Set(AppStorageKeys.stringArray(listKey, defaults: defaults) ?? [])
        if present { set.insert(element) } else { set.remove(element) }
        CorruptStore.setAsideUnlessTexts(defaultsKey: listKey, defaults: defaults, label: "CHOICE list \(listKey)")
        defaults.set(Array(set).sorted(), forKey: listKey)
    }

    /// A station's entry among the local choices. A station that does not
    /// encode makes no entry: read as nil with its stamp it would go out as
    /// a tombstone and clear the favourite, or the station entered by hand,
    /// on every other device.
    nonisolated static func stationEntry(_ station: RadioStation, stamp: Double?,
                                         encode: (RadioStation) throws -> Data = encodeStation) -> UserChoiceEntry? {
        stationValue(station, encode: encode).flatMap { UserChoiceMerge.localEntry(value: $0, stamp: stamp) }
    }

    /// The local truth as cloud-shaped entries: travelling scalars, dynamic
    /// families and the element-wise groups.
    private func collectLocalEntries(stamps: [String: Double], domain: [String: Any],
                                     notEncoded: inout Set<String>) -> [String: UserChoiceEntry] {
        var out: [String: UserChoiceEntry] = [:]
        func add(_ key: String, _ value: UserChoiceValue?) {
            if let entry = UserChoiceMerge.localEntry(value: value, stamp: stamps[key]) {
                out[key] = entry
            }
        }
        // A local value of a kind the choices cannot carry makes no entry:
        // read as nil it would go out as a tombstone and clear the key on
        // every other device.
        var unknownKinds: Set<String> = []
        func addRead(_ key: String, _ raw: Any?) {
            let read = UserChoiceValue.read(plist: raw)
            if read.unknown { unknownKinds.insert(key) } else { add(key, read.value) }
        }
        for key in UserChoiceCatalog.travelingScalars {
            addRead(key, defaults.object(forKey: key))
        }
        let walk = PerfSignpost.walkChoices()
        let walkStarted = ContinuousClock.now
        for (key, raw) in domain {
            guard UserChoiceCatalog.travelingPrefixes.contains(where: { key.hasPrefix($0) })
            else { continue }
            addRead(key, raw)
        }
        walk.end()
        Logger.library.notice("STARTUP walk=choices ms=\(Int((ContinuousClock.now - walkStarted) / .milliseconds(1)))")
        if !unknownKinds.isEmpty {
            Logger.library.error("CHOICE local values of an unknown kind kept out count=\(unknownKinds.count)")
        }
        // A seeded station never travels out either: the harness's leftovers
        // stay inside the device that ran it.
        for station in RadioStore.favorites(defaults: defaults)
        where !UserChoiceCatalog.isHarnessSeed(id: station.id) {
            let key = UserChoiceCatalog.favoritePrefix + station.id
            if let entry = Self.stationEntry(station, stamp: stamps[key], encode: stationEncode) { out[key] = entry } else { notEncoded.insert(key) }
        }
        // The chosen stream variant of a station, one statement per key.
        for (key, url) in RadioStore.allVariantSelections(defaults: defaults) {
            add(UserChoiceCatalog.variantPrefix + key, .string(url))
        }
        // Stations entered by hand travel element by element, like the
        // favourites.
        for station in RadioStore.manualStations(defaults: defaults)
        where !UserChoiceCatalog.isHarnessSeed(id: station.id) {
            let key = UserChoiceCatalog.manualStationPrefix + station.id
            if let entry = Self.stationEntry(station, stamp: stamps[key], encode: stationEncode) { out[key] = entry } else { notEncoded.insert(key) }
        }
        // The last-heard stations, stamped with their play moment: the
        // stamp when the play noted, else the ring's own time for stock
        // from before the family (never 0 for a station that has a time).
        let recentTimes = RadioStore.recentTimes(defaults: defaults)
        for station in RadioStore.recents(defaults: defaults)
        where !UserChoiceCatalog.isHarnessSeed(id: station.id) {
            let key = UserChoiceCatalog.recentStationPrefix + station.id
            let stamp = stamps[key] ?? recentTimes[station.id].map { $0 * 1000 }
            if let entry = Self.stationEntry(station, stamp: stamp, encode: stationEncode) { out[key] = entry } else { notEncoded.insert(key) }
        }
        // When each list was last heard, stamped like the stations: the
        // note's stamp, else the moment itself.
        for (id, moment) in PlaylistPlaysStore.moments(defaults: defaults) {
            let key = UserChoiceCatalog.playlistPlayPrefix + id
            if let entry = UserChoiceMerge.localEntry(value: .double(moment), stamp: stamps[key] ?? moment) {
                out[key] = entry
            }
        }
        for term in RecentSearches.list(defaults: defaults) {
            add(UserChoiceCatalog.searchPrefix + term, .bool(true))
        }
        for (id, marker) in ContinueHiddenStore.markers(defaults: defaults) {
            add(UserChoiceCatalog.hiddenPrefix + id, .double(marker))
        }
        for feed in AppStorageKeys.stringArray(AppStorageKeys.premiumMarkedFeeds, defaults: defaults) ?? [] {
            add(UserChoiceCatalog.premiumMarkPrefix + feed, .bool(true))
        }
        for feed in AppStorageKeys.stringArray(AppStorageKeys.blockedFeedKeys, defaults: defaults) ?? [] {
            add(UserChoiceCatalog.feedBlockPrefix + feed, .bool(true))
        }
        for feed in CoListenedHiddenStore.feedKeys(defaults: defaults) {
            add(UserChoiceCatalog.hiddenShowPrefix + feed, .bool(true))
        }
        for server in KnownServers.all(defaults: defaults) {
            add(UserChoiceCatalog.knownServerPrefix + server.id, .double(server.lastSuccessAt))
        }
        // The subscriptions, only once the store has loaded: an unloaded
        // store would read as "unsubscribed everything" and the stamps
        // below would turn every subscription into a tombstone.
        let subscriptions = localSubscriptions()
        for (feedKey, feedURL) in subscriptions ?? [:] {
            add(UserChoiceCatalog.subscriptionPrefix + feedKey, .string(feedURL))
        }
        // Keys the person deliberately CLEARED leave no value. Their stamp is
        // the only trace, and it must travel as a tombstone. This holds for
        // families whose local stock is complete the moment it is read.
        // The subscriptions are NOT such a family: "not in the store" also
        // means "not adopted yet" or "feed failed to load", and a derived
        // tombstone would bury the other device's subscription for the
        // whole account. A subscription tombstone comes from the person's
        // unsubscribe only (`noteSubscription(subscribed: false)`).
        // A key that holds a value of an unknown kind is not cleared either,
        // nor is a station that does not encode.
        let heldBack = unknownKinds.union(notEncoded)
        for (key, _) in stamps where out[key] == nil && isTravelingCloudKey(key) && !heldBack.contains(key) {
            if key.hasPrefix(UserChoiceCatalog.subscriptionPrefix) { continue }
            // Nor the speed of a book: nobody clears one, so a stamp alone is
            // what an earlier version left when it cleaned the speed away. As
            // no statement it takes the speed another device still has.
            if UserChoiceMerge.isSpeedOfABook(key) { continue }

            out[key] = UserChoiceEntry(value: nil, t: stamps[key] ?? 0)
        }
        // The RECORDED removals, in place of the derivation refused above. A
        // feed that is subscribed again drops out here, so a re-subscribe made
        // while the sync was off is not undone by its own predecessor.
        let subscribedKeys = Set((subscriptions ?? [:]).keys)
        for (feedKey, t) in SubscriptionRemovalRecord.pending(recorded: removalRecords(),
                                                              subscribedKeys: subscribedKeys) {
            let key = UserChoiceCatalog.subscriptionPrefix + feedKey
            if out[key] == nil { out[key] = UserChoiceEntry(value: nil, t: t) }
        }
        return out
    }

    private func isTravelingCloudKey(_ key: String) -> Bool {
        alsoTravels(key) || UserChoiceCatalog.travels(cloudKey: key)
    }

    /// Rebuilds the local recent-searches list from the merged element state
    /// (newest event first, capped). Order is time-derived here, unlike the
    /// favorites row.
    private func rebuildSearchList(blob: [String: Any]) {
        let localOrder = RecentSearches.list(defaults: defaults)
        var elements: [(String, UserChoiceEntry)] = []
        for (key, raw) in blob where key.hasPrefix(UserChoiceCatalog.searchPrefix) {
            guard let entry = UserChoiceEntry.from(plist: raw) else { continue }
            elements.append((String(key.dropFirst(UserChoiceCatalog.searchPrefix.count)), entry))
        }
        let merged = UserChoiceMerge.mergedSearches(
            elements: elements.map { (term: $0.0, entry: $0.1) },
            localOrder: localOrder, cap: RecentSearches.cap)
        CorruptStore.setAsideUnlessTexts(defaultsKey: RecentSearches.storageKey, defaults: defaults, label: "SEARCH recent terms")
        defaults.set(merged, forKey: RecentSearches.storageKey)
    }

    /// The last-heard ring from the blob: both devices' plays, newest
    /// first, capped like the local ring, removals gone.
    /// A statement this build cannot read keeps the station heard here.
    private func rebuildRecentStations(blob: [String: Any]) {
        let prefix = UserChoiceCatalog.recentStationPrefix
        let statements = blob.compactMap { key, raw -> (id: String, entry: UserChoiceEntry?)? in
            guard key.hasPrefix(prefix) else { return nil }
            return (String(key.dropFirst(prefix.count)), UserChoiceEntry.from(plist: raw))
        }
        let local = RadioStore.recents(defaults: defaults)
        let read = UserChoiceMerge.recentElements(statements: statements, local: local,
                                                  localTimesMs: RadioStore.recentTimes(defaults: defaults).mapValues { $0 * 1000 })
        for key in read.unreadable.map({ prefix + $0 }) {
            Logger.library.error("CHOICE recent station statement unreadable, kept key=\(LogId.of(key), privacy: .public)")
        }
        let merged = UserChoiceMerge.mergedRecents(elements: read.elements,
                                                   localOrder: local.map(\.id),
                                                   cap: RadioStore.recentsCap)
        RadioStore.replaceRecents(merged.map(\.station),
                                  times: Dictionary(merged.map { ($0.station.id, $0.t / 1000) },
                                                    uniquingKeysWith: { a, _ in a }),
                                  defaults: defaults)
    }

    private func pruneOverflow(_ blob: inout [String: Any], _ map: (String) -> String) {
        let rates = blob.compactMap { key, raw -> (String, Double)? in
            guard key.hasPrefix(AppStorageKeys.playbackRatePrefix),
                  let entry = UserChoiceEntry.from(plist: raw) else { return nil }
            return (key, entry.t)
        }
        for key in UserChoiceMerge.overflowKeys(
            entries: rates.map { (key: $0.0, t: $0.1) },
            cap: UserChoiceCatalog.playbackRateCap,
            statement: { NavidromeRekey.choiceKey($0, map) }) {
            blob.removeValue(forKey: key)
        }
    }

    // MARK: - The outward names of episodes

    /// The names of a round: every episode the document names, by a key or
    /// by the pointer to the last title, and what this device holds. A
    /// cleared choice is held as its stamp alone.
    private func episodeNames(in blob: [String: Any], domain: [String: Any], stamps: [String: Double]) -> EpisodeNames {
        let last = AppStorageKeys.lastPlayedItemId
        let held = domain.keys.compactMap(NavidromeRekey.choiceItemId)
            + stamps.keys.compactMap(NavidromeRekey.choiceItemId)
            + Array(ContinueHiddenStore.markers(defaults: defaults).keys)
            + [defaults.string(forKey: last)].compactMap { $0 }
        return episodes.names(in: EpisodeNames.ids(inChoices: blob), device: held, family: Self.shelfFamily) { [weak self] in self?.reconcile() }
    }

    /// The names one statement can meet: its own episode's, where the
    /// document holds it at any choice, as a round finds it. A note comes
    /// with every action, so only the keys that can name this episode are
    /// asked for; the pointer to the last title asks the whole document.
    private func episodeNames(of key: String, _ value: UserChoiceValue?, in blob: [String: Any]) -> EpisodeNames {
        let own = EpisodeNames.ids(in: key, UserChoiceEntry(value: value, t: 0))
        let named = own.compactMap(OutwardEpisodeName.of).flatMap { name in NavidromeRekey.itemKeyedChoicePrefixes.map { $0 + name } }
        let keys = [key] + (named.isEmpty ? [] : named + NavidromeRekey.itemValuedChoices)
        var said: [String: Any] = [:]
        for key in keys { said[key] = blob[key] }
        let asked = NavidromeRekey.itemValuedChoices.contains(key) ? blob : said
        return EpisodeNames(document: EpisodeNames.ids(inChoices: asked), known: { own })
    }

    // MARK: - Navidrome's new ids

    /// Whether a choice here names an item of the music server, in the set
    /// `rekeyLocalChoices` moves: the pointer to the last item, and the
    /// item-keyed choices with their stamps and hidden markers.
    /// Nil while the stamps are not read: a removed choice lives only as a
    /// stamp, so without them the answer would be a guess.
    func holdsServerMusicIds(domain: [String: Any]? = nil) -> Bool? {
        if let last = defaults.string(forKey: AppStorageKeys.lastPlayedItemId), SubsonicProvider.owns(itemId: last) { return true }
        guard let stamps = localStamps() else {
            Logger.library.notice("CHOICE music ids not asked: the stamps are not read")
            return nil
        }
        let held = heldItemChoices(stamps: stamps, markers: ContinueHiddenStore.markers(defaults: defaults), domain: domain)
        return held.keys.contains { NavidromeRekey.choiceItemId($0).map(SubsonicProvider.owns(itemId:)) == true }
    }

    /// Whether a statement names an item of the music server: by its key,
    /// or as the pointer to the last item by its value.
    private static func namesServerMusic(cloudKey: String, value: UserChoiceValue?) -> Bool {
        if NavidromeRekey.choiceItemId(cloudKey).map(SubsonicProvider.owns(itemId:)) == true { return true }
        guard NavidromeRekey.itemValuedChoices.contains(cloudKey), case .string(let id)? = value else { return false }
        return SubsonicProvider.owns(itemId: id)
    }

    /// The item-keyed choices this device holds, by key: the values, the
    /// hidden markers, and stamps of removed ones. What `rekeyLocalChoices`
    /// moves, and what waits for the form.
    private func heldItemChoices(stamps: [String: Double], markers: [String: Double],
                                 domain: [String: Any]? = nil) -> [String: UserChoiceEntry] {
        let prefixes = NavidromeRekey.itemKeyedChoicePrefixes
        func isItemKeyed(_ key: String) -> Bool { prefixes.contains { key.hasPrefix($0) } }
        var held: [String: UserChoiceEntry] = [:]
        var unknownKinds: Set<String> = []
        for (key, raw) in domain ?? defaults.dictionaryRepresentation()
        where isItemKeyed(key) && !key.hasPrefix(UserChoiceCatalog.hiddenPrefix) {
            // A value of an unknown kind is not held as a clear: it stays
            // where it is, under its key, and is not moved.
            let read = UserChoiceValue.read(plist: raw)
            guard !read.unknown else {
                unknownKinds.insert(key)
                Logger.library.error("CHOICE item value of an unknown kind not moved key=\(LogId.of(key), privacy: .public)")
                continue
            }
            held[key] = UserChoiceEntry(value: read.value, t: stamps[key] ?? 0)
        }
        for (id, marker) in markers {
            let key = UserChoiceCatalog.hiddenPrefix + id
            held[key] = UserChoiceEntry(value: .double(marker), t: stamps[key] ?? 0)
        }
        for (key, t) in stamps where held[key] == nil && isItemKeyed(key) && !unknownKinds.contains(key) {
            held[key] = UserChoiceEntry(value: nil, t: t)
        }
        return held
    }

    /// This device's own choices with item ids in the form `map` gives:
    /// the item-keyed families move with their stamps, the pointer to the
    /// last item takes the new id. Mechanics, so nothing is noted and no
    /// stamp is new; where an old and a new key meet, the later statement
    /// stays. Returns how many choices changed and how many it looked at;
    /// nil while the stamps are not read, before anything moved: a choice
    /// moved without its stamp would lose to the cloud, and the old one
    /// would come back with the rows. The pass asks again (`notNow`).
    @discardableResult
    func rekeyLocalChoices(_ map: (String) -> String, domain: [String: Any]? = nil) -> (changed: Int, total: Int)? {
        guard var stamps = localStamps() else {
            Logger.library.notice("CHOICE rekey held: the stamps are not read")
            return nil
        }
        var changed = 0
        let last = defaults.string(forKey: AppStorageKeys.lastPlayedItemId)
        if let last, map(last) != last {
            defaults.set(map(last), forKey: AppStorageKeys.lastPlayedItemId)
            changed += 1
        }
        var markers = ContinueHiddenStore.markers(defaults: defaults)
        let held = heldItemChoices(stamps: stamps, markers: markers, domain: domain)
        let moved = held.keys.filter { NavidromeRekey.choiceKey($0, map) != $0 }
        let total = held.count + (last == nil ? 0 : 1)
        guard !moved.isEmpty else { return (changed, total) }
        let folded = NavidromeRekey.foldedChoices(held, map)
        func write(_ key: String, _ value: UserChoiceValue?) {
            if key.hasPrefix(UserChoiceCatalog.hiddenPrefix) {
                let id = String(key.dropFirst(UserChoiceCatalog.hiddenPrefix.count))
                if case .double(let marker)? = value { markers[id] = marker } else { markers.removeValue(forKey: id) }
            } else if let value {
                defaults.set(value.plist, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        for key in moved {
            write(key, nil)
            stamps.removeValue(forKey: key)
        }
        for key in Set(moved.map { NavidromeRekey.choiceKey($0, map) }) {
            guard let entry = folded[key] else { continue }
            write(key, entry.value)
            if entry.t > 0 { stamps[key] = entry.t } else { stamps.removeValue(forKey: key) }
        }
        setMarkers(markers)
        saveStamps(stamps)
        return (changed + moved.count, total)
    }

    // MARK: - Stores

    /// In-memory mirror of the blob: notes fire on every user action (sort
    /// didSets, rate changes), and decoding the whole KVS dictionary per note
    /// measurably starved the main actor in the full suite. Invalidated on
    /// external change, write-through on save.
    private var blobCache: [String: Any]?

    private func cloudBlob() -> [String: Any] {
        if let blobCache { return blobCache }
        let blob = carrier.loadBlob()
        blobCache = blob
        return blob
    }

    private func saveBlob(_ blob: [String: Any]) {
        blobCache = blob
        carrier.storeBlob(blob)
        // No per-note synchronize: KVS coalesces on its own; the explicit
        // flush runs at start/reconcile, where it pays for itself.
    }

    /// The stamps of the choices that lie here, from the rows of their
    /// owner; nil while the rows could not be read, because unknown stamps
    /// are not no stamps. Every caller says what it does then. The rows
    /// write only the stamps that changed; before, every note wrote the
    /// whole dictionary into the defaults.
    func localStamps() -> [String: Double]? {
        stampRows.unread ? nil : stampRows.rows(stampOwner)
    }

    /// What this run stamped, read or not: over unread rows only its own
    /// notes, which a note adds to (never the answer to "what is stamped").
    private func stampsOfThisRun() -> [String: Double] {
        stampRows.rows(stampOwner)
    }

    /// Runs once the stamps that could not be read at the start are read
    /// (the rekey pass asks again then), once however often it is asked.
    func whenStampsRead(_ body: @escaping @MainActor () -> Void) {
        stampRows.whenRead(key: "rekey", body)
    }

    /// A round waits while the stamps are not read and runs once they are.
    private func waitForStamps(then retry: @escaping @MainActor (UserChoiceCloudSync) -> Void, line: StaticString) {
        Logger.library.notice("\(String(describing: line), privacy: .public)")
        guard !roundWaitsForStamps else { return }
        roundWaitsForStamps = true
        stampRows.whenRead(key: "round") { [weak self] in
            guard let self else { return }
            self.roundWaitsForStamps = false
            retry(self)
        }
    }

    /// Test seam: the stamps of the choices that lie here, as a witness
    /// hands them in.
    func _seedStampsForWitness(_ stamps: [String: Double]) {
        saveStamps(stamps)
    }

    private func saveStamps(_ stamps: [String: Double]) {
        stampRows.set(stampOwner, stamps)
    }

    private func removalRecords() -> [String: Double] {
        defaults.dictionary(forKey: Self.removalRecordKey) as? [String: Double] ?? [:]
    }

    private func saveRemovalRecords(_ records: [String: Double]) {
        CorruptStore.setAsideUnlessTable(of: Double.self, defaultsKey: Self.removalRecordKey, defaults: defaults, label: "CHOICE removal records")
        defaults.set(records, forKey: Self.removalRecordKey)
    }

    /// Serialized blob size, for the witness of the budget; no surface
    /// reads it.
    func blobBytes() -> Int {
        (try? PropertyListSerialization.data(fromPropertyList: cloudBlob(),
                                             format: .binary, options: 0))?.count ?? 0
    }
}

extension UserChoiceCloudSync: AccessFollower {
    var followerName: String { "choices" }

    /// The stock follows a change of account at the moment of the change,
    /// with the sync switch off as well (`AccessFollower.followOwner`).
    func followOwner(previous: String?) {
        // Back at the account the choices were handed to last, the
        // subscriptions may still wait for the one in between.
        if let scope = identity(), scope == follower?.handedTo {
            guard subscriptionsFollow(scope, previous) else { return }
        }
        _ = followsTheAccount(previous: previous)
    }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        if !signedIn { subscriptionsSignedOut() }
        follow(ChoiceCarriers.make(), signedIn: signedIn, identityChanged: identityChanged, by: caller)
    }
}
