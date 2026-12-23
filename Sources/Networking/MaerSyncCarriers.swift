// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The Mär sync service as the third carrier behind `StandCarrier` and
/// `ClaimCarrier`. ONE session serves both: one address, one token, one
/// changes socket, one mirror of what the service holds as far as this
/// device knows. The two carriers are thin views on it, so the runners
/// keep their rules and know nothing of the service.
///
/// The stands are ONE document (`stands`, the whole pot, like the blob),
/// written with compare-and-set: a version that moved under a write is
/// fetched, the queue is merged over it with the pot's own rule (per item
/// the newer moment wins), and the write is repeated. The claim is one
/// document PER DEVICE (`claim`, scope = device id), so no heartbeat can
/// overwrite another device's play; only the own scope is ever written.
///
/// The service has no ceiling, so the carrier has no room limit, and no
/// cadence of its own: a write goes out at once, and a burst of writers
/// finds the queue already on its way. Nothing here reconnects on a
/// timer. The socket is an accelerator; the occasions the runners already
/// have (the start, the foreground, the tick while playing) open it again
/// and fetch what was missed.
@MainActor
final class MaerSyncSession {
    /// The occasion of the pull while playing (`PodcastCloudSync.pullIfDue`
    /// from the player's tick): against a carrying socket it reads none of
    /// the announced kinds.
    nonisolated static let pullCaller = PodcastCloudSync.pullCaller
    nonisolated static let standsKind = "stands"
    nonisolated static let claimKind = "claim"
    nonisolated static let statsKind = "stats"
    nonisolated static let feedAuthKind = "feedauth"
    /// The form each kind travels in, from its wire.
    nonisolated static let wireFormats: [String: Int] = [
        standsKind: MaerSyncStandsWire.format, playlistsKind: MaerSyncPlaylistWire.format,
        choicesKind: MaerSyncChoiceWire.format, claimKind: MaerSyncClaimWire.format,
        statsKind: MaerSyncStatsWire.format, feedAuthKind: FeedAuthCrypto.format,
    ]
    /// The owners of the stands and their queue in `CarrierStandRows`,
    /// per identity like the keys below.
    nonisolated static let mirrorKey = "maerSyncStands"
    /// Under its own name since the stands moved into rows: an older build
    /// reads `maerSyncStandsVersion` beside a blob it no longer finds.
    nonisolated static let versionKey = "maerSyncStandsVersionRows"
    nonisolated static let queueKey = "maerSyncStandsQueue"
    nonisolated static let removalsKey = "maerSyncStandsQueueRemovals"
    /// How often one round repeats a write against a version that moved
    /// under it. Two devices writing at once need one repeat; the bound
    /// only keeps a service that answers stale forever from spinning.
    nonisolated static let writeAttempts = 4

    private let transport: any MaerSyncTransport
    private let announcer: any MaerSyncAnnouncer
    private let loadAccess: () -> MaerSyncAccess?
    private let loadIdentity: () -> MaerSyncIdentity?
    /// This device's scope: the lasting device id, nil while the keychain
    /// does not give it out. Without it no scope is written or listed,
    /// since a document under an id for this process would stand for good.
    private let deviceId: () -> String?
    private let defaults: UserDefaults
    private let rows: CarrierStandRows
    private let documentRows: CarrierDocumentRows

    /// Whose state this session holds. Mirror, version, queue, removals and
    /// pending writes of every family belong to the identity (account plus
    /// service), never to the device: a sign-in with another account starts
    /// from that account's own state and writes nothing before it read it.
    /// Nil keeps the state under the plain keys (no access, or a session
    /// built without an identity).
    private(set) var identity: MaerSyncIdentity?
    /// The account a carrier is made for (`carries(_:family:way:)`). Moves
    /// with a switch of account and with a sign-out, not with a carry of
    /// the same account from its address to its pin: a carrier the runner
    /// keeps over a carry still writes. Nil without an account.
    private(set) var carrierAccount: String?
    /// Kinds not read yet under the current identity; nothing of them is
    /// written until they are.
    private var unreadKinds: Set<String> = []
    /// Moves with every change of account. A fetch, a listing or a write
    /// asked under an older one comes back to a session that holds another
    /// account: its answer changes nothing, neither the mirror nor the
    /// versions nor what is still unread, and its failure stops nothing.
    private(set) var identityGeneration = 0
    /// Every key of the session in the defaults, kept per identity.
    /// The kinds at rest, per identity like the versions.
    nonisolated static let restsKey = "maerSyncFormatRests"
    nonisolated static let identityKeys = [versionKey, removalsKey, playlistsVersionKey, choicesVersionKey, restsKey]
    /// Every owner of the session in the rows of the stands, kept per identity.
    nonisolated static let identityOwners = [mirrorKey, queueKey]
    /// Every owner of the session in the rows of the documents, kept per
    /// identity: the bodies and the bodies not yet taken.
    nonisolated static let identityDocuments = [playlistsMirrorKey, playlistsPendingKey, choicesMirrorKey, choicesPendingKey]

    nonisolated static func asideKey(_ kind: String) -> String { CorruptStore.asideKey("maerSyncDocument.\(kind)") }

    /// Read once and on `reloadAccess()`: the token lives in the keychain,
    /// and a round trip there per refresh is measurable load.
    private(set) var access: MaerSyncAccess?
    /// What the service holds as far as this device knows, with the queue
    /// applied, so the runner's synchronous rule answers at once.
    private(set) var stands: [String: [Double]]
    private var standsVersion: String?
    /// Written here, not yet accepted by the service.
    private var queue: [String: [Double]]
    private var queuedRemovals: Set<String>
    /// The playlists as ONE whole document (`playlists`, scope ""), written
    /// with compare-and-set like the stands. The body is opaque here: the
    /// carrier encodes and decodes it, the session only holds the last it
    /// saw so the runner's synchronous rule answers at once. On a version
    /// that moved under a write the session takes what the service holds and
    /// nudges the runner, which re-merges with `MaerPlaylistMerge` and writes
    /// again; the merge stays out of the session.
    nonisolated static let playlistsKind = "playlists"
    nonisolated static let playlistsMirrorKey = "maerSyncPlaylists"
    /// The playlists body written but not yet taken by the service, kept
    /// per identity: the mirror holds it optimistically, so without this a
    /// restart or a round under another account and back left the runner
    /// seeing no difference and the body never went out.
    nonisolated static let playlistsPendingKey = "maerSyncPlaylistsPending"
    /// Under its own name since the documents moved into rows: an older
    /// build reads `maerSyncPlaylistsVersion` beside a body it no longer finds.
    nonisolated static let playlistsVersionKey = "maerSyncPlaylistsVersionRows"
    /// A whole document of the account (`playlists`, `choices`): one body
    /// for all devices, compare-and-set, the pending body kept per identity.
    /// The playlists and the choices take the same path (`writeWhole`).
    final class WholeFamily {
        let kind: String
        let format: Int
        var body: Data?
        var version: String?
        /// The own body on its way; a newer one replaces it.
        var pending: Data?
        var run: Task<Void, Never>?
        var onChange: (@MainActor () -> Void)?

        init(kind: String, format: Int) {
            self.kind = kind
            self.format = format
        }
    }

    let playlistsFamily = WholeFamily(kind: MaerSyncSession.playlistsKind, format: MaerSyncPlaylistWire.format)
    private(set) var playlistsBody: Data? {
        get { playlistsFamily.body }
        set { playlistsFamily.body = newValue }
    }
    private var playlistsVersion: String? {
        get { playlistsFamily.version }
        set { playlistsFamily.version = newValue }
    }
    private var playlistsPending: Data? {
        get { playlistsFamily.pending }
        set { playlistsFamily.pending = newValue }
    }
    var onPlaylistsChange: (@MainActor () -> Void)? {
        get { playlistsFamily.onChange }
        set { playlistsFamily.onChange = newValue }
    }
    /// The user choices as ONE whole document (`choices`, scope ""), the
    /// same shape as the playlists: an opaque body the carrier encodes and
    /// decodes, compare-and-set, and on a version that moved the session
    /// takes what the service holds and nudges the runner, whose
    /// `UserChoiceMerge` decides per key. The merge stays out of the session.
    nonisolated static let choicesKind = "choices"
    nonisolated static let choicesMirrorKey = "maerSyncChoices"
    /// The choices body not yet taken, kept per identity (see the playlists).
    nonisolated static let choicesPendingKey = "maerSyncChoicesPending"
    /// Under its own name since the documents moved into rows (see the
    /// playlists).
    nonisolated static let choicesVersionKey = "maerSyncChoicesVersionRows"
    let choicesFamily = WholeFamily(kind: MaerSyncSession.choicesKind, format: MaerSyncChoiceWire.format)
    private(set) var choicesBody: Data? {
        get { choicesFamily.body }
        set { choicesFamily.body = newValue }
    }
    private var choicesVersion: String? {
        get { choicesFamily.version }
        set { choicesFamily.version = newValue }
    }
    private var choicesPending: Data? {
        get { choicesFamily.pending }
        set { choicesFamily.pending = newValue }
    }
    var onChoicesChange: (@MainActor () -> Void)? {
        get { choicesFamily.onChange }
        set { choicesFamily.onChange = newValue }
    }
    /// A family of documents with one document PER DEVICE (the scope is
    /// the device id): this device writes its own scope and reads every
    /// other. The claim and the statistics are two such families; a third
    /// is one line below.
    final class ScopedFamily {
        let kind: String
        let format: Int
        /// Whether a write may shrink the document. A claim is a signal
        /// (a release is smaller than the play it withdraws); a pot of
        /// statistics only grows, and a shrink there is a fault to show.
        let declaredShrink: Bool
        /// Every device's document as far as this device knows, by scope.
        var bodies: [String: Data] = [:]
        var versions: [String: String] = [:]
        /// The own document on its way; a newer one replaces it.
        var pending: Data?
        var ownVersion: String?
        var run: Task<Void, Never>?
        var onChange: (@MainActor () -> Void)?
        /// Fetches of this family that failed on the way, counted so a
        /// listing can tell whether it read every scope it names.
        var failedFetches = 0
        /// Whether the other devices' documents were listed at least once
        /// since the access was read. Until then `bodies` is not "nothing
        /// out there" but "not asked yet", and a runner that must not
        /// write into an unknown far side waits for it.
        var listed = false

        init(kind: String, format: Int, declaredShrink: Bool) {
            self.kind = kind
            self.format = format
            self.declaredShrink = declaredShrink
        }
    }

    let claimFamily = ScopedFamily(kind: MaerSyncSession.claimKind, format: MaerSyncClaimWire.format, declaredShrink: true)
    let statsFamily = ScopedFamily(kind: MaerSyncSession.statsKind, format: MaerSyncStatsWire.format, declaredShrink: false)
    /// The sealed feed credentials, one document PER DEVICE like the two
    /// above, and that is the whole reason this is a family and not a fourth
    /// whole document.
    ///
    /// A shared document would have two devices compare-and-setting the same
    /// bytes, and one of them cannot even READ what it is about to replace
    /// when it holds a different code. Per device, this device only ever
    /// writes its own scope, so **not destroying a foreign block stops being
    /// a rule to remember and becomes the shape of the thing**.
    ///
    /// `declaredShrink` is true: a person who removes a credential on THIS
    /// device legitimately shrinks THIS device's document, and the others
    /// keep their copy anyway, because a removal does not travel in this
    /// format.
    let feedAuthFamily = ScopedFamily(kind: MaerSyncSession.feedAuthKind,
                                      format: FeedAuthCrypto.format, declaredShrink: true)
    private var families: [ScopedFamily] { [claimFamily, statsFamily, feedAuthFamily] }
    /// The two whole documents, in the order the rounds take them.
    private var wholeFamilies: [WholeFamily] { [playlistsFamily, choicesFamily] }

    var onStandsChange: (@MainActor () -> Void)?
    private var started = false
    private var refreshRun: Task<Void, Never>?

    // MARK: Whether the socket still carries (no clock of its own)

    /// The kinds whose writes the socket announces back, so only for these an
    /// echo is waited for.
    private let announcedKinds: Set<String>
    /// Echoes of own writes, and of versions another device wrote, that the
    /// socket has not announced yet; by kind and scope.
    private var awaited: [String: MaerSyncLiveness.Awaited] = [:]
    /// The last version the socket announced, by kind and scope, for an echo
    /// that arrives before the write's answer.
    private var announced: [String: String] = [:]
    /// What the line has been through: its history belongs to the line of
    /// ONE account, and a change of account starts it over
    /// (`switchIdentity`), so account B never waits out A's failures. A
    /// field added here is reset with the others.
    struct LineHistory {
        /// Opens in a row that never stood, and when the last one was tried.
        var openFailures = 0
        var lastOpenAttempt: Double?
        /// The failure count at which the wait was last said, so it is said once.
        var waitSaidAt: Int?
        /// Paths on which an open failed since the last one that stood. A
        /// return to one of them does not lift the wait (`MaerSyncReopen`).
        var failedPaths: Set<MaerSyncPath> = []
    }
    private var lineHistory = LineHistory()
    private(set) var openFailures: Int {
        get { lineHistory.openFailures }
        set { lineHistory.openFailures = newValue }
    }
    private var lastOpenAttempt: Double? {
        get { lineHistory.lastOpenAttempt }
        set { lineHistory.lastOpenAttempt = newValue }
    }
    private var waitSaidAt: Int? {
        get { lineHistory.waitSaidAt }
        set { lineHistory.waitSaidAt = newValue }
    }
    private var failedPaths: Set<MaerSyncPath> {
        get { lineHistory.failedPaths }
        set { lineHistory.failedPaths = newValue }
    }
    private let path: (any MaerSyncPathSource)?
    private let clock: () -> Double
    /// Rounds asked for and not finished, counted from the moment they are
    /// asked for, so an occasion's round is visible before its task runs.
    private var roundsInFlight = 0
    /// No round is asked for or running.
    var refreshSettled: Bool { roundsInFlight == 0 }
    /// Rounds created and not ended: at most one running and one waiting
    /// behind it. An occasion that finds both joins the waiting one, which
    /// fetches everything anyway.
    private var activeRounds = 0
    /// The most rounds that ever stood at once, for the witness.
    private(set) var peakRounds = 0
    private var standsRun: Task<Void, Never>?
    /// The service refused the token: nothing runs until the person signs
    /// in again, which is `reloadAccess()`.
    private(set) var unauthorized = false
    /// Why: the token was withdrawn because the password changed on some
    /// device. Cleared with `unauthorized`.
    private(set) var passwordWithdrawn = false
    /// The last refused write, until a write of the same kind lands. A
    /// change rings `onRefusalChange`, so a page that is open hears a
    /// refusal from a round in the background instead of reading it at its
    /// next own change.
    private(set) var lastRefusal: MaerSyncRefusal? {
        didSet { if oldValue != lastRefusal { onRefusalChange?() } }
    }
    var onRefusalChange: (@MainActor () -> Void)?
    /// The form each kind is written and read in by this build, by kind.
    let ownFormats: [String: Int]
    /// The kinds that rest because the service holds their document in a
    /// form newer than this build reads. A change of the forms held rings
    /// `onRefusalChange` too: the sentence under a refusal reads whether its
    /// kind rests, and the rest begins after the refusal and ends without one.
    private var rests: [String: MaerSyncRest] = [:] {
        didSet { if oldValue.mapValues(\.format) != rests.mapValues(\.format) { onRefusalChange?() } }
    }
    /// The kinds whose stored rest did not read; each waits for its first
    /// fetch, which decides (`decideUnreadRest`).
    private var unreadRests: Set<String> = []
    /// The entries of kinds this build does not know, a newer build's; they
    /// never rest here and go back into the record as they came.
    private var foreignRests: [String: Data] = [:]
    /// The resting kinds with the form the service holds.
    var formatHolds: [String: Int] { rests.mapValues(\.format) }
    /// Whether the refusal the page shows belongs to a kind that rests.
    var refusalWaitsForUpdate: Bool {
        guard let lastRefusal else { return false }
        return MaerSyncRefusalFooter.of(kind: lastRefusal.kind, formatHolds: formatHolds) == .waitsForUpdate
    }
    /// The service offered a different key than the one held. Nothing runs
    /// until a person has looked at both fingerprints and accepted or not;
    /// the settings page shows the event from here.
    private(set) var keyChange: MaerSyncKeyChange?
    /// The service is older than this app. Retrying cannot help, so
    /// nothing runs until the next sign-in, or the next start of the app,
    /// which asks once more; the settings page says it from here.
    private(set) var serviceOlder = false
    /// The keychain did not take the service's key at a first meeting of a
    /// handshake: no handshake opens, the rounds keep asking, and the page
    /// says it until a way goes through. Not a halt. Rings
    /// `onRefusalChange`, so an open page says it.
    private(set) var keyNotStored: MaerSyncKeyNotStored? {
        didSet { if oldValue != keyNotStored { onRefusalChange?() } }
    }
    /// A status the service answers again and again on a way. Held only
    /// here, in memory: a start begins with nothing, and the next round
    /// asks again anyway. Its beginning and end ring `onRefusalChange`, so
    /// an open page says it.
    private(set) var failing = MaerSyncFailing() {
        didSet {
            if oldValue.failing?.status != failing.failing?.status || oldValue.failing?.since != failing.failing?.since
                || oldValue.everyWayFails != failing.everyWayFails { onRefusalChange?() }
        }
    }

    /// The ways a round asked; at its end the rows of every other way go.
    private var askedThisRound: Set<String> = []

    /// A way of the sync went through: its row of failures ends, and so
    /// does a key not stored, since a way goes through only over a key held.
    private func answered(on what: String) {
        askedThisRound.insert(what)
        failing.record(.answered, on: what, at: Date(timeIntervalSince1970: clock()))
        keyNotStored = nil
    }

    /// Everything that stops the rounds until a person or a new start acts.
    var halted: Bool { unauthorized || keyChange != nil || serviceOlder }

    /// The token could not be read at start (the device not unlocked since
    /// it started): the families stay with the service (`servesFamilies`),
    /// no round runs without an access, and nothing the families write
    /// meanwhile is kept, because no identity names it yet (`persist`).
    /// `rereadIfUnknown` asks again.
    private(set) var accessUnknown: Bool
    private let loadUnknown: () -> Bool

    init(transport: any MaerSyncTransport, announcer: any MaerSyncAnnouncer,
         access: @escaping () -> MaerSyncAccess?,
         identity: @escaping () -> MaerSyncIdentity? = { nil },
         accessUnknown: @escaping () -> Bool = { false },
         deviceId: @escaping () -> String?,
         defaults: UserDefaults = AppStorageKeys.store,
         rows: CarrierStandRows? = nil,
         documents: CarrierDocumentRows? = nil,
         path: (any MaerSyncPathSource)? = nil,
         announcedKinds: Set<String>? = nil,
         ownFormats: [String: Int]? = nil,
         clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.transport = transport
        self.announcer = announcer
        self.path = path
        self.clock = clock
        self.ownFormats = ownFormats ?? Self.wireFormats
        self.announcedKinds = announcedKinds ?? [Self.standsKind, Self.playlistsKind, Self.choicesKind,
                                                 Self.claimKind, Self.statsKind, Self.feedAuthKind]
        self.loadAccess = access
        self.loadIdentity = identity
        self.loadUnknown = accessUnknown
        self.deviceId = deviceId
        self.defaults = defaults
        let rows = rows ?? CarrierStandRows.matching(defaults)
        self.rows = rows
        let documentRows = documents ?? CarrierDocumentRows.matching(defaults)
        self.documentRows = documentRows
        let current = identity()
        // A readable access whose identity cannot be read now (its pin) is
        // unknown as a whole: nothing runs and nothing is kept under another
        // name until it reads.
        let unknown = accessUnknown()
        let readAccess = access()
        self.accessUnknown = unknown && (readAccess == nil || current == nil)
        self.access = self.accessUnknown ? nil : readAccess
        self.identity = current
        self.carrierAccount = current?.scope
        if let current { Self.adoptPlainKeys(into: current, defaults: defaults, rows: rows, documents: documentRows) }
        // A cold start with the pin readable: a state left under the address
        // (a device from before pins, or one ended between its first contact
        // and the next reload) is taken over before anything is loaded.
        if let current, !current.isByAddress, let readAccess = self.access {
            let stranded = MaerSyncIdentity(service: "address:\(readAccess.baseURL.absoluteString)", owner: current.owner)
            if Self.holdsState(stranded, defaults: defaults, rows: rows, documents: documentRows) {
                // Nobody knows which side lives: the rule estimates it.
                if Self.carryRows(from: stranded, to: current, living: nil, defaults: defaults,
                                  rows: rows, documents: documentRows) {
                    // The net under the estimate: read every kind first.
                    self.unreadKinds = Self.allKinds
                }
            }
        }
        let key: (String) -> String = { base in current?.keyed(base) ?? base }
        stands = rows.rows(key(Self.mirrorKey))
        queue = rows.rows(key(Self.queueKey))
        queuedRemovals = Set(StandMirrorStore.loadList(key(Self.removalsKey), defaults: defaults))
        standsVersion = defaults.string(forKey: key(Self.versionKey))
        playlistsBody = documentRows.body(key(Self.playlistsMirrorKey))
        playlistsVersion = defaults.string(forKey: key(Self.playlistsVersionKey))
        playlistsPending = documentRows.body(key(Self.playlistsPendingKey))
        choicesBody = documentRows.body(key(Self.choicesMirrorKey))
        choicesVersion = defaults.string(forKey: key(Self.choicesVersionKey))
        choicesPending = documentRows.body(key(Self.choicesPendingKey))
        loadRests()
        forgetStandsIfUnread()
        forgetDocumentsIfUnread()
    }

    /// The key a persisted value of the current identity lives under.
    private func key(_ base: String) -> String { identity?.keyed(base) ?? base }

    /// Over rows the start could not read the stands are unknown, not
    /// empty: the version goes, so the next fetch reads the whole document,
    /// and the rows join the stands once they are read.
    private func forgetStandsIfUnread() {
        rows.forgetUntilRead(owner: Self.mirrorKey, {
            standsVersion = nil
            defaults.removeObject(forKey: key(Self.versionKey))
        }, then: { [weak self] in self?.takeTheReadStands() })
    }

    /// The rows read after a start that could not read them, under what
    /// this run learned since.
    private func takeTheReadStands() {
        stands = CarrierStandRows.laterRead(rows.rows(key(Self.mirrorKey)), under: stands)
        queue = CarrierStandRows.laterRead(rows.rows(key(Self.queueKey)), under: queue)
    }

    /// The same for the documents: their versions go, and the bodies read
    /// later stand where this run holds none.
    private func forgetDocumentsIfUnread() {
        documentRows.forgetUntilRead(owner: Self.playlistsMirrorKey, {
            playlistsVersion = nil
            choicesVersion = nil
            defaults.removeObject(forKey: key(Self.playlistsVersionKey))
            defaults.removeObject(forKey: key(Self.choicesVersionKey))
        }, then: { [weak self] in self?.takeTheReadDocuments() })
    }

    // MARK: - A kind at rest (409 at a newer form)

    /// The rests of the current identity. A build that reads the form a
    /// kind rests at ends that rest here; a rest that stays shows its
    /// refusal sentence on the page again, as after the refusal itself.
    /// A stored rest that does not read is unknown, never "no rest": its kind
    /// waits for a fetch (`unreadKinds`), which reads the form of its
    /// document and decides (`decideUnreadRest`).
    private func loadRests() {
        var loaded: [String: MaerSyncRest] = [:]
        unreadRests = []
        foreignRests = [:]
        if let data = defaults.data(forKey: key(Self.restsKey)) {
            let read = MaerSyncRestRecord.read(data, kinds: Self.allKinds)
            loaded = read.rests
            foreignRests = read.foreign
            if !read.foreign.isEmpty {
                let foreignKinds = read.foreign.keys.sorted().joined(separator: ",")
                Logger.library.info("MAERSYNC rests carry unknown kinds=\(foreignKinds, privacy: .public): a newer build's, carried as stored")
            }
            if let trouble = read.trouble {
                unreadRests = read.unread
                unreadKinds.formUnion(read.unread)
                Logger.library.error("MAERSYNC rests unreadable: \(trouble, privacy: .public); kinds=\(read.unread.sorted().joined(separator: ","), privacy: .public) write nothing until a fetch reads the form of their document")
            }
        }
        let ended = loaded.filter { !MaerSyncFormatHold.rests(own: ownFormats[$0.key] ?? 0, stored: $0.value.format) }
        for kind in ended.keys {
            loaded[kind] = nil
            Logger.library.notice("MAERSYNC \(kind, privacy: .public) rest ended: this build reads form \(self.ownFormats[kind] ?? 0)")
        }
        rests = loaded
        if !ended.isEmpty { saveRests() }
        showRest()
    }

    private func saveRests() {
        guard !accessUnknown else { return }
        // A record that did not read stays as stored until a fetch decided
        // every kind it left unknown; the next launch reads it unknown again.
        guard unreadRests.isEmpty else {
            Logger.library.notice("MAERSYNC rests kept as stored: kinds=\(self.unreadRests.sorted().joined(separator: ","), privacy: .public) wait for a fetch")
            return
        }
        if rests.isEmpty && foreignRests.isEmpty {
            defaults.removeObject(forKey: key(Self.restsKey))
            return
        }
        do {
            defaults.set(try MaerSyncRestRecord.encode(rests: rests, foreign: foreignRests), forKey: key(Self.restsKey))
        } catch {
            Logger.library.error("MAERSYNC rests not written: \(String(describing: error), privacy: .public); the rest holds in memory, the next launch asks again")
        }
    }

    /// A kind whose stored rest did not read: the first fetch reads the form
    /// of its document and decides. A newer form rests without a sentence,
    /// because the refusal's sentence was in what did not read.
    private func decideUnreadRest(_ kind: String, stored: Int?, by caller: String) {
        guard unreadRests.remove(kind) != nil else { return }
        let own = ownFormats[kind] ?? 0
        if let stored, MaerSyncFormatHold.rests(own: own, stored: stored) {
            rests[kind] = MaerSyncRest(format: stored, reason: "", at: Date().timeIntervalSince1970)
            Logger.library.error("MAERSYNC \(kind, privacy: .public) rests after an unreadable record: the service holds form \(stored), this build reads \(own) by=\(caller, privacy: .public)")
        } else {
            Logger.library.notice("MAERSYNC \(kind, privacy: .public) no rest after an unreadable record: the document is gone or in a form this build reads by=\(caller, privacy: .public)")
        }
        saveRests()
    }

    /// The newest rest as the refusal on the page, when no other stands. A
    /// rest decided after an unreadable record has no sentence and shows none.
    private func showRest() {
        guard lastRefusal == nil,
              let newest = rests.filter({ !$0.value.reason.isEmpty }).max(by: { $0.value.at < $1.value.at }) else { return }
        lastRefusal = MaerSyncRefusal(kind: newest.key, reason: newest.value.reason,
                                      at: Date(timeIntervalSince1970: newest.value.at))
    }

    /// After a 409: the document of this kind, asked for once. Is its form
    /// newer than this build reads, the kind rests and true comes back;
    /// otherwise (the gate of a shrink, or no answer) false, as before.
    private func restsAfterRefusal(kind: String, scope: String, reason: String, by caller: String) async -> Bool {
        guard let access else { return false }
        let generation = identityGeneration
        let fetched: MaerSyncDocument?
        do {
            fetched = try await transport.fetch(kind: kind, scope: scope, access: access)
        } catch {
            guard stillAsked(generation, "\(kind) fetch after refusal", by: caller) else { return false }
            note(error, on: "\(kind) fetch after refusal", by: caller)
            return false
        }
        guard stillAsked(generation, "\(kind) fetch after refusal", by: caller) else { return false }
        answered(on: "\(kind) fetch after refusal")
        let own = ownFormats[kind] ?? 0
        guard let stored = fetched?.format, MaerSyncFormatHold.rests(own: own, stored: stored) else { return false }
        rests[kind] = MaerSyncRest(format: stored, reason: reason, at: Date().timeIntervalSince1970)
        saveRests()
        Logger.library.error("MAERSYNC \(kind, privacy: .public) rests: the service holds form \(stored), this build reads \(own); no write until a build reads it by=\(caller, privacy: .public)")
        return true
    }

    /// A fetch that finds this kind's document gone or in a form this
    /// build reads ends its rest. Returns whether the body may be taken.
    private func takesForm(_ kind: String, _ fetched: MaerSyncDocument?, by caller: String) -> Bool {
        decideUnreadRest(kind, stored: fetched?.format, by: caller)
        let own = ownFormats[kind] ?? 0
        if let fetched, MaerSyncFormatHold.rests(own: own, stored: fetched.format) {
            Logger.library.notice("MAERSYNC \(kind, privacy: .public) not taken: form \(fetched.format), this build reads \(own) by=\(caller, privacy: .public)")
            return false
        }
        if rests[kind] != nil {
            rests[kind] = nil
            saveRests()
            Logger.library.notice("MAERSYNC \(kind, privacy: .public) rest ended: the document is gone or in a form this build reads by=\(caller, privacy: .public)")
        }
        return true
    }

    private func takeTheReadDocuments() {
        playlistsBody = playlistsBody ?? documentRows.body(key(Self.playlistsMirrorKey))
        playlistsPending = playlistsPending ?? documentRows.body(key(Self.playlistsPendingKey))
        choicesBody = choicesBody ?? documentRows.body(key(Self.choicesMirrorKey))
        choicesPending = choicesPending ?? documentRows.body(key(Self.choicesPendingKey))
    }

    /// The state written before identities existed belongs to the access of
    /// that moment: the first identity that finds it takes it over, once,
    /// and the plain keys are cleared so no later account inherits them.
    static func adoptPlainKeys(into identity: MaerSyncIdentity, defaults: UserDefaults, rows: CarrierStandRows,
                               documents: CarrierDocumentRows? = nil) {
        let documents = documents ?? CarrierDocumentRows.matching(defaults)
        guard identityKeys.contains(where: { defaults.object(forKey: $0) != nil })
                || identityOwners.contains(where: { rows.holds($0) })
                || identityDocuments.contains(where: { documents.holds($0) }),
              !identityKeys.contains(where: { defaults.object(forKey: identity.keyed($0)) != nil }),
              !identityOwners.contains(where: { rows.holds(identity.keyed($0)) }),
              !identityDocuments.contains(where: { documents.holds(identity.keyed($0)) }) else { return }
        for base in identityKeys {
            if let value = defaults.object(forKey: base) { defaults.set(value, forKey: identity.keyed(base)) }
            defaults.removeObject(forKey: base)
        }
        for owner in identityOwners { rows.rename(owner: owner, to: identity.keyed(owner)) }
        for owner in identityDocuments { documents.rename(owner: owner, to: identity.keyed(owner)) }
    }

    /// Loads the persisted state of the current identity (empty the first
    /// time) and drops what the previous one held in memory only.
    private func loadIdentityState() {
        if let identity { Self.adoptPlainKeys(into: identity, defaults: defaults, rows: rows, documents: documentRows) }
        stands = rows.rows(key(Self.mirrorKey))
        queue = rows.rows(key(Self.queueKey))
        queuedRemovals = Set(StandMirrorStore.loadList(key(Self.removalsKey), defaults: defaults))
        standsVersion = defaults.string(forKey: key(Self.versionKey))
        playlistsBody = documentRows.body(key(Self.playlistsMirrorKey))
        playlistsVersion = defaults.string(forKey: key(Self.playlistsVersionKey))
        playlistsPending = documentRows.body(key(Self.playlistsPendingKey))
        choicesBody = documentRows.body(key(Self.choicesMirrorKey))
        choicesVersion = defaults.string(forKey: key(Self.choicesVersionKey))
        choicesPending = documentRows.body(key(Self.choicesPendingKey))
        loadRests()
        forgetStandsIfUnread()
        forgetDocumentsIfUnread()
        for family in families {
            family.bodies = [:]
            family.versions = [:]
            family.pending = nil
            family.ownVersion = nil
            family.listed = false
        }
    }

    /// The account changed under the same session: the state of the old
    /// identity stays under its keys (its queue reaches it on the way back),
    /// the new one starts from its own and reads before it writes.
    private func switchIdentity(to next: MaerSyncIdentity?) {
        persist()
        let from = identity?.scope ?? "none"
        identityGeneration += 1
        identity = next
        carrierAccount = next?.scope
        // The old line is closed below; its failures were A's, not B's.
        lineHistory = LineHistory()
        loadIdentityState()
        let named: Set<String> = next == nil ? [] : [Self.standsKind, Self.playlistsKind, Self.choicesKind,
                                                     Self.claimKind, Self.statsKind, Self.feedAuthKind]
        unreadKinds = named.union(unreadRests)
        awaited = [:]
        announced = [:]
        announcer.close()
        Logger.library.notice("MAERSYNC identity changed from=\(from, privacy: .public) to=\(next?.scope ?? "none", privacy: .public); its state is read before anything is written")
    }

    /// Whether a kind waits to be read before anything of it is written.
    var waitsForRead: Bool { !unreadKinds.isEmpty }

    /// Whether an identity holds anything: one place for both questions,
    /// at a cold start (is a state stranded under the address) and in the
    /// carry (did the target hold state). Any of the ten keys counts.
    static func holdsState(_ identity: MaerSyncIdentity, defaults: UserDefaults, rows: CarrierStandRows,
                           documents: CarrierDocumentRows) -> Bool {
        identityKeys.contains { defaults.object(forKey: identity.keyed($0)) != nil }
            || identityOwners.contains { rows.holds(identity.keyed($0)) }
            || identityDocuments.contains { documents.body(identity.keyed($0)) != nil }
    }

    /// Every kind the session reads and writes.
    static let allKinds: Set<String> = [standsKind, playlistsKind, choicesKind, claimKind, statsKind, feedAuthKind]

    /// Two pending documents of one kind as one, by the merges of the
    /// service: the playlists through `MaerPlaylistMerge.merge`, the choices
    /// per key with the newer stamp (the living side on a tie). nil when a
    /// body does not read; the living side's then stays.
    nonisolated static func mergedPending(kind: String, live: Data, other: Data) -> Data? {
        switch kind {
        case playlistsKind:
            guard let mine = MaerSyncPlaylistWire.decode(live), let theirs = MaerSyncPlaylistWire.decode(other) else { return nil }
            do { return try MaerSyncPlaylistWire.encode(MaerPlaylistMerge.merge(local: mine, cloud: theirs).snapshot) } catch { return nil }
        case choicesKind:
            guard var mine = MaerSyncChoiceWire.decode(live), let theirs = MaerSyncChoiceWire.decode(other) else { return nil }
            func stamp(_ raw: Any?) -> Double { ((raw as? [String: Any])?["t"] as? Double) ?? -.infinity }
            for (key, entry) in theirs where stamp(entry) > stamp(mine[key]) { mine[key] = entry }
            do { return try MaerSyncChoiceWire.encode(mine) } catch { return nil }
        default:
            return nil
        }
    }

    /// The rows of one identity carried onto another that may hold state
    /// (`IdentityCarry.merged`); nothing stays under the source. Static, so
    /// a cold start can carry before the session loads its state.
    ///
    /// Returns whether the target held state; then the caller reads every
    /// kind before it writes, the net under the estimate of `living`. Nil
    /// for `living` estimates it (a cold start); a reload says the source.
    @discardableResult
    static func carryRows(from current: MaerSyncIdentity, to next: MaerSyncIdentity, living: IdentityCarry.Living?, defaults: UserDefaults,
                          rows: CarrierStandRows, documents: CarrierDocumentRows) -> Bool {
        // The target may hold state (a device restored from a backup): the
        // one rule decides what of both stays (`IdentityCarry.merged`).
        func side(_ identity: MaerSyncIdentity) -> IdentityCarry.Side {
            IdentityCarry.Side(stands: rows.rows(identity.keyed(Self.mirrorKey)),
                               standsVersion: defaults.string(forKey: identity.keyed(Self.versionKey)),
                               queue: rows.rows(identity.keyed(Self.queueKey)),
                               removals: Set(StandMirrorStore.loadList(identity.keyed(Self.removalsKey), defaults: defaults)),
                               playlistsPending: documents.body(identity.keyed(Self.playlistsPendingKey)),
                               choicesPending: documents.body(identity.keyed(Self.choicesPendingKey)))
        }
        let target = side(next)
        let source = side(current)
        let targetHeld = holdsState(next, defaults: defaults, rows: rows, documents: documents)
        let resolved = living ?? IdentityCarry.living(source: source, target: target)
        let carried = IdentityCarry.merged(source: source, target: target, living: resolved,
                                           mergePending: { Self.mergedPending(kind: $0, live: $1, other: $2) })
        for kind in carried.dropped {
            Logger.library.notice("MAERSYNC carry: the \(kind, privacy: .public) of the side that does not live fell")
        }
        rows.set(next.keyed(Self.mirrorKey), carried.side.stands)
        rows.set(next.keyed(Self.queueKey), carried.side.queue)
        defaults.set(carried.side.standsVersion, forKey: next.keyed(Self.versionKey))
        StandMirrorStore.saveList(Array(carried.side.removals), key: next.keyed(Self.removalsKey), defaults: defaults)
        documents.setBody(next.keyed(Self.playlistsPendingKey), carried.side.playlistsPending)
        documents.setBody(next.keyed(Self.choicesPendingKey), carried.side.choicesPending)
        // The documents' pictures and versions, by the same answer as the
        // stands: the living side's, whole; a tie keeps the target.
        for (body, version) in [(Self.playlistsMirrorKey, Self.playlistsVersionKey), (Self.choicesMirrorKey, Self.choicesVersionKey)] {
            if resolved == .source {
                documents.setBody(next.keyed(body), documents.body(current.keyed(body)))
                defaults.set(defaults.string(forKey: current.keyed(version)), forKey: next.keyed(version))
            }
        }
        // A rest is the service's form, not a side's: it goes along, unless
        // the target holds one of its own.
        if defaults.object(forKey: next.keyed(Self.restsKey)) == nil,
           let rest = defaults.object(forKey: current.keyed(Self.restsKey)) {
            defaults.set(rest, forKey: next.keyed(Self.restsKey))
        }
        // Nothing stays behind under the source.
        for base in Self.identityKeys { defaults.removeObject(forKey: current.keyed(base)) }
        for owner in Self.identityOwners { rows.set(current.keyed(owner), [:]) }
        for owner in Self.identityDocuments { documents.setBody(current.keyed(owner), nil) }
        return targetHeld
    }

    /// A changed service key the person accepted names the same account:
    /// the state moves to the new identity unread-free, nothing restarts.
    func carryIdentity(to next: MaerSyncIdentity) {
        guard let current = identity, current != next else { identity = next; return }
        persist()
        // At a reload the source has just read: it lives.
        if Self.carryRows(from: current, to: next, living: .source, defaults: defaults, rows: rows, documents: documentRows) {
            unreadKinds = Self.allKinds
        }
        identity = next
        loadIdentityState()
    }

    /// Whether a carrier made for `account` may read or write now: only for
    /// the account it was made under. After a sign-out or a switch, what a
    /// carrier of the old account still writes is dropped (the plain keys
    /// would carry it into the next account) and it reads nothing of the
    /// new one; each time says so with its family.
    func carries(_ account: String?, family: String, way: String) -> Bool {
        guard account != carrierAccount else { return true }
        Logger.library.notice("MAERSYNC \(family, privacy: .public) \(way, privacy: .public) dropped: other account")
        return false
    }

    /// A short name for the log line that says which carrier runs.
    var name: String { unauthorized ? "\(MaerSyncCarriers.carrierNameStem) signed out" : MaerSyncCarriers.carrierNameStem }

    /// The app came back to the foreground: an older service is asked ONCE
    /// more. Not at every occasion (that retried without end), and not only at a cold
    /// start either, which on iOS can be days: a service updated in the
    /// meantime would keep the sync stopped that long with only the page
    /// saying so.
    func askAgainOnReturn() {
        guard serviceOlder else { return }
        serviceOlder = false
        Logger.library.notice("MAERSYNC back in the foreground: the older service is asked once more")
    }

    /// After a sign-in or sign-out: the access is read again and the
    /// rounds may run again. Without an access the socket closes; with one,
    /// a session that already started fetches right away and opens its
    /// socket, because `start()` runs once per process and a second sign-in
    /// in the same run would otherwise wait for the next foreground.
    /// Reads the access again while it is unknown. Once it reads, the
    /// session goes on as after a sign-in (`reloadAccess`), and what the
    /// families wrote meanwhile is dropped, never written under keys
    /// without an identity: each family's own store holds it, and its
    /// runner, started again, reads first and writes it then. Returns
    /// whether the access became known; the caller restarts the runners.
    @discardableResult
    func rereadIfUnknown() -> Bool {
        guard accessUnknown, !loadUnknown() else { return false }
        // Still unknown here, so neither of these writes the held state.
        if loadIdentity() == identity { loadIdentityState() }
        reloadAccess()
        accessUnknown = false
        Logger.library.notice("MAERSYNC access read again: signedIn=\(self.access != nil, privacy: .public)")
        return true
    }

    func reloadAccess() {
        let next = loadIdentity()
        // The pin cannot be read now: the account stays what it was, and
        // nothing runs until it reads (`rereadIfUnknown`).
        if next == nil, loadUnknown() {
            persist()
            access = nil
            accessUnknown = true
            Logger.library.notice("MAERSYNC identity unknown: the held key cannot be read now; the families wait")
            return
        }
        access = loadAccess()
        // A device whose access stood without a pin (restored from a
        // backup, or signed in before pins) is known by its address until
        // the handshake holds the pin: its state goes over to the
        // fingerprint, nothing stays behind under the address.
        if let current = identity, let next, current.isByAddress, !next.isByAddress, current.owner == next.owner {
            carryIdentity(to: next)
        } else if next != identity {
            switchIdentity(to: next)
        }
        unauthorized = false
        passwordWithdrawn = false
        keyChange = nil
        // The rows were met under the old access; the new one asks anew.
        keyNotStored = nil
        failing = MaerSyncFailing()
        serviceOlder = false
        // A refusal belongs to the access it was given under; the page
        // showed one frozen across a sign-out and a sign-in. A kind still
        // at rest says so again.
        lastRefusal = nil
        showRest()
        // A new access is a new question to the far side: the documents
        // this device knows were read under the old one.
        for family in families { family.listed = false }
        if access == nil {
            announcer.close()
        } else if started {
            startRound(by: "access")
        }
    }

    func start() {
        guard !started else { return }
        started = true
        // The same register the CloudKit carriers use, and for the same
        // reason: the start is not the only occasion. ONE entry for the whole
        // session, because a round here serves every document at once, and a
        // round reopens the socket that a spell in the background closed.
        // Without this the service's documents arrived at the service and
        // showed up on the other device only at its next cold start
        // (measured on two devices; the same gap as on the other transport).
        // Its own gate: a session without access has nothing to fetch, and
        // the iCloud switch says nothing about this transport.
        CarrierRefreshers.register(self, zone: Self.serviceZone,
                                   gate: { [weak self] in self?.access != nil }) { [weak self] caller in
            await self?.refresh(by: caller)
        }
        // A changed network path is an occasion too: the socket of the old
        // path is dropped and a round opens a new one and fetches what was
        // missed. An event, not a timer.
        path?.onChange { [weak self] new in self?.pathChanged(new) }
        // The lasting device id arriving: what waited for it is listed and
        // written in one round.
        NotificationCenter.default.addObserver(forName: SyncHistoryStore.deviceIdArrived, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refresh(by: "device id") }
            }
        }
        startRound(by: "start")
    }

    private func pathChanged(_ new: MaerSyncPath) {
        guard access != nil, !halted else { return }
        // No network: the socket of the old path is no proof of anything,
        // and a round could only fail.
        guard new.satisfied else {
            if announcer.isOpen { drop(.path) }
            Logger.library.notice("MAERSYNC path \(new.line, privacy: .public); no round")
            return
        }
        // A new path is a new chance only if no open failed on it yet.
        if MaerSyncReopen.pathLiftsTheWait(new, failedOn: failedPaths) {
            openFailures = 0
            lastOpenAttempt = nil
        }
        if announcer.isOpen { drop(.path) }
        startRound(by: "path")
    }

    /// Drops a socket the app no longer trusts. Its loop ends without
    /// `onClose`, so the reason is said here.
    private func drop(_ cause: MaerSyncLiveness.Cause) {
        announcer.close()
        awaited = [:]
        Logger.library.notice("MAERSYNC socket dropped cause=\(cause.rawValue, privacy: .public)")
    }

    /// At every occasion that talks to the service anyway (a write, a round):
    /// an echo that stayed away past the window says the socket is silent.
    /// It is dropped, and a round opens a new one and fetches what was
    /// missed. A socket that is already closed (dropped for a timeout, or
    /// ended from outside) gets the same round, as soon as the wait after
    /// failed opens allows it; that is how playing in the background, which
    /// has no round of its own, gets the socket back. Only a session whose
    /// socket was open once does this. The round is started, not awaited: an
    /// occasion inside a round would otherwise wait for itself.
    ///
    /// Inside a round only the drop happens: the round opens the socket
    /// right after, and a second round of its own would fetch everything
    /// twice.
    private func checkEchoes(insideRound: Bool = false) {
        let cause: String
        if announcer.isOpen {
            guard MaerSyncLiveness.isSilent(Array(awaited.values), now: clock()) else { return }
            drop(.stale)
            guard !insideRound else { return }
            cause = "stale"
        } else {
            guard !insideRound else { return }
            guard lastOpenAttempt != nil, access != nil, !halted,
                  MaerSyncReopen.mayOpen(failures: openFailures, lastAttempt: lastOpenAttempt, now: clock())
            else { return }
            cause = "reopen"
        }
        startRound(by: cause)
    }

    /// A round an occasion starts and does not wait for, counted from now.
    private func startRound(by caller: String) {
        roundsInFlight += 1
        Task {
            await self.refresh(by: caller)
            self.roundsInFlight -= 1
        }
    }

    /// A version the socket should announce: the own write's echo, or a
    /// version another device wrote that a refused write revealed.
    private func expectEcho(kind: String, scope: String, version: String) {
        let key = MaerSyncLiveness.key(kind: kind, scope: scope)
        guard announcer.isOpen,
              MaerSyncLiveness.awaits(kind: kind, version: version, announcedKinds: announcedKinds,
                                      alreadyAnnounced: announced[key]) else { return }
        // The oldest wait counts: a newer write does not restart the window.
        let since = awaited[key]?.since ?? clock()
        awaited[key] = MaerSyncLiveness.Awaited(kind: kind, scope: scope, version: version, since: since)
    }

    /// The register's name for this session. Not a CloudKit zone: a push
    /// never names it, so it is woken by the occasions that name no zone.
    static let serviceZone = "maer-sync-service"

    /// One round: the socket if it is not open, the queue, the own claim,
    /// then what the service holds. Rounds form a chain: a caller's round
    /// runs after the one before it, so nobody's occasion is skipped and
    /// no two rounds interleave. A chain, not a flag: a loop that waits
    /// on a finished task while the flag's owner never gets to clear it
    /// spins forever (measured, the first witness hung on it).
    func refresh(by caller: String) async {
        let signpost = PerfSignpost.syncRound(.service, .maerSync)
        defer { signpost.end() }
        roundsInFlight += 1
        defer { roundsInFlight -= 1 }
        // One running and one waiting: the waiting one has not begun, so it
        // takes everything this occasion would; ten path changes in ten
        // seconds were ten full rounds one after another.
        if activeRounds >= 2, let waiting = refreshRun {
            Logger.library.notice("MAERSYNC round joined by=\(caller, privacy: .public)")
            await waiting.value
            return
        }
        let previous = refreshRun
        activeRounds += 1
        peakRounds = max(peakRounds, activeRounds)
        let run = Task {
            defer { self.activeRounds -= 1 }
            await previous?.value
            guard let access = self.access, !self.halted else { return }
            self.askedThisRound = []
            self.checkEchoes(insideRound: true)
            // Whether the socket carries now: open after the echo check, so
            // its echoes came in the window. A socket this round opens
            // itself did not carry; the round reads everything it missed.
            let isPull = caller == Self.pullCaller
            let carries = self.announcer.isOpen
            func reads(_ kind: String) -> Bool {
                MaerSyncLiveness.reads(kind: kind, isPull: isPull, socketCarries: carries,
                                       announcedKinds: self.announcedKinds)
            }
            if !self.announcer.isOpen { self.openSocket(access) }
            // After an identity change the new account is read first; its
            // writes wait for that (`unreadKinds`) and go out right after.
            if !self.unreadKinds.isEmpty {
                await self.takeStands(by: caller)
                for whole in self.wholeFamilies {
                    if await self.takeWhole(whole, by: caller) { whole.onChange?() }
                }
                for family in self.families { await self.take(family, by: caller) }
            }
            await self.flushStands(by: caller)
            for whole in self.wholeFamilies { await self.flushWhole(whole, by: caller) }
            for family in self.families { await self.flush(family, by: caller) }
            // The pull against a carrying socket leaves out the kinds the
            // socket announces (`MaerSyncLiveness.reads`); writing above
            // went as at every round.
            if reads(Self.standsKind) { await self.takeStands(by: caller) }
            for whole in self.wholeFamilies where reads(whole.kind) {
                if await self.takeWhole(whole, by: caller) { whole.onChange?() }
            }
            for family in self.families where reads(family.kind) { await self.take(family, by: caller) }
            // A way this round did not ask cannot keep a row that fails;
            // a round that left reads out asked them not, so it keeps all.
            let leftOut = !reads(Self.standsKind) || self.wholeFamilies.contains { !reads($0.kind) }
                || self.families.contains { !reads($0.kind) }
            if !leftOut { self.failing.keep(only: self.askedThisRound) }
        }
        refreshRun = run
        await run.value
    }

    // MARK: - The socket

    /// Opens the socket unless opens failed just before: then it waits the
    /// time `MaerSyncReopen` says, and says so once per failure.
    private func openSocket(_ access: MaerSyncAccess) {
        let now = clock()
        guard MaerSyncReopen.mayOpen(failures: openFailures, lastAttempt: lastOpenAttempt, now: now) else {
            if waitSaidAt != openFailures {
                waitSaidAt = openFailures
                Logger.library.notice("MAERSYNC socket waits failures=\(self.openFailures) seconds=\(Int(MaerSyncReopen.wait(afterFailures: self.openFailures)))")
            }
            return
        }
        lastOpenAttempt = now
        awaited = [:]
        // The line belongs to the account it was opened for: an announcement
        // or a close that arrives after a change of account (the switch
        // closes the line, what was on its way still comes) is not this
        // account's news.
        let generation = identityGeneration
        announcer.open(access: access, onAnnouncement: { [weak self] announcement in
            guard let self, self.stillAsked(generation, "announcement", by: "socket") else { return }
            self.took(announcement)
        }, onClose: { [weak self] established in
            guard let self, self.stillAsked(generation, "socket close", by: "socket") else { return }
            // A line that never stood is a failed open and makes the next one
            // wait, and its path is one on which opening failed; one that
            // stood and ended starts the count over.
            if established {
                self.openFailures = 0
                self.failedPaths = []
            } else {
                self.openFailures += 1
                if let current = self.path?.current { self.failedPaths.insert(current) }
            }
            self.awaited = [:]
            Logger.library.notice("MAERSYNC socket closed established=\(established) failures=\(self.openFailures); the next occasion opens it again")
        })
        Logger.library.notice("MAERSYNC socket open host=\(access.baseURL.host ?? "-", privacy: .public)")
    }

    /// An announcement names a document that moved. The own writes come
    /// back too, at the version this device just stored, and are known.
    /// Every announcement is also the socket's proof of life for the echo
    /// it carries.
    private func took(_ announcement: MaerSyncAnnouncement) {
        let key = MaerSyncLiveness.key(kind: announcement.kind, scope: announcement.scope)
        announced[key] = announcement.version
        // An announcement is the proof that the line stands.
        failedPaths = []
        // Any announcement of the same document proves the socket carries;
        // a newer version than the awaited one is no reason to doubt it.
        awaited[key] = nil
        switch announcement.kind {
        case Self.standsKind:
            guard announcement.version != standsVersion else { return }
            Task { await self.takeStands(by: "announcement") }
        case Self.playlistsKind, Self.choicesKind:
            guard let whole = wholeFamilies.first(where: { $0.kind == announcement.kind }),
                  announcement.version != whole.version else { return }
            Task { if await self.takeWhole(whole, by: "announcement") { whole.onChange?() } }
        default:
            guard let family = families.first(where: { $0.kind == announcement.kind }),
                  announcement.scope != deviceId(),
                  family.versions[announcement.scope] != announcement.version else { return }
            Task {
                if await self.take(family, scope: announcement.scope, by: "announcement") {
                    family.onChange?()
                }
            }
        }
    }

    /// Whether an answer still belongs to the account it was asked for.
    private func stillAsked(_ generation: Int, _ what: String, by caller: String) -> Bool {
        guard generation == identityGeneration else {
            Logger.library.notice("MAERSYNC \(what, privacy: .public) answer dropped by=\(caller, privacy: .public): asked before the account changed")
            return false
        }
        return true
    }

    // MARK: - The stands

    /// Into the mirror and the queue; the write goes out at once.
    func enqueue(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
        checkEchoes()
        for (id, entry) in upserts {
            stands[id] = entry
            queue[id] = entry
            queuedRemovals.remove(id)
        }
        for id in removing {
            stands[id] = nil
            queue[id] = nil
            queuedRemovals.insert(id)
        }
        persist()
        let handOver = Task { await self.flushStands(by: caller) }
        #if DEBUG
        lastStandsHandOver = handOver
        #else
        _ = handOver
        #endif
    }

    #if DEBUG
    /// The last hand-over of the stands to their write, for a witness. The
    /// writes form a chain (`flushStands`), so the last one ends after every
    /// one before it.
    private var lastStandsHandOver: Task<Void, Never>?

    /// For a witness: every stands write handed over so far has run or been
    /// refused. Two hand-overs have no promised order of start, so the end
    /// of the chain is waited for too, again until it no longer changes.
    func settleStands() async {
        await lastStandsHandOver?.value
        while let run = standsRun {
            await run.value
            if standsRun == run { break }
        }
    }
    #endif

    /// Sends the queue as the whole document with the version this device
    /// knows. A version that moved is taken in and the write repeated; a
    /// refusal keeps the queue and declares nothing, because a pot that
    /// shrank is the loss the gate is there to refuse.
    private func flushStands(by caller: String) async {
        let previous = standsRun
        let run = Task {
            await previous?.value
            await self.sendStands(by: caller)
        }
        standsRun = run
        await run.value
    }

    private func sendStands(by caller: String) async {
        guard !halted, !unreadKinds.contains(Self.standsKind), formatHolds[Self.standsKind] == nil else { return }
        let generation = identityGeneration
        var attempt = 0
        while generation == identityGeneration, let access, !(queue.isEmpty && queuedRemovals.isEmpty), attempt < Self.writeAttempts {
            let sending = queue
            let removing = queuedRemovals
            let document = stands
            let body: Data
            do {
                body = try MaerSyncStandsWire.encode(document)
            } catch {
                Logger.library.error("MAERSYNC stands not encodable entries=\(document.count) by=\(caller, privacy: .public); the queue waits")
                return
            }
            do {
                let answer = try await transport.write(kind: Self.standsKind, scope: "", body: body,
                                                       format: MaerSyncStandsWire.format, ifMatch: standsVersion,
                                                       declaredShrink: false, access: access)
                guard stillAsked(generation, "stands write", by: caller) else { return }
                answered(on: "stands write")
                switch answer {
                case .written(let etag):
                    standsVersion = etag
                    for (id, entry) in sending where queue[id] == entry { queue[id] = nil }
                    queuedRemovals.subtract(removing)
                    if lastRefusal?.kind == Self.standsKind { lastRefusal = nil }
                    persist()
                    Logger.library.notice("MAERSYNC stands written entries=\(document.count) bytes=\(body.count) version=\(etag, privacy: .public) by=\(caller, privacy: .public)")
                    expectEcho(kind: Self.standsKind, scope: "", version: etag)
                case .stale(let current):
                    // Another device wrote; its announcement is on its way or
                    // the socket is silent. Which one, the window decides.
                    if let current { expectEcho(kind: Self.standsKind, scope: "", version: current) }
                    attempt += 1
                    guard await takeStands(by: caller) else { return }
                case .refused(let reason):
                    lastRefusal = MaerSyncRefusal(kind: Self.standsKind, reason: reason, at: Date())
                    Logger.library.error("MAERSYNC stands refused reason=\(reason, privacy: .public) queued=\(self.queue.count) by=\(caller, privacy: .public); nothing is declared, the queue waits")
                    // A newer form lets the stands rest; the queue waits either way.
                    _ = await restsAfterRefusal(kind: Self.standsKind, scope: "", reason: reason, by: caller)
                    return
                }
            } catch {
                guard stillAsked(generation, "stands write", by: caller) else { return }
                note(error, on: "stands write", by: caller)
                return
            }
        }
        if attempt >= Self.writeAttempts {
            Logger.library.notice("MAERSYNC stands gave up after \(attempt) moved versions by=\(caller, privacy: .public); the queue waits for the next occasion")
        }
    }

    /// The service's stands into the mirror, the queue laid over them
    /// with the pot's rule. Returns whether the service answered.
    @discardableResult
    private func takeStands(by caller: String) async -> Bool {
        guard let access else { return false }
        let generation = identityGeneration
        let fetched: MaerSyncDocument?
        do {
            fetched = try await transport.fetch(kind: Self.standsKind, scope: "", access: access)
        } catch {
            guard stillAsked(generation, "stands fetch", by: caller) else { return false }
            note(error, on: "stands fetch", by: caller)
            return false
        }
        guard stillAsked(generation, "stands fetch", by: caller) else { return false }
        answered(on: "stands fetch")
        unreadKinds.remove(Self.standsKind)
        guard let fetched else {
            // The service holds no pot (yet, or no more): the next write is
            // the first, and the mirror is what waits to be sent. A mirror
            // of a pot that went kept its stands and the next write seeded
            // them back.
            standsVersion = nil
            stands = queue
            persist()
            _ = takesForm(Self.standsKind, nil, by: caller)
            return true
        }
        guard takesForm(Self.standsKind, fetched, by: caller) else {
            // Nothing of a newer form is read. The version is taken, so
            // the next write meets the service's gate of the form, and its
            // refusal starts the rest with the sentence the page shows.
            standsVersion = fetched.etag
            persist()
            return true
        }
        guard fetched.etag != standsVersion else { return true }
        let served: [String: [Double]]
        do {
            served = try MaerSyncStandsWire.decode(fetched.body)
        } catch {
            // Unreadable is not empty: the mirror STAYS, nothing local is
            // thrown away. But the VERSION is taken, and that is the change
            // (measured at the service, 15.09.): a truncated document was
            // stored as v66, this device kept naming v65, every write came
            // back 412, and for hours not one listening position was saved.
            // Twenty refusals in a row, and the device could not get out on
            // its own, because the way to the current version led through a
            // document it cannot decode. Keeping the version was written here
            // as care; it is a lock-out.
            //
            // So the next write names the version that exists and replaces a
            // document NOBODY can read with the pot this device holds, queue
            // included. What was in those bytes is not lost by this: it was
            // already lost when they were truncated.
            Logger.library.error("MAERSYNC stands unreadable version=\(fetched.etag, privacy: .public) bytes=\(fetched.body.count) by=\(caller, privacy: .public); the mirror stays, the version is taken so the next write can land")
            standsVersion = fetched.etag
            persist()
            // "Changed" here means: the way forward moved. The round carries
            // on and writes, instead of stopping at a document it cannot read.
            return true
        }
        // Per item the newer moment wins, the service wins a tie: the same
        // rule the cloud carrier lays its blob over its records with.
        var merged = CloudKitStandCarrier.union(cloud: served, legacy: queue)
        for id in queuedRemovals { merged[id] = nil }
        let before = stands
        stands = merged
        standsVersion = fetched.etag
        persist()
        Logger.library.notice("MAERSYNC stands fetched entries=\(served.count) version=\(fetched.etag, privacy: .public) by=\(caller, privacy: .public)")
        if merged != before { onStandsChange?() }
        return true
    }

    // MARK: - The whole documents: the playlists and the choices

    /// The own snapshot of the playlists, on its way at once.
    func writePlaylists(_ body: Data, by caller: String) { writeWhole(playlistsFamily, body, by: caller) }

    /// The own blob of the choices, on its way at once. Notes arrive in
    /// bursts (a sort, a rate); only the latest pending body is sent, the
    /// chain sends one at a time.
    func writeChoices(_ body: Data, by caller: String) { writeWhole(choicesFamily, body, by: caller) }

    /// A whole document of the account on its way. The session holds the
    /// body optimistically, so the runner's next synchronous read sees what
    /// it just stored; a version that moved is taken and the runner nudged.
    /// One path for the playlists and the choices: each kept a copy of it
    /// line for line before.
    private func writeWhole(_ family: WholeFamily, _ body: Data, by caller: String) {
        checkEchoes()
        family.pending = body
        family.body = body
        persist()
        Task { await self.flushWhole(family, by: caller) }
    }

    private func flushWhole(_ family: WholeFamily, by caller: String) async {
        let previous = family.run
        let run = Task {
            await previous?.value
            await self.sendWhole(family, by: caller)
        }
        family.run = run
        await run.value
    }

    private func sendWhole(_ family: WholeFamily, by caller: String) async {
        let kind = family.kind
        guard !halted, !unreadKinds.contains(kind), formatHolds[kind] == nil else { return }
        let generation = identityGeneration
        var attempt = 0
        while generation == identityGeneration, let access, let body = family.pending, attempt < Self.writeAttempts {
            do {
                let answer = try await transport.write(kind: kind, scope: "", body: body,
                                                       format: family.format, ifMatch: family.version,
                                                       declaredShrink: true, access: access)
                guard stillAsked(generation, "\(kind) write", by: caller) else { return }
                answered(on: "\(kind) write")
                switch answer {
                case .written(let etag):
                    family.version = etag
                    if family.pending == body { family.pending = nil }
                    if lastRefusal?.kind == kind { lastRefusal = nil }
                    persist()
                    Logger.library.notice("MAERSYNC \(kind, privacy: .public) written bytes=\(body.count) version=\(etag, privacy: .public) by=\(caller, privacy: .public)")
                    expectEcho(kind: kind, scope: "", version: etag)
                case .stale(let current):
                    if let current { expectEcho(kind: kind, scope: "", version: current) }
                    // A version moved under the write: take what the service
                    // holds and let the runner re-merge and write again. The
                    // merge is the runner's rule, never the session's.
                    //
                    // The runner is asked WHETHER OR NOT the re-read reports a
                    // foreign change. "My write did not land" and "the document
                    // moved since I last read it" are different questions, and
                    // taking answers only the second: a device that had already
                    // read this version gets `false`, and the own write, whose
                    // body was just dropped, was gone without a trace
                    // (measured at the service: four refusals, three repeated,
                    // the playlists never).
                    attempt += 1
                    // Only the body that was sent: a later one queued meanwhile stays.
                    if family.pending == body { family.pending = nil }
                    persist()
                    _ = await takeWhole(family, by: caller)
                    family.onChange?()
                case .refused(let reason):
                    // A shrink below the floor or a format the service holds
                    // newer. Both documents MAY shrink (a deleted list, a
                    // pruned rate, an aged tombstone), so a refusal here is
                    // the newer-format case: nothing is declared, the runner
                    // keeps its state, the write does not clobber.
                    lastRefusal = MaerSyncRefusal(kind: kind, reason: reason, at: Date())
                    Logger.library.error("MAERSYNC \(kind, privacy: .public) refused reason=\(reason, privacy: .public) by=\(caller, privacy: .public)")
                    // At rest the body waits for the build that reads the form.
                    let resting = await restsAfterRefusal(kind: kind, scope: "", reason: reason, by: caller)
                    if !resting {
                        if family.pending == body { family.pending = nil }
                    }
                    persist()
                    return
                }
            } catch {
                guard stillAsked(generation, "\(kind) write", by: caller) else { return }
                note(error, on: "\(kind) write", by: caller)
                return
            }
        }
    }

    /// The service's document of `family` into the mirror. Returns whether
    /// it changed, so the caller can wake the runner. Unreadable is not
    /// empty: the body stays and so does the version, so the next write
    /// names a version that moved and comes back here rather than
    /// overwriting what it never read.
    @discardableResult
    private func takeWhole(_ family: WholeFamily, by caller: String) async -> Bool {
        let kind = family.kind
        guard let access else { return false }
        let generation = identityGeneration
        let fetched: MaerSyncDocument?
        do {
            fetched = try await transport.fetch(kind: kind, scope: "", access: access)
        } catch {
            guard stillAsked(generation, "\(kind) fetch", by: caller) else { return false }
            note(error, on: "\(kind) fetch", by: caller)
            return false
        }
        guard stillAsked(generation, "\(kind) fetch", by: caller) else { return false }
        answered(on: "\(kind) fetch")
        unreadKinds.remove(kind)
        guard let fetched else {
            // The service holds none yet: the next write is the first.
            if family.version != nil { family.version = nil; persist() }
            _ = takesForm(kind, nil, by: caller)
            return false
        }
        guard takesForm(kind, fetched, by: caller) else {
            // As for the stands: the version, never the body.
            family.version = fetched.etag
            persist()
            return false
        }
        guard fetched.etag != family.version else { return false }
        family.body = fetched.body
        family.version = fetched.etag
        // A body still waiting was built on the version before; sent under
        // this one it would overwrite what another device just wrote (its
        // own answer may have been lost on the way). It goes; the runner,
        // told of the change, merges and writes again.
        if family.pending != nil {
            family.pending = nil
            Logger.library.notice("MAERSYNC \(kind, privacy: .public) pending dropped: the version moved, the runner merges again")
        }
        persist()
        Logger.library.notice("MAERSYNC \(kind, privacy: .public) fetched bytes=\(fetched.body.count) version=\(fetched.etag, privacy: .public) by=\(caller, privacy: .public)")
        return true
    }

    // MARK: - The families with one document per device

    /// Every device's claim as far as this device knows, by device.
    var claims: [String: PlaybackClaim] {
        claimFamily.bodies.compactMapValues(MaerSyncClaimWire.decode)
    }

    /// The own claim, on its way at once. A newer one written while the
    /// last is still travelling replaces it in the queue of one.
    func writeClaim(_ claim: PlaybackClaim, by caller: String) {
        do {
            write(claimFamily, scope: claim.deviceId, body: try MaerSyncClaimWire.encode(claim), by: caller)
        } catch {
            Logger.library.error("MAERSYNC claim not encodable by=\(caller, privacy: .public)")
        }
    }

    /// Forgets a device's claim here and only here. The service has no
    /// ceiling, so an orphan costs nothing there, and another device's
    /// document is not this device's to delete. The version stays known,
    /// so the next listing does not fetch the same orphan again.
    func forgetClaim(deviceId id: String) {
        claimFamily.bodies[id] = nil
    }

    /// Every device's statistics pot as bytes, by device; the carrier
    /// decodes, so the session knows nothing of what a pot is.
    var statsBodies: [String: Data] { statsFamily.bodies }
    /// Whether the statistics pots were listed in this session yet, the
    /// own one read when it stood there.
    var statsListed: Bool { statsFamily.listed }

    /// This device's scope, from the ONE source the session itself uses.
    /// Exposed so a runner cannot pick a second answer to the same question
    /// and silently write into a scope the session then treats as foreign.
    var ownDeviceId: String? { deviceId() }

    /// Every device's sealed feed block, by device. The session never looks
    /// inside: it carries bytes it cannot read, which is the point.
    var feedAuthBodies: [String: Data] { feedAuthFamily.bodies }
    /// Whether the feed credential blocks were listed in this session yet.
    var feedAuthListed: Bool { feedAuthFamily.listed }
    /// Whether this device's own block stands at the service: written, and
    /// nothing newer waiting to go.
    var feedAuthOwnBlockStands: Bool { feedAuthFamily.pending == nil && feedAuthFamily.ownVersion != nil }

    func writeFeedAuth(_ body: Data, deviceId: String, by caller: String) {
        write(feedAuthFamily, scope: deviceId, body: body, by: caller)
    }

    func writeStats(_ body: Data, deviceId: String, by caller: String) {
        write(statsFamily, scope: deviceId, body: body, by: caller)
    }

    /// The own document of a family, on its way at once.
    private func write(_ family: ScopedFamily, scope: String, body: Data, by caller: String) {
        checkEchoes()
        family.pending = body
        family.bodies[scope] = body
        Task { await self.flush(family, by: caller) }
    }

    private func flush(_ family: ScopedFamily, by caller: String) async {
        let previous = family.run
        let run = Task {
            await previous?.value
            await self.send(family, by: caller)
        }
        family.run = run
        await run.value
    }

    private func send(_ family: ScopedFamily, by caller: String) async {
        guard !halted, !unreadKinds.contains(family.kind), formatHolds[family.kind] == nil else { return }
        let generation = identityGeneration
        // The pending document waits for the lasting id and goes then.
        guard let scope = deviceId() else {
            Logger.library.notice("MAERSYNC \(family.kind, privacy: .public) write held: no lasting device id by=\(caller, privacy: .public)")
            return
        }
        var attempt = 0
        while generation == identityGeneration, let access, let body = family.pending, attempt < Self.writeAttempts {
            do {
                let answer = try await transport.write(kind: family.kind, scope: scope, body: body,
                                                       format: family.format, ifMatch: family.ownVersion,
                                                       declaredShrink: family.declaredShrink, access: access)
                guard stillAsked(generation, "\(family.kind) write", by: caller) else { return }
                answered(on: "\(family.kind) write")
                switch answer {
                case .written(let etag):
                    family.ownVersion = etag
                    if family.pending == body { family.pending = nil }
                    if lastRefusal?.kind == family.kind { lastRefusal = nil }
                    expectEcho(kind: family.kind, scope: scope, version: etag)
                case .stale(let current):
                    // The own document is only ever written by this device;
                    // a version that moved is a restart that forgot it. The
                    // stored one is taken and the write repeated, because
                    // what this device holds now is newer than anything it
                    // wrote before.
                    attempt += 1
                    if family === statsFamily {
                        // The statistics read what stands under the own scope
                        // before they write over it: a pot another device
                        // wrote there is the one sign of a shared id, and
                        // the store judges it (`noteOwnPot`). Left, the id
                        // writes nothing more.
                        guard await take(family, scope: scope, by: caller) else { return }
                        family.ownVersion = family.versions[scope]
                        family.onChange?()
                        guard deviceId() == scope else { return }
                    } else if let current {
                        family.ownVersion = current
                    } else {
                        let stored = try await transport.fetch(kind: family.kind, scope: scope, access: access)?.etag
                        guard stillAsked(generation, "\(family.kind) write", by: caller) else { return }
                        family.ownVersion = stored
                    }
                case .refused(let reason):
                    lastRefusal = MaerSyncRefusal(kind: family.kind, reason: reason, at: Date())
                    Logger.library.error("MAERSYNC \(family.kind, privacy: .public) refused reason=\(reason, privacy: .public) by=\(caller, privacy: .public)")
                    // At rest the document waits for the build that reads the form.
                    let resting = await restsAfterRefusal(kind: family.kind, scope: scope, reason: reason, by: caller)
                    if !resting {
                        if family.pending == body { family.pending = nil }
                    }
                    return
                }
            } catch {
                guard stillAsked(generation, "\(family.kind) write", by: caller) else { return }
                note(error, on: "\(family.kind) write", by: caller)
                return
            }
        }
    }

    /// The other devices' documents of a family: the listing says which
    /// scopes exist and at which version, and only a version this device
    /// has not seen is fetched. A scope no longer listed is gone.
    private func take(_ family: ScopedFamily, by caller: String) async {
        guard let access else { return }
        // Without the lasting id a listing cannot tell the own documents
        // from foreign ones; it runs once the id arrived.
        guard let own = deviceId() else {
            Logger.library.notice("MAERSYNC \(family.kind, privacy: .public) listing held: no lasting device id by=\(caller, privacy: .public)")
            return
        }
        let generation = identityGeneration
        let listed: [MaerSyncListed]
        do {
            listed = try await transport.list(kind: family.kind, access: access)
        } catch {
            guard stillAsked(generation, "\(family.kind) listing", by: caller) else { return }
            note(error, on: "\(family.kind) listing", by: caller)
            return
        }
        guard stillAsked(generation, "\(family.kind) listing", by: caller) else { return }
        answered(on: "\(family.kind) listing")
        unreadKinds.remove(family.kind)
        let failedBefore = family.failedFetches
        decideUnreadRest(family.kind, stored: listed.first { $0.scope == own }?.format, by: caller)
        var changed = false
        var seen: Set<String> = [own]
        for entry in listed where entry.scope != own {
            seen.insert(entry.scope)
            guard family.versions[entry.scope] != entry.etag else { continue }
            if await take(family, scope: entry.scope, by: caller) { changed = true }
        }
        // The statistics read their own pot once while this run knows no
        // version of it: after a fresh install it is the device's listening
        // from before, which the store takes back before it publishes
        // (`StatsCarrier.hasDeliveredFirst`); its version is what the next
        // write names, so that write replaces the pot it read.
        if family === statsFamily, family.ownVersion == nil, family.pending == nil,
           listed.contains(where: { $0.scope == own }),
           await take(family, scope: own, by: caller) {
            family.ownVersion = family.versions[own]
            changed = true
        }
        // A fetch of the loop may have come back under another account.
        guard stillAsked(generation, "\(family.kind) listing", by: caller) else { return }
        for scope in family.bodies.keys where !seen.contains(scope) {
            family.bodies[scope] = nil
            family.versions[scope] = nil
            changed = true
        }
        // A listing whose fetch failed is no listing: a scope it names was
        // not read, and a runner that holds for the first listing (the
        // statistics for their own pot) would end its hold without it.
        // The next round asks again.
        guard family.failedFetches == failedBefore else {
            Logger.library.notice("MAERSYNC \(family.kind, privacy: .public) listing not whole: a fetch failed by=\(caller, privacy: .public)")
            if changed { family.onChange?() }
            return
        }
        // The first listing is news even when it found nothing: a runner
        // that held back for it runs now.
        let first = !family.listed
        family.listed = true
        if changed || first { family.onChange?() }
    }

    private func take(_ family: ScopedFamily, scope: String, by caller: String) async -> Bool {
        guard let access else { return false }
        let generation = identityGeneration
        do {
            let fetched = try await transport.fetch(kind: family.kind, scope: scope, access: access)
            guard stillAsked(generation, "\(family.kind) fetch", by: caller) else { return false }
            answered(on: "\(family.kind) fetch")
            guard let document = fetched else {
                family.bodies[scope] = nil
                family.versions[scope] = nil
                return true
            }
            let own = ownFormats[family.kind] ?? 0
            if MaerSyncFormatHold.rests(own: own, stored: document.format) {
                // The own scope, read by the statistics at their first read
                // and before a write over a moved version: a newer build of
                // this device wrote it, and a write in the older form would
                // replace it. The kind rests, as after a refusal at a newer
                // form, without a sentence; the rest ends with a build that
                // reads the form. Answers false: no version is taken over
                // and the write is not repeated.
                if scope == deviceId() {
                    rests[family.kind] = MaerSyncRest(format: document.format, reason: "", at: Date().timeIntervalSince1970)
                    saveRests()
                    Logger.library.error("MAERSYNC \(family.kind, privacy: .public) rests: the own document stands in form \(document.format), this build reads \(own) by=\(caller, privacy: .public)")
                    return false
                }
                // Another device's document counts as none: its fields may
                // still decode and mean something else. The version is
                // noted, so it is not fetched again each round; that
                // device's next write in a readable form is taken.
                family.bodies[scope] = nil
                family.versions[scope] = document.etag
                Logger.library.notice("MAERSYNC \(family.kind, privacy: .public) foreign document not taken: form \(document.format), this build reads \(own) by=\(caller, privacy: .public)")
                return true
            }
            family.bodies[scope] = document.body
            family.versions[scope] = document.etag
            return true
        } catch {
            guard stillAsked(generation, "\(family.kind) fetch", by: caller) else { return false }
            family.failedFetches += 1
            note(error, on: "\(family.kind) fetch", by: caller)
            return false
        }
    }

    // MARK: - Failures

    private func note(_ error: Error, on what: String, by caller: String) {
        // Every failure of a way counts in its row; only a status counts up.
        askedThisRound.insert(what)
        failing.record(MaerSyncFailing.outcome(of: error), on: what, at: Date(timeIntervalSince1970: clock()))
        // A token withdrawn by a password change stops the rounds the same
        // way; the reason stays in the log line.
        if let failure = error as? MaerSyncFailure, failure == .unauthorized || failure == .passwordChanged {
            unauthorized = true
            passwordWithdrawn = failure == .passwordChanged
            announcer.close()
            Logger.library.error("MAERSYNC signed out: the service refused the token on \(what, privacy: .public) by=\(caller, privacy: .public) reason=\(String(describing: failure), privacy: .public); nothing runs until the next sign-in")
            return
        }
        if let failure = error as? MaerSyncFailure, case .serviceKeyChanged(let held, let offered) = failure {
            // An EVENT, never a silent swap and never a silent refusal:
            // the rounds stop, the page shows both fingerprints, and a
            // person decides. Nothing was sent to whoever offered the key.
            keyChange = MaerSyncKeyChange(held: held, offered: offered)
            announcer.close()
            Logger.library.error("MAERSYNC stopped: the service offers a different key than the one held, on \(what, privacy: .public) by=\(caller, privacy: .public); nothing runs until somebody looks")
            return
        }
        if let failure = error as? MaerSyncFailure, failure == .serviceIsOlder {
            serviceOlder = true
            announcer.close()
            Logger.library.error("MAERSYNC stopped: the service is older than this app, on \(what, privacy: .public) by=\(caller, privacy: .public); nothing runs until the next sign-in or start")
            return
        }
        if let failure = error as? MaerSyncFailure, case .keyPinNotStored(let status) = failure {
            // Not a halt: nothing waits for a person, and the next round
            // asks again. The page says it until a way goes through.
            keyNotStored = MaerSyncKeyNotStored(status: status.map(Int.init))
            Logger.library.error("MAERSYNC \(what, privacy: .public) did not open: the key could not be stored, status=\(status.map(String.init) ?? "-", privacy: .public) by=\(caller, privacy: .public); the next round asks again")
            return
        }
        // The line of a key not stored follows the keychain: a later
        // handshake that held the key cleared its failure there, also when
        // the request after it failed for another reason.
        if keyNotStored != nil, let base = access?.baseURL, ServiceKeyPin.failedStatus(for: base) == nil {
            keyNotStored = nil
        }
        guard !error.isCancellation else { return }
        Logger.library.notice("MAERSYNC \(what, privacy: .public) failed reason=\(MaerSyncFailure.reason(of: error), privacy: .public) by=\(caller, privacy: .public)")
        // A request that died on the line says the socket on the same line
        // proves nothing any more; the queue keeps what did not arrive.
        if MaerSyncLiveness.isLineLoss(error), announcer.isOpen { drop(.timeout) }
    }

    // MARK: - The door

    private func persist() {
        // While the access is unknown no identity names the state.
        guard !accessUnknown else { return }
        rows.set(key(Self.mirrorKey), stands)
        rows.set(key(Self.queueKey), queue)
        StandMirrorStore.saveList(Array(queuedRemovals), key: key(Self.removalsKey), defaults: defaults)
        if let standsVersion {
            defaults.set(standsVersion, forKey: key(Self.versionKey))
        } else {
            defaults.removeObject(forKey: key(Self.versionKey))
        }
        // The documents in their rows: an unchanged body writes nothing.
        documentRows.setBody(key(Self.playlistsMirrorKey), playlistsBody)
        documentRows.setBody(key(Self.playlistsPendingKey), playlistsPending)
        documentRows.setBody(key(Self.choicesMirrorKey), choicesBody)
        documentRows.setBody(key(Self.choicesPendingKey), choicesPending)
        if let playlistsVersion {
            defaults.set(playlistsVersion, forKey: key(Self.playlistsVersionKey))
        } else {
            defaults.removeObject(forKey: key(Self.playlistsVersionKey))
        }
        if let choicesVersion {
            defaults.set(choicesVersion, forKey: key(Self.choicesVersionKey))
        } else {
            defaults.removeObject(forKey: key(Self.choicesVersionKey))
        }
    }
}

// MARK: - The two carriers

/// The pot on the service. The service has no ceiling, so nothing is
/// pruned, and the sync history names the service rather than iCloud.
@MainActor
final class MaerSyncStandCarrier: StandCarrier {
    private let session: MaerSyncSession
    /// The account this carrier was made under; it writes and reads only for it.
    private let account: String?

    init(session: MaerSyncSession) {
        self.session = session
        self.account = session.carrierAccount
    }

    var name: String { session.name }
    var hasRoomLimit: Bool { false }
    var historyService: SyncHistoryEntry.Service { .maerSync }
    /// Every thirty seconds while playing. Against a socket that carries,
    /// the pull reads none of the kinds the socket announces
    /// (`MaerSyncLiveness.reads`): it finds a silent socket by its missing
    /// echo, opens a dead one, and sends what waits. After a drop, or with
    /// a socket it opens itself, the round reads everything it missed.
    /// Chosen, not measured; the host measurement may move it.
    var pullSeconds: Double { 30 }
    /// Once a minute, like the iCloud carriers: a whole-pot write is a
    /// compare-and-set of the document, and a second per second of
    /// playback would be a document a second. Chosen, not measured.
    var sendCadenceSeconds: Double { 60 }

    func stands() -> [String: [Double]] {
        guard session.carries(account, family: "stands", way: "read") else { return [:] }
        return session.stands
    }

    func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
        guard !upserts.isEmpty || !removing.isEmpty else { return }
        guard session.carries(account, family: "stands", way: "write") else { return }
        session.enqueue(upserts: upserts, removing: removing, by: caller)
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        session.onStandsChange = onChange
        session.start()
    }

    /// The session stays, it is shared and needs an access to talk at all;
    /// only this family's hook is let go, so the session wakes no runner
    /// that took another carrier.
    func stop() {
        session.onStandsChange = nil
    }

    func refresh(by caller: String) async {
        let signpost = PerfSignpost.syncRound(.stand, .maerSync)
        defer { signpost.end() }
        await session.refresh(by: caller)
    }
}

/// The claim on the service: one document per device, only the own one
/// written.
@MainActor
final class MaerSyncClaimCarrier: ClaimCarrier {
    private let session: MaerSyncSession
    /// The account this carrier was made under; it writes and reads only for it.
    private let account: String?

    init(session: MaerSyncSession) {
        self.session = session
        self.account = session.carrierAccount
    }

    var name: String { session.name }
    /// The service does not throttle, so this is a choice: a jump per
    /// second need not travel as a claim per second, and the socket
    /// delivers each one at once anyway.
    var heartbeatSeconds: Double { 10 }
    var signpostCarrier: PerfSignpost.Carrier { .maerSync }

    func write(_ claim: PlaybackClaim) {
        guard session.carries(account, family: "claim", way: "write") else { return }
        session.writeClaim(claim, by: "claim")
    }

    func claims() -> [PlaybackClaim] {
        guard session.carries(account, family: "claim", way: "read") else { return [] }
        return Array(session.claims.values)
    }

    func remove(deviceId: String) {
        guard session.carries(account, family: "claim", way: "write") else { return }
        session.forgetClaim(deviceId: deviceId)
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        session.claimFamily.onChange = onChange
        session.start()
    }

    /// The session stays, it is shared and needs an access to talk at all;
    /// only this family's hook is let go, so the session wakes no runner
    /// that took another carrier.
    func stop() {
        session.claimFamily.onChange = nil
    }
}

/// The statistics on the service: one pot per device, only the own one
/// written, every other read. No ceiling, so nothing is capped and the
/// whole pot travels.
@MainActor
final class MaerSyncStatsCarrier: StatsCarrier {
    private let session: MaerSyncSession
    /// The account this carrier was made under; it writes and reads only for it.
    private let account: String?

    init(session: MaerSyncSession) {
        self.session = session
        self.account = session.carrierAccount
    }

    var name: String { session.name }
    var hasRoomLimit: Bool { false }
    var hasDeliveredFirst: Bool { session.statsListed }

    func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
        guard session.carries(account, family: "stats", way: "write") else { return }
        do {
            session.writeStats(try MaerSyncStatsWire.encode(pot), deviceId: deviceId, by: caller)
        } catch {
            Logger.library.error("MAERSYNC stats not encodable by=\(caller, privacy: .public)")
        }
    }

    func pots() -> [String: ListeningStatsData] {
        guard session.carries(account, family: "stats", way: "read") else { return [:] }
        return session.statsBodies.compactMapValues(MaerSyncStatsWire.decode)
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        session.statsFamily.onChange = onChange
        session.start()
    }

    /// The session stays, it is shared and needs an access to talk at all;
    /// only this family's hook is let go, so the session wakes no runner
    /// that took another carrier.
    func stop() {
        session.statsFamily.onChange = nil
    }

    func refresh(by caller: String) async {
        let signpost = PerfSignpost.syncRound(.stats, .maerSync)
        defer { signpost.end() }
        await session.refresh(by: caller)
    }
}

/// The Mär playlists on the service: ONE whole document over the session's
/// `playlists` channel. The far side is what the session last fetched; a
/// store hands the merged snapshot to the session, which compare-and-sets
/// it. The merge (`MaerPlaylistMerge`) stays in the runner, so this carrier
/// only encodes, decodes and forwards.
@MainActor
final class MaerSyncPlaylistCarrier: PlaylistCarrier {
    private let session: MaerSyncSession
    /// The account this carrier was made under; it writes and reads only for it.
    private let account: String?

    init(session: MaerSyncSession) {
        self.session = session
        self.account = session.carrierAccount
    }

    var name: String { session.name }

    func held() -> MaerPlaylistMerge.Snapshot {
        guard session.carries(account, family: "playlists", way: "read") else { return MaerPlaylistMerge.Snapshot() }
        guard let body = session.playlistsBody else { return MaerPlaylistMerge.Snapshot() }
        // Unreadable reads as nothing HERE, but the runner's write of the
        // local state then meets the service's format gate (an older format
        // never lands), so a body this build cannot read is not overwritten.
        return MaerSyncPlaylistWire.decode(body) ?? MaerPlaylistMerge.Snapshot()
    }

    func store(_ snapshot: MaerPlaylistMerge.Snapshot) {
        guard session.carries(account, family: "playlists", way: "write") else { return }
        do {
            session.writePlaylists(try MaerSyncPlaylistWire.encode(snapshot), by: "reconcile")
        } catch {
            Logger.library.error("MAERSYNC playlists not encodable")
        }
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        session.onPlaylistsChange = onChange
        session.start()
    }

    /// The session stays, it is shared and needs an access to talk at all;
    /// only this family's hook is let go, so the session wakes no runner
    /// that took another carrier.
    func stop() {
        session.onPlaylistsChange = nil
    }

    func refresh(by caller: String) async {
        let signpost = PerfSignpost.syncRound(.playlists, .maerSync)
        defer { signpost.end() }
        await session.refresh(by: caller)
    }
}

/// The playlists snapshot on the wire: the SAME plist-shaped dictionaries
/// the key-value blob uses (so one tolerant shape serves both ways), as
/// JSON with sorted keys, so the same snapshot gives the same bytes and a
/// needless write is a byte-for-byte match the runner already skips. A
/// field added later reads through the tolerant helpers, never throws.
/// Format 1.

nonisolated enum MaerSyncPlaylistWire {
    static let format = 1

    static func encode(_ snapshot: MaerPlaylistMerge.Snapshot) throws -> Data {
        var lists: [String: Any] = [:]
        for (id, entry) in snapshot.lists {
            // The service writes an empty name for a list without a device.
            // Nothing is passed over here: the format of the service keeps
            // an older build from overwriting what a newer one wrote.
            lists[id] = KeyValuePlaylistCarrier.payload(of: entry, device: entry.device ?? "", passing: nil)
        }
        let object: [String: Any] = ["lists": lists, "tombstones": snapshot.tombstones]
        return try JSONBody.data(object, options: [.sortedKeys])
    }

    static func decode(_ data: Data) -> MaerPlaylistMerge.Snapshot? {
        // bearable, because an unreadable body is no snapshot: the carrier reads nil as empty, and the service's format lock keeps the older write out
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var snapshot = MaerPlaylistMerge.Snapshot()
        for (id, value) in (object["lists"] as? [String: Any]) ?? [:] {
            if let entry = KeyValuePlaylistCarrier.entry(from: value) { snapshot.lists[id] = entry }
        }
        for (id, value) in (object["tombstones"] as? [String: Any]) ?? [:] {
            if let stamp = (value as? NSNumber)?.doubleValue { snapshot.tombstones[id] = stamp }
        }
        return snapshot
    }
}

/// The user choices on the service: ONE whole document over the session's
/// `choices` channel. The far side is what the session last fetched; the
/// runner hands the merged blob to the session, which compare-and-sets it.
/// The merge (`UserChoiceMerge`) stays in the runner, so this carrier only
/// encodes, decodes and forwards. The old premium-classification lists
/// were only ever in the key-value store, so here they read as none.
@MainActor
final class MaerSyncChoiceCarrier: ChoiceCarrier {
    private let session: MaerSyncSession
    /// The account this carrier was made under; it writes and reads only for it.
    private let account: String?

    init(session: MaerSyncSession) {
        self.session = session
        self.account = session.carrierAccount
    }

    var name: String { session.name }

    func loadBlob() -> [String: Any] {
        guard session.carries(account, family: "choices", way: "read") else { return [:] }
        guard let body = session.choicesBody else { return [:] }
        // Unreadable reads as nothing HERE, but the runner's write of the
        // local state then meets the service's format gate (an older format
        // never lands), so a body this build cannot read is not overwritten.
        return MaerSyncChoiceWire.decode(body) ?? [:]
    }

    func storeBlob(_ blob: [String: Any]) {
        guard session.carries(account, family: "choices", way: "write") else { return }
        do {
            session.writeChoices(try MaerSyncChoiceWire.encode(blob), by: "reconcile")
        } catch {
            Logger.library.error("MAERSYNC choices not encodable")
        }
    }

    /// The session sends its own write and coalesces bursts by itself;
    /// nothing waits here to be flushed.
    func flush() {}

    func start(onChange: @escaping @MainActor () -> Void) {
        session.onChoicesChange = onChange
        session.start()
    }

    /// The session stays, it is shared and needs an access to talk at all;
    /// only this family's hook is let go, so the session wakes no runner
    /// that took another carrier.
    func stop() {
        session.onChoicesChange = nil
    }
}

/// The choices blob on the wire: every entry as `{t, v}` like the key-value
/// blob, but with the value TAGGED by its type (`s` string, `b` bool, `i`
/// int, `d` double, `l` string list, `x` data as base64), because JSON
/// blurs bool and int and cannot hold data, and the merge's equal-value
/// guard must read back exactly what was written. A tombstone has no `v`.
/// Sorted keys, so the same blob gives the same bytes. Format 1: the six
/// tags above. A new kind of value is a new tag and raises the format (a
/// fence holds the cases of `UserChoiceValue` against it). A tag this build
/// does not know is kept raw and written back unchanged.
nonisolated enum MaerSyncChoiceWire {
    static let format = 1

    static func encode(_ blob: [String: Any]) throws -> Data {
        var entries: [String: Any] = [:]
        var untaggable = 0
        for (key, raw) in blob {
            guard let entry = UserChoiceEntry.from(plist: raw) else { continue }
            var payload: [String: Any] = ["t": entry.t]
            if let value = entry.value {
                payload["v"] = tagged(value)
            } else if entry.unknownKind {
                // The tag as it came from the service goes back unchanged.
                // An unknown value from another carrier has no tag here and
                // is left out rather than sent as a tombstone.
                guard let rawTag = (raw as? [String: Any])?[UserChoiceEntry.rawWireKey] else {
                    untaggable += 1
                    continue
                }
                payload["v"] = rawTag
            }
            entries[key] = payload
        }
        if untaggable > 0 {
            Logger.library.error("MAERSYNC choices of an unknown kind without a tag left out count=\(untaggable)")
        }
        return try JSONBody.data(["entries": entries], options: [.sortedKeys])
    }

    static func decode(_ data: Data) -> [String: Any]? {
        // bearable, because an unreadable body is no blob: the carrier reads nil as empty, and the service's format lock keeps the older write out
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = object["entries"] as? [String: Any] else { return nil }
        var blob: [String: Any] = [:]
        for (key, raw) in entries {
            guard let dict = raw as? [String: Any],
                  let t = (dict["t"] as? NSNumber)?.doubleValue else { continue }
            var value: UserChoiceValue?
            if let tag = dict["v"] {
                // An unknown tag is a value this build cannot read: kept raw,
                // never turned into a tombstone, written back as it came.
                guard let read = untagged(tag) else {
                    blob[key] = ["t": t, UserChoiceEntry.rawWireKey: tag]
                    continue
                }
                value = read
            }
            blob[key] = UserChoiceEntry(value: value, t: t).plist
        }
        return blob
    }

    static func tagged(_ value: UserChoiceValue) -> [String: Any] {
        switch value {
        case .string(let v): return ["s": v]
        case .bool(let v): return ["b": v]
        case .int(let v): return ["i": v]
        case .double(let v): return ["d": v]
        case .stringList(let v): return ["l": v]
        case .data(let v): return ["x": v.base64EncodedString()]
        }
    }

    /// The tag decides the type, so an NSNumber is read as what the tag
    /// says and never guessed at.
    static func untagged(_ raw: Any) -> UserChoiceValue? {
        guard let dict = raw as? [String: Any], dict.count == 1, let first = dict.first else { return nil }
        switch first.key {
        case "s": return (first.value as? String).map(UserChoiceValue.string)
        case "b": return (first.value as? NSNumber).map { .bool($0.boolValue) }
        case "i":
            // Whole or dropped, and the drop is said: `intValue` cut a
            // number from another device silently.
            guard let number = first.value as? NSNumber else { return nil }
            guard let whole = WholeNumber.of(number) else {
                Logger.library.notice("MAERSYNC choice carries no whole number, dropped")
                return nil
            }
            return .int(whole)
        case "d": return (first.value as? NSNumber).map { .double($0.doubleValue) }
        case "l": return (first.value as? [String]).map(UserChoiceValue.stringList)
        case "x": return (first.value as? String).flatMap { Data(base64Encoded: $0) }.map(UserChoiceValue.data)
        default: return nil
        }
    }
}

/// The one session of the app, built on first use over the door's
/// transport and socket. Both carriers take it by init, so a witness
/// hands in a session over fakes and nothing here is reached by name
/// from a view.
@MainActor
enum MaerSyncCarriers {
    /// The stem of every name the session answers with. A surface that
    /// asks a runner WHAT CARRIES compares against this, so the two cannot
    /// drift into different spellings. It lives at the door, not at the
    /// session: a surface may know the door, and the fence holds that the
    /// session itself is named only behind the seam.
    nonisolated static let carrierNameStem = "maer-sync"

    static let session = MaerSyncSession(transport: MaerSyncHTTP(), announcer: MaerSyncSocket(),
                                         access: { MaerSyncAccess.stored() },
                                         identity: { MaerSyncIdentity.stored() },
                                         accessUnknown: { MaerSyncAccess.read() == .unknown || MaerSyncIdentity.readStored() == .unknown },
                                         deviceId: { SyncHistoryStore.lastingDeviceId },
                                         path: NetworkMonitor.shared)
}
