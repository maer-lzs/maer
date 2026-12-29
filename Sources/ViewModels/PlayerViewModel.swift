// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import AVFoundation
import MediaPlayer
import UIKit
import OSLog

@MainActor
final class PlayerViewModel: NSObject, ObservableObject {

    /// Shown when the app would write a noticeably LOWER progress to the server
    /// than was last saved. This is the central safeguard against exactly the
    /// reset-to-0 problem.
    struct ServerConflict: Identifiable {
        /// The title the conflict belongs to.
        let itemId: String
        let serverTime: Double
        let localTime: Double
        /// The moment (ms) of another device's further place that is held
        /// (`RunningPlay`); nil for a place of this title's server.
        var heldMs: Double?
        var id: Double { localTime }
    }

    /// Shown when several fast jumps came IN A ROW via the lock screen/control
    /// center. A typical pattern for accidental pocket contact, since iOS has no
    /// palm detection there. Affects lock-screen jumps only, never buttons within
    /// the app itself.
    struct SuspiciousLockscreenJump: Identifiable {
        let beforeTime: Double
        let afterTime: Double
        var id: Double { afterTime }
    }

    /// Visible sync status in the player. Makes it clear at a glance whether the
    /// current progress is really safely saved. Precisely because this app is
    /// defined by reliable sync, this should not happen out of sight.
    enum SyncStatus: Equatable {
        case synced
        /// Offline. Sits in the SyncQueue, sent automatically later.
        case queued
        /// Connection lost, current state NOT written yet. But nothing is (yet)
        /// in the queue (no syncProgress failure).
        case offline
        /// Real error (not a pure offline problem).
        case failed

        var label: String {
            switch self {
            case .synced: return String(localized: "Synced")
            case .queued: return String(localized: "Offline: queued for sync")
            case .offline: return String(localized: "Offline")
            case .failed: return String(localized: "Sync failed")
            }
        }

        var systemImage: String {
            switch self {
            case .synced: return "checkmark.icloud"
            case .queued: return "icloud.and.arrow.up"
            case .offline: return "icloud.slash"
            case .failed: return "exclamationmark.icloud"
            }
        }
    }

    /// The notices this model says (`PlaybackNotice`); what shows, and for
    /// how long, decides the coordinator's channel.
    typealias SourceHint = PlaybackNotice

    @Published var syncStatus: SyncStatus = .synced
    /// The last notice this model said: an event for the channel, which
    /// keeps the pill, its timer and the log. It is not cleared here.
    @Published var sourceHint: SourceHint?
    /// Every start of playback, from any way (button, lock screen, AirPods,
    /// CarPlay, Siri): the channel lets a stopping error fall on it.
    let playbackStarts = PassthroughSubject<Void, Never>()
    let firstProgress = PassthroughSubject<String, Never>()
    let failedBeforeProgress = PassthroughSubject<String, Never>()
    /// The player waits to play because the stream does not deliver, not
    /// because it is paused: mid-play when it stopped, and at the start while
    /// the first bytes come (measured, the same reason both times). A state
    /// for the channel, which times the hint; this model keeps no timer for it.
    @Published private(set) var waitsOnTheStream = false

    @Published var isPlaying = false {
        didSet {
            if !isPlaying { runningPlay?.rests() }
            if oldValue, !isPlaying { placeKnownAt = Date() }
        }
    }
    /// Set by `stop()` and never taken back: a stopped model stays stopped.
    /// A task that comes back after an await (the check before play, a
    /// jump) finds it and neither starts a player nor claims nor writes.
    private(set) var isStopped = false
    /// How many holds this model saw: a pause, a stop, the begin of an
    /// interruption. A start remembers it before it waits and plays only
    /// when no hold came meanwhile (`WaitWindow`).
    private(set) var holds = 0

    /// What a start remembers before it waits and asks again after.
    var waitWindow: WaitWindow {
        WaitWindow(itemId: item?.id, player: ObjectIdentifier(self), holds: holds)
    }
    /// Absolute position in the WHOLE book, in seconds. Regardless of whether
    /// the book consists of a single M4B file or several tracks. Not
    /// published by the model: it changes every second, and every surface
    /// that observes the model would wake with it. The clock publishes it,
    /// and a surface that shows the time observes the clock.
    var currentTime: Double = 0 {
        didSet {
            if clock.time != currentTime { clock.time = currentTime }
            if chapterRange != nil { checkChapterRange() }
        }
    }
    /// The running time, published on its own (`PlaybackClock`).
    let clock = PlaybackClock()
    /// A load named its title and has not set the place yet: `currentTime`
    /// is no place of this title, and nothing says it is. Stays true after a
    /// load that failed before.
    private(set) var awaitsPlace = false
    /// Whether anything HAPPENED since this item was loaded.
    /// Playback, a deliberate restart, or a deliberate seek. The restore
    /// flush reads it: a merely-loaded episode must not re-stamp its old
    /// position as new (the reviver).
    var eventSinceLoad = false
    /// The moment of this player's own stand of the loaded item: its last
    /// own write into the store or its pause, nil until it listened since
    /// the load. A stand in the store stamped at or before it never moves
    /// the player (`SyncRules.storedStand`).
    var ownStandMs: Double? {
        didSet {
            runningPlay?.stands(sinceMs: ownStandMs ?? 0)
            if ownStandMs != nil { beganAtMs = nil }
        }
    }
    /// The moment of the server's place this load began at while the device
    /// kept none, until the player has a stand of its own. An older place
    /// that comes back into the store later does not move the player. It
    /// stamps nothing: what is heard here is newer.
    var beganAtMs: Double?
    /// The seconds heard of a title that starts over; nil without a start
    /// over that waits (`PlayerViewModel+StartOver`).
    var startOverHeard: Double?
    /// The place those seconds are counted from: the clock's last one, or
    /// the target of a jump since.
    var startOverPlace: Double = 0
    /// Called once when a start over was heard, before its stand is written:
    /// whoever keeps a finished mark of the title takes it back.
    var onStartOverHeard: (@MainActor () -> Void)?
    /// What the player shows as the length; it grows with the place where
    /// nobody names one (`TitleLength`). Whoever asks for the end of the
    /// title, or hands its length on, reads `knownDuration`.
    @Published var duration: Double = 0
    /// Whether `duration` only followed the place.
    private(set) var lengthOnlyGrew = false
    /// Whether the person's mark made the place the end of a title without a
    /// known length: taken back, the length is unknown again.
    private(set) var markNamedTheEnd = false
    @Published var chapters: [ABSChapter] = []
    @Published var currentChapter: ABSChapter?
    /// True when `chapters` is a track/rest fallback (the server's chapters
    /// didn't cover the book). The selector shows a discreet hint.
    @Published var chaptersAreFallback = false
    @Published var playbackRate: Float = 1.0
    /// When the current pause started. Basis for Smart Rewind on resume.
    private var pausedAt: Date?
    /// When the place was last the newest one for certain: heard here, chosen
    /// here, or asked for (`SyncRules.asksBeforeASkip`).
    private var placeKnownAt = Date()
    /// The skips that wait until another device's place is known, in order.
    private var skipsThatWait: [Double] = []
    /// Skip interval in seconds (15/30/60), remembered app-wide.
    @Published var skipInterval: Double = AppStorageKeys.skipIntervalValue
    @Published var sleepTimerRemaining: TimeInterval?
    /// Raw ICY StreamTitle from the live stream (radio). Parsed for
    /// display via `icyNowPlaying`; reset on every item switch.
    @Published var icyStreamTitle: String?
    /// The resolved now-playing cover for the CURRENT ICY song (nil =
    /// show the station logo). Drives the in-app player cover; the lock screen
    /// uses `artworkImage`. Reset on every item switch.
    @Published var icySongArtwork: UIImage?
    /// Keeps the metadata-output delegate alive (the output holds it weakly).
    private var icyCollector: ICYMetadataCollector?
    /// True while the sleep timer runs in "until end of chapter" mode (for the
    /// menu display).
    @Published var sleepUntilChapterEnd = false
    /// True while the sleep timer runs in "until end of track" mode.
    @Published var sleepUntilTrackEnd = false
    @Published var errorMessage: String?
    @Published var pendingServerConflict: ServerConflict?
    /// The last held place that was looked at: each is asked about once, or
    /// not at all.
    var lookedAt: SyncRules.DeviceStand?
    @Published var suspiciousLockscreenJump: SuspiciousLockscreenJump?
    /// True while the player is rebuffering (e.g. after a brief signal drop).
    /// The view then shows a "Loading…" state instead of a rigid error.
    @Published var isBuffering = false
    /// Mirrors whether the book counts as finished (for the "mark as played"
    /// button, which then changes to "mark as unplayed").
    @Published var isFinished = false
    /// Whether this device knew the title finished when what it plays began:
    /// a stand that waits then goes over that mark
    /// (`SyncQueue.PendingUpdate.overFinished`). Over once the server took a
    /// stand or says that the title is not finished.
    var knewFinished = false

    /// AVQueuePlayer instead of AVPlayer so multi-file books (several audio files
    /// instead of one M4B) play back-to-back seamlessly. All existing AVPlayer
    /// calls (rate, pause, …) work unchanged, AVQueuePlayer is a subclass.
    /// Whatever takes a queue's place, or leaves none, lets it go here: a
    /// stop, the next title, a queue built anew.
    var player: AVQueuePlayer? {
        didSet {
            guard let left = oldValue, left !== player else { return }
            letGo(of: left)
        }
    }
    /// The sound filter's setting for the route the sound goes out on;
    /// every filter of this player reads it.
    let soundState = SoundTapState()
    /// The route the sound goes out on, and the setting that applies on it,
    /// for the player's sheet; set where the setting follows the route.
    @Published var soundRoute: SoundRoute?
    @Published var soundSetting: SoundSetting = .off
    /// What the last try to hang the filter found, with the item it tried:
    /// the sheet says the filter cannot work when it is the item playing now.
    /// The item is held weakly and compared by itself: the address of a
    /// freed item can come back with a new one.
    @Published var soundAttach: SoundAttachMark?

    struct SoundAttachMark {
        weak var item: AVPlayerItem?
        let outcome: SoundTap.Attached
    }
    private var timeObserverToken: Any?
    // These opaque NotificationCenter tokens are assigned only in methods of
    // this main-actor class (setup) and read again there (stop) or in the
    // nonisolated `deinit`, which runs after the last reference is gone. So
    // there is never concurrent access; the marker lets `deinit` remove them.
    // unsafe because main actor and deinit are the only places that touch them.
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) private var routeChangeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var mediaResetObserver: NSObjectProtocol?
    /// True if playback was running when an interruption (Siri, navigation
    /// prompt, phone call) began. Resume once it ends.
    private(set) var resumeAfterInterruption = false
    // unsafe because main actor and deinit are the only places that touch them.
    nonisolated(unsafe) private var trackAdvanceObserver: NSObjectProtocol?
    /// The failures and the ends of the queue's tracks.
    nonisolated(unsafe) private var trackObservers: [NSObjectProtocol] = []
    /// The last track of this queue that played to its end, as the player
    /// told it. Cleared by every new queue.
    private var endedTrack: Int?
    /// Some durations of this title are estimated (a Gutenberg work started
    /// before all were read): no stand from them, no total on the screen.
    @Published private(set) var durationsEstimated = false
    /// The track of the place, for the stand's own file.
    var placeTrackIndex: Int { currentTrackIndex }
    /// Waits for the real durations of an estimated title.
    private(set) var resolvedWatch: Task<Void, Never>?
    /// A later track of this queue that failed to load: the queue ends before
    /// it. At its start playback stops, or, when its local file was dropped
    /// for the server, goes on from there. Cleared by every new queue.
    private var heldAhead: HeldPoint?

    struct HeldPoint {
        let index: Int
        let then: FailedLoad.LocalFallback
        /// Why the held track failed, for the symbol when it stops.
        let cause: NoticeCause
        /// The track could not be built because its sign-in cannot be read
        /// now: it stops with the sentence of that case.
        var signIn = false
    }
    /// The tracks of this queue playback never goes back to for a failure:
    /// heard (their time grew while it played), or before a place that was chosen.
    private var settledTracks: Set<Int> = []
    /// The songs of this title that could not be reached since the last start
    /// (`FailedLoad.goesPastASong`); one that plays after all is none.
    private var lostSongs: Set<Int> = []
    /// This title is the last of too many songs lost in a row in a list; the
    /// coordinator, which walks the list, sets it as it stops there.
    var stopsTheList = false
    /// The track the clock left without a sound of it, and the place
    /// playback stood at in it.
    private var leftUnheard: (index: Int, time: Double)?
    /// Counts the ways back to a passed file, so a jump on its way learns
    /// that its place no longer counts.
    private var movesBack = 0
    /// The jump on its way chooses the place: the word of a passed file
    /// waits until it lands, and counts only when it was refused.
    private var jumpSettles = false
    private var wordsDuringJump: [() -> Void] = []

    /// Where the local files of an item lie, and whether the network carries.
    /// Both are the shared ones; a witness hands in its own.
    private let localTracks: (String) -> [Int: URL]
    private let isOnline: () -> Bool
    /// The listening statistics the tick counts into: the app's, which
    /// outlive the run; a witness hands in its own.
    let statsStore: ListeningStatsStore
    /// The feed cover of a LibriVox book, as its page shows it; a witness
    /// sets its own (`libriVoxCover`).
    var feedCover: (String) async -> URL? = { await LibriVoxCoverLoader.hiresCover(forItemId: $0) }
    /// KVO on each queued item's `status`: an unreachable or ATS-blocked stream
    /// sets `.failed` WITHOUT ever firing `AVPlayerItemFailedToPlayToEndTime`
    /// (playback never begins). It would stall silently. Rebuilt per queue.
    private var itemStatusObservers: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// KVO on the queue player's `timeControlStatus`: a stream that stops
    /// delivering mid-play leaves `isPlaying` true and never fails (measured
    /// over 100 s); only the wait shows it. Rebuilt per queue.
    private var stallObserver: NSKeyValueObservation?
    /// The ONE automatic recovery attempt of each track, and the one way of
    /// a local file to the server (`FailedLoad.TrackAttempts`). Guards
    /// against a rebuild loop on a persistently broken track.
    private var trackAttempts = FailedLoad.TrackAttempts()
    /// The tracks of this item that went to Gutenberg's mirror after www
    /// failed them; each goes once (`gutenbergMirrorStep`).
    private var gutenbergMirrored: Set<Int> = []
    /// Whether www is down for the address of a track; a witness answers itself.
    var asksGutenberg: @MainActor (URL) async -> Bool = { await GutenbergMirror.probe($0) }
    /// The step that asks www now; a witness waits for its end.
    private(set) var mirrorRound: Task<Void, Never>?
    /// The sign-in each stream of this title was last planned with, by the
    /// address of its track, and the one each queued item carries: an item
    /// keeps its own while its address is planned again (`accessChanged`).
    private var plannedSignIn: [URL: [String: String]] = [:]
    private var itemSignIn: [ObjectIdentifier: [String: String]] = [:]
    /// The address of each track of this title that carries the sign-in, as
    /// first built: the client salts every call anew, and the plan of a
    /// server with headers is found by its address. A rebuild after a
    /// failure builds them anew.
    private var signedAddresses: [String: URL] = [:]
    /// The failed items whose source was asked for a renewed access; each
    /// asks once (`renewedAccessStep`).
    private var askedForAccess: Set<ObjectIdentifier> = []
    /// The first failed track of the queue whose source is being asked, and
    /// the usual way of its failure (`renewedAccessStep`).
    private var accessStep: (queue: Int, index: Int, ahead: Bool, then: () -> Void)?
    /// Asks the source during a wait on the stream whether its access holds
    /// (`watchTheWait`); ends with the wait.
    private var waitWatch: Task<Void, Never>?
    /// How soon a stream that stands is looked at and asked for.
    var accessPace = StreamAccess.Pace()
    /// Looks whether the place moves while the player says it plays
    /// (`watchThePlace`); ends when it says anything else.
    private var placeWatch: Task<Void, Never>?
    /// The place a jump on its way goes to: a queue built meanwhile starts
    /// there, not at the place before the jump.
    private(set) var jumpTarget: Double?
    /// The same place while the person chose it: it becomes the title's place
    /// when the title is left before the player answers (`takeWaitingJump`),
    /// or before the load ended that the jump waits for (`readyForAJump`).
    /// A finished mark, and a later move of the player's own, end it.
    var jumpToKeep: Double?
    /// Another account holds the source of this title now: no round of this
    /// model writes to the server or into the queue any more.
    var accountReplaced = false
    /// The account the server of a title has now; a witness hands in its own.
    var musicAccount: @MainActor (String) -> MusicAccountSwitch.Account? = MusicAccountSwitch.stored(for:)
    /// The person this title was loaded for, as its claims name them.
    private var loadedPerson: Double?
    /// Who hears this title (`StandPerson`), for its claims: the one it was
    /// loaded for, also after somebody else signed in; one the server named
    /// only since counts.
    var claimant: Double? {
        loadedPerson ?? (isOfAnotherAccount ? nil : item.flatMap { StandPerson.listener(of: $0.id) })
    }
    /// The same for its entries: those of an episode alone name somebody.
    var listenerNumber: Double? { item.flatMap { ItemNamespace.isABSPodcast($0.id) ? claimant : nil } }
    /// The account this title was loaded under.
    private var loadedAccount: MusicAccountSwitch.Account?
    /// Whether the title belongs to an account that was replaced: said by
    /// the coordinator to the player it holds, or seen at the server.
    /// A player it let go before hears no word, and its last round may wait.
    var isOfAnotherAccount: Bool {
        accountReplaced || MusicAccountSwitch.isLeft(loadedAccount, now: item.flatMap { musicAccount($0.id) })
    }
    /// Whether what is kept on the device under this title is somebody
    /// else's by now: the player was ended for another person, or it was let
    /// go before one signed in. While nobody can say who signed in, the open
    /// title keeps its places: they go with its person (`HeldStands`).
    func personIsLeft() -> Bool { accountReplaced || (isStopped && isOfAnotherAccount) }
    /// Every queue built counts, so a step that waited knows whether the
    /// queue it failed in is still the one.
    private var queueBuilds = 0
    /// The playing item failed to load and playback stopped for it; the
    /// next play or the network's return builds the queue anew. A failure
    /// before the title's first progress is said (`failedBeforeProgress`):
    /// an order of Up Next then stays, and the advance passes it.
    private var loadFailureNoted = false {
        didSet {
            guard loadFailureNoted, !progressedSinceLoad, let id = item?.id else { return }
            failedBeforeProgress.send(id)
        }
    }
    /// Whether the loaded title has played: its time grew while it played.
    private var progressedSinceLoad = false
    /// The loaded title, when it failed before its first progress: what
    /// `failedBeforeProgress` said, readable at the attach. A failure in the
    /// load comes before anyone hears the model.
    var failedBeforeProgressId: String? {
        (loadFailureNoted || unbuiltLoad != nil) && !progressedSinceLoad ? item?.id : nil
    }
    /// The load built no queue (no track of the title could be asked): the
    /// title failed before its first progress, with the sentence of the
    /// hint, and before anyone hears the model. How it was loaded is kept
    /// for the next start, which loads it again.
    private var unbuiltLoad: (isOfflineFallback: Bool, restart: Bool, track: Int)?
    /// Whether the title has no player because its load built no queue.
    var needsLoadAgain: Bool { unbuiltLoad != nil && player == nil && !isStopped }
    /// The load that runs again for an unbuilt title; all who need it wait for this one.
    private var loadingAgain: Task<Void, Never>?
    /// A start waits for that load or for a jump of the person, and what the
    /// last press meanwhile remembered: it is the same start, and outlasts a
    /// pause before it.
    private var startWaits = false
    private var pressedMeanwhile: WaitWindow?
    /// The same for a place tapped meanwhile: its jump, and whether it had
    /// landed. The start that waits goes on for it.
    private var tappedMeanwhile: (jump: Task<Void, Never>, landed: Bool)?
    /// The time of the last tick while the title had not progressed yet.
    private var progressWatchTime: Double?

    /// The first progress of the loaded title, said once per load: the first
    /// tick in which its time grew while it played. A silent restore, a
    /// load and a jump are none.
    private func noteProgress() {
        guard !progressedSinceLoad, isPlaying, let id = item?.id else { return }
        defer { progressWatchTime = currentTime }
        guard let last = progressWatchTime, currentTime > last + 0.05 else { return }
        progressedSinceLoad = true
        firstProgress.send(id)
    }
    /// The last queue left out a track because the sign-in its stream needs
    /// cannot be read now (before the first unlock) or would leave its
    /// server: a start that ends without a track says so in its own
    /// sentence (`holdSentence`), and no song counts as lost.
    private var queueWaitedForSignIn = false
    /// How the streams of the title's tracks on a server with headers are
    /// asked (`StreamPlanner`); nil when no server has headers.
    private var streamPlanner: StreamPlanner?
    /// The first track the queue does not hold yet because its plan has
    /// not landed; `tracks.count` when the queue holds every track.
    private var queueAppendIndex = 0
    /// The queue ran out while the next track waited for its plan.
    private var waitsForPlannedTrack = false
    /// Counts the jumps, so a jump that waited for a plan knows a later one.
    private var seekCount = 0
    var sleepTask: Task<Void, Never>?
    /// The wait between two counts of the sleep timer; a witness hands in its own.
    var sleepTickPause: @MainActor (Double) async -> Void = PlayerViewModel.sleepTick
    /// The chapter entry's range, what runs on a jump out and at its end, and
    /// whether that end came (`watchChapterRange`); the clock's every move
    /// asks it.
    var chapterRange: (chapter: ABSChapter, onLeave: @MainActor () -> Void,
                       onEnd: @MainActor () -> Void, ended: Bool)?
    /// The loaded book plays as a chapter entry, from its start to the stand
    /// at its end: a stand at the book's end then tells the server nothing is
    /// finished. A move out of the chapter, the clock moving on after its
    /// end, a stop or a new title clears it.
    var playsChapterEntry = false
    /// The entry that plays ends where the book ends and finishes it: the
    /// last chapter of a chain. Cleared with the entry.
    var entryFinishesBook = false
    /// An entry plays whose end leaves the book unfinished.
    var entryKeepsBookOpen: Bool { playsChapterEntry && !entryFinishesBook }
    /// Called once whenever the chapter entry ends in this player, by any
    /// way (its end, a jump out, a stop, a new title), so the one who started
    /// it learns it.
    var onChapterEntryEnd: (@MainActor () -> Void)?
    /// Whether the book's end came while it played as a chapter entry, read
    /// once at that end. A write of that stand asks it through
    /// `ChapterEntryRules.entryHoldsStand`, which counts it only while the
    /// position stands at the end and no finish was marked by hand; a new
    /// title clears it.
    var bookEndedAsEntry = false
    var syncTask: Task<Void, Never>?
    /// The length of a tick of the sync loop. Only the witnesses shorten
    /// it, so a round of the loop comes within a case.
    var syncTickSeconds = PlaybackClaimRules.tickSeconds
    /// The generation of the sync loop: every start and every end of a loop
    /// counts it up, and a loop of an older generation ends at its next look.
    var syncLoopGeneration = 0
    /// The generation whose loop is in a round of its own; only the loop
    /// writes it, so the round of a pause in its own task is not in it.
    var syncLoopRound: Int?

    let provider: any AudioProvider
    var item: LibraryItemDetail?
    /// Called once when the book plays to its END (not on manual "mark
    /// finished"). The coordinator uses it for auto-play-next-in-series.
    var onBookFinished: ((String) -> Void)?
    /// The title button ran off the end of this item's tracks. May the queue
    /// take over? Answered by the coordinator (it owns queue and resolution);
    /// returns whether a next item will start.
    var onQueueSkipRequested: (() -> Bool)?
    /// Called when a song cannot be reached and no song of this title follows
    /// it; answers whether the title after it opens.
    var onSongUnreachable: ((String) -> Bool)?
    /// The title button ran off the start: the song this session played
    /// before, answered by the coordinator (it keeps them). Returns whether
    /// one will start; without one the press goes to the start.
    var onSongBeforeRequested: (() -> Bool)?
    /// Whether the session holds a song before this one.
    var hasSongBefore: (() -> Bool)?
    var artworkImage: UIImage?
    /// The `artworkKey` the lock screen's cover was last asked for; the
    /// tick loads the cover again when the playing song's key differs.
    var loadedArtworkKey: String?
    /// The `artworkKey` `artworkImage` was loaded for; a cover that fails
    /// leaves no other song's picture standing.
    var artworkImageKey: String?
    /// Loads a cover of the lock screen; a witness hands in its own answers.
    var loadsCover: @MainActor (URL) async -> UIImage? = PlayerViewModel.loadImage
    /// The address `songCoverURL` built last, with its cover-art id.
    private var builtSongCover: (coverArt: String, url: URL?)?
    /// How often the lock screen's info was written and how often an artwork
    /// for it was built, counted for the witnesses of the per-second work.
    var nowPlayingWrites = 0
    var artworkBuilds = 0
    /// How often the widget's snapshot was written (and the widget reloaded).
    var widgetWrites = 0
    /// When the snapshot was last written while playing; the tick renews it
    /// before its steps run out (`WidgetSnapshot.needsRenewal`).
    var widgetPlayingSavedAt: Double?
    /// What the lock screen got last, for the tick's question whether it is
    /// due again, and the artwork built for the image it shows.
    var lastNowPlaying: NowPlayingRefresh.Written?
    var nowPlayingArtwork: (image: ObjectIdentifier, artwork: MPMediaItemArtwork)?
    /// The station logo (favicon) for live radio. The fallback the ICY
    /// now-playing cover reverts to when a song has no Cover Art Archive match.
    /// Set by `loadArtwork`, read by `refreshICYArtwork` (both in +NowPlaying).
    var stationArtwork: UIImage?
    /// The station whose picture `stationArtwork` is.
    var stationArtworkItemId: String?

    /// Whether a rebuilt queue keeps the station's picture: only for the
    /// same station. The picture is loaded on a change of title, so the
    /// rebuild after a stall cleared it for good.
    nonisolated static func keepsStationArtwork(of artworkItemId: String?, for itemId: String?) -> Bool {
        artworkItemId != nil && artworkItemId == itemId
    }

    /// All tracks of the book, sorted. Exactly one for a normal M4B book,
    /// several for multi-file books.
    private var tracks: [ABSAudioTrack] = []
    /// Index of the track currently active in the player.
    private(set) var currentTrackIndex: Int = 0
    /// AVPlayerItem → track index. Source of truth for the absolute time math:
    /// the index is DERIVED per tick from the currently playing item instead of
    /// counted via notification: a missed or late one would distort the book
    /// time (a false backward jump, a false conflict).
    private var itemTrackIndex: [ObjectIdentifier: Int] = [:]
    /// Local files of a downloaded book, keyed by track index. Strict
    /// mapping, immune to stray files in the folder.
    private var localTrackFiles: [Int: URL] = [:]
    /// Tracks whose stored file is too short and was kept because there was
    /// no network (`dropShortLocalFiles`): a failure of the track counts as
    /// one of a local file, so it holds as unavailable offline.
    private var shortLocalTracks: Set<Int> = []

    /// True while a write to the server is in flight.
    var syncInFlight = false
    /// Whether the finished mark of an episode is on its way to the server or
    /// into the queue, or the title still on its way to its end after it. A
    /// place kept on the device then would look like a later word at the
    /// next start.
    var finishedMarkTravels = false
    /// The marks of the player's own button that are not through. The first
    /// second of a start over is not told while one is.
    var marksUnderWay = 0
    /// A deliberate sync arrived while one was running. Re-run once
    /// afterwards, under the last occasion that asked.
    var syncFollowUpOrigin: SyncOrigin?
    /// The restored moment that occasion carried, set and cleared with it.
    var syncFollowUpRestoredAt: Double?
    /// A pause, stop or interruption of a running piece asked for its sync,
    /// and the run that records its stand has not ended yet (the record
    /// follows the server's answer). A change of account in that window
    /// holds this stand too (`AccountSwitchHold`), and the sync writes the
    /// stand only while it is owed (`SyncState.owesStand`).
    var pauseRecordPending = false

    /// Seconds before the end of the sleep timer over which the volume fades,
    /// so it does not stop hard in the middle of a sentence.
    let sleepFadeDuration: Double = 16

    /// Last value successfully written to the server.
    var lastSyncedTime: Double = 0
    /// Last value the source itself took in this load. `lastSyncedTime`
    /// moves on with the queue while writes fail, so this is what the source
    /// still holds then: its own old stand, not another device's
    /// (`SyncRules.isOwnServerEcho`). A source without a flushed witness has
    /// no other trace of it.
    var lastLandedTime: Double?
    /// How many stands of the title went to the server since the player was
    /// built: its own writes and marks, and what the queue sent as far as it
    /// heard (`noteWhatTheQueueSent`). An answer from before the last of them
    /// says nothing (`reconcileWithServer`).
    var ownSends = 0
    /// Has ANY source answered where this book starts? A fresh
    /// session that found nothing (no witness, no backup, no server answer)
    /// must not push. At 00:00 it would overwrite a server that is hours
    /// ahead, and the suspicious-drop guard has no reference to stop it.
    var startSourceResolved = false
    /// The moment of the stand this start holds back until its server
    /// answered: a backup restored on the device, a start over, or a jump of
    /// the person meanwhile. The answer compares it with the server's moment
    /// (`SyncRules.openStart`); nil when nothing is held back.
    var openStandMs: Double?
    /// What kind of stand that is.
    var openStandKind = SyncRules.OpenStandKind.restored
    /// The way to another device's place, from the answer that names it
    /// until the player stands there. On it nothing of the older place here
    /// is written, kept or told.
    struct Adoption {
        /// Counts the ways of this model: a later answer decides alone.
        let number: Int
        /// The moment of the entry the player goes to.
        let updatedAtMs: Double
        /// The way began in a start that was answered, so no loop of tries
        /// runs that would ask again.
        let hasNoAsker: Bool
        /// The stand the start held back, for a place that is not reached.
        let heldMs: Double?
        let heldKind: SyncRules.OpenStandKind
        /// A write of the older place was on its way when the answer came.
        let overlapsAWrite: Bool
        /// Whether the place lay behind the player at the verdict.
        let leadsBack: Bool
        /// The place, for the count of what is heard when it is not reached;
        /// nil for a title finished elsewhere, which a heard minute does not
        /// take back.
        let place: MissedPlace?
        /// The place could not be reached. A way back does not end with
        /// that: the other place still won, and the player asks again.
        var isMissed = false
        /// The person jumps meanwhile, and that jump decides.
        var waitsForTheJump = false
    }
    var adoptions = 0
    var adoptionOnTheWay: Adoption?
    /// Whether the claim names a place to other devices: not of a start over
    /// nobody heard, and not on the way to another device's place or behind
    /// one that is held.
    private var namesAPlace: Bool { !startsOverUnheard && adoptionOnTheWay == nil && !holdsAnothersPlace }
    /// The place a claim led this start to; nil without one. An answer that
    /// closes the start and names it again is no news (`isOwnServerEcho`).
    private(set) var claimedPlace: Double?
    /// The jump of the person that has not landed yet, by its number.
    private(set) var personsJump: Int? {
        didSet { if personsJump == nil { wakesWhoWaitsForTheJump() } }
    }
    /// The number of the last one that landed.
    private var personsLanding = 0
    /// The number of the last one that was refused, with its sentence.
    private var personsRefusal = 0
    /// Who waits for the end of the person's jump.
    private var jumpEndWaits: [CheckedContinuation<Void, Never>] = []
    /// How long a play waits for the end of that jump: as long as the end of
    /// a stream is asked. A witness hands in its own.
    var jumpWaitLimit: Duration = .seconds(ServerHeaders.endAskLimit)
    /// The last stamp `ownStampMs` gave out for the loaded title.
    private var lastOwnStampMs: Double = 0
    /// Where a start reads the claim of another device; a witness hands in
    /// its own.
    var foreignClaim: @MainActor () -> (claim: PlaybackClaim?, receivedMs: Double?) = PlayerViewModel.heldForeignClaim
    /// The further tries of a start's reconcile that did not answer in time
    /// (`SyncRules.reconcileRetryDelay`); one at a time.
    var reconcileRetry: Task<Void, Never>?
    /// The wait between two of these tries; a witness hands in its own.
    var reconcilePause: @MainActor (Double) async -> Void = PlayerViewModel.retryPause
    /// The queue of the stands that wait for their server; a witness hands
    /// in its own.
    lazy var syncQueue = SyncQueue.shared
    /// The library that learns a written place; the app's own unless a
    /// witness gives another.
    lazy var bookLibrary = AppSession.shared.libraryViewModel
    /// The sync round of the last stop, kept so a witness can read the
    /// server after it; the app does not wait for it. A round already in
    /// flight at the stop only queues a follow-up, which this does not
    /// cover.
    private(set) var stopRound: Task<Void, Never>?
    /// The sync round of the last pause, kept the same way for a witness;
    /// the app does not wait for it.
    private(set) var pauseRound: Task<Void, Never>?

    /// Last write time of the local position backup (throttle).
    private var lastLocalSaveAt: TimeInterval = 0
    /// Writes the line of a write the plan held back (`noteHeld`); a witness
    /// counts them.
    var saysHeld: @MainActor (SyncOrigin, String, String) -> Void = PlayerViewModel.writeHeld
    /// How often the tick keeps the position on the device; a witness hands
    /// in a shorter time.
    var localSaveSeconds: TimeInterval = 5
    /// When THIS playback started, in ms: set on play, never by the
    /// heartbeat. It rides in every claim as the play time, and the pause
    /// rule compares a foreign play against it; against the last heartbeat
    /// the comparison would practically never fire.
    private(set) var playbackStartedAtMs: Double = 0
    /// The owner epoch of the stock when THIS playback started
    /// (`ListeningStore.ownerEpoch`). Every write and claim of the playback
    /// carries it: one that began under the account before writes nothing
    /// into the account's stock or claim after a change of account, so the
    /// pot has nothing of it to send. A play under the new account takes
    /// the new epoch.
    private(set) var standEpoch = ListeningStore.ownerEpoch()

    /// lastUpdate timestamp of the last SEEN server entry (ms epoch). A newer
    /// entry comes from another device (or our own write). Basis for the device
    /// reconcile.
    var lastKnownServerUpdate: Double = 0
    /// Another device's place that could not be reached, with what was heard
    /// since; nil without one.
    var missedPlace: MissedPlace?
    /// This play as whoever takes stands in asks it; nil before the first
    /// play of a load and for a title whose server keeps its place.
    var runningPlay: RunningPlay?
    /// The place this play began at, or where the app moved it since, while
    /// nobody heard anything there. Nil before a play and after a jump of the
    /// person, whose place counts unheard.
    private var unheardPlace: Double?
    /// The place a play begins at, where the source or this device has it
    /// already. One kept nowhere yet, chosen before any answer, still has to
    /// go out: nil.
    private var placeAlreadyKept: Double? {
        let kept: [Double?] = [lastSyncedTime, item.flatMap { ListeningStore.backup($0.id)?.first }]
        return kept.contains { AccountSwitchHold.nothingWasHeard(at: currentTime, since: $0, told: Self.startOverTold) } ? currentTime : nil
    }
    /// Whether the running play has no place of its own yet. The place of a
    /// work whose durations are estimated is kept on this device alone, and
    /// without a moment: it takes nothing from another one.
    var playsUnheard: Bool {
        !durationsEstimated && AccountSwitchHold.nothingWasHeard(at: currentTime, since: unheardPlace, told: Self.startOverTold)
    }
    /// Seconds that only go on, to tell what was heard from a leap of the
    /// place; a witness hands in its own.
    var listeningClock: @MainActor () -> Double = { PlayerViewModel.clockBegan.duration(to: .now) / .seconds(1) }
    private nonisolated static let clockBegan = ContinuousClock.now
    /// Set when the user jumped DELIBERATELY (scrubber, chapter, ±30s, lock
    /// screen). A deliberate backward jump is legitimate and triggers no warning
    /// dialog. Only a drop WITHOUT user action is dangerous (e.g. player reset to
    /// 0). Exactly the reset scenario.
    var suppressConflictForNextSync = false

    /// Threshold above which a non-user-initiated backward jump counts as
    /// suspicious.
    let suspiciousDropThreshold: Double = 120

    // MARK: - Pocket-contact protection for lock-screen jumps

    /// Timestamps of the recent jumps via the lock screen/control center. Only
    /// THIS path is affected, not the buttons in the app itself (see
    /// `skipFromLockscreen`).
    private var recentLockscreenSkipTimestamps: [Date] = []
    /// State before the currently running jump series began. The return point
    /// if the series turns out to be unwanted.
    private var lockscreenSkipBaseline: Double?
    /// Time window within which several jumps count as "one series".
    private let lockscreenSkipWindow: TimeInterval = 4
    /// From this many jumps within the window the series counts as suspicious
    /// (typical pocket-contact pattern, not deliberate multiple tapping).
    private let lockscreenSkipSuspicionCount = 5

    init(provider: any AudioProvider,
         localTracks: @escaping (String) -> [Int: URL] = { DownloadManager.shared.localTrackMap(forItemId: $0) },
         isOnline: @escaping () -> Bool = { NetworkMonitor.shared.isConnected },
         estimatedPlaces: EstimatedPlace = .shared,
         downloads: DownloadManager = .shared,
         stats: ListeningStatsStore? = nil,
         systemNotices: NotificationCenter = .default) {
        self.systemNotices = systemNotices
        self.estimatedPlaces = estimatedPlaces
        self.downloads = downloads
        self.provider = provider
        self.localTracks = localTracks
        self.isOnline = isOnline
        self.statsStore = stats ?? ListeningStatsStore.shared
        super.init()
        configureAudioSession()
        observeInterruptions()
        observeRouteChanges()
        observeMediaServicesReset()
    }

    /// Headphones/Bluetooth disconnected: pause instead of blasting the
    /// speaker (Apple guideline for .oldDeviceUnavailable).
    private func observeRouteChanges() {
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            // Drive mode: every route change re-evaluates the remembered car
            // route (auto-enter on connect, exit on disconnect).
            Task { @MainActor in DriveModeController.shared.handleRouteChange() }
            // The sound filter takes the setting of the new route; a route
            // that sound goes out on while playing is noted.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.followSoundRoute(notingRoute: self.isPlaying)
            }
            guard let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: reasonValue) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in self?.outputLost() }
        }
    }

    /// The device the sound went out on is gone. While nothing plays it
    /// still ends what would play over the speaker: the wish to resume after
    /// an interruption, and a start that waits (`WaitWindow`). Its own
    /// function, so a witness reaches one model without the notification
    /// every live model hears.
    func outputLost() {
        guard isPlaying else {
            holds += 1
            resumeAfterInterruption = false
            return
        }
        pause(byThePerson: false)
    }

    /// Where the system says that its media services were reset; a witness
    /// hands in its own, since every live player hears the app's.
    private let systemNotices: NotificationCenter

    /// Runs the clock's tick and the answer to a reset of the media
    /// services. Both come from the system and from no task, so a witness
    /// puts what its own task holds around them.
    var answering: @MainActor (() -> Void) -> Void = { $0() }

    /// Takes the word that an item failed to load. It comes from the player,
    /// at a moment nobody chooses; a witness holds it until the queue stands
    /// where the case wants it.
    var takingLoadFailure: @MainActor (@escaping @MainActor () -> Void) -> Void = { $0() }

    /// The audio daemon restarted: all player objects are invalid. Rebuild
    /// the queue at the current position (paused), otherwise the app stays
    /// silent until the book is reopened.
    private func observeMediaServicesReset() {
        mediaResetObserver = systemNotices.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.answering { self.handleMediaServicesReset() }
            }
        }
    }

    /// The system stopped the audio (media services were reset). Its own
    /// function, so a witness can stop one model without the notification,
    /// which every live model hears.
    func handleMediaServicesReset() {
        guard item != nil else { return }
        configureAudioSession()
        // Playback WAS stopped by the system: anchor Smart Rewind and owe
        // the stand like any other pause.
        notePlayback("stopped", from: "system stop notification")
        endPlaying()
        // Nothing to rebuild without a place: the next start loads the title.
        guard !awaitsPlace else { return }
        let position = currentTime
        let index = trackIndex(for: position)
        buildQueue(
            startingAtTrackIndex: index,
            seekWithin: max(0, position - trackAbsoluteStart(index))
        )
        updateNowPlayingInfo()
    }

    /// Siri/navigation prompts/calls interrupt the audio session: the system
    /// pauses playback but never restarts it. Mirror the pause in our state
    /// and resume when the interruption ends (if the system says we should).
    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            // Extract primitives here; Notification itself is not Sendable.
            guard let info = note.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
            let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)
            Task { @MainActor [weak self] in
                self?.handleInterruption(began: type == .began, shouldResume: shouldResume)
            }
        }
    }

    func handleInterruption(began: Bool, shouldResume: Bool) {
        if began {
            holds += 1
            // Don't overwrite on nested interruptions (second .began while the
            // first is still active would clear the flag → no resume).
            if isPlaying { resumeAfterInterruption = true }
            notePlayback("stopped", from: "audio session interruption")
            // The bookkeeping of a pause without `player.pause()`: the
            // system halted the audio already.
            endPlaying()
        } else {
            if resumeAfterInterruption, shouldResume {
                Task { await playWithServerCheck(caller: "interruption ended") }
            }
            resumeAfterInterruption = false
        }
    }

    private func configureAudioSession() {
        // Only set the category. setActive(true) only on actual playback (play):
        // otherwise the silent restore of the last session at app start would
        // already interrupt other apps' music.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        } catch {
            Logger.player.error("AUDIO category failed reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The title cannot play: the sentence stands in the pill of the channel,
    /// in the full player and over the mini bar, until the next start. Only
    /// there: the line under the controls (`errorMessage`) carries what lasts
    /// beyond the pill, a sync failure, and would say this sentence twice.
    private func cannotPlay(_ sentence: String) {
        showSourceHint(.cannotPlay(sentence))
    }

    /// The sentence that asks to unlock the device once, naming what was
    /// asked for (`UnlockSentence`).
    private var unlockSentence: String {
        UnlockSentence.of(UnlockSentence.kind(itemId: item?.id ?? "", isMusic: isMusicItem))
    }

    /// Makes the app's sound the one that plays; a witness hands in a refusal.
    var takesTheSession: @MainActor () throws -> Void = { try AVAudioSession.sharedInstance().setActive(true) }

    /// False when the system refuses the sound, a call that runs for
    /// example; the refusal is said.
    private func activateAudioSession() -> Bool {
        do {
            try takesTheSession()
            return true
        } catch {
            Logger.player.error("AUDIO session refused reason=\(FailureReason.of(error), privacy: .public)")
            cannotPlay(String(localized: "Audio session could not be activated: \(ErrorSentence.of(error))"))
            return false
        }
    }

    deinit {
        // If the session was not ended via stop(): remove block-based
        // observers so nothing lingers in NotificationCenter.
        if let trackAdvanceObserver {
            NotificationCenter.default.removeObserver(trackAdvanceObserver)
        }
        for observer in [interruptionObserver, routeChangeObserver] + (trackObservers as [NSObjectProtocol?]) {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        if let mediaResetObserver { systemNotices.removeObserver(mediaResetObserver) }
    }

    // MARK: - Loading

    /// - Parameter isOfflineFallback: true when this book was opened via the
    ///   offline metadata cache (server unreachable) instead of a fresh server
    ///   response. Only controls the brief "Resumed from …" hint, otherwise
    ///   identical behaviour.
    /// - Parameter restart: replay from the beginning. Ignore any saved/server
    ///   position. Told everywhere with its first heard second, without the
    ///   conflict guard blocking the intended backward jump; until then the
    ///   title stays as it was (`PlayerViewModel+StartOver`).
    /// - Parameter detailIsKept: whether `item` is the detail kept with a
    ///   download and no answer of now; nil takes `isOfflineFallback`.
    /// - Parameter restartIsConcluded: the player concluded the restart from
    ///   a finished mark, nobody asked for the beginning. Until the server
    ///   answers, nothing of it is written.
    /// - Parameter lostSong: the song this title was to begin with and that
    ///   cannot be reached; it begins with the one behind it.
    func load(item: LibraryItemDetail, isOfflineFallback: Bool = false, detailIsKept: Bool? = nil, restart: Bool = false,
              restartIsConcluded: Bool = false, behind lostSong: Int? = nil) async {
        let detailIsKept = detailIsKept ?? isOfflineFallback
        // A fresh load starts with NO event. Restoring is loading,
        // not listening. A deliberate restart is the user acting, so it counts.
        eventSinceLoad = restart
        if restart { holdStartOver() } else { startOverHeard = nil }
        ownStandMs = nil
        beganAtMs = nil
        lastOwnStampMs = 0
        openStandMs = nil
        unheardPlace = nil
        adoptionOnTheWay = nil
        claimedPlace = nil
        // A jump of the title before holds no start of this one.
        personsJump = nil
        placeKnownAt = Date()
        skipsThatWait = []
        if lostSong == nil { lostSongs = [] }
        stopsTheList = false
        missedPlace = nil
        runningPlay?.ends()
        runningPlay = nil
        openStandKind = !restart ? .restored : restartIsConcluded ? .concluded : .chosen
        lastLandedTime = nil
        // Sent before this load: the detail or the next answer knows it.
        _ = syncQueue.takeSent(itemId: item.id)
        progressedSinceLoad = false
        // A conflict belongs to its title: another title does not inherit
        // the question, nor the hold on its writes.
        if pendingServerConflict?.itemId != item.id || pendingServerConflict?.heldMs != nil { pendingServerConflict = nil }
        lookedAt = nil
        if self.item?.id != item.id { (awaitsPlace, jumpToKeep) = (true, nil) }
        progressWatchTime = nil
        unbuiltLoad = nil
        endChapterEntry()
        bookEndedAsEntry = false
        self.item = item
        loadedAccount = musicAccount(item.id)
        loadedPerson = StandPerson.listener(of: item.id)
        applySkipInterval(forItemId: item.id)
        let sortedTracks = ChapterModel.ordered(item.media.tracks ?? [])
        tracks = sortedTracks
        duration = ChapterModel.duration(of: item.media, ordered: sortedTracks)
        lengthOnlyGrew = false
        markNamedTheEnd = false
        watchResolvedDurations(of: item, trackCount: sortedTracks.count)

        // Resolve the chapter list once. Validated chapters if they
        // cover the book, otherwise a track/rest fallback (ABS ships items with
        // chapters covering only part of the duration). Selector, player display
        // and the cover swipe all use THIS list, and so does a chapter entry
        // of Up Next that reads the same detail (`BookChapterSource`).
        let resolvedChapters = ChapterModel.resolved(detail: item)
        chapters = resolvedChapters.chapters
        chaptersAreFallback = resolvedChapters.isFallback

        guard !sortedTracks.isEmpty else {
            cannotPlay(String(localized: "No playable track found."))
            return
        }

        localTrackFiles = localTracks(item.id)
        shortLocalTracks = []
        dropShortLocalFiles(tracks: sortedTracks)
        trackAttempts = FailedLoad.TrackAttempts()
        plannedSignIn = [:]
        signedAddresses = [:]
        jumpTarget = nil
        // The jump that waits for this load keeps its place.
        if loadingAgain == nil { jumpToKeep = nil }
        jumpSettles = false
        gutenbergMirrored = []
        observeTrackFailures()
        // Self-heal: a "downloaded" book with missing/corrupt tracks fetches
        // exactly those in the background (valid ones are skipped). Only for
        // downloadable sources. Local files stream from disk, never download.
        if provider.capabilities.contains(.downloadable),
           DownloadManager.shared.isDownloaded(itemId: item.id),
           localTrackFiles.count < sortedTracks.count,
           isOnline() {
            let provider = self.provider
            Task { await DownloadManager.shared.fetchMissing(item: item, provider: provider) }
        }

        // Core rule at start: the server state wins, never start at 0 when the
        // server already knows progress.
        let serverProgress = item.userMediaProgress?.currentTime ?? 0
        let serverUpdateMs = item.userMediaProgress?.lastUpdate ?? 0
        // Where it begins is one decision (`SyncRules.startStand`): the
        // newest stand this device knows, its own kept or sent one or the
        // server's. `item` may be the detail kept with a download.
        let sent = SyncRules.DeviceStand(ListeningStore.flushed(item.id))
        let start = SyncRules.startStand(
            serverTime: serverProgress, serverUpdateMs: serverUpdateMs, detailIsKept: detailIsKept,
            saved: SyncRules.DeviceStand(ListeningStore.backup(item.id)), sent: sent,
            markedElsewhere: SyncRules.markedElsewhere(finished: item.userMediaProgress?.isFinished == true, sent: sent, duration: duration),
            restart: restart)
        var startTime = start.position
        let restoredFromLocal = start.source == .saved
        let restoredFromFlushed = start.source == .sent
        // Only the flush of the restored stand writes at its moment, which
        // it carries as its argument; no other write can read it.
        let restoredAtMs = restoredFromLocal ? start.atMs : nil
        // A saved stand beside the server's entry begins the title like any
        // other, but is neither sent at once nor said.
        let sendsRestored = restoredFromLocal && start.leavesServer
        // A backward jump is never silent again. Whatever the
        // cause, the person notices it. So the log names it, with both
        // sides and their timestamps. Threshold 60 s: below that it is the
        // normal re-position, above it is a finding.
        // The reference is whichever local witness EXISTS: the crash backup, or
        // else the flushed one. Measured cause of the silent null start: with
        // the backup deleted there was no reference at all, so the jump could
        // not be logged. The loudest case was the quietest.
        // A chosen start over is no jump.
        let localWitness = restart ? nil : ListeningStore.storedEntry(item.id)
        if let saved = localWitness, saved.count >= 2, saved[0] - startTime > 60 {
            let source = restoredFromLocal ? "local" : (restoredFromFlushed ? "flushed" : "server")
            let detail = "start=\(WholeNumber.logged(startTime))s server=\(WholeNumber.logged(serverProgress))s@\(WholeNumber.logged(serverUpdateMs))ms local=\(WholeNumber.logged(saved[0]))s@\(WholeNumber.logged(saved[1]))ms from=\(source)"
            Logger.library.warning("PROGRESS backward jump \(WholeNumber.logged(saved[0] - startTime))s on \(LogId.of(item.id), privacy: .public): \(detail, privacy: .public)")
            // The log line alone is out of reach. System logs
            // are not practical to hand over. The diagnosis is the only
            // window, so the last five jumps live in a ring beside it.
            let rings = JumpRingRows.matching(AppStorageKeys.store)
            var ring = rings.entry(CarrierRowsSpec.entryOwner, item.id) ?? []
            ring.append([Date().timeIntervalSince1970 * 1000, startTime,
                         serverProgress, serverUpdateMs, saved[0], saved[1]])
            rings.setEntry(CarrierRowsSpec.entryOwner, item.id, Array(ring.suffix(5)))
        }
        // Resolved when anything datable spoke: a server entry in the detail,
        // the crash backup, or the flushed witness. Only the silent case.
        // Downloaded book, frozen detail, no witness, server not (yet) heard.
        // Stays unresolved, and that is exactly the dangerous one.
        // The part and the place in it of a work whose durations were
        // estimated (`EstimatedPlace`): taken when no stand spoke, dropped
        // as soon as one did.
        if !restart, ListeningStore.backup(item.id) != nil || serverProgress > 0 || restoredFromFlushed {
            estimatedPlaces.drop(item.id)
        } else if !restart, let place = estimatedPlaces.place(item.id) {
            startTime = EstimatedPlace.position(of: place, tracks: sortedTracks)
            Logger.player.notice("PLAY starts at the kept place track=\(place.track) offset=\(WholeNumber.logged(place.offset))s")
        }
        // Where a server keeps the place the device's backup answers nothing:
        // the server is asked before it is written.
        let serverPlace = provider.serverPlace(itemId: item.id)
        startSourceResolved = SyncRules.startAnswered(
            serverPlace: serverPlace, restart: restart && !restartIsConcluded,
            detailHasProgress: item.userMediaProgress != nil, detailIsKept: detailIsKept,
            fromBackup: restoredFromLocal, fromFlushed: restoredFromFlushed)
        // Over a kept detail the sent stand began, so the answer decides alone
        // whether another device wrote: its entry may be the very one the
        // kept detail names, and look older than ours by its clock.
        lastKnownServerUpdate = restoredFromFlushed && detailIsKept ? 0 : serverUpdateMs
        // Whether the title is known as finished is a question to the newest
        // word: a kept detail that says so is over once this device had a
        // later stand, and an end of its own once the detail names a later
        // place. A kept place is not known to be heard over the mark; where
        // it was, the queue says so.
        let own = [ListeningStore.backup(item.id).flatMap { ListeningStore.mark(from: $0, source: .backup) },
                   ListeningStore.flushed(item.id).flatMap { ListeningStore.mark(from: $0, source: .flushed) }]
            .compactMap { $0 }.max { $0.updatedAtMs < $1.updatedAtMs }
        let detailIsNewest = serverUpdateMs >= own?.updatedAtMs ?? 0
        let detailSaysFinished = item.userMediaProgress?.isFinished == true
        let ownEnd = SyncRules.standsAtItsEnd(position: own?.position ?? 0, duration: duration, markedDuration: own?.duration)
        knewFinished = syncQueue.knowsFinished(itemId: item.id)
            || (detailSaysFinished && (detailIsKept ? detailIsNewest : !restoredFromLocal))
            || (ownEnd && (detailSaysFinished || !detailIsNewest))
        // A start over is a stand of its own moment, though nothing is
        // written of it before the server or the clock takes it: the old
        // stand in the store does not move the player back to where it was,
        // and one another device writes later does.
        if restart { ownStandMs = ownStampMs(item.id) }
        let restartWaits = restart && serverPlace.isAsked && !startSourceResolved
        if serverPlace.isAsked {
            if restartWaits {
                // As in `startsOverAtItsEnd`: the moment of the finished
                // mark meets the answer, and a place another device went on
                // to since is taken. Nothing is heard yet.
                openStandMs = max(ListeningStore.mark(item.id)?.updatedAtMs ?? 0, serverUpdateMs)
                eventSinceLoad = false
            } else if restart {
                openStandMs = ownStandMs
            } else if !startSourceResolved, restoredFromLocal {
                openStandMs = restoredAtMs
            } else if !restoredFromLocal, !restoredFromFlushed,
                      let kept = ListeningStore.mark(item.id), kept.updatedAtMs <= serverUpdateMs {
                // The start took the server's younger stand: the older one in
                // the store does not move the player back (`storedStandTarget`).
                ownStandMs = serverUpdateMs
            } else if !restoredFromLocal, !restoredFromFlushed, serverUpdateMs > 0, ListeningStore.mark(item.id) == nil {
                beganAtMs = serverUpdateMs
            }
        }
        // The sent stand began the title over an older kept one.
        if restoredFromFlushed { ownStandMs = start.atMs }
        if let lostSong { startTime = trackAbsoluteStart(lostSong + 1) }
        let startIndex = trackIndex(for: startTime)
        let offsetWithinTrack = max(0, startTime - trackAbsoluteStart(startIndex))

        streamPlanner?.stop()
        streamPlanner = nil
        // The source's sign-in is asked per address, as the queue asks it. A
        // sign-in that cannot be read now makes the plan wait: the track is
        // then not asked, like every stream of the source. A server with
        // headers plans the stream first (`ServerHeaders.stream`); a stream
        // it leaves plain and whose source attaches a sign-in, or whose
        // address carries one, is planned by the end of its redirects
        // (`SignInStream.plan`).
        let provider = self.provider
        let itemId = item.id
        let planner = StreamPlanner { [weak self] url in
            let signIn: @Sendable (URL) async -> [String: String]? = { address in
                await MainActor.run { provider.streamAuthHeaders(forItemId: itemId, to: address) }
            }
            guard let sourceHeaders = await signIn(url) else { return .waiting }
            await MainActor.run { [weak self] in
                if self?.item?.id == itemId { self?.plannedSignIn[url] = sourceHeaders }
            }
            let byServer = await ServerHeaders.stream(for: url, sourceHeaders: sourceHeaders)
            guard byServer == .plain, !sourceHeaders.isEmpty || SignInReach.rides(in: url) else { return byServer }
            return await SignInStream.plan(for: url, sourceHeaders: sourceHeaders, signIn: signIn)
        }
        streamPlanner = planner
        if let first = resolveTrackURL(index: startIndex), needsPlan(first) {
            await Self.awaitPlan(first, of: planner, for: "the start")
            // A start that came while the stream was asked owns the player,
            // and a title left meanwhile says nothing.
            guard self.item?.id == item.id, !isStopped else {
                Logger.player.notice("PLAY superseded while its stream was asked: \(LogId.of(item.id), privacy: .public)")
                return
            }
        }
        guard buildQueue(startingAtTrackIndex: startIndex, seekWithin: offsetWithinTrack) else {
            unbuiltLoad = (isOfflineFallback, restart, startIndex)
            failedBeforeProgress.send(item.id)
            cannotPlay(queueWaitedForSignIn
                       ? holdSentence(at: startIndex)
                       : String(localized: "Audiobook could not be loaded."))
            return
        }
        // The tracks after the first are asked by the queue as playback
        // nears them (`planWindow`), the next two right away.

        setupRemoteCommandCenter()
        // Of the sent stand the server said that it took it, whatever an
        // older detail names.
        lastSyncedTime = restoredFromFlushed && lostSong == nil ? startTime : serverProgress
        currentTime = startTime
        awaitsPlace = false
        isFinished = restart ? false : (item.userMediaProgress?.isFinished ?? false)
        // Music at 1.0; else the remembered speed, the show's, the default
        // (`PlaybackRateRule.atLoad`), kept in the app's range. The
        // remembered speed stays stored.
        let showRate = AppStorageKeys.podcastShowRateValue(forItemId: item.id)
        let remembered = AppStorageKeys.float(AppStorageKeys.playbackRate(item.id))
        let fallback = AppStorageKeys.defaultPlaybackRateValue
        playbackRate = PlaybackRateRule.atLoad(isMusic: isMusicItem, remembered: remembered,
                                               showRate: showRate, fallback: fallback)
        if let stored = remembered ?? showRate ?? Optional(fallback), !isMusicItem, playbackRate != stored {
            Logger.player.notice("PLAYER rate kept asked=\(stored, privacy: .public) kept=\(self.playbackRate, privacy: .public) by=load")
        }
        updateCurrentChapter()
        updateNowPlayingInfo()
        updateWidgetSnapshot()
        startSyncTimer()
        syncStatus = .synced
        // Hint only when a state was actually adopted. For a fresh book (start
        // at 0) "adopted server position" would be misleading.
        if let hint = StartHint.notice(offlineFallback: isOfflineFallback, restoredFromLocal: sendsRestored,
                                       restoredFromFlushed: restoredFromFlushed || restoredFromLocal, serverProgress: serverProgress,
                                       restart: restart) {
            showSourceHint(hint)
        }
        // Behind a lost song the player no longer stands at the kept place.
        if sendsRestored, lostSong == nil { await flushRestoredStand(restoredAtMs) }

        // Load the cover for lock screen / Dynamic Island. The system shows both
        // automatically once MPNowPlayingInfoCenter has an artwork. No own Live
        // Activity needed.
        loadNowPlayingArtwork()
    }

    /// Writes the stand the device kept, at its own moment: at the load when
    /// the server answered it, into the queue while it did not, and after its
    /// answer (`reconcileWithServer`). Without a moment the player moved on
    /// since, and the stand is of now. No conflict dialog: the person was
    /// there before the app ended.
    func flushRestoredStand(_ restoredAtMs: Double?) async {
        suppressConflictForNextSync = true
        await syncProgress(.restoreFlush, restoredAt: restoredAtMs)
    }

    /// Says a notice (e.g. "adopted server position"). The coordinator's
    /// channel puts it in the log and decides whether and how long it shows.
    func showSourceHint(_ hint: SourceHint) {
        sourceHint = hint
    }

    // MARK: - Tracks

    /// The music server song currently playing, of either server. Its
    /// server's song id, its absolute start within the album item, lookup
    /// metadata for lyrics, the item id that names its server, and the
    /// cover-art id it shows in place of the entry's (`NowPlayingPresentation.song`).
    var currentMusicSong: (id: String, start: Double, title: String?, artist: String?, duration: Double,
                           itemId: String, coverArt: String?)? {
        guard let id = item?.id, MusicSourceRule.isServerMusic(id),
              tracks.indices.contains(currentTrackIndex) else { return nil }
        let track = tracks[currentTrackIndex]
        let song = NowPlayingPresentation.song(
            inPlaylist: musicSource?.kind(of: id) == .playlist,
            songArtist: track.metadata?.artist, songCoverArt: track.metadata?.coverArt,
            entryArtist: item?.media.metadata?.authorName)
        return (track.contentUrl,
                trackAbsoluteStart(currentTrackIndex),
                currentChapter?.title,
                song.artist,
                track.duration ?? 0,
                id,
                song.coverArt)
    }

    /// The artist of what plays, for music: the playing song's, else the
    /// entry's, by the one rule, for a music server and a catalogue release
    /// alike. The one answer the mini player, the full player and the lock
    /// screen read.
    var musicArtist: String? {
        let track = tracks.indices.contains(currentTrackIndex) ? tracks[currentTrackIndex] : nil
        let artist = NowPlayingPresentation.song(inPlaylist: false, songArtist: track?.metadata?.artist, songCoverArt: nil,
                                                 entryArtist: item?.media.metadata?.authorName).artist
        // A Musopen recording names its composer as its cover and the page's order do.
        return MusopenOrder.artistLine(itemId: item?.id ?? "", title: item?.media.metadata?.title, author: artist)
    }

    /// The cover of the playing song where it differs from the entry's
    /// (a song inside a playlist); nil means the entry's cover. Built once
    /// per cover-art id: a cover address carries a fresh signature on every
    /// call, and a view keyed on the address would load again each render.
    var songCoverURL: URL? {
        guard let art = currentMusicSong?.coverArt else { return nil }
        if let built = builtSongCover, built.coverArt == art { return built.url }
        let url = musicSource?.coverURL(coverArtId: art, size: 600)
        builtSongCover = (art, url)
        return url
    }

    /// The music server this session plays from; nil for every other source.
    private var musicSource: (any MusicProvider)? { provider as? any MusicProvider }

    /// What the lock screen's cover was last loaded for: the song's cover-art
    /// id, else the entry's id. Cover addresses carry a fresh signature on
    /// every call, so the key, not the address, says whether it changed.
    var artworkKey: String? {
        currentMusicSong?.coverArt ?? item?.id
    }

    /// What the time of the bars spans (`ScrubberSpan`): the song for music,
    /// the whole title otherwise. The full player's scrubber, the mini
    /// player's remaining time and ring, and the lock screen read it.
    var playbackSpan: ScrubberSpan {
        ScrubberSpan.of(isMusic: isMusicItem, chapterStart: currentChapter?.start,
                        chapterEnd: currentChapter?.end, duration: duration)
    }

    /// The song this hearing entered into the listening history already
    /// (item and song id), so one hearing writes once.
    private var historyNotedSong: String?
    /// The history its ticks write to; a witness hands in its own.
    lazy var listenHistory = ListenHistory.shared

    /// The listening history at the five second tick, by the family of the
    /// title (`ListenHistory.family`): a book, or a title the books shelf
    /// holds, whose position crossed into played; a song of a music server
    /// or of an open catalog past half of it or four minutes
    /// (`ListenHistory.songHeard`).
    private func noteListeningHistory(id: String, phaseBefore: ProgressMark.PlayState.Phase,
                                      phaseAfter: ProgressMark.PlayState.Phase) {
        let history = listenHistory
        let family = ListenHistory.family(of: id, markedForm: ListeningStore.backup(id).flatMap(ProgressMark.markedForm),
                                          onBookShelf: AppSession.shared.libraryViewModel.entry(id: id) != nil)
        switch family {
        case .book:
            guard ListenHistory.bookFinished(before: phaseBefore, after: phaseAfter) else { return }
            history.noteHeard(id: id, family: .book, title: item?.media.metadata?.title ?? "",
                              subtitle: item?.media.metadata?.authorName ?? "")
        case .music:
            guard let song = historySong(id: id) else { return }
            let step = ListenHistory.songHeard(song: song.key, position: currentTime - song.start,
                                               duration: song.duration, noted: historyNotedSong)
            historyNotedSong = step.noted
            guard step.enter else { return }
            history.noteHeard(id: song.rowId, family: .music, title: song.title, subtitle: song.artist)
        case nil:
            return
        }
    }

    /// The song the clock leaves, asked at the last place in it: the queue
    /// may go on before the next save. A jump builds a queue at its target
    /// and does not come here.
    private func noteSongLeft() {
        guard let id = item?.id else { return }
        let phase = storedPhase(id)
        noteListeningHistory(id: id, phaseBefore: phase, phaseAfter: phase)
    }

    /// The song playing now as the history counts it: its key for one
    /// hearing, its start within the item, its length, and the id its row
    /// keeps (the server's song id, or the catalog song address).
    private func historySong(id: String) -> (key: String, start: Double, duration: Double, rowId: String,
                                             title: String, artist: String)? {
        if let song = currentMusicSong {
            return ("\(song.itemId)#\(song.id)", song.start, song.duration,
                    AppSession.shared.musicProvider(for: song.itemId).itemId(songId: song.id),
                    song.title ?? "", song.artist ?? "")
        }
        guard tracks.indices.contains(currentTrackIndex) else { return nil }
        let rowId = ListenHistory.catalogSongId(itemId: id, trackIndex: currentTrackIndex, trackCount: tracks.count)
        return (rowId, trackAbsoluteStart(currentTrackIndex), tracks[currentTrackIndex].duration ?? 0, rowId,
                currentChapter?.title ?? item?.media.metadata?.title ?? "", item?.media.metadata?.authorName ?? "")
    }

    /// The start of a track in seconds of the whole book: the server's
    /// `startOffset`, else the sum of the durations before it.
    private func trackAbsoluteStart(_ index: Int) -> Double {
        TrackMath.trackStart(index: index, tracks: tracks, bookDuration: duration)
    }

    /// Finds the track that an absolute book time falls into.
    func trackIndex(for absoluteTime: Double) -> Int {
        TrackMath.trackIndex(for: absoluteTime, tracks: tracks, bookDuration: duration)
    }

    /// Whether the stream at this address is planned before it is built:
    /// its server has headers, or its source attaches a sign-in to it. Both
    /// would travel with a stream asset to wherever the address redirects.
    /// So does the sign-in an address carries itself, as every address of a
    /// Subsonic server does (`SignInReach.rides`).
    private func needsPlan(_ url: URL) -> Bool {
        guard !url.isFileURL else { return false }
        if ServerHeaders.needsPlan(url) || SignInReach.rides(in: url) { return true }
        return provider.streamAuthHeaders(forItemId: self.item?.id ?? "", to: url)?.isEmpty == false
    }

    /// The queue ran out at the track at `index`, which waits for its plan
    /// as a start waits (`awaitPlan`). A plan that says the track cannot be
    /// asked now stops playback with a hint, so playback never stands
    /// silent at "playing".
    private func awaitPlanOfDryQueue(at index: Int) {
        guard let planner = streamPlanner, let url = resolveTrackURL(index: index) else { return }
        planWindow(from: index)
        Task { [weak self] in
            await self?.awaitPlanShowingTheWait(url, of: planner, for: "the next track")
            guard let self, self.streamPlanner === planner, !self.isStopped, self.waitsForPlannedTrack else { return }
            self.appendPlannedTracks()
        }
    }

    /// `awaitPlan` while playback stands at a track that waits for it (a
    /// jump, a queue that ran out): the player shows the wait it shows for
    /// a stream that stops delivering, until the plan lands.
    private func awaitPlanShowingTheWait(_ url: URL, of planner: StreamPlanner, for need: String) async {
        let shows = planner.plans[url] == nil
        if shows { waitsOnTheStream = true }
        await Self.awaitPlan(url, of: planner, for: need)
        if shows, streamPlanner === planner { waitsOnTheStream = false }
    }

    /// The one wait for the plan of a track that a start, a jump, a rebuild
    /// or a queue that ran out needs now: until the ask answers, bounded
    /// only by the time limit of its request. A stream with server headers
    /// or a sign-in is never built at an address whose end was not asked;
    /// a stream built before the answer would carry them along a redirect.
    /// An ask that fails builds nothing (`.unanswered`), for a server with
    /// headers as for a sign-in.
    private static func awaitPlan(_ url: URL, of planner: StreamPlanner, for need: String) async {
        if await planner.plan(url) == .plain {
            Logger.player.notice("PLAY \(need, privacy: .public) takes the stream at its address, its end lies there")
        }
    }

    /// Playback stops at the track a dry queue waited for, whose plan says
    /// it cannot be asked now: the same end as a start that cannot ask its
    /// first track. The next play builds anew from there and asks again.
    /// `unanswered`: the end of the track's stream could not be asked; the
    /// next play rebuilds through `rebuildAfterLoadFailure`, which asks it
    /// again.
    /// `asked`: the track that holds it, where that is another one.
    private func stopWaitingForPlan(at index: Int, asked: Int? = nil, unanswered: Bool = false) {
        waitsForPlannedTrack = false
        if unanswered, goesPastTheSong(at: index, cause: .unknown) { return }
        loadFailureNoted = true
        currentTrackIndex = index
        currentTime = trackAbsoluteStart(index)
        notePlayback("stopped", from: unanswered ? "the end of the next track's stream could not be asked"
                                                  : "the next track cannot be asked now")
        player?.pause()
        endPlaying()
        if unanswered {
            cannotPlay(String(localized: "Could not load. Tap play to try again."))
        } else {
            cannotPlay(holdSentence(at: asked ?? index))
        }
    }

    /// Asks the plans of the track at `index` and the next ones
    /// (`StreamPlanner.window`): what playback needs soon, never all tracks
    /// of a title at once. Each joins the queue as its plan lands. An ask
    /// that brought none, in a tunnel for one, is made again here: every new
    /// track and a queue that ran out come by, and the track is not lost.
    private func planWindow(from index: Int) {
        guard let planner = streamPlanner else { return }
        let urls = StreamPlanner.window(from: index, count: tracks.count)
            .compactMap { resolveTrackURL(index: $0) }
            .filter { needsPlan($0) }
        urls.forEach(planner.askAgainIfUnplanned)
        planner.planAhead(urls) { [weak self] in self?.appendPlannedTracks() }
    }

    /// Whether the track's stream is not built yet because it needs a plan
    /// and its plan has not landed.
    private func awaitsPlan(_ url: URL) -> Bool {
        needsPlan(url) && streamPlanner?.plans[url] == nil
    }

    /// Appends to the playing queue, in order, the tracks whose plans have
    /// landed since it was built. Nothing at or behind a held load failure,
    /// and nothing while a load failure stopped playback: the next play
    /// builds anew from there. A track whose plan says it cannot be asked
    /// now is not skipped; the queue stops before it, and a queue that ran
    /// out waiting for it stops playback (`stopWaitingForPlan`).
    private func appendPlannedTracks() {
        let end = QueueAppend.end(trackCount: tracks.count, heldAt: heldAhead?.index, failureNoted: loadFailureNoted)
        guard let player, queueAppendIndex < end else { return }
        let isRadio = self.item.map { ItemNamespace.isRadio($0.id) } == true
        // The track a queue that ran out waits for: where playback stands.
        let waitedFor = queueAppendIndex
        var last: AVPlayerItem?
        queue: while queueAppendIndex < end {
            let index = queueAppendIndex
            let request = trackRequest(index: index)
            switch request {
            case .planNotAsked:
                break queue
            case .waitsForPlan(let unanswered, _):
                // Only a queue that ran out and gained nothing in this
                // pass stops here, at the track it waited for, also when
                // tracks between could not be built; a track appended in
                // this pass plays first, and its end asks again.
                if waitsForPlannedTrack, last == nil { stopWaitingForPlan(at: waitedFor, unanswered: unanswered) }
                break queue
            case .waitsForSignIn, .refused:
                // A track whose sign-in cannot be read now, or is not to go
                // where the server sends it, is not skipped: the queue
                // waits before it, a queue that ran out stops there, and
                // the book does not end at the track before it.
                if waitsForPlannedTrack, last == nil { stopWaitingForPlan(at: waitedFor, asked: index) }
                break queue
            case .noAddress, .local, .stream:
                break
            }
            queueAppendIndex += 1
            guard let item = queueItem(index: index, isRadio: isRadio, request: request) else { continue }
            player.insert(item, after: nil)
            last = item
        }
        guard let last else { return }
        observeBookEnd(lastItem: last)
        if waitsForPlannedTrack {
            waitsForPlannedTrack = false
            Logger.player.notice("PLAY goes on, the next track's plan landed: track=\(self.itemTrackIndex[ObjectIdentifier(last)] ?? -1)")
            if isPlaying { player.rate = playbackRate }
        }
    }

    private func resolveTrackURL(index: Int) -> URL? {
        if let local = localTrackFiles[index] {
            return local
        }
        guard index < tracks.count else { return nil }
        let track = tracks[index].contentUrl
        guard let built = provider.streamURL(forContentPath: track) else { return nil }
        guard SignInReach.rides(in: built) else { return built }
        if let kept = signedAddresses[track], kept.path == built.path, URLOrigin.same(kept, built) { return kept }
        signedAddresses[track] = built
        return built
    }

    /// Ends what a queue nobody plays any more still asks. Letting the player
    /// go does not: a request without an answer stands on until the player's
    /// own deadline, minutes later, and the process loads only so many media
    /// at a time, files on the device among them.
    private func letGo(of left: AVQueuePlayer) {
        // First the items: a queue that was emptied names none.
        for item in left.items() { letGo(item) }
        left.removeAllItems()
    }

    /// Ends what one item asks. A jump that waits in it comes back, and
    /// nobody hears any more how the item ends.
    private func letGo(_ item: AVPlayerItem) {
        itemStatusObservers.removeValue(forKey: ObjectIdentifier(item))?.invalidate()
        item.cancelPendingSeeks()
        item.asset.cancelLoading()
    }

    /// Rebuilds the playback queue starting at the given track and seeks to the
    /// given position within the first track. Needed because AVQueuePlayer can
    /// only seek within the current item. For jumps across track boundaries
    /// (chapter, scrubber, device switch) the queue must be rebuilt.
    @discardableResult
    private func buildQueue(startingAtTrackIndex startIndex: Int, seekWithin: Double) -> Bool {
        queueBuilds += 1
        // A queue that is not built waited for no sign-in either.
        queueWaitedForSignIn = false
        if isStopped {
            Logger.player.notice("PLAYER queue on a stopped model, nothing is built track=\(startIndex)")
            return false
        }
        guard startIndex >= 0, startIndex < tracks.count else { return false }
        // The route this queue will play on is noted, and its setting is the
        // one the new items' filters start with.
        followSoundRoute(notingRoute: true, hangsQueued: false)
        // A new queue holds new items: a noted load failure is healed by it.
        loadFailureNoted = false

        // Cleanly tear down the old player and its observers.
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let observer = trackAdvanceObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        trackAdvanceObserver = nil
        heldAhead = nil
        settledTracks.removeAll()
        leftUnheard = nil
        endedTrack = nil
        for observer in itemStatusObservers.values { observer.invalidate() }
        itemStatusObservers.removeAll()
        askedForAccess.removeAll()

        let isRadio = self.item.map { ItemNamespace.isRadio($0.id) } == true
        var items: [AVPlayerItem] = []
        itemTrackIndex.removeAll()
        itemSignIn.removeAll()
        icyStreamTitle = nil   // never carry a song title across items
        icySongArtwork = nil   // nor its resolved cover
        // The next station loads its own logo; the same one keeps it.
        if !Self.keepsStationArtwork(of: stationArtworkItemId, for: item?.id) { stationArtwork = nil }
        queueAppendIndex = tracks.count
        waitsForPlannedTrack = false
        // A track that cannot be built (no address, a sign-in that cannot be
        // read now) is a track that does not load: the queue ends before it,
        // playback holds there, and the title never ends at it.
        var unbuilt: (index: Int, signIn: Bool)?
        for index in startIndex..<tracks.count {
            // A stream whose server has headers waits for its plan; it and
            // the tracks after it join the queue as plans land
            // (`appendPlannedTracks`).
            // Behind the first one an ask that brought no plan is made again.
            if index > startIndex, let url = resolveTrackURL(index: index) { streamPlanner?.askAgainIfUnplanned(url) }
            if let url = resolveTrackURL(index: index), awaitsPlan(url) {
                queueAppendIndex = index
                break
            }
            let signInBefore = queueWaitedForSignIn
            guard let item = queueItem(index: index, isRadio: isRadio, request: trackRequest(index: index)) else {
                unbuilt = (index, queueWaitedForSignIn && !signInBefore)
                break
            }
            items.append(item)
        }
        guard !items.isEmpty else { return false }

        let newPlayer = AVQueuePlayer(items: items)
        let wasPlaying = isPlaying
        // The queue before says nothing of its end to the new one.
        stallObserver?.invalidate()
        player = newPlayer
        currentTrackIndex = startIndex
        planWindow(from: startIndex)

        addTimeObserver()
        observeStalls(of: newPlayer)
        observeBookEnd(lastItem: items.last)
        if let unbuilt {
            heldAhead = HeldPoint(index: unbuilt.index, then: .none, cause: .unknown, signIn: unbuilt.signIn)
            Logger.player.notice("PLAY queue ends before track=\(unbuilt.index): it cannot be built now, playback holds there signIn=\(unbuilt.signIn)")
        }

        if seekWithin > 0.5 {
            newPlayer.seek(to: CMTime(seconds: seekWithin, preferredTimescale: 1000))
        }
        if wasPlaying {
            newPlayer.rate = playbackRate
        }
        return true
    }

    /// What the queue does with the track at `index` (`TrackRequest`), the
    /// one place the queue asks a track's sign-in: for the address the
    /// track is fetched from, since a sign-in bound to a host travels only
    /// there.
    private func trackRequest(index: Int) -> TrackRequest {
        let url = resolveTrackURL(index: index)
        let headers = url.flatMap { $0.isFileURL ? [:] : provider.streamAuthHeaders(forItemId: self.item?.id ?? "", to: $0) }
        return TrackRequest.of(url: url, headers: headers, serverNeedsPlan: url.map(ServerHeaders.needsPlan) ?? false,
                               plan: url.flatMap { streamPlanner?.plans[$0] })
    }

    /// One track as an item of the queue, with its observers, built as its
    /// request says; nil when the track is not asked: no address, or a
    /// sign-in or server headers that cannot be read now. A queue without a
    /// track fails the way an unloadable one does.
    private func queueItem(index: Int, isRadio: Bool, request: TrackRequest) -> AVPlayerItem? {
        guard let url = resolveTrackURL(index: index) else { return nil }
        if isRadio {
            // Persistent breadcrumb. A station that never plays leaves
            // the resolved stream URL and, below, its load error in the log.
            Logger.player.notice("radio play: building stream \(LogAddress.of(url.absoluteString), privacy: .public)")
        }
        // Decide per track: a partially downloaded book can mix local
        // files and streaming (auth header only makes sense remotely).
        let item: AVPlayerItem
        switch request {
        case .noAddress:
            return nil
        case .local(let file):
            item = AVPlayerItem(asset: AVURLAsset(url: file))
        case .stream(let target, let headers):
            // A stream with server headers or a sign-in is asked as its plan
            // says (`StreamPlanner`), and not at all without one; every
            // other stream at its address, where the source attaches nothing.
            // The stream names the app like every other request. Measured
            // on eight hosts (archive.org, gutenberg.org, three live
            // stations, two podcast CDNs): none answers the app's name
            // differently from CoreMedia's, and the download of the same
            // episode already carried it.
            // A file of Gutenberg's www goes to its mirror while www rests;
            // the track keeps the address of www.
            let asset = AVURLAsset(url: target.viaGutenbergMirror, options: ["AVURLAssetHTTPHeaderFieldsKey": headers,
                                                                          AVURLAssetHTTPUserAgentKey: AppUserAgent.value])
            item = AVPlayerItem(asset: asset)
        case .planNotAsked(signInReadable: true), .waitsForPlan(unanswered: false, signInReadable: true):
            Logger.player.notice("PLAY not requested, the stream's plan is not there or its headers cannot be read now: track=\(index)")
            queueWaitedForSignIn = true
            return nil
        case .waitsForPlan(unanswered: true, signInReadable: true):
            // Not built at an address whose redirects are unknown; the
            // rebuild after the failure asks the end again.
            Logger.player.notice("PLAY not requested, the end of the stream could not be asked: track=\(index)")
            return nil
        case .refused(let error):
            // No lost song: the ones behind it end the same way. Playback
            // holds before it as before a sign-in that cannot be read.
            Logger.player.notice("PLAY not requested, the sign-in would leave its server: \(SubsonicClient.logName(error), privacy: .public)")
            queueWaitedForSignIn = true
            return nil
        case .planNotAsked(signInReadable: false), .waitsForPlan(_, signInReadable: false), .waitsForSignIn:
            Logger.player.notice("PLAY not requested, the sign-in cannot be read now: track=\(index)")
            queueWaitedForSignIn = true
            return nil
        }
        // Live radio. Tap the in-stream ICY metadata (song title)
        // for the player UI and the lock screen.
        if isRadio {
            let output = AVPlayerItemMetadataOutput(identifiers: nil)
            let collector = ICYMetadataCollector { [weak self] value in
                Task { @MainActor in self?.receiveStreamTitle(value) }
            }
            icyCollector = collector
            // queue because AVPlayerItemMetadataOutput hands its delegate a DispatchQueue; the value hops into a Task at once.
            output.setDelegate(collector, queue: DispatchQueue(label: "fm.maer.app.icy"))
            item.add(output)
        }
        hangSound(on: item, isRadio: isRadio)
        itemTrackIndex[ObjectIdentifier(item)] = index
        if case .stream = request { itemSignIn[ObjectIdentifier(item)] = plannedSignIn[url] }
        // Surface a load failure that never starts playback (ATS block,
        // dead stream, 404). Otherwise it stalls silently.
        // @Sendable: KVO fires on an arbitrary thread; an inheriting closure
        // would trap there under the MainActor default. Only
        // Sendable values (index, description) cross onto the main actor.
        let failedIndex = index
        let observation = item.observe(\.status, options: [.new]) { @Sendable [weak self] observedItem, _ in
            guard observedItem.status == .failed else { return }
            let last = observedItem.errorLog()?.events.last.map {
                PlayerFailureLine.Event(domain: $0.errorDomain, status: $0.errorStatusCode, comment: $0.errorComment)
            }
            let description = PlayerFailureLine.reason(error: observedItem.error, lastEvent: last)
            // The cause as the error tells it; the network's state is
            // asked on the main actor.
            let cause = NoticeCause.of(observedItem.error, online: true)
            let failedItem = ObjectIdentifier(observedItem)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.takingLoadFailure { [weak self] in
                    self?.handleItemLoadFailure(trackIndex: failedIndex, item: failedItem,
                                                errorDescription: description, cause: cause)
                }
            }
        }
        itemStatusObservers[ObjectIdentifier(item)] = observation
        return item
    }

    /// Watches the new queue player for a wait on the stream. @Sendable: KVO
    /// fires on an arbitrary thread; only the Bool crosses onto the main actor.
    private func observeStalls(of newPlayer: AVQueuePlayer) {
        waitsOnTheStream = false
        waitWatch?.cancel()
        placeWatch?.cancel()
        stallObserver = newPlayer.observe(\.timeControlStatus, options: [.new]) { @Sendable [weak self] observed, _ in
            let waits = observed.timeControlStatus == .waitingToPlayAtSpecifiedRate
                && observed.reasonForWaitingToPlay == .toMinimizeStalls
            let plays = observed.timeControlStatus == .playing
            Task { @MainActor [weak self] in
                guard let self else { return }
                if plays { self.watchThePlace() } else { self.placeWatch?.cancel() }
                guard self.waitsOnTheStream != waits else { return }
                self.waitsOnTheStream = waits
                Logger.player.notice("STALL \(waits ? "waiting on the stream" : "stream runs or paused", privacy: .public)")
                self.waitWatch?.cancel()
                if waits { self.watchTheWait() }
            }
        }
    }

    // MARK: - An access that expires

    /// Whether the source's sign-in for this address changed since `built`:
    /// the one judge for the player (`StreamAccess`).
    private func accessChanged(since built: [String: String]?, at url: URL) -> Bool {
        StreamAccess.changed(built: built, now: provider.streamAuthHeaders(forItemId: item?.id ?? "", to: url))
    }

    /// The sign-in the playing stream carries and its address; nil for a
    /// file and for a stream built without one.
    private var playingAccess: (signIn: [String: String], url: URL)? {
        guard let playing = player?.currentItem, let signIn = itemSignIn[ObjectIdentifier(playing)], !signIn.isEmpty,
              let index = itemTrackIndex[ObjectIdentifier(playing)], let url = resolveTrackURL(index: index) else { return nil }
        return (signIn, url)
    }

    /// Whether the playing stream carries an access that no longer holds.
    private var playingAccessChanged: Bool {
        playingAccess.map { accessChanged(since: $0.signIn, at: $0.url) } ?? false
    }

    /// Lets every plan go that holds the access before: the next queue asks
    /// them anew. Called before each queue that is built for a jump, a
    /// rebuild or the later files.
    private func dropPlansOfChangedAccess() {
        for (url, signIn) in plannedSignIn where accessChanged(since: signIn, at: url) { streamPlanner?.forget(url) }
    }

    /// While the player waits on the stream, asks now and then whether the
    /// access still holds. A refused range is no error of the player: it
    /// waits for good (measured at Audiobookshelf 3.0.0), so the wait itself
    /// is the only sign of an access that expired. A stand that was seen to
    /// last already (`stood`) is asked for at once.
    private func watchTheWait(stood: Bool = false) {
        waitWatch = Task { [weak self, pace = accessPace] in
            var ask = 0
            while !Task.isCancelled {
                // The sleep only ends early when the wait is over.
                if !stood || ask > 0 { try? await Task.sleep(for: pace.wait(beforeAsk: ask)) }
                guard !Task.isCancelled, let self else { return }
                if await self.goesOnWithRenewedAccess() { return }
                ask += 1
            }
        }
    }

    /// Looks now and then whether the place moves while the player says it
    /// plays. A file whose stream breaks off after it became ready says
    /// nothing at its turn: no wait, no error, only the time stands
    /// (measured on iOS 18.6 and 27). Such a stand is a wait on the stream,
    /// shown and asked for as every other. Runs only while a stream with a
    /// sign-in plays: it begins when the player starts and at each new track,
    /// since a book can go from files on the device over to streams.
    private func watchThePlace() {
        placeWatch?.cancel()
        guard isPlaying, playingAccess != nil else { return }
        placeWatch = Task { [weak self, pace = accessPace] in
            var seen: (item: ObjectIdentifier, time: CMTime)?
            var stands = false
            while !Task.isCancelled {
                // The sleep only ends early when the player says something else.
                try? await Task.sleep(for: pace.look)
                guard !Task.isCancelled, let self, self.isPlaying, self.playingAccess != nil,
                      let item = self.player?.currentItem else { return }
                let now = (item: ObjectIdentifier(item), time: item.currentTime())
                let stood = seen.map { $0 == now } == true
                seen = now
                guard stood != stands else { continue }
                stands = stood
                self.waitsOnTheStream = stood
                Logger.player.notice("STALL \(stood ? "the player says it plays, the place stands" : "the place moves again", privacy: .public)")
                self.waitWatch?.cancel()
                if stood { self.watchTheWait(stood: true) }
            }
        }
    }

    /// Asks the source to confirm its access and builds the waiting stream
    /// anew at its place when the access changed. An access that did not
    /// change leaves the wait as it is: then the network is the cause.
    /// Returns whether a queue is being built.
    private func goesOnWithRenewedAccess() async -> Bool {
        guard isPlaying, waitsOnTheStream, playingAccess != nil else { return false }
        let asked = mirrorMoment()
        if !playingAccessChanged { await provider.confirmAccess() }
        // A pause, a stop, another title or another queue came meanwhile.
        guard isPlaying, waitsOnTheStream, asked == mirrorMoment(), playingAccessChanged else { return false }
        if let jumpTarget { currentTime = jumpTarget }
        Logger.player.notice("PLAY the access was renewed, the waiting stream is built anew track=\(self.trackIndex(for: self.currentTime))")
        rebuildAtHeldPosition(reason: "access renewed")
        return true
    }

    /// A stream planned with a sign-in failed: its access may have expired.
    /// The source is asked once per failed item; with a renewed access the
    /// playing track is built anew at its place, and a later one joins the
    /// queue again with the ones behind it. An access that did not change
    /// goes the usual way (`then`). An expiry fails the files of a queue all
    /// at once: they share one ask, and the first of them in the book's
    /// order decides, never the one whose failure or answer came first.
    /// Returns whether it took the failure.
    private func renewedAccessStep(index: Int, item failed: ObjectIdentifier, then: @escaping () -> Void) -> Bool {
        guard isOnline(), itemTrackIndex[failed] != nil, !askedForAccess.contains(failed), index >= currentTrackIndex,
              localTrackFiles[index] == nil, let url = resolveTrackURL(index: index),
              let signIn = itemSignIn[failed], !signIn.isEmpty else { return false }
        askedForAccess.insert(failed)
        let ahead = index > currentTrackIndex
        // Playback stands at a failure already: a later file's one must not
        // move it to that file. The next play builds all of them anew.
        if ahead, loadFailureNoted { return true }
        let running = accessStep.flatMap { $0.queue == queueBuilds ? $0 : nil }
        if let running, running.index <= index { return true }
        // The queue would skip a failed item and play the file behind it: it
        // ends before a later one, and at the playing one, while the source
        // is asked.
        cutQueue(from: ahead ? index : index + 1)
        observeBookEnd(lastItem: ahead ? player?.items().last : nil)
        queueAppendIndex = min(queueAppendIndex, ahead ? index : index + 1)
        accessStep = (queueBuilds, index, ahead, then)
        // Nothing sounds meanwhile: the player shows its wait, not a playing.
        if !ahead, isPlaying { waitsOnTheStream = true }
        guard running == nil else { return true }
        let asked = mirrorMoment()
        Task { [weak self] in
            guard let self else { return }
            if !self.accessChanged(since: signIn, at: url) { await self.provider.confirmAccess() }
            guard asked == self.mirrorMoment(), let step = self.accessStep else { return }
            self.accessStep = nil
            guard self.accessChanged(since: signIn, at: url) else {
                if !step.ahead { self.waitsOnTheStream = false }
                return step.then()
            }
            Logger.player.notice("PLAY the access was renewed, track=\(step.index) is built anew ahead=\(step.ahead)")
            if step.ahead { self.queueAgain(from: step.index) } else { self.rebuildAtHeldPosition(reason: "access renewed") }
        }
        return true
    }

    /// The tracks from `index` on join the queue again, each planned with
    /// the access that holds now. A queue that ran out meanwhile goes on
    /// when the first of them lands.
    private func queueAgain(from index: Int) {
        guard player != nil else { return }
        // The track before may have ended while the source was asked, and
        // the queue taken the track again with the access before.
        cutQueue(from: index)
        queueAppendIndex = min(queueAppendIndex, index)
        dropPlansOfChangedAccess()
        if queueHasEnded(before: index) {
            waitsForPlannedTrack = true
            awaitPlanOfDryQueue(at: index)
        } else {
            planWindow(from: index)
        }
    }

    /// Detects the BOOK end (last item finished): sync as finished immediately
    /// instead of waiting for the 30s timer. Track changes no longer need an
    /// observer. The index comes per tick from `itemTrackIndex`. A queue cut
    /// before a later track that failed to load ends at its held point instead.
    private func observeBookEnd(lastItem: AVPlayerItem?) {
        if let observer = trackAdvanceObserver {
            NotificationCenter.default.removeObserver(observer)
            trackAdvanceObserver = nil
        }
        guard let lastItem else { return }
        trackAdvanceObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: lastItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let held = self.heldAhead {
                    self.stopAtHeldFailure(held)
                    return
                }
                // The queue ran out before the next track's plan landed: the
                // book goes on when it does, or stops when it cannot be had.
                if self.queueAppendIndex < self.tracks.count {
                    Logger.player.notice("PLAY waits for the plan of track=\(self.queueAppendIndex)")
                    self.waitsForPlannedTrack = true
                    self.awaitPlanOfDryQueue(at: self.queueAppendIndex)
                    return
                }
                await self.finishBook()
            }
        }
    }

    /// The length of the title, 0 where nobody knows it (`TitleLength`): the
    /// one for its end and for everything that leaves the player.
    var knownDuration: Double {
        TitleLength(shown: duration, onlyGrew: lengthOnlyGrew).known(at: currentTime, isLive: isLiveStream)
    }

    /// The title ends at `place`: it was heard to its end, or the person said
    /// so. Without a known length that place is the length from here on.
    func endIsNamed(at place: Double, byAMark: Bool) {
        if knownDuration <= 0 {
            duration = max(duration, place)
            if byAMark { markNamedTheEnd = true }
        }
        if !byAMark { markNamedTheEnd = false }
        lengthOnlyGrew = false
    }

    /// The person took the mark back that named the end.
    func endIsOpenAgain() {
        guard markNamedTheEnd else { return }
        markNamedTheEnd = false
        lengthOnlyGrew = true
    }

    /// Where a jump to `time` lands: within the title, and past what it knows
    /// where its length is unknown. A live stream holds no place ahead.
    func landing(of time: Double) -> Double {
        isLiveStream ? max(0, min(time, max(duration, 0))) : SkipTarget.next(from: time, by: 0, duration: knownDuration)
    }

    /// The book played to its last byte: the position stands at its end, the
    /// stand is written, and what follows the book starts.
    func finishBook() async {
        // The end of a title that was left meanwhile says nothing any more.
        guard !isStopped else { return }
        // Read once, before anything moves: the end of the last chapter as an
        // entry starts what follows, and that ends the entry here while this
        // still writes the stand. The answer travels with the write.
        let asEntry = playsChapterEntry
        let keepsBookOpen = entryKeepsBookOpen
        bookEndedAsEntry = keepsBookOpen
        // The end is the word on the title, also when hardly a second sounded.
        startOverHeard = nil
        jumpToKeep = nil
        endIsNamed(at: currentTime, byAMark: false)
        currentTime = duration
        notePlayback("stopped", from: "item ended")
        isPlaying = false
        // Also mark finished locally. The sync writes it anyway;
        // otherwise the UI shows the wrong state after a fully played book.
        // A single last chapter played as an entry finishes no book; the end
        // of a chain does. Either way the entry's range watch starts what
        // follows, not the book's end.
        isFinished = !keepsBookOpen
        if isFinished { knewFinished = true }
        updateNowPlayingInfo()
        updateWidgetSnapshot()
        // The rating prompt is only marked as due here; it is shown later,
        // on Start or in the library. Read before the write, which can wait.
        if let endedId = item?.id {
            ReviewPromptBook.noteNaturalEnd(itemId: endedId, markedForm: startedForm(of: endedId), endedAsEntry: asEntry)
        }
        let moves = movesBack
        let phaseBefore = item.map { storedPhase($0.id) }
        // Whose hearing it is, before the write.
        let listener = BookFinishMark.Owner(history: listenHistory)
        await syncProgress(.bookEnd)
        // Playback went back to a file it had left out: the book did not end.
        guard moves == movesBack else { return }
        // After a jump close to the end no tick saved in between. A title of
        // the account before enters nothing: the next one cannot open it, and
        // the history of another person signed in since is not the listener's.
        if !keepsBookOpen, let endedId = item?.id, let phaseBefore, !isOfAnotherAccount, !listener.isLeft(listenHistory) {
            noteListeningHistory(id: endedId, phaseBefore: phaseBefore, phaseAfter: .played)
            noteEpisodeHeard()
        }
        // Another title opened while the write was on its way: nothing
        // follows this one.
        guard !isStopped else {
            Logger.player.notice("PLAYER end of a title left meanwhile, nothing follows it item=\(self.item?.id ?? "-", privacy: .private(mask: .hash))")
            return
        }
        if !asEntry, let finishedId = item?.id {
            onBookFinished?(finishedId)
        }
    }

    /// Finalize the current item as finished. Set the position to the end
    /// and the finished flag, so a following `stop()` (and its final sync) writes
    /// "finished" rather than the current position. Used when the user marks the
    /// ACTIVE item as played, mirroring a natural end.
    func finalizeAsFinished() {
        startOverHeard = nil
        jumpToKeep = nil
        endIsNamed(at: currentTime, byAMark: true)
        currentTime = duration
        isFinished = true
        knewFinished = true
    }

    // MARK: - Playback

    /// Every start and every stop of playback names its caller in the
    /// log. Measured on two devices: playback stopped with no takeover
    /// line and no pause line, and nothing said who did it.
    func notePlayback(_ what: String, from caller: String) {
        Logger.player.notice("PLAYER \(what, privacy: .public) from=\(caller, privacy: .public) item=\(self.item?.id ?? "-", privacy: .private(mask: .hash)) at=\(WholeNumber.logged(self.currentTime))")
        // Play, pause and stop are the events that create or move a
        // listening entry; the rows follow them on the next frame. A book's
        // moment is held by the library model, so it learns it first. Not of
        // a start over nobody heard: the book stays finished there too. The
        // rows are those of the one signed in now, so a title of an account
        // that was replaced names no place there. Closing a finished title
        // that nobody moved says nothing either: the list keeps its end.
        if !awaitsPlace, !startsOverUnheard, !isOfAnotherAccount, !(what == "stop" && liesFinished),
           let id = item?.id, !PodcastCloudSync.potCarries(id), !ItemNamespace.isRadio(id) {
            bookLibrary.noteLocalProgress(
                itemId: id, currentTime: currentTime, duration: knownDuration, isFinished: false)
        }
        ListeningRevision.shared.bump("player \(what)")
    }

    /// A finished title that lies open and stands still, where it ended or as
    /// it was opened.
    private var liesFinished: Bool {
        isFinished && !isPlaying && (reportsFinishedNow || !eventSinceLoad)
    }

    func play(caller: String = #function) {
        // A title still on estimated durations (the reads behind failed or
        // were not taken): every start reads the real ones again.
        if durationsEstimated {
            Task { [weak self] in await self?.readRealDurationsAgain(by: "start") }
        }
        guard !isStopped else {
            Logger.player.notice("PLAYER play on a stopped model, nothing starts from=\(caller, privacy: .public)")
            return
        }
        // A load that built no player is no start: nothing says it plays,
        // claims the title or counts a start. The load said its sentence.
        guard player != nil else {
            Logger.player.notice("PLAYER play without a loaded title, nothing starts from=\(caller, privacy: .public)")
            return
        }
        // Without the system's sound nothing plays: no claim, no start.
        guard activateAudioSession() else { return }
        // Held before the rows and the claim learn of the play: both would
        // name the end as a place of the title that starts over.
        if startsOverAfterTheEnd { holdStartOver() }
        notePlayback("play", from: caller)
        playbackStarts.send()
        // Playback is an EVENT. From here on the sync path may
        // write this item's local state.
        eventSinceLoad = true
        // A play pressed again while it plays keeps what was heard so far. One
        // that begins where nobody heard the play before it is as unheard: the
        // place that one went back to is kept nowhere.
        if !isPlaying, !playsUnheard { unheardPlace = placeAlreadyKept }
        // Takeover contract: playing claims. The other device notices the
        // foreign claim and stands down by itself (no remote control).
        playbackStartedAtMs = Date().timeIntervalSince1970 * 1000
        standEpoch = ListeningStore.ownerEpoch()
        if let item { beginsRunningPlay(of: item.id) }
        refreshClaim(forced: true)
        // A queue that ran out plays nothing at any rate either, and has no
        // place to rewind from.
        let ranOut = queueRanOut
        if ranOut { pausedAt = nil }
        let rewinds = applySmartRewindIfNeeded()
        // A failed item plays nothing at any rate: build the queue first.
        // One whose access was renewed during the pause is built anew at
        // its place by a jump there; a rewind is such a jump already.
        if !rebuildIfLoadFailed() {
            if ranOut {
                playAgainAfterTheEnd()
            } else if !rewinds, playingAccessChanged, personsJump == nil {
                // A waiting jump of the person builds the stream anew itself.
                Task { await seek(to: currentTime, userInitiated: false, settles: false) }
            }
        }
        // In case a sleep fade was interrupted mid-way: full volume.
        player?.volume = 1
        player?.rate = playbackRate
        isPlaying = true
        updateNowPlayingInfo()
        updateWidgetSnapshot()
        Haptics.tap()
    }

    /// Where a feed episode played here is saved to its server, and what is
    /// heard of it afterwards goes too.
    var serverSave: PodcastServerSave { PodcastServerSave.shared }

    /// The player holds no item any more: the last one played to its end and
    /// left the queue. A queue that waits for the plan of its next track
    /// goes on by itself.
    private var queueRanOut: Bool {
        player != nil && player?.currentItem == nil && !waitsForPlannedTrack
    }

    /// Whether a play now begins the title anew, because its queue ran out at
    /// the end. A noted load failure is built at its place instead.
    private var startsOverAfterTheEnd: Bool {
        queueRanOut && !loadFailureNoted && ProgressMark.reachedEnd(position: currentTime, duration: duration)
    }

    /// A play after the end: from the beginning, which `play` holds already,
    /// or from the place chosen since. It is a jump there, which builds the
    /// queue anew; when that cannot be built, nothing says it plays. A jump
    /// of the person made with this play (a chapter tapped) names the place
    /// instead: it begins before the task here and builds the queue itself.
    private func playAgainAfterTheEnd() {
        let fromStart = startsOverAfterTheEnd
        let target = fromStart ? 0 : currentTime
        let wasFinished = isFinished
        Logger.player.notice("PLAY after the end, the queue is built anew at=\(WholeNumber.logged(target))")
        if fromStart { isFinished = false }
        let (landings, refusals, title) = (personsLanding, personsRefusal, item?.id)
        Task {
            let ended = personsJump == nil ? true : await waitsForTheJump()
            guard personsLanding == landings, !isStopped, item?.id == title else { return }
            // Not to the place left when the jump was refused or still
            // waits, nor after a pause.
            let goesThere = ended && personsRefusal == refusals && isPlaying
            if goesThere { await seek(to: target, userInitiated: false) }
            guard !goesThere || (queueRanOut && isPlaying && !isStopped && jumpTarget == nil) else {
                // The beginning stands, and the person asked for it.
                if fromStart, startsOverUnheard, currentTime < 1 { endsTheWayWithTheirWord() }
                return
            }
            // Still held here: nothing was heard, so the rows learn nothing.
            let wasPlaying = isPlaying
            if wasPlaying { notePlayback("stopped", from: "nothing could be built after the end") }
            startOverHeard = nil
            isFinished = wasFinished
            isPlaying = false
            if waitsOnTheStream { waitsOnTheStream = false }
            updateNowPlayingInfo()
            updateWidgetSnapshot()
            if goesThere {
                cannotPlay(refusedJumpSentence(at: trackIndex(for: target)))
            } else if !ended, wasPlaying {
                // A refused jump said its sentence, and a pause needs none.
                cannotPlay(String(localized: "Could not load. Tap play to try again."))
            }
        }
    }

    /// Smart Rewind (settings toggle, default ON): resuming after a longer
    /// pause jumps back a little so the listener regains context. Only for
    /// pauses in THIS session. After a relaunch the position is loaded
    /// fresh anyway. Not user-initiated: no immediate forced server write.
    /// Returns whether it jumps.
    private func applySmartRewindIfNeeded() -> Bool {
        guard let pausedAt else { return false }
        self.pausedAt = nil
        guard AppStorageKeys.smartRewindValue else { return false }
        // A jump of the person still waits for its stream: it names the
        // place, and a move around the old one would end it.
        guard personsJump == nil else { return false }
        let gap = Date().timeIntervalSince(pausedAt)
        let rewind: Double
        switch gap {
        case ..<SyncRules.shortPause: return false           // short pause: resume in place
        case ..<600: rewind = 10            // 2–10 min
        case ..<3600: rewind = 20           // 10–60 min
        default: rewind = 30                // an hour or more
        }
        guard currentTime > 0 else { return false }
        Task { await seek(to: max(0, currentTime - rewind), userInitiated: false, settles: false) }
        return true
    }

    /// Starts playback, but first briefly reconciles with the server.
    /// Covers the device switch: if you pause on the iPhone and want to continue
    /// on the iPad seconds later, the iPad jumps to the newer server state before
    /// playing. Instead of starting from the old local state and overwriting the
    /// fresh progress. Every way to play on goes through here (a fence
    /// counts the callers of `play`); only a start over plays at once.
    ///
    /// `jump` is the jump of the person this start was made for, `landed`
    /// whether it has already. Where it landed the title plays at once and
    /// the server is asked beside: the person has just named the place.
    func playWithServerCheck(caller: String = #function, after jump: Task<Void, Never>? = nil, landed: Bool = false) async {
        var (jump, jumped) = (jump, landed)
        // A pause, a stop or another title while this start waits wins
        // over it: remembered here, asked again before it plays.
        var before = waitWindow
        // A load that built no queue left nothing to play: the title is
        // loaded again, and says its sentence again when that builds none.
        if startWaits {
            pressedMeanwhile = before
            if let jump { tappedMeanwhile = (jump, landed) }
            return
        }
        if needsLoadAgain || loadingAgain != nil {
            startWaits = true
            await loadAgainIfUnbuilt(by: caller)
            await goesPastTheUnbuiltSong()
            startWaits = false
            before = pressedMeanwhile ?? before
            pressedMeanwhile = nil
            if let tap = tappedMeanwhile { (jump, jumped) = (tap.jump, tap.landed) }
            tappedMeanwhile = nil
            guard player != nil else { return }
        }
        // A jump of the person names the place. Every move below would end
        // it, so it comes first; once it landed, no older stand is asked.
        if personsJump != nil {
            guard let after = await outlastsTheJump(before, by: caller) else { return }
            before = after.window
            jumped = after.landed
            jump = after.tap ?? jump
        }
        // Every start asks anew: until its own reconcile answers, nothing
        // this device hears goes to the server, only into the queue
        // (`SyncPlan.Gate.queueOnly`). A title that stood in the mini
        // player since an earlier load used to count as answered, and its
        // old place went out over another device's newer one.
        placeKnownAt = Date()
        let asksTheServer = asksTheServerFirst
        let asksBeside = jump != nil && jumped
        if asksTheServer {
            startSourceResolved = false
            // The place was named on purpose: an entry from before it does
            // not move the title away while it plays, a later one does. A
            // start over and a place that was missed keep their own word.
            if asksBeside { theTapNamesThePlace() }
        }
        let (landings, wasUnknown) = (personsLanding, serverPlace == .unknown)
        await takesTheNewerPlace(unlessLanded: jumped)
        // Wait for the reconcile at most 1.5s. On a slow network (no immediate
        // offline error) the play button must not hang until the URLSession
        // timeout. If the reconcile takes longer, playback starts at once; a
        // later adopt then jumps during playback.
        let reconcile = Task { [jump] in
            if asksBeside {
                // The write of the jump first, and one before it that is still
                // on its way (a pause): an answer beside them would name the
                // place left while the title plays at the new one.
                // may be nil: a press on play brings no jump
                await jump?.value
                await self.waitForTheRunningWrite()
                guard !self.isStopped else { return }
            }
            await self.reconcileWithServer()
        }
        if !asksBeside { await WaitLimit.wait(for: reconcile, atMost: Self.reconcileWaitLimit) }
        if wasUnknown, serverPlace == .refused { await followsTheClaim(unlessLanded: jumped, since: landings) }
        // A jump of the person began meanwhile.
        if personsJump != nil {
            guard let after = await outlastsTheJump(before, by: caller) else { return }
            before = after.window
            // A place tapped in this wait is named on purpose too. Once the
            // server has answered, the jump has written it already.
            if after.tap != nil, after.landed, asksTheServer, !startSourceResolved { theTapNamesThePlace() }
        }
        guard WaitWindow.stillStands(before, waitWindow) else {
            Logger.player.notice("PLAY dropped after the wait from=\(caller, privacy: .public): a pause, a stop or another title came meanwhile")
            return
        }
        guard await startsOverAtItsEnd(before) else { return }
        play(caller: caller)
        if asksTheServer { keepAskingUntilAnswered(after: reconcile) }
    }

    /// The place the person tapped waits for the server's answer as chosen
    /// (`SyncRules.OpenStandKind.tapped`), unless a start over or a missed
    /// place holds its own word.
    private func theTapNamesThePlace() {
        guard missedPlace == nil, openStandMs == nil || openStandKind == .jumped || openStandKind == .tapped else { return }
        openStandMs = ownStandMs
        openStandKind = .tapped
    }

    /// The newer place another device left where no server is asked for it:
    /// a later stand in the store, then the claim of a device that plays.
    /// `jumped`: a place the person has just named stays.
    private func takesTheNewerPlace(unlessLanded jumped: Bool = false) async {
        claimedPlace = nil
        let landings = personsLanding
        // Podcast/KVS half of the device switch: the freshest state of a
        // podcast episode lives in the iCloud blob, not behind
        // `reconcileWithServer`. One targeted pull, then adopt a newer mark
        // before playback starts. That is the takeover's "fetch the
        // freshest state" step for the classes without a progress server.
        if let item, PodcastCloudSync.potCarries(item.id) {
            // Pull only: a play is not a change of state, and the whole pot
            // beside the claim made the claim wait for the pot's upload.
            // For EVERY class whose stand lives in the pot: a catalogue book
            // used to start at the mark of the last full reconcile.
            PodcastCloudSync.shared.reconcile(changedId: item.id, pushing: false)
            if !jumped, let target = storedStandTarget() {
                await seek(to: target, userInitiated: false)
            }
        }
        await followsTheClaim(unlessLanded: jumped, since: landings)
    }

    /// The takeover start: the other device's claim carries where it stood,
    /// refreshed every few seconds, and that is fresher than any pot. Newer
    /// than the local mark wins. A jump begun since `landings` is waited for
    /// by the start. Where the server of the title may hold a place of the
    /// person, the claim gives way to it (`takeoverPosition`); one whose
    /// server says only now that it keeps none is asked again after that. One
    /// older than the last word of that server gives way as well: the title
    /// was heard on since where nobody sends a claim, at the server's own web
    /// page. The claim carries the clock of the other device and the word of
    /// the server that of the server.
    private func followsTheClaim(unlessLanded jumped: Bool, since landings: Int) async {
        if let item, !isStopped, !jumped, personsJump == nil, personsLanding == landings {
            let nowMs = Date().timeIntervalSince1970 * 1000
            let (claim, receivedMs) = foreignClaim()
            // A start over is newer than the stand in the store, and the
            // place another device left before it does not move it.
            let heldMs = max(ListeningStore.mark(item.id)?.updatedAtMs ?? 0, eventSinceLoad ? (ownStandMs ?? 0) : 0, lastKnownServerUpdate)
            if let claimed = PlaybackClaimRules.takeoverPosition(
                    claim: claim, itemId: item.id,
                    ownDeviceId: SyncHistoryStore.deviceId, nowMs: nowMs,
                    receivedMs: receivedMs, ownPerson: claimant, serverPlace: serverPlace),
               (claim?.t ?? 0) >= heldMs,
               !endsTheStartOver(claimed, markedDuration: claim?.duration) {
                if abs(claimed - currentTime) > 2 {
                    Logger.player.notice("CLAIM start-at item=\(item.id, privacy: .private(mask: .hash)) position=\(WholeNumber.logged(claimed))")
                    await seek(to: claimed, userInitiated: false)
                }
                // Only where the player stands there: a place that was not
                // reached is news when the server names it.
                if self.item?.id == item.id, abs(claimed - currentTime) <= 2 { claimedPlace = claimed }
            }
        }
    }

    /// A start waits until the jump of the person on its way has ended, and
    /// says what it goes on with: its window, and whether the jump landed.
    /// Nil when nothing may play. A pause, a stop or another title came. Or
    /// the jump was refused, which said its sentence, or it still waits past
    /// the limit, which says it here: the place left is not what the person
    /// asked to hear. A jump that only gave way to a move of the app leaves
    /// the start as it was. `tap` is the jump of a place tapped meanwhile.
    private func outlastsTheJump(_ before: WaitWindow, by caller: String) async
        -> (window: WaitWindow, landed: Bool, tap: Task<Void, Never>?)? {
        let (landings, refusals) = (personsLanding, personsRefusal)
        Logger.player.notice("PLAY waits for the jump on its way from=\(caller, privacy: .public)")
        startWaits = true
        let ended = await waitsForTheJump()
        startWaits = false
        let (window, tap) = (pressedMeanwhile ?? before, tappedMeanwhile?.jump)
        pressedMeanwhile = nil
        tappedMeanwhile = nil
        guard WaitWindow.stillStands(window, waitWindow) else {
            Logger.player.notice("PLAY dropped after the jump from=\(caller, privacy: .public): a pause, a stop or another title came meanwhile")
            return nil
        }
        guard ended, personsRefusal == refusals else {
            Logger.player.notice("PLAY dropped from=\(caller, privacy: .public), the jump \(ended ? "was refused" : "still waits", privacy: .public)")
            if !ended, !isPlaying {
                givesUpTheSilentQueue()
                cannotPlay(String(localized: "Could not load. Tap play to try again."))
            }
            return nil
        }
        return (window, personsLanding != landings, tap)
    }

    /// A jump inside the file still waits at the limit: only the player
    /// could end it, and the next press would wait again. The queue goes as
    /// after a load failure, so the jump comes back and names the place, no
    /// clock of the old queue takes it back, and the next play builds anew
    /// there. A jump that waits for a plan ends with that and builds its own;
    /// a queue that ran out holds no jump, and marked as failed the title
    /// would not start over.
    private func givesUpTheSilentQueue() {
        guard player?.currentItem != nil, let place = jumpTarget, trackIndex(for: place) == currentTrackIndex else { return }
        loadFailureNoted = true
        player?.currentItem?.cancelPendingSeeks()
        cutQueue(from: currentTrackIndex)
    }

    /// Waits until no jump of the person is on its way, `jumpWaitLimit` at
    /// most, and shows the wait. A later jump that is on its way at the limit
    /// gets the time anew. Says whether none is on its way any more.
    private func waitsForTheJump() async -> Bool {
        // While it plays, the player itself says whether it waits; one that
        // ran out says nothing.
        if !waitsOnTheStream, !isPlaying || queueRanOut { waitsOnTheStream = true }
        let clock = ContinuousClock()
        var (waited, end) = (personsJump, clock.now + jumpWaitLimit)
        while let jump = personsJump, !isStopped {
            if jump != waited { (waited, end) = (jump, clock.now + jumpWaitLimit) }
            guard clock.now < end else { break }
            await WaitLimit.wait(for: Task { await theJumpEnds() }, atMost: clock.now.duration(to: end))
        }
        if !isPlaying, waitsOnTheStream { waitsOnTheStream = false }
        return personsJump == nil
    }

    private func theJumpEnds() async {
        guard personsJump != nil, !isStopped else { return }
        await withCheckedContinuation { jumpEndWaits.append($0) }
    }

    /// The jump ended, or the model stopped and nobody waits any longer.
    private func wakesWhoWaitsForTheJump() {
        let waits = jumpEndWaits
        jumpEndWaits = []
        for wait in waits { wait.resume() }
    }

    /// A title that stands at its true end has nothing left to play: a play
    /// starts it over, as the open of a finished title does. Sounding its
    /// last moment would end it at once and open the next one. Asked after
    /// the server and the other devices named their place. A queue that ran
    /// out builds itself anew in `play`. False when nothing may play: the
    /// beginning cannot be built, or something else came meanwhile.
    private func startsOverAtItsEnd(_ before: WaitWindow) async -> Bool {
        guard player != nil, !isPlaying, !queueRanOut, !durationsEstimated, let id = item?.id,
              SyncRules.standsAtItsEnd(position: currentTime, duration: knownDuration,
                                       markedDuration: ListeningStore.mark(id)?.duration) else { return true }
        Logger.player.notice("PLAY at the end, the title starts over")
        await seek(to: 0, userInitiated: false)
        guard WaitWindow.stillStands(before, waitWindow) else {
            Logger.player.notice("PLAY dropped, a pause, a stop or another title came while the title started over")
            return false
        }
        guard currentTime < 1 else {
            cannotPlay(refusedJumpSentence(at: 0))
            return false
        }
        isFinished = false
        holdStartOver()
        knewFinished = true
        pausedAt = nil
        eventSinceLoad = true
        // Nobody asked for the beginning, the player concluded it from the
        // stand at the end. That stand's moment is the one an answer is
        // compared with: another device may have gone on since.
        let endedMs = ownStandMs ?? ListeningStore.mark(id)?.updatedAtMs ?? (lastKnownServerUpdate > 0 ? lastKnownServerUpdate : nil)
        ownStandMs = ownStampMs(id)
        openStandMs = endedMs
        openStandKind = .concluded
        return true
    }

    /// Loads the title again when its load built no queue: whole, as an open
    /// does, so it also gets its clock, its keys and its speed. Its detail is
    /// from before: at a source with a progress server it counts as a kept
    /// one, so no stand goes out before the server is asked. The player shows
    /// the wait meanwhile, and a load that fails says its sentence.
    func loadAgainIfUnbuilt(by caller: String = #function, behind lostSong: Int? = nil) async {
        if let loadingAgain { return await loadingAgain.value }
        guard needsLoadAgain, let item, let unbuilt = unbuiltLoad else { return }
        Logger.player.notice("PLAY loads the title again, its load built no queue from=\(caller, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
        let kept = unbuilt.isOfflineFallback || asksTheServerFirst
        let concluded = openStandKind == .concluded
        let loading = Task {
            await load(item: item, isOfflineFallback: kept, restart: unbuilt.restart, restartIsConcluded: concluded, behind: lostSong)
        }
        loadingAgain = loading
        waitsOnTheStream = true
        await loading.value
        loadingAgain = nil
        if player == nil { waitsOnTheStream = false }
    }

    /// Where the stand in the store moves the player before it plays on, or
    /// nil. Only a stand stamped after the player's own one moves it; every
    /// stand that differs leaves a line with both sides.
    func storedStandTarget() -> Double? {
        guard let item, let mark = ListeningStore.mark(item.id) else { return nil }
        let verdict = SyncRules.storedStand(position: mark.position, atMs: mark.updatedAtMs,
                                            ownStandMs: ownOrHeldMs, currentTime: currentTime)
        guard verdict != .same else { return nil }
        Logger.player.notice("RESUME stand item=\(item.id, privacy: .private(mask: .hash)) stand=\(WholeNumber.logged(mark.position)) standMs=\(WholeNumber.logged(mark.updatedAtMs)) local=\(WholeNumber.logged(self.currentTime)) ownMs=\(WholeNumber.logged(self.ownStandMs ?? -1)) moves=\(verdict == .newer)")
        guard verdict == .newer else { return nil }
        ownStandMs = mark.updatedAtMs
        return endsTheStartOver(mark.position, markedDuration: mark.duration) ? nil : mark.position
    }

    /// The claim with the current stand: on the carrier's heartbeat while
    /// playing, and at once on play, jump and chapter change. The other
    /// device starts where this one stood. The beat is the runner's
    /// question; the player only says whether an event forces it.
    func refreshClaim(forced: Bool) {
        guard let item else { return }
        // The play time rides on every write, heartbeats included: the
        // store delivers only the latest value of the key, so a flag on
        // the play write alone was gone before it arrived.
        PlaybackClaimSync.shared.claimIfDue(itemId: item.id, from: self,
                                            position: namesAPlace ? currentTime : nil, duration: knownDuration,
                                            title: nowPlayingTitle, playAt: playbackStartedAtMs,
                                            person: claimant, epoch: standEpoch, forced: forced)
    }

    /// The podcast state to the pot: at a deliberate occasion always, on
    /// the tick only at the carrier's cadence, which the runner knows.
    func sendStateToPot(deliberate: Bool) {
        guard let item, ItemNamespace.isPodcastEpisode(item.id) else { return }
        PodcastCloudSync.shared.sendState(changedId: item.id, deliberate: deliberate, epoch: standEpoch)
    }

    /// A change of account holds what plays. The stand of the running piece
    /// is recorded now, under the account it was played in (`standEpoch`),
    /// because the stock passes to the next account right after and the
    /// write of the pause comes only after the server's answer, under an
    /// epoch that no longer counts. Then it pauses, so nothing of it plays
    /// on into the next account. A piece paused whose record still waits for
    /// the server is recorded the same way; one whose record landed long ago
    /// is left alone, so it is never stamped anew.
    func holdForAccountSwitch() {
        guard AccountSwitchHold.records(isPlaying: isPlaying, pauseRecordPending: pauseRecordPending) else { return }
        // A running piece is recorded by its pause, unless nobody heard it;
        // a paused one whose record still waits is recorded here.
        if isPlaying { pause(caller: "account switch", byThePerson: false) } else { recordHaltStand() }
    }

    /// A halt while playing that no pause made: the system stopped the
    /// audio, or a load failed. The same bookkeeping as an interruption:
    /// the Smart-Rewind anchor, the stand recorded on the device and owed
    /// to the server, a prompt sync. Without it a following stop or
    /// background met the gate without an own stand (`noOwnStand`), and the
    /// server kept the last tick. Called before playing goes false.
    /// A play nobody heard has no stand: its old place, stamped anew, would
    /// go over one another device wrote since.
    func haltedWhilePlaying() {
        guard isPlaying else { return }
        pausedAt = Date()
        guard !playsUnheard else {
            Logger.player.notice("STAND halt owes nothing: nothing was heard of item=\(self.item?.id ?? "-", privacy: .private(mask: .hash))")
            return
        }
        recordHaltStand()
        pauseRecordPending = true
        Task { await syncProgress(.interruption) }
    }

    /// Ends the playing where no pause did: its stand first, then what shows
    /// it, the button, the lock screen and the widget, which runs on by
    /// itself from a snapshot that says it plays. A title that stood still
    /// writes no snapshot: the system counts every reload of the widget.
    private func endPlaying() {
        let played = isPlaying
        haltedWhilePlaying()
        isPlaying = false
        updateNowPlayingInfo()
        if played { updateWidgetSnapshot() }
    }

    /// A hold of a running piece (pause, stop) records its stand on the
    /// device before any write to the server is tried: the local stand and
    /// a stand the failing write queues are one value. The tick records only
    /// every five seconds, so the local stand would otherwise lag behind the
    /// queued one, and the flush of the next start would write the older.
    /// A paused title keeps the stamp of its pause, and a newer stand in
    /// the stock (another device's, taken since) stays: an old position
    /// never takes a fresh stamp over it (`AccountSwitchHold`).
    ///
    /// On the way to another device's place the one here has lost already.
    func recordHaltStand() {
        // Nothing was heard since the title started over: it stays as it was.
        guard !startsOverUnheard, adoptionOnTheWay == nil, !givesWayToAMissedPlace, !finishedMarkTravels else { return }
        let stampMs = AccountSwitchHold.haltStampMs(isPlaying: isPlaying, ownStandMs: ownStandMs,
                                                    freshMs: ownStampMs(item?.id))
        // No stand from estimated durations (`StandWrite`), also when the
        // source knows the real ones and this player still shows the estimate.
        if let id = item?.id, !durationsEstimated, StandWrite.allowed(itemId: id, provider: provider) {
            guard AccountSwitchHold.haltWrites(storedMs: ListeningStore.positions()[id]?[1], haltMs: stampMs) else {
                Logger.player.notice("STAND halt not written: a newer stand of item=\(id, privacy: .private(mask: .hash)) stays")
                return
            }
            ListeningStore.record(id, position: currentTime, duration: knownDuration,
                                  atMs: stampMs, person: listenerNumber, epoch: standEpoch)
        } else if let id = item?.id {
            Logger.player.notice("STAND not written: durations of item=\(id, privacy: .private(mask: .hash)) are estimated, the place in the part is kept")
            keepEstimatedPlace(id)
        }
        ownStandMs = stampMs
    }

    /// The stamp of an own stand of the loaded title: past everything this
    /// device has seen of it, else the clock (`SyncRules.hybridStamp`). The
    /// server's moment counts as seen, so a server whose clock runs ahead
    /// does not date its entry after a later stand of this device; and no
    /// two stands of one load carry the same moment. The entry of a missed
    /// place counts from the heard minute on (`MissedPlace.goesOver`): the
    /// place here is the later word then, before any answer noted that entry.
    func ownStampMs(_ itemId: String?) -> Double {
        guard let itemId else { return Date().timeIntervalSince1970 * 1000 }
        let stamp = PlaybackClaimSync.shared.stampMs(itemId)
        guard itemId == item?.id else { return stamp }
        lastOwnStampMs = SyncRules.hybridStamp(nowMs: stamp, seenMs: max(lastKnownServerUpdate, lastOwnStampMs, missedPlace?.goesOver?.atMs ?? 0,
                                                                                      runningPlay?.seenMs ?? 0))
        return lastOwnStampMs
    }

    /// The last claim another device wrote, and when it arrived here; a
    /// witness hands in its own.
    static func heldForeignClaim() -> (claim: PlaybackClaim?, receivedMs: Double?) {
        let claim = PlaybackClaimSync.shared.current
        return (claim, claim.flatMap { PlaybackClaimSync.shared.arrivalMs(of: $0) })
    }

    /// The longest a start waits for the reconcile with the server.
    nonisolated static let reconcileWaitLimit: Duration = .milliseconds(1500)

    /// - Parameter byThePerson: false where the app or the system ends the
    ///   playing. A play nobody heard has no stand then, as with every other
    ///   halt (`haltedWhilePlaying`); a pause of the person records the place.
    func pause(caller: String = #function, byThePerson: Bool = true) {
        holds += 1
        notePlayback("pause", from: caller)
        // The person's pause outlasts an interruption: its end resumes
        // nothing the person paused.
        resumeAfterInterruption = false
        // Only a pause of a running piece is the device's own stand; on a
        // device that only held the item (a pause from the lock screen or
        // a media key) a stand from another device keeps its weight.
        let leavesAStand = isPlaying && (byThePerson || !playsUnheard)
        player?.pause()
        isPlaying = false
        pausedAt = Date()
        if leavesAStand { recordHaltStand() }
        // Pausing withdraws the claim actively, with the final stand for
        // the device that takes over, when there is one. The other device's
        // hint line dies in delivery seconds, the 90-s ageing stays the
        // fallback for the paths without a clean pause.
        if let item {
            PlaybackClaimSync.shared.release(
                itemId: item.id,
                position: PlaybackClaimRules.releasePosition(wasPlaying: leavesAStand && namesAPlace, currentTime: currentTime),
                duration: knownDuration, person: claimant, epoch: standEpoch)
        }
        updateNowPlayingInfo()
        updateWidgetSnapshot()
        statsStore.flush()
        Haptics.tap()
        // Only a pause that leaves a stand has one on its way; the run of
        // `syncProgress` that writes it clears the mark when it ends.
        if leavesAStand { pauseRecordPending = true }
        pauseRound = Task { await syncProgress(.pause) }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            Task { await playWithServerCheck() }
        }
    }

    /// - Parameter userInitiated: true for all deliberate user actions
    ///   (scrubber, chapter, skip, lock screen). Such jumps are written to the
    ///   server immediately and without confirmation. Also backwards.
    /// - Parameter settles: whether the jump chooses the place; only a move
    ///   around the place playback stands at (a smart rewind, a stream asked
    ///   anew) does not.
    /// - Parameter saysRefusal: whether a jump that cannot be built says so
    ///   though it writes nothing; a jump of the person always does.
    /// - Parameter kind: what kind of jump of the person it is; on the way to
    ///   another device's place it decides whether the jump wins.
    func seek(to time: Double, userInitiated: Bool = true, settles: Bool = true, saysRefusal: Bool = false,
              by kind: SyncRules.PersonsJump = .chosen) async {
        if isStopped {
            Logger.player.notice("PLAYER seek on a stopped model, nothing moves to=\(WholeNumber.logged(time))")
            return
        }
        let waitsForTheLoad = needsLoadAgain || loadingAgain != nil
        guard await readyForAJump(to: userInitiated ? time : nil) else { return }
        guard !tracks.isEmpty else { return }
        if userInitiated, adoptionOnTheWay?.isMissed == false, !SyncRules.winsOnTheWay(kind) {
            if waitsForTheLoad { jumpToKeep = nil }
            Logger.player.notice("SEEK gives way to another device's place to=\(WholeNumber.logged(time))")
            return
        }
        // A place chosen now is a later wish than the skips that still wait.
        if userInitiated, kind == .chosen { skipsThatWait = [] }
        seekCount += 1
        let jump = seekCount
        let clamped = landing(of: time)
        let targetIndex = trackIndex(for: clamped)
        let offsetWithinTrack = max(0, clamped - trackAbsoluteStart(targetIndex))
        jumpTarget = clamped
        jumpToKeep = userInitiated ? clamped : nil
        jumpSettles = settles || jumpSettles
        let moves = movesBack
        if userInitiated { personsJump = jump }
        defer {
            if personsJump == jump {
                personsJump = nil
                // Refused or left behind, so it decided nothing.
                if adoptionOnTheWay?.waitsForTheJump == true { placeWasMissed() }
            }
            if seekCount == jump {
                jumpTarget = nil
                jumpToKeep = nil
                jumpSettles = false
                let words = wordsDuringJump
                wordsDuringJump = []
                for word in words { word() }
            }
        }

        // A stream whose access was renewed since it was built is refused at
        // every new place: it is planned and built anew at the target.
        let renewed = targetIndex == currentTrackIndex && playingAccessChanged
        dropPlansOfChangedAccess()
        if renewed, let planner = streamPlanner, let url = resolveTrackURL(index: targetIndex) {
            await awaitPlanShowingTheWait(url, of: planner, for: "a jump")
            guard streamPlanner === planner, seekCount == jump, !isStopped else {
                Logger.player.notice("SEEK superseded while its stream was asked again: track=\(targetIndex)")
                return
            }
        }
        // A stream that could not be asked now moves in the item it has; the
        // wait that follows asks again (`watchTheWait`).
        let builds: Bool
        if renewed, case .stream = trackRequest(index: targetIndex) { builds = true } else { builds = false }
        // A queue that ran out has no item to move in: a place before the
        // end needs a new one. After a load failure the next play builds it.
        let hasItem = player?.currentItem != nil || loadFailureNoted
            || ProgressMark.reachedEnd(position: clamped, duration: duration)
        if targetIndex == currentTrackIndex, !builds, hasItem, let player {
            // Jump stays within the currently loaded track. An end told
            // before does not count: the track plays on from the new place.
            endedTrack = nil
            // A queue without an item has nothing to move, and nobody knows
            // whether it gives a jump back: the next play builds it there.
            if player.currentItem != nil {
                await player.seek(to: CMTime(seconds: offsetWithinTrack, preferredTimescale: 1000))
            }
            // A later jump into another file built its own queue meanwhile, or
            // another load took over: the place is theirs, and this one
            // writes nothing. A later move inside the same queue leaves this
            // jump its write.
            guard self.player === player || (seekCount == jump && jumpTarget != nil) else {
                Logger.player.notice("SEEK superseded, its queue was let go to=\(WholeNumber.logged(clamped))")
                return
            }
            // A queue let go gives its jumps back at once, and one of a
            // stopped title moves nothing. Only the way to another device's
            // place goes to its end: an older place that was being written
            // goes out once more behind it.
            guard !isStopped || (!userInitiated && adoptionOnTheWay?.isMissed == false && !reportsFinishedNow) else {
                Logger.player.notice("SEEK came back after the stop, nothing moves to=\(WholeNumber.logged(clamped))")
                return
            }
            // A move of the app gives way to a jump the person made after it.
            guard userInitiated || max(personsJump ?? 0, personsLanding) <= jump else {
                Logger.player.notice("SEEK gives way to a jump of the person to=\(WholeNumber.logged(clamped))")
                return
            }
            // The queue was built anew under the jump, at the place before it.
            if self.player !== player {
                guard currentTrackIndex == targetIndex else {
                    Logger.player.notice("SEEK dropped, the queue was built anew in another file to=\(WholeNumber.logged(clamped))")
                    return
                }
                moveQueue(to: offsetWithinTrack)
            }
        } else {
            // Jump across a track boundary. Rebuild the queue; a track whose
            // plan has not landed is asked first, and one whose end could
            // not be asked before is asked again.
            if let planner = streamPlanner, let url = resolveTrackURL(index: targetIndex) {
                planner.askAgainIfUnplanned(url)
                if awaitsPlan(url) {
                    await awaitPlanShowingTheWait(url, of: planner, for: "a jump")
                    // A title opened or a later jump while the plan was asked
                    // owns the player now, and a model stopped meanwhile stays stopped.
                    guard streamPlanner === planner, seekCount == jump, !isStopped else {
                        Logger.player.notice("SEEK superseded while its track's stream was asked: track=\(targetIndex)")
                        return
                    }
                }
            }
            // Asked before the queue is torn down: a target that cannot be
            // built leaves the place, the stand and what plays as they are.
            guard canBuild(trackAt: targetIndex) else {
                Logger.player.notice("SEEK refused, its track cannot be built now: track=\(targetIndex) stays at=\(WholeNumber.logged(self.currentTime))")
                if userInitiated { personsRefusal = jump }
                if userInitiated || saysRefusal { cannotPlay(refusedJumpSentence(at: targetIndex)) }
                return
            }
            buildQueue(startingAtTrackIndex: targetIndex, seekWithin: offsetWithinTrack)
        }

        guard moves == movesBack else {
            Logger.player.notice("SEEK dropped, playback went back to a file it had left out to=\(WholeNumber.logged(clamped))")
            return
        }
        unheardPlace = !userInitiated && playsUnheard ? clamped : nil
        currentTime = clamped
        startOverPlace = clamped
        missedPlace?.moved(to: clamped)
        if userInitiated, kind == .chosen { runningPlay?.chooses(clamped, atMs: ownStampMs(item?.id)) } else { runningPlay?.moves(to: clamped) }
        // Opened and not played yet, the play is the one it was left with.
        if userInitiated, runningPlay == nil, let id = item?.id {
            if kind == .chosen {
                RunningPlay.marked(id, at: clamped, atMs: ownStampMs(id), epoch: standEpoch)
            } else {
                RunningPlay.skipped(id, to: clamped, atMs: ownStampMs(id), epoch: standEpoch)
            }
        }
        // The place of a start over is chosen: no smart rewind pulls away from it.
        if startsOverUnheard { pausedAt = nil }
        // No late word of a file before a chosen place goes back over it.
        if settles { settledTracks.formUnion(0..<currentTrackIndex) }
        // The place stands from here; the write below can take its time.
        if seekCount == jump { jumpSettles = false; jumpTarget = nil; jumpToKeep = nil }
        // The next skip counts from the time, no longer from this target.
        if pendingSkipTarget == clamped { pendingSkipTarget = nil }
        updateCurrentChapter()
        updateNowPlayingInfo()
        // The widget runs on from the last snapshot: a jump writes a new one.
        // A model stopped on the way wrote its last one at the stop.
        if !isStopped { updateWidgetSnapshot() }
        if userInitiated {
            // The person chose a place in a title that starts over: that is
            // its stand, without a second heard. A mark on its way decides
            // first; refused, the next second tells it.
            if marksUnderWay == 0 { concludeStartOver() }
            // A DELIBERATE jump picks a new position. Smart Rewind must not
            // pull away from it when playback resumes after a long pause.
            pausedAt = nil
            placeKnownAt = Date()
            eventSinceLoad = true
            suppressConflictForNextSync = true
            personsLanding = max(personsLanding, jump)
            if personsJump == jump { personsJump = nil }
            if !isOfAnotherAccount {
                endsTheWayWithTheirWord()
            } else if adoptionOnTheWay?.waitsForTheJump == true {
                placeWasMissed()
            }
            // The other device learns the jump at once, not at the next
            // heartbeat.
            if isPlaying { refreshClaim(forced: true) }
            let asksFirst = asksTheServerFirst
            if asksFirst, !startSourceResolved {
                await holdJumpUntilAnswered()
            } else {
                // A jump in a paused title is the person's newest place. It
                // is kept on the device before the write is tried, or a start
                // without network takes the older stand of the pause. While
                // the jump waited for the player another person may have
                // signed in: the stock is theirs then. With estimated
                // durations the write below ends at once, and the place in
                // the part is what is kept until they are real.
                if asksFirst || durationsEstimated, !isPlaying, !personIsLeft() {
                    ownStandMs = ownStampMs(item?.id)
                    recordHaltStand()
                }
                await syncProgress(.seek)
            }
        }
    }

    /// Moves the queue inside its file without waiting for it.
    private func moveQueue(to seconds: Double) {
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 1000))
    }

    /// Whether the server keeps the place of the loaded title, so that it is
    /// asked before this device writes (`ServerPlace`).
    var asksTheServerFirst: Bool { serverPlace.isAsked }
    private var serverPlace: ServerPlace { item.map { provider.serverPlace(itemId: $0.id) } ?? .notKept }

    /// Whether a jump can be made: a title whose load built no queue is
    /// loaded again first. No press asks the server here about a start that
    /// is still open: it is asked before the jump, so its answer does not
    /// move the player off the place. `place` is the one the person chose:
    /// the title can be left while it loads, and it is kept from here on.
    func readyForAJump(to place: Double? = nil) async -> Bool {
        guard needsLoadAgain || loadingAgain != nil else { return true }
        if let place { jumpToKeep = landing(of: place) }
        await loadAgainIfUnbuilt()
        guard player != nil, !isStopped else {
            // Nothing to jump in: the load said its sentence, or the stop
            // took the place already.
            if place != nil { jumpToKeep = nil }
            return false
        }
        if !startSourceResolved, asksTheServerFirst {
            await WaitLimit.wait(for: Task { await reconcileWithServer() }, atMost: Self.reconcileWaitLimit)
        }
        return !isStopped
    }

    /// Whether a queue can start at the track now: a file, or a stream whose
    /// address and sign-in are known.
    private func canBuild(trackAt index: Int) -> Bool {
        switch trackRequest(index: index) {
        case .local, .stream: return true
        case .noAddress, .planNotAsked, .waitsForPlan, .refused, .waitsForSignIn: return false
        }
    }

    /// What a refused jump says: unlock the device when a sign-in cannot be
    /// read, else that the target could not be loaded.
    private func refusedJumpSentence(at index: Int) -> String {
        switch trackRequest(index: index) {
        case .refused, .waitsForSignIn, .waitsForPlan(unanswered: false, signInReadable: _): return holdSentence(at: index)
        default: return String(localized: "Could not load. Tap play to try again.")
        }
    }

    /// Why playback holds before a track that is not asked now: the server
    /// sends it where its sign-in may not go, or the sign-in cannot be read
    /// before the device was unlocked.
    private func holdSentence(at index: Int) -> String {
        if case .refused(let error) = trackRequest(index: index) { return ErrorSentence.of(error) }
        return unlockSentence
    }

    /// Counts from the target of a skip still on its way: the time is set
    /// only after the player's seek, and two fast taps on +30 both counted
    /// from the same place.
    ///
    /// After a long pause another device may have gone on meanwhile: its place
    /// is asked for first, as play does and no longer than that, and the skips
    /// made until then count from the place it leads to.
    func skip(by seconds: Double) {
        guard asksBeforeASkip || !skipsThatWait.isEmpty else { return skipNow(by: seconds) }
        skipsThatWait.append(seconds)
        guard skipsThatWait.count == 1, let id = item?.id else { return }
        let left = currentTime
        Task {
            await asksForTheNewestPlace()
            guard !isStopped, item?.id == id else { return }
            if currentTime != left { lockscreenSeriesMoved(from: left) }
            let waiting = skipsThatWait
            skipsThatWait = []
            for seconds in waiting { skipNow(by: seconds) }
        }
    }

    /// Whether the place here may no longer be the newest one. A title whose
    /// load built no queue is loaded again before the jump and asks there; a
    /// jump on its way has named the place.
    private var asksBeforeASkip: Bool {
        guard item != nil, player != nil, !isStopped, !isLiveStream, !needsLoadAgain, loadingAgain == nil,
              personsJump == nil, pendingSkipTarget == nil else { return false }
        return SyncRules.asksBeforeASkip(isPlaying: isPlaying, knownFor: Date().timeIntervalSince(placeKnownAt))
    }

    /// Asks where another device stands and goes there, at most as long as a
    /// start waits. A later answer meets the skip like any jump in a start
    /// nobody answered yet (`holdJumpUntilAnswered`).
    private func asksForTheNewestPlace() async {
        placeKnownAt = Date()
        if asksTheServerFirst { startSourceResolved = false }
        let (landings, wasUnknown) = (personsLanding, serverPlace == .unknown)
        let ask = Task {
            await takesTheNewerPlace()
            guard !isStopped else { return }
            await reconcileWithServer()
            if wasUnknown, serverPlace == .refused { await followsTheClaim(unlessLanded: false, since: landings) }
        }
        await WaitLimit.wait(for: ask, atMost: Self.reconcileWaitLimit)
    }

    /// The series from the lock screen began at a place that was not the
    /// newest one: the way back and the question count from the new place.
    private func lockscreenSeriesMoved(from left: Double) {
        if lockscreenSkipBaseline == left { lockscreenSkipBaseline = currentTime }
        guard let jump = suspiciousLockscreenJump, jump.beforeTime == left else { return }
        suspiciousLockscreenJump = SuspiciousLockscreenJump(beforeTime: currentTime, afterTime: skipsEnd(skipsThatWait))
    }

    /// Where the skips on their way and `more` behind them lead.
    private func skipsEnd(_ more: [Double]) -> Double {
        more.reduce(pendingSkipTarget ?? currentTime) {
            SkipTarget.next(from: $0, by: $1, duration: isLiveStream ? duration : knownDuration)
        }
    }

    private func skipNow(by seconds: Double) {
        let target = skipsEnd([seconds])
        pendingSkipTarget = target
        Task {
            await seek(to: target, by: .skip)
            if pendingSkipTarget == target { pendingSkipTarget = nil }
        }
    }

    /// The target of a skip on its way, which the next skip counts from.
    private(set) var pendingSkipTarget: Double?

    /// Like `skip(by:)`, but intended only for jumps via the lock screen/control
    /// center. There is (unlike buttons in the app) no palm detection there. A
    /// skip command from your pocket can trigger unnoticed several times in a
    /// row. Only from several fast jumps in a short time does the detection kick
    /// in. A single deliberate lock-screen jump still goes through immediately,
    /// without any confirmation. The jump itself is `skip(by:)`, so fast ones
    /// add up here too.
    func skipFromLockscreen(by seconds: Double) {
        let now = Date()
        recentLockscreenSkipTimestamps.removeAll { now.timeIntervalSince($0) > lockscreenSkipWindow }
        if recentLockscreenSkipTimestamps.isEmpty {
            lockscreenSkipBaseline = currentTime
        }
        recentLockscreenSkipTimestamps.append(now)

        if recentLockscreenSkipTimestamps.count > lockscreenSkipSuspicionCount {
            // Threshold exceeded: don't run this further jump automatically,
            // instead ask once whether the whole series was really intended.
            recentLockscreenSkipTimestamps.removeAll()
            if suspiciousLockscreenJump == nil, let baseline = lockscreenSkipBaseline {
                suspiciousLockscreenJump = SuspiciousLockscreenJump(beforeTime: baseline,
                                                                    afterTime: skipsEnd(skipsThatWait))
            }
            return
        }

        skip(by: seconds)
    }

    /// Plays the loaded title from a place the person chose. The jump begins
    /// first and the start waits for it, so the place left is not heard, also
    /// when the jump is refused. Comes back once the start has ended, not
    /// after the write of the jump, which a slow server holds up. A title
    /// that plays only jumps.
    func play(from place: Double, caller: String = #function) async {
        // Only a load that has to come first is waited for; a pause
        // meanwhile wins.
        let before = waitWindow
        let waitsForTheLoad = needsLoadAgain || loadingAgain != nil
        guard await readyForAJump(to: place), WaitWindow.stillStands(before, waitWindow) else {
            if waitsForTheLoad { jumpToKeep = nil }
            return
        }
        let (landings, refusals) = (personsLanding, personsRefusal)
        let jump = Task { await seek(to: place) }
        guard !isPlaying else { return }
        // Behind the jump in the line of the main actor: that one is on its
        // way by then, or has already landed or been refused. A start of an
        // earlier tap plays it already when the title plays by then.
        await Task {
            guard personsRefusal == refusals, !isPlaying, WaitWindow.stillStands(before, waitWindow) else { return }
            await playWithServerCheck(caller: caller, after: jump, landed: personsLanding != landings)
        }.value
    }

    func jumpToChapter(_ chapter: ABSChapter) {
        Task { await seek(to: chapter.start) }
    }

    /// Jumps to the previous chapter. After more than 3 seconds into the current
    /// chapter it first jumps to its start (as common in music/podcast apps);
    /// only a further press goes back one chapter.
    func previousChapter() {
        guard !chapters.isEmpty else { return }
        guard let idx = currentChapterIndex else { return }
        let currentStart = chapters[idx].start
        Haptics.tap()
        if currentTime - currentStart > 3 || idx == 0 {
            Task { await seek(to: currentStart) }
        } else {
            Task { await seek(to: chapters[idx - 1].start) }
        }
    }

    func nextChapter() {
        guard !chapters.isEmpty, let idx = currentChapterIndex else { return }
        if idx + 1 < chapters.count {
            Haptics.tap()
            Task { await seek(to: chapters[idx + 1].start) }
        }
    }

    /// What the title keys of the app do for what is loaded; their action and
    /// their VoiceOver names both read it.
    var titleStep: RemoteCommandRule.AppStep {
        RemoteCommandRule.appStep(for: RemoteCommandRule.kind(forItem: item?.id, markedForm: playingForm))
    }

    /// The one entry for the title keys and the cover swipe in the app. The
    /// rule decides per press: a song takes the same title way as the
    /// remote, everything else turns chapters.
    func stepTitle(forward: Bool) {
        switch titleStep {
        case .title:
            Haptics.tap()
            jumpToAdjacentTrack(forward: forward)
        case .chapter:
            if forward { nextChapter() } else { previousChapter() }
        }
    }

    /// The real track change behind the song title buttons. The back edge
    /// is `RemoteCommandRule.back`: within the first seconds "previous"
    /// means the song before (across items, as in the system's music app),
    /// afterwards the start of this one.
    /// Returns whether anything will happen. A press that can do nothing
    /// must not read as success to the system.
    @discardableResult
    func jumpToAdjacentTrack(forward: Bool) -> Bool {
        guard !tracks.isEmpty else { return false }
        let withinTrack = currentTime - trackAbsoluteStart(currentTrackIndex)
        if forward {
            if currentTrackIndex + 1 < tracks.count {
                Task { await seek(to: trackAbsoluteStart(currentTrackIndex + 1)) }
                return true
            }
            // Last (or only) track: the QUEUE is the next thing. A single-song
            // item has one track, so the guard above failed on the MAIN case
            // of music listening (a shuffled playlist of songs) and the
            // press returned silently.
            return onQueueSkipRequested?() ?? false
        }
        switch RemoteCommandRule.back(withinTrack: withinTrack, trackIndex: currentTrackIndex,
                                      hasSongBefore: hasSongBefore?() ?? false) {
        case .startOfTrack:
            Task { await seek(to: trackAbsoluteStart(currentTrackIndex)) }
        case .previousTrack:
            Task { await seek(to: trackAbsoluteStart(currentTrackIndex - 1)) }
        case .songBefore:
            if onSongBeforeRequested?() != true { Task { await seek(to: 0) } }
        case .startOfItem:
            Task { await seek(to: 0) }
        }
        return true
    }

    private var currentChapterIndex: Int? {
        guard let current = currentChapter else { return nil }
        return chapters.firstIndex(of: current)
    }

    func setPlaybackRate(_ rate: Float) {
        // Every way to the player goes through the rule's range; a kept
        // speed is also what is stored and travels, never the broken one.
        let kept = PlaybackRateRule.kept(rate)
        if kept != rate {
            Logger.player.notice("PLAYER rate kept asked=\(rate, privacy: .public) kept=\(kept, privacy: .public) by=set")
        }
        playbackRate = kept
        if isPlaying { player?.rate = kept }
        // The widget runs on at the rate of its last snapshot.
        updateWidgetSnapshot()
        // Remember per book.
        if let item {
            AppStorageKeys.set(kept, for: AppStorageKeys.playbackRate(item.id))
            // Choice family: "this title at 1.25×" is a content judgement.
            UserChoiceCloudSync.shared.noteScalar(
                key: AppStorageKeys.playbackRate(item.id), value: Double(kept))
        }
    }

    /// The habit of the loaded item: a song skips shorter than a book.
    var skipContent: PlaybackSkip.Content {
        PlaybackSkip.content(forItemId: item?.id ?? "", markedForm: playingForm)
    }

    /// The remembered width of the item's habit, applied on every load so a
    /// song after a book jumps ten seconds, and the book after it thirty.
    func applySkipInterval(forItemId id: String) {
        let seconds = PlaybackSkip.content(forItemId: id, markedForm: startedForm(of: id)) == .music
            ? AppStorageKeys.musicSkipIntervalValue
            : AppStorageKeys.skipIntervalValue
        skipInterval = seconds
        updateRemoteSkipIntervals(seconds)
    }

    func setSkipInterval(_ seconds: Double) {
        skipInterval = seconds
        if skipContent == .music {
            AppStorageKeys.musicSkipIntervalValue = seconds
        } else {
            AppStorageKeys.skipIntervalValue = seconds
        }
        updateRemoteSkipIntervals(seconds)
    }

    /// A width chosen in Settings: kept under the key of its content, and
    /// taken at once by the running title when it is of that content. A
    /// playing song keeps the music width of its own, and a book its own.
    static func chooseSkipInterval(_ seconds: Double, for content: PlaybackSkip.Content, running: PlayerViewModel?) {
        switch content {
        case .spokenWord: AppStorageKeys.skipIntervalValue = seconds
        case .music: AppStorageKeys.musicSkipIntervalValue = seconds
        }
        if let running, running.skipContent == content {
            running.setSkipInterval(seconds)   // also updates the lock-screen buttons
        }
    }

    /// The lock-screen buttons show the same width as the player.
    private func updateRemoteSkipIntervals(_ seconds: Double) {
        MPRemoteCommandCenter.shared().skipForwardCommand.preferredIntervals = [NSNumber(value: seconds)]
        MPRemoteCommandCenter.shared().skipBackwardCommand.preferredIntervals = [NSNumber(value: seconds)]
    }

    // MARK: - The clock

    /// The seconds of the title heard between two calls of the clock. It
    /// calls once per second of the title, and also when playback starts and
    /// when its time jumps: nothing was heard then, and nothing counts. A
    /// late call counts all since the one before. A leap the model did not
    /// make (a station's time) counts one second and never the leap.
    nonisolated static func heardSeconds(from: Double, to: Double) -> Double {
        let advance = to - from
        guard advance > 0 else { return 0 }
        return advance <= 5 ? advance : 1
    }

    /// Listened seconds one second of the title counts: at another speed it
    /// is 1/rate seconds of the clock. No rate counts as normal speed.
    nonisolated static func listenedSecondsPerTick(rate: Float) -> Double {
        rate > 0 ? 1 / Double(rate) : 1
    }

    /// The share of a second not yet counted: the statistics count whole
    /// seconds, a tick at another speed brings a share.
    private var listenedCarry: Double = 0

    /// The whole seconds to count now and the share left over.
    nonisolated static func listenedWhole(carry: Double, adding share: Double) -> (whole: Int, carry: Double) {
        let sum = carry + share
        let whole = sum.rounded(.down)
        // Whole after rounding down; a value without an integer counts none.
        return (Int(exactly: whole) ?? 0, sum - whole)
    }

    private func addTimeObserver() {
        guard let player else { return }
        let interval = CMTime(seconds: 1, preferredTimescale: 1)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.clockCalled(at: time)
        }
    }

    /// What the player's clock calls, outside the main actor. Its time is
    /// not handed on: a jump made before the tick runs is newer.
    @discardableResult
    nonisolated func clockCalled(at _: CMTime) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.answering { self.tick() }
        }
    }

    /// The model's work of each second.
    private func tick() {
        // Never derive book time from an item that is not ready to
        // play (e.g. a failed/corrupt track): its position reads 0 and
        // would yank currentTime back to the track start. That was
        // the phantom "conflict detected" right after session restore.
        guard let currentItem = self.player?.currentItem,
              currentItem.status == .readyToPlay else { return }
        // The time now, on the main actor: the one the clock was called
        // with is older than a jump made in between (`clockCalled`).
        let seconds = currentItem.currentTime().seconds
        let signpost = PerfSignpost.tick(playing: self.isPlaying)
        defer { signpost.end() }
        // The place the time of this tick has to pass to have been heard.
        let stood = self.currentTime
        var reached = stood
        if let idx = self.itemTrackIndex[ObjectIdentifier(currentItem)], idx != self.currentTrackIndex {
            if !self.settledTracks.contains(self.currentTrackIndex) {
                self.leftUnheard = (self.currentTrackIndex, self.currentTime)
            } else {
                noteSongLeft()
            }
            reached = self.trackAbsoluteStart(idx)
            self.currentTrackIndex = idx
            // Playback reached the next track: the one after the
            // window is asked now.
            self.planWindow(from: idx)
            self.watchThePlace()
            if self.durationsEstimated {
                Task { [weak self] in await self?.readRealDurationsAgain(by: "next part") }
            }
        }
        // Absolute book time = start of the current track + position
        // within this track.
        let newTime = self.trackAbsoluteStart(self.currentTrackIndex) + seconds
        // Local listening stats: what was heard since the tick before. The
        // item rides along so the same second can be seen per station/show
        // as well. One count, two views.
        if self.isPlaying {
            let heard = Self.heardSeconds(from: stood, to: newTime)
            let counted = Self.listenedWhole(carry: self.listenedCarry,
                                             adding: heard * Self.listenedSecondsPerTick(rate: self.playbackRate))
            self.listenedCarry = counted.carry
            if counted.whole > 0 {
                self.statsStore.addSeconds(counted.whole, itemId: self.item?.id)
            }
        }
        if self.isPlaying, newTime > reached {
            self.settledTracks.insert(self.currentTrackIndex)
            self.lostSongs.remove(self.currentTrackIndex)
        }
        if newTime != self.currentTime { self.currentTime = newTime }
        // Single-track items (podcasts) often ship a wrong/rounded/missing
        // feed duration, so playback ran past the shown time. Trust the
        // real asset duration when known, and never let the total fall
        // below the current position (no overshoot / negative remaining).
        // Multi-track audiobooks keep their reliable summed duration.
        if self.tracks.count == 1 {
            let assetSeconds = currentItem.duration.seconds
            let length = TitleLength(shown: self.duration, onlyGrew: self.lengthOnlyGrew)
                .heard(to: newTime, file: assetSeconds)
            if abs(length.shown - self.duration) <= 0.5 {
                // Too little to show anew, and the file named its length.
                if self.lengthOnlyGrew, !length.onlyGrew { self.lengthOnlyGrew = false }
            } else {
                self.duration = length.shown
                self.lengthOnlyGrew = length.onlyGrew
                // Persist the real duration into the episode model.
                // Feeds without/with wrong itunes:duration otherwise
                // never get a working played/remaining state in lists.
                if let id = self.item?.id, ItemNamespace.isRSS(id),
                   assetSeconds.isFinite, assetSeconds > 0 {
                    PodcastSubscriptions.shared.updateEpisodeDuration(guid: id, duration: assetSeconds)
                }
            }
        }
        // The first progress lets an order of Up Next go.
        self.noteProgress()
        self.startOverSounds(to: newTime)
        self.missedPlaceSounds(to: newTime)
        // Crash safety: keep the position locally. Throttled to every
        // 5s (UserDefaults writes aren't free). The loss window on crash
        // is thus at most ~5s instead of 30s.
        let now = Date().timeIntervalSince1970
        // The widget runs on from the snapshot's steps for an hour;
        // a playback that long without a change of state renews them.
        if self.isPlaying, WidgetSnapshot.needsRenewal(savedAt: self.widgetPlayingSavedAt, now: now,
                                                        minutesAhead: Self.widgetMinutesAhead) {
            self.updateWidgetSnapshot()
        }
        // The clock also calls when the player starts or its time jumps: before
        // anything was heard the place would only take the moment of now.
        if self.isPlaying, !self.playsUnheard, now - self.lastLocalSaveAt >= self.localSaveSeconds, let id = self.item?.id {
            self.lastLocalSaveAt = now
            self.saveLocalStand(id)
            // The widget runs on by itself from the snapshot of the
            // last state change; the tick does not reload it.
        }
        // The heartbeat of the claim, decided by its own rule.
        if self.isPlaying { self.refreshClaim(forced: false) }
        self.updateCurrentChapter()
        // The system runs the shown time on; the tick writes only a
        // change or a drift.
        self.refreshNowPlayingIfDue()
        // Download-on-play: save a feed-only episode of an ABS show to
        // the server after ~30 s (no-op if nothing is registered).
        self.serverSave.playbackTick(itemId: self.item?.id, currentTime: self.currentTime)
        // Check the buffering status here too. Uses the same clean
        // MainActor context, no separate KVO observer needed.
        // Published only when it changes: every set wakes each
        // observer of the model, the same value too.
        if let currentItem = self.player?.currentItem {
            let buffering = self.isPlaying
                && currentItem.isPlaybackBufferEmpty
                && !currentItem.isPlaybackLikelyToKeepUp
            if buffering != self.isBuffering { self.isBuffering = buffering }
        }
    }

    // MARK: - Estimated durations

    private func watchResolvedDurations(of item: LibraryItemDetail, trackCount: Int) {
        resolvedWatch?.cancel()
        durationsEstimated = provider.estimatesDurations(itemId: item.id, beforeTrack: trackCount)
        guard durationsEstimated else { return }
        let id = item.id
        resolvedWatch = Task { [weak self] in
            for await note in NotificationCenter.default.notifications(named: .gutenbergDurationsResolved) {
                guard (note.userInfo?["id"] as? String) == id else { continue }
                await self?.adoptResolvedDurations(itemId: id)
                return
            }
        }
    }

    /// The five-second write of the clock: its own function, so a skip
    /// (estimated durations) returns from here and never ends the clock.
    func saveLocalStand(_ id: String) {
        guard !startsOverUnheard else { return }
        // The stock decides what a local state IS for this class:
        // a live stream has no end to be at, so it gets no growing
        // number that a later surface would read as progress.
        // The tile counts and the sections read the play STATE,
        // not the position: when this tick moves an episode from
        // unplayed to in progress or across the played line, the
        // podcast surfaces must recompute now, not at the next
        // restart.
        // The PHASE, not the state: an in-progress state carries
        // the position and differs on every tick, which had the
        // whole podcast tab recompute every five seconds.
        // On the way to another device's place the one here has lost already.
        guard adoptionOnTheWay == nil, !givesWayToAMissedPlace, !finishedMarkTravels else { return }
        // No stand from estimated durations (`StandWrite`).
        guard !durationsEstimated, StandWrite.allowed(itemId: id, provider: provider) else {
            self.keepEstimatedPlace(id)
            return
        }
        let phaseBefore = storedPhase(id)
        let stampMs = self.ownStampMs(id)
        ListeningStore.record(id, position: self.currentTime,
                              duration: self.knownDuration, atMs: stampMs, person: self.listenerNumber, epoch: self.standEpoch)
        self.ownStandMs = stampMs
        let phaseAfter = storedPhase(id)
        self.noteListeningHistory(id: id, phaseBefore: phaseBefore, phaseAfter: phaseAfter)
        if ItemNamespace.isPodcastEpisode(id), phaseAfter != phaseBefore {
            PodcastProgressStore.shared.reload()
            // A change of phase is one of the pot's occasions.
            self.sendStateToPot(deliberate: true)
        }
        noteEpisodeHeard()
    }

    /// What the stand kept on this device says of the title.
    private func storedPhase(_ id: String) -> ProgressMark.PlayState.Phase {
        ProgressMark.state(stored: ListeningStore.backup(id), currentDuration: knownDuration, tail: PlayedTail.seconds(forItemId: id)).phase
    }

    /// An episode whose kept stand says played enters the history of the
    /// podcasts, whatever its show; once, and the log asks the threshold.
    private func noteEpisodeHeard() {
        // Past the end the feed names, while no file names another, the end
        // is not known: the feed's length says nothing about it.
        guard let detail = item, ItemNamespace.isPodcastEpisode(detail.id),
              knownDuration > 0 || duration <= 0 else { return }
        PodcastListenLog.shared.noteIfPlayed(
            guid: detail.id, duration: detail.media.duration ?? 0,
            episodeTitle: detail.media.metadata?.title ?? "",
            showTitle: detail.media.metadata?.authorName ?? "",
            feedURL: PodcastSubscriptions.shared.feedURL(forEpisodeId: detail.id) ?? "")
    }

    /// Where the part and the place in it are kept while the durations
    /// are estimated; a witness hands in its own.
    let estimatedPlaces: EstimatedPlace
    /// Whose cached detail takes the server's progress; a witness hands in
    /// its own.
    let downloads: DownloadManager
    private var readingAgain = false

    /// The part and the time in it, on this device only.
    private func keepEstimatedPlace(_ id: String) {
        keepEstimatedPlace(id, track: currentTrackIndex, at: currentTime)
    }

    private func keepEstimatedPlace(_ id: String, track: Int, at place: Double) {
        guard tracks.indices.contains(track) else { return }
        let offset = place - (tracks[track].startOffset ?? 0)
        estimatedPlaces.note(id, track: track, offset: offset, atMs: Date().timeIntervalSince1970 * 1000)
    }

    /// Reads the real durations again while they are estimated: at a start,
    /// when the network comes back, on the return to the front, at the next
    /// part. One read at a time; the works join a read that runs.
    func readRealDurationsAgain(by reason: String) async {
        guard durationsEstimated, let id = item?.id, !readingAgain else { return }
        readingAgain = true
        defer { readingAgain = false }
        Logger.player.notice("PLAY reads the real durations again by=\(reason, privacy: .public)")
        _ = await realDurationsForAMark(id)
    }

    /// A mark is a person's act: with estimated durations it reads the real
    /// ones first and takes them in, then writes. False when they could not
    /// be read.
    func realDurationsForAMark(_ itemId: String) async -> Bool {
        guard durationsEstimated || !StandWrite.allowed(itemId: itemId, provider: provider) else { return true }
        guard await provider.resolveDurations(itemId: itemId) else {
            Logger.player.notice("MARK waits: the real durations could not be read")
            return false
        }
        return await adoptResolvedDurations(itemId: itemId)
    }

    /// The real durations of a title that started with estimated ones: the
    /// tracks take them in place, playback goes on, stands are written again.
    /// False when the title could not be read or came back with other parts:
    /// its shown length is still the estimated one then.
    @discardableResult
    func adoptResolvedDurations(itemId: String) async -> Bool {
        // A stopped player takes nothing over: its stand would travel from a
        // time nobody hears, and the kept place is the next start's.
        guard !isStopped, item?.id == itemId else { return true }
        let detail: LibraryItemDetail
        do {
            detail = try await provider.fetchItemDetail(itemId: itemId)
        } catch {
            Logger.player.notice("PLAY durations read, the title with them was not: \(FailureReason.of(error), privacy: .public)")
            return false
        }
        // Asked again after the wait: a stop or another title may have come.
        guard !isStopped, item?.id == itemId else { return true }
        let resolved = ChapterModel.ordered(detail.media.tracks ?? [])
        guard resolved.count == tracks.count else {
            Logger.player.notice("PLAY durations read, not taken: parts=\(resolved.count) playing=\(self.tracks.count)")
            return false
        }
        // The time in the part is real; its start is not. Taken before the
        // parts change, put on the real start after: the shown time and any
        // stand written from it stand in the real coordinates at once, also
        // while the player stands and no tick recounts it.
        let inPart = !awaitsPlace && tracks.indices.contains(currentTrackIndex)
            ? max(0, currentTime - (tracks[currentTrackIndex].startOffset ?? 0)) : nil
        tracks = resolved
        duration = ChapterModel.duration(of: detail.media, ordered: resolved)
        lengthOnlyGrew = false
        // The time in the part now is fresher than the kept place, which a
        // tick writes every five seconds; the place counts when no part stands.
        if let inPart {
            currentTime = (resolved[currentTrackIndex].startOffset ?? 0) + inPart
        } else if let place = estimatedPlaces.place(itemId) {
            currentTime = EstimatedPlace.position(of: place, tracks: resolved)
        }
        // The chapters come with the real bounds.
        let resolvedChapters = ChapterModel.resolved(detail: detail)
        chapters = resolvedChapters.chapters
        chaptersAreFallback = resolvedChapters.isFallback
        durationsEstimated = provider.estimatesDurations(itemId: itemId, beforeTrack: resolved.count)
        Logger.player.notice("PLAY durations read behind, taken in place track=\(self.currentTrackIndex)")
        // The kept place becomes a stand that travels, and goes.
        if !durationsEstimated, estimatedPlaces.place(itemId) != nil {
            recordHaltStand()
            estimatedPlaces.drop(itemId)
            // The timer of a silent player sends nothing.
            sendStateToPot(deliberate: true)
        }
        return true
    }

    // MARK: - Failed tracks

    /// One global observer (object nil: queue items change on every rebuild):
    /// a track that CANNOT play any further would otherwise be silent.
    /// Player stalls, no error surfaces anywhere.
    private func observeTrackFailures() {
        guard trackObservers.isEmpty else { return }
        let failures = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, let item else { return }
                self.handleTrackFailure(item)
            }
        }
        trackObservers = [failures, trackEnds()]
    }

    /// Every track of the queue that plays to its end is noted: only that
    /// says why a queue is empty. An empty queue alone is no end, the queue
    /// drops a failed item too.
    private func trackEnds() -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, let item, let index = self.itemTrackIndex[ObjectIdentifier(item)] else { return }
                self.endedTrack = index
                // The failure of the track behind was told before this end.
                // Only when no last item is watched (`observeBookEnd`): else
                // that watch holds here, and a hold already gone on from
                // would read as the end of the book.
                if self.trackAdvanceObserver == nil, let held = self.heldAhead, self.player?.items().isEmpty == true,
                   self.queueHasEnded(before: held.index) {
                    self.stopAtHeldFailure(held)
                }
            }
        }
    }

    /// Whether the queue cut before the track at `index` has played all it
    /// held: its last item waits at its end, or no item is left and the last
    /// track built before `index` played to its end. A queue left empty by
    /// failed items has not ended; its place stays where it stood. Nor has
    /// one where nothing was built before `index`: playback went back to its
    /// first track (`goBack`), and what ends then lay behind it.
    private func queueHasEnded(before index: Int) -> Bool {
        let before = itemTrackIndex.values.filter { $0 < index }.max()
        let last = player?.items().last
        return FailedLoad.endHasPassed(position: last?.currentTime().seconds, duration: last?.duration.seconds,
                                       lastTrackEnded: before != nil && before == endedTrack)
    }

    /// One automatic recovery per track: a broken LOCAL file is removed (the
    /// rebuilt queue streams the track and the self-heal download replaces
    /// the file); a stream failure gets one rebuild. A second failure stops
    /// playback with a visible hint instead of silent stalling.
    private func handleTrackFailure(_ playerItem: AVPlayerItem) {
        guard let index = itemTrackIndex[ObjectIdentifier(playerItem)] else { return }
        if gutenbergMirrorStep(index: index, cause: .server, then: { [weak self] in self?.handleTrackFailure(playerItem) }) { return }
        if renewedAccessStep(index: index, item: ObjectIdentifier(playerItem),
                             then: { [weak self] in self?.handleTrackFailure(playerItem) }) { return }
        // Only drop the file when streaming can take over; offline the
        // retry re-reads the same file (it may fail transiently) and keeps
        // the file's way to the server for a later failure with network.
        let attempt = trackAttempts.failedWhilePlaying(index, online: isOnline())
        if attempt.spent {
            if goesPastTheSong(at: index, cause: .unknown) { return }
            pause(byThePerson: false)
            // The hold every load failure leaves: nothing from the failed
            // track on waits in the queue, and the next play builds anew at
            // the held position instead of resuming the item that failed.
            loadFailureNoted = true
            cutQueue(from: index)
            showSourceHint(isOnline() ? (stopsAfterLostSongs(at: index) ? .loadFailed(.lostSongs) : .trackFailed) : .loadFailed(.network))
            forgetCatalogAnswer()
            return
        }
        if attempt.dropFile { dropLocalFile(at: index) }
        let idx = trackIndex(for: currentTime)
        rebuildAfterLoadFailure(from: idx, seekWithin: max(0, currentTime - trackAbsoluteStart(idx)),
                                reason: "track failed") { [weak self] rebuilt in
            guard let self, !rebuilt else { return }
            self.stopAfterFailedRebuild()
        }
    }

    /// A stored track with fewer bytes than its source states for the file is
    /// no finished track (`TrackFileSize`), also one stored before this rule:
    /// it goes like a failed local file, before it ever plays. With network
    /// the file goes, the track plays from the server, and the self-heal of
    /// the load fetches it again. Without network the file stays and is not
    /// played: the track is held like a local file that cannot load
    /// (`.downloadUnreadableOffline`), and the next load with network drops
    /// it. A size that cannot be read is no verdict: the file plays.
    private func dropShortLocalFiles(tracks: [ABSAudioTrack]) {
        let original = provider.capabilities.contains(.downloadsTheOriginalFile)
        let online = isOnline()
        for (index, file) in localTrackFiles.sorted(by: { $0.key < $1.key }) where tracks.indices.contains(index) {
            let stated = TrackFileSize.stated(tracks[index].metadata?.size, downloadsTheOriginalFile: original)
            let bytes = TrackFileSize.bytes(at: file)
            switch TrackFileSize.verdict(bytes: bytes, stated: stated) {
            case .short where online:
                Logger.player.error("LOCAL short track=\(index) bytes=\(bytes ?? 0) stated=\(stated ?? 0), plays from the server")
                dropLocalFile(at: index, fetchAgain: false)
            case .short:
                Logger.player.error("LOCAL short track=\(index) bytes=\(bytes ?? 0) stated=\(stated ?? 0), offline: kept, not played")
                localTrackFiles[index] = nil
                shortLocalTracks.insert(index)
            case .unread:
                Logger.player.error("LOCAL size unread track=\(index) stated=\(stated ?? 0), kept")
            case .whole, .larger, .unstated:
                break
            }
        }
    }

    /// A local file that failed is dropped and fetched again in the
    /// background; until it is back, the track plays from the server. The
    /// one place for every failure path, mid-play, at load and a short file;
    /// `fetchAgain` false where the load's self-heal fetches it anyway.
    private func dropLocalFile(at index: Int, fetchAgain: Bool = true) {
        guard let local = localTrackFiles[index] else { return }
        do {
            try FileManager.default.removeItem(at: local)
        } catch {
            // The download skips a track that is there, so a file left here
            // is not fetched again; the line says so.
            Logger.player.error("LOCAL failed track not removed index=\(index) reason=\(FailureReason.of(error), privacy: .public)")
        }
        localTrackFiles[index] = nil
        if fetchAgain, let item, DownloadManager.shared.isDownloaded(itemId: item.id) {
            let provider = self.provider
            Task { await DownloadManager.shared.fetchMissing(item: item, provider: provider) }
        }
    }

    /// Playback of a catalogue item failed visibly: its kept answer may
    /// describe a release that is gone, so the next start asks the network
    /// again and learns it.
    private func forgetCatalogAnswer() {
        guard let item, let identifier = FreeCatalog.archiveIdentifier(of: item.id) else { return }
        Task { await ArchiveOrgClient.forgetMetadata(identifier: identifier) }
    }

    /// An item whose asset never loads (`status == .failed`). The load failure
    /// path that FailedToPlayToEndTime doesn't cover (playback never started).
    /// Logs the error persistently; when the failed item is the one playing,
    /// playback stops with a hint instead of a silent stall, for every kind
    /// of item, and the next play builds the queue anew. A file the queue ran
    /// past already is the one playing again first (`goBack`).
    private func handleItemLoadFailure(trackIndex index: Int, item failedItem: ObjectIdentifier,
                                       errorDescription: String?, cause errorCause: NoticeCause) {
        // A title that was left takes no word any more.
        guard !isStopped else { return }
        // The track belongs to the question: the address of an item that is
        // gone can name a new one.
        let inCurrentQueue = itemTrackIndex[failedItem] == index
        let passed = passedUnheard(index, inCurrentQueue: inCurrentQueue)
        if passed, jumpSettles {
            wordsDuringJump.append { [weak self] in
                self?.handleItemLoadFailure(trackIndex: index, item: failedItem, errorDescription: errorDescription, cause: errorCause)
            }
            return
        }
        if passed { goBack(to: index, cause: errorCause) }
        if gutenbergMirrorStep(index: index, cause: errorCause, then: { [weak self] in
            self?.handleItemLoadFailure(trackIndex: index, item: failedItem, errorDescription: errorDescription, cause: errorCause)
        }) {
            // Nothing sounds while www is asked: the player shows the wait.
            if passed, isPlaying { waitsOnTheStream = true }
            return
        }
        if renewedAccessStep(index: index, item: failedItem, then: { [weak self] in
            self?.handleItemLoadFailure(trackIndex: index, item: failedItem, errorDescription: errorDescription, cause: errorCause)
        }) { return }
        let isRadio = item.map { ItemNamespace.isRadio($0.id) } == true
        let cause = isOnline() ? errorCause : .network
        Logger.player.notice("play failed: item \(index) status .failed for \(LogId.of(self.item?.id ?? "?"), privacy: .public) — \(errorDescription ?? "no error", privacy: .public)")
        let fallback = inCurrentQueue && index >= currentTrackIndex && !isRadio
            ? FailedLoad.localFallback(fromLocalFile: localTrackFiles[index] != nil || shortLocalTracks.contains(index),
                                       retried: trackAttempts.hadItsWayToTheServer(index), online: isOnline())
            : .none
        if fallback == .stream {
            trackAttempts.sentToServerOnLoad(index)
            dropLocalFile(at: index)
            Logger.player.notice("LOADFAIL local file dropped track=\(index), plays on from the server")
        }
        if FailedLoad.holdsAhead(failedIndex: index, currentIndex: currentTrackIndex,
                                 inCurrentQueue: inCurrentQueue, heldAt: heldAhead?.index) {
            holdAhead(at: index, then: fallback, cause: cause)
            return
        }
        guard FailedLoad.stopsPlayback(failedIndex: index, currentIndex: currentTrackIndex,
                                       inCurrentQueue: inCurrentQueue) else {
            if inCurrentQueue { songWasPassed(index) }
            return
        }
        if fallback == .stream {
            rebuildAtHeldPosition(reason: "local file")
            showSourceHint(.downloadUnreadable)
            return
        }
        if goesPastTheSong(at: index, cause: cause) { return }
        loadFailureNoted = true
        waitsOnTheStream = false
        notePlayback("stopped", from: isRadio ? "radio item failed" : "item failed to load")
        player?.pause()
        // The state a failure seen ahead of the track leaves: otherwise the
        // files behind it wait in the queue. A station has none behind.
        if !isRadio { cutQueue(from: index) }
        endPlaying()
        showSourceHint(isRadio ? .streamFailed : Self.loadHint(fallback, cause: stopCause(cause, at: index)))
        if isRadio, let station = item?.id { sayWhenSignInIsMissing(station) }
        forgetCatalogAnswer()
    }

    /// A station that did not load may ask for a sign-in this device does not
    /// have: its server is asked, and the notice says where to enter it.
    private func sayWhenSignInIsMissing(_ station: String) {
        Task { [weak self, provider] in
            guard await provider.asksForSignIn(itemId: station), let self, self.item?.id == station, self.loadFailureNoted else { return }
            self.showSourceHint(.cannotPlay(String(localized: "This station asks for a sign-in. Enter it in the settings under Radio.")))
        }
    }

    private func passedUnheard(_ index: Int, inCurrentQueue: Bool) -> Bool {
        FailedLoad.passedUnheard(failedIndex: index, currentIndex: currentTrackIndex, inCurrentQueue: inCurrentQueue,
                                 heard: settledTracks.contains(index), isMusic: isMusicItem)
    }

    /// Playback goes back to a file the queue ran past unheard: to its start,
    /// or to the place it was to begin at. From here its failure is that of
    /// the playing file, and nothing behind it sounds or joins the queue. A
    /// book that ended behind it is not finished, and says why it stands
    /// there. The stand written behind it was never the person's: the lower
    /// one replaces it without the question of a conflict.
    private func goBack(to index: Int, cause: NoticeCause) {
        let place = leftUnheard.flatMap { $0.index == index ? $0.time : nil } ?? trackAbsoluteStart(index)
        let ended = ProgressMark.reachedEnd(position: currentTime, duration: duration)
        Logger.player.notice("LOADFAIL track=\(index) failed unheard and was passed, playback goes back to it from track=\(self.currentTrackIndex)")
        movesBack += 1
        seekCount += 1
        jumpTarget = nil
        jumpToKeep = nil
        heldAhead = HeldPoint(index: index, then: .none, cause: cause)
        cutQueue(from: index)
        observeBookEnd(lastItem: nil)
        currentTrackIndex = index
        // The clock may have kept a stand behind it: the place here replaces
        // that one, heard or not.
        unheardPlace = nil
        currentTime = place
        updateCurrentChapter()
        if ended {
            isFinished = false
            showSourceHint(.loadFailed(isOnline() ? cause : .network))
        }
        suppressConflictForNextSync = true
        if !isPlaying { recordPausedStandAnew() }
        // Both show the place in the file behind.
        updateNowPlayingInfo()
        updateWidgetSnapshot()
    }

    /// The stand a pause or the end wrote is replaced by the place now, and
    /// goes out. Its moment is now: a write of the pause still on its way
    /// carries a later one than the pause. A newer stand of another device
    /// stays, and nothing goes out.
    private func recordPausedStandAnew() {
        let storedMs = item.flatMap { ListeningStore.positions()[$0.id]?[1] }
        guard AccountSwitchHold.haltWrites(storedMs: storedMs, haltMs: ownStandMs ?? 0) else {
            suppressConflictForNextSync = false
            return
        }
        ownStandMs = ownStampMs(item?.id)
        recordHaltStand()
        pauseRecordPending = true
        Task { await syncProgress(.wentBack) }
    }

    /// The hint of a stopped load failure: a download that cannot be read
    /// says so; every other failure carries its cause for the symbol.
    private static func loadHint(_ fallback: FailedLoad.LocalFallback, cause: NoticeCause) -> SourceHint {
        fallback == .unavailable ? .downloadUnreadableOffline : .loadFailed(cause)
    }

    /// A later track failed to load while an earlier one plays: the queue is
    /// cut before it, so nothing behind it plays. When the queue's last item
    /// ends, playback stops at the failed track's start like a failure of the
    /// playing item (mark, hint, the next play builds anew from there), or
    /// goes on from there when its local file was dropped for the server.
    private func holdAhead(at index: Int, then: FailedLoad.LocalFallback, cause: NoticeCause) {
        heldAhead = HeldPoint(index: index, then: then, cause: cause)
        guard let player else { return }
        cutQueue(from: index)
        // What is left ends at the held point, not at the end of the book.
        // The last item left is the one before the failed track, or, when a
        // track between had no address, the one before that.
        let last = player.items().last
        observeBookEnd(lastItem: last)
        Logger.player.notice("LOADFAIL ahead track=\(index) queue ends before it, last=\(last.flatMap { self.itemTrackIndex[ObjectIdentifier($0)] } ?? -1)")
        // A late failure finds the queue waiting at the end of the track
        // before, its end signal already gone: no end will come, hold now.
        if queueHasEnded(before: index), let held = heldAhead {
            Logger.player.notice("LOADFAIL ahead track=\(index) the track before has ended, holds now")
            stopAtHeldFailure(held)
        }
    }

    /// Takes the failed track and every track behind it out of the queue.
    /// Every way a failure of a book's track stops playback comes here, so
    /// nothing behind the failed track is left to play, whether the failure
    /// was seen ahead of it, once it was the playing item, or in the middle
    /// of it after its one retry.
    private func cutQueue(from index: Int) {
        guard let player else { return }
        let cut = player.items().filter { (itemTrackIndex[ObjectIdentifier($0)] ?? -1) >= index }
        // Let go as in a title that is left, then taken out with the last one
        // first, so none of them becomes the current one. What the sound
        // filter asked for one of them stands until the title is left.
        for item in cut { letGo(item) }
        for item in cut.reversed() { player.remove(item) }
    }

    private func stopAtHeldFailure(_ held: HeldPoint) {
        guard heldAhead?.index == held.index else { return }
        let index = held.index
        if held.signIn {
            stopWaitingForPlan(at: index)
            return
        }
        // Asked again now: the network may have gone while the track before
        // played, and then nothing can take over.
        let then = FailedLoad.atFiring(held.then, online: isOnline())
        if then == .stream {
            currentTime = trackAbsoluteStart(index)
            rebuildAfterLoadFailure(from: index, seekWithin: 0, reason: "held, plays on from the server") { [weak self] rebuilt in
                guard let self else { return }
                if rebuilt {
                    self.showSourceHint(.downloadUnreadable)
                } else {
                    self.stopAtHeld(index: index, then: then, cause: held.cause)
                }
            }
            return
        }
        stopAtHeld(index: index, then: then, cause: held.cause)
    }

    /// Playback stops at a held track: the mark, the hint, the next play
    /// builds anew from there.
    private func stopAtHeld(index: Int, then: FailedLoad.LocalFallback, cause: NoticeCause) {
        if goesPastTheSong(at: index, cause: cause) { return }
        loadFailureNoted = true
        currentTrackIndex = index
        currentTime = trackAbsoluteStart(index)
        notePlayback("stopped", from: "later item failed to load")
        player?.pause()
        endPlaying()
        showSourceHint(Self.loadHint(then, cause: stopCause(isOnline() ? cause : .network, at: index)))
        forgetCatalogAnswer()
    }

    #if DEBUG
    /// For witnesses: the tracks the queue holds, in order.
    func _testQueuedTracks() -> [Int] {
        (player?.items() ?? []).compactMap { itemTrackIndex[ObjectIdentifier($0)] }
    }
    /// For witnesses: a load failure of a later track, held.
    func _testHoldAhead(at index: Int, then: FailedLoad.LocalFallback) {
        holdAhead(at: index, then: then, cause: .server)
    }
    /// For witnesses: the item built for the track at `index` failed to load.
    func _testLoadFails(at index: Int) {
        guard let failed = itemTrackIndex.first(where: { $0.value == index })?.key else { return }
        handleItemLoadFailure(trackIndex: index, item: failed, errorDescription: nil, cause: .server)
    }
    /// For witnesses: the last track that played to its end.
    var _testEndedTrack: Int? { endedTrack }
    /// For witnesses: the renewed access queues the tracks from `index` on.
    func _testQueueAgain(from index: Int) { queueAgain(from: index) }
    /// For witnesses: the queue ran out before the held track.
    func _testStopAtHeld() {
        if let held = heldAhead { stopAtHeldFailure(held) }
    }
    /// For witnesses: an item of the queue says that it failed.
    func _testLoadFailed(_ item: AVPlayerItem) {
        guard let index = itemTrackIndex[ObjectIdentifier(item)] else { return }
        handleItemLoadFailure(trackIndex: index, item: ObjectIdentifier(item), errorDescription: nil, cause: .server)
    }
    /// For witnesses: a jump waits for the player or for its stream.
    var _testJumps: Bool { jumpTarget != nil }
    /// Witness only: the title was paused so many minutes ago.
    func _testPaused(minutesAgo: Double) {
        placeKnownAt = Date().addingTimeInterval(-minutesAgo * 60)
        pausedAt = placeKnownAt
    }
    /// Witness only: a jump to that place is on its way; nil ends it.
    func _testJumpOnItsWay(to place: Double?) { jumpTarget = place }
    /// For witnesses: the playing item failed mid-play for the first time.
    func _testFailPlaying() {
        if let current = player?.currentItem { handleTrackFailure(current) }
    }
    /// For witnesses: playback reached the track at `index`.
    func _testPlanWindow(from index: Int) { planWindow(from: index) }
    /// For witnesses: the ask of the track at `index` stands in the line,
    /// waiting for its turn.
    func _testWaitsForTurn(track index: Int) -> Bool {
        resolveTrackURL(index: index).map { streamPlanner?._testWaitsForTurn($0) ?? false } ?? false
    }
    /// For witnesses: every plan asked ahead has landed and joined, or ended.
    func _testPlansSettled() async { await streamPlanner?._testSettled() }
    #endif

    /// The song at `index` cannot be reached: playback goes on with the one
    /// behind it, in this title or in the next one, and a short notice says
    /// so. Every way a failure of a song stops playback asks here first.
    /// False where it stops (`FailedLoad.goesPastASong`), and for every title
    /// that is no music: a part of a book is never left out.
    private func goesPastTheSong(at index: Int, cause: NoticeCause) -> Bool {
        guard isMusicItem, isPlaying, !isStopped, personsJump == nil, let id = item?.id else { return false }
        lostSongs.insert(index)
        guard FailedLoad.goesPastASong(at: index, lost: lostSongs, online: isOnline(), cause: cause) else {
            Logger.player.notice("LOADFAIL song=\(index) is not left out, playback stops lost=\(self.lostSongs.count) online=\(self.isOnline())")
            return false
        }
        let next = index + 1
        guard tracks.indices.contains(next) else {
            guard onSongUnreachable?(id) == true else { return false }
            player?.pause()
            saysTheSongIsLeftOut(index)
            return true
        }
        cutQueue(from: index)
        unheardPlace = playsUnheard ? trackAbsoluteStart(next) : nil
        currentTime = trackAbsoluteStart(next)
        saysTheSongIsLeftOut(index)
        rebuildAfterLoadFailure(from: next, seekWithin: 0, reason: "song left out") { [weak self] rebuilt in
            guard let self else { return }
            guard rebuilt else {
                self.stopAfterFailedRebuild()
                return
            }
            self.updateCurrentChapter()
            self.updateNowPlayingInfo()
            self.updateWidgetSnapshot()
        }
        return true
    }

    /// Whether playback stops because too many songs in a row could not be
    /// reached, in this title or, each a title of its own, in the list
    /// (`stopsTheList`). A part of a book is never lost.
    private func stopsAfterLostSongs(at index: Int) -> Bool {
        isMusicItem && (stopsTheList || FailedLoad.isLastOfTooMany(at: index, lost: lostSongs))
    }

    /// The cause a stop names: one that every song shares, whatever was lost.
    private func stopCause(_ cause: NoticeCause, at index: Int) -> NoticeCause {
        !cause.concernsEverySong && stopsAfterLostSongs(at: index) ? .lostSongs : cause
    }

    private func saysTheSongIsLeftOut(_ index: Int) {
        Logger.player.notice("LOADFAIL song=\(index) left out, playback goes on")
        showSourceHint(.songSkipped)
        forgetCatalogAnswer()
    }

    /// The queue ran past a song before its failure was heard: nothing moves,
    /// but the person hears why it is missing.
    private func songWasPassed(_ index: Int) {
        guard isMusicItem, index < currentTrackIndex, !settledTracks.contains(index) else { return }
        lostSongs.insert(index)
        saysTheSongIsLeftOut(index)
    }

    /// Whether the load built no queue for a song, and its start goes past it
    /// (`goesPastTheUnbuiltSong`): to the one behind it in this title, or to
    /// the next title.
    var leavesItsLostSong: Bool { isMusicItem && needsLoadAgain && !queueWaitedForSignIn && isOnline() }

    /// The load built no queue for a song that is to play: this title begins
    /// with the one behind it, or the title after it opens, within the limits
    /// of `FailedLoad.goesPastASong`. A sign-in that cannot be read now is no
    /// lost song.
    func goesPastTheUnbuiltSong() async {
        guard let id = item?.id else { return }
        while isMusicItem, needsLoadAgain, !queueWaitedForSignIn, item?.id == id, let index = unbuiltLoad?.track {
            guard isOnline() else {
                showSourceHint(.loadFailed(.network))
                return
            }
            lostSongs.insert(index)
            guard FailedLoad.goesPastASong(at: index, lost: lostSongs, online: true, cause: .unknown) else { return }
            guard tracks.indices.contains(index + 1) else {
                if onSongUnreachable?(id) == true { saysTheSongIsLeftOut(index) }
                return
            }
            await loadAgainIfUnbuilt(behind: index)
            if player != nil, !isStopped, item?.id == id { saysTheSongIsLeftOut(index) }
        }
    }

    /// The title that was to follow does not: playback stops at the song.
    func stopsAtTheLostSong() {
        guard isPlaying else { return }
        stopAfterFailedRebuild()
    }

    /// Before a play: a queue whose current item failed to load is built
    /// anew. The position is the one this device holds, never one fetched
    /// for the rebuild, so the rebuild itself moves nobody back.
    /// Returns whether it builds one.
    private func rebuildIfLoadFailed() -> Bool {
        let failed = player?.currentItem?.status == .failed
        guard FailedLoad.rebuildsBeforePlay(currentItemFailed: failed, noted: loadFailureNoted) else { return false }
        lostSongs = []
        stopsTheList = false
        rebuildAtHeldPosition(reason: "play")
        return true
    }

    /// The network path changed: a stopped load failure is built anew once
    /// the path carries, without starting playback.
    func rebuildAfterPathChange(_ path: MaerSyncPath) {
        guard FailedLoad.rebuildsOnPathChange(noted: loadFailureNoted, satisfied: path.satisfied) else { return }
        lostSongs = []
        stopsTheList = false
        rebuildAtHeldPosition(reason: "network back")
    }

    /// A streamed track of Gutenberg's www failed for the server: www is
    /// asked once through the door (the gate learns its rest), and when it
    /// is down the queue is built again at the held place, its Gutenberg
    /// tracks through the mirror (`GutenbergMirror.address`). An absence,
    /// another host or a second failure goes the usual way (`then`).
    /// Returns whether it took the failure.
    func gutenbergMirrorStep(index: Int, cause: NoticeCause, then: @escaping () -> Void) -> Bool {
        guard cause == .server, isOnline(), !gutenbergMirrored.contains(index), localTrackFiles[index] == nil,
              let url = resolveTrackURL(index: index), GutenbergMirror.isMainFile(url) else { return false }
        gutenbergMirrored.insert(index)
        let asked = mirrorMoment()
        mirrorRound = Task { [weak self, asksGutenberg] in
            // Waits up to the session's 20 s: in the window the title may
            // change, the player stop or the server be signed out.
            let down = await asksGutenberg(url)
            guard let self else { return }
            switch GutenbergMirrorStep.next(asked: asked, now: self.mirrorMoment(), down: down) {
            case .rebuild:
                Logger.player.notice("PLAY gutenberg www down, track=\(index) and the ones after through the mirror")
                // The queue ran on while www was asked: back to the file it
                // left out, unless a jump on its way chose another place.
                if !self.jumpSettles, self.passedUnheard(index, inCurrentQueue: true) {
                    self.goBack(to: index, cause: cause)
                } else if let jumpTarget = self.jumpTarget {
                    self.currentTime = jumpTarget
                }
                self.rebuildAtHeldPosition(reason: "gutenberg mirror")
            case .usual:
                then()
            case .nothing:
                Logger.player.notice("PLAY gutenberg step dropped: the title, the queue or the player changed while www was asked")
            }
        }
        return true
    }

    private func mirrorMoment() -> GutenbergMirrorStep.Moment {
        GutenbergMirrorStep.Moment(itemId: item?.id, queueBuild: queueBuilds, stopped: isStopped)
    }

    private func rebuildAtHeldPosition(reason: String) {
        let index = trackIndex(for: currentTime)
        rebuildAfterLoadFailure(from: index, seekWithin: max(0, currentTime - trackAbsoluteStart(index)),
                                reason: reason) { [weak self] rebuilt in
            guard let self, !rebuilt else { return }
            self.stopAfterFailedRebuild()
        }
    }

    /// A rebuild after a load failure built no queue: playback stops with a
    /// hint, and the next play builds anew. A track whose sign-in or
    /// headers cannot be read now says so, as a start says it.
    private func stopAfterFailedRebuild() {
        if !queueWaitedForSignIn, goesPastTheSong(at: trackIndex(for: currentTime), cause: .unknown) { return }
        loadFailureNoted = true
        notePlayback("stopped", from: "queue rebuild failed")
        player?.pause()
        endPlaying()
        if queueWaitedForSignIn {
            cannotPlay(holdSentence(at: trackIndex(for: currentTime)))
        } else {
            let lost = stopsAfterLostSongs(at: trackIndex(for: currentTime))
            showSourceHint(isOnline() ? (lost ? .loadFailed(.lostSongs) : .trackFailed) : .loadFailed(.network))
        }
        forgetCatalogAnswer()
    }

    /// The one way every rebuild after a load failure goes. A track that
    /// needs a plan is asked anew first: the stream that failed was built
    /// from a plan whose end may have lapsed (a signed address), a dropped
    /// local file leaves a track that was never planned, and a rebuild from
    /// the old plan or none would fail the same way. `done` hears whether a
    /// queue was built. It is not called when, while the plan was asked, a
    /// title was opened or left, another queue was built, or playback went
    /// back to a file it had left out, which finds its own way on. A jump
    /// inside the track in that wait moves the place the queue starts at; a
    /// jump to another track builds its own queue.
    private func rebuildAfterLoadFailure(from index: Int, seekWithin: Double, reason: String,
                                         then done: @escaping @MainActor (Bool) -> Void) {
        signedAddresses = [:]
        guard let planner = streamPlanner, let url = resolveTrackURL(index: index), needsPlan(url) else {
            done(rebuildNow(from: index, seekWithin: seekWithin, reason: reason))
            return
        }
        dropPlansOfChangedAccess()
        planner.forget(url)
        let asked = (queue: queueBuilds, jumps: seekCount, back: movesBack)
        Task { [weak self] in
            await Self.awaitPlan(url, of: planner, for: "a rebuild")
            guard let self, self.streamPlanner === planner, !self.isStopped else { return }
            guard asked.queue == self.queueBuilds, asked.back == self.movesBack else {
                Logger.player.notice("LOADFAIL rebuild superseded reason=\(reason, privacy: .public) track=\(index)")
                return
            }
            var within = seekWithin
            if asked.jumps != self.seekCount {
                // The target of a jump still on its way, else the place now.
                let places = [self.jumpTarget, self.currentTime].compactMap { $0 }
                if let place = places.first(where: { self.trackIndex(for: $0) == index }) {
                    within = max(0, place - self.trackAbsoluteStart(index))
                }
            }
            done(self.rebuildNow(from: index, seekWithin: within, reason: reason))
        }
    }

    private func rebuildNow(from index: Int, seekWithin: Double, reason: String) -> Bool {
        let rebuilt = buildQueue(startingAtTrackIndex: index, seekWithin: seekWithin)
        Logger.player.notice("LOADFAIL rebuild reason=\(reason, privacy: .public) track=\(index) ok=\(rebuilt)")
        return rebuilt
    }

    /// Absolute book time where the currently playing track ends.
    /// Nil if unknown. Used by the "sleep until end of track" mode.
    func currentTrackEndTime() -> Double? {
        guard currentTrackIndex < tracks.count,
              let trackDuration = tracks[currentTrackIndex].duration else { return nil }
        return trackAbsoluteStart(currentTrackIndex) + trackDuration
    }

    /// Only offer "until end of track" when it differs from the book end
    /// (single-file books: track end == book end, the option adds nothing).
    /// Of one file the track names the feed's length, and one too short lies
    /// behind the place already.
    var canSleepUntilTrackEnd: Bool {
        guard tracks.count > 1, let end = currentTrackEndTime() else { return false }
        return end < duration - 1
    }

    /// Whether the menu offers a sleep until the end of the chapter: only
    /// while one runs, not in a gap between two or past the last. Music has
    /// no chapter boundary: the end of the track is the song's.
    var canSleepUntilChapterEnd: Bool {
        currentChapter != nil && !isMusicItem
    }

    private func updateCurrentChapter() {
        // Only a chapter that actually CONTAINS the current time (validated
        // list). Nil in a gap/past the end → the player omits the chapter line.
        let newChapter = ChapterModel.current(at: currentTime, in: chapters)
        guard newChapter != currentChapter else { return }
        currentChapter = newChapter
    }

    // MARK: - Cleanup

    /// A jump of the person still waits for the player, and the title is
    /// left: the place chosen is the title's, on the device now and with the
    /// stop's own write at the server or in the queue. A title that went to
    /// another person keeps nothing of it.
    private func takeWaitingJump() {
        guard let place = jumpToKeep, item != nil, !personIsLeft() else { return }
        jumpToKeep = nil
        // As when it lands (`seek`): chosen in a title that starts over, that
        // is its stand, and the place comes after what this takes back.
        if marksUnderWay == 0 { concludeStartOver() }
        Logger.player.notice("SEEK still waited at the stop, its place is kept to=\(WholeNumber.logged(place))")
        currentTrackIndex = trackIndex(for: place)
        currentTime = place
        awaitsPlace = false
        updateCurrentChapter()
        eventSinceLoad = true
        suppressConflictForNextSync = true
        pauseRecordPending = true
        if !isOfAnotherAccount { endsTheWayWithTheirWord() }
        // A playing title is recorded by the stop itself.
        guard !isPlaying else { return }
        ownStandMs = ownStampMs(item?.id)
        recordHaltStand()
    }

    /// The app goes to the background or ends, and never comes to a stop: the
    /// place of a jump that still waits is kept on the device now, or the
    /// next start knows only the one before it. The jump goes on, and landing
    /// it writes its own, later stand.
    func keepWaitingJump() {
        guard let place = jumpToKeep, let id = item?.id, !isStopped, !personIsLeft(), !finishedMarkTravels,
              !startsOverUnheard || marksUnderWay == 0,
              missedPlace?.holdsBack(place) != true, runningPlay?.holdsBack(at: place) != true else { return }
        Logger.player.notice("SEEK still waits as the app leaves, its place is kept to=\(WholeNumber.logged(place))")
        guard !durationsEstimated, StandWrite.allowed(itemId: id, provider: provider) else {
            keepEstimatedPlace(id, track: trackIndex(for: place), at: place)
            return
        }
        ListeningStore.record(id, position: place, duration: knownDuration, atMs: ownStampMs(id), person: listenerNumber, epoch: standEpoch)
    }

    func stop(caller: String = #function) {
        // A model stops once: an open overtaken while it loads is stopped
        // at once and again when its load returns.
        guard !isStopped else { return }
        holds += 1
        takeWaitingJump()
        notePlayback("stop", from: caller)
        statsStore.flush()
        // Session end withdraws the claim like a pause does.
        if isPlaying, let item {
            recordHaltStand()
            PlaybackClaimSync.shared.release(itemId: item.id, position: namesAPlace ? currentTime : nil,
                                             duration: knownDuration, person: claimant, epoch: standEpoch)
            pauseRecordPending = true
        }
        resolvedWatch?.cancel()
        resolvedWatch = nil
        isStopped = true
        wakesWhoWaitsForTheJump()
        isPlaying = false
        // The widget learns of the stop: a snapshot with steps kept showing
        // the title as playing.
        updateWidgetSnapshot()
        // A title that was left asks no further track ahead.
        streamPlanner?.stop()
        runningPlay?.ends()
        stopRound = Task { await syncProgress(.stop) }
        player?.pause()
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let observer = trackAdvanceObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        trackAdvanceObserver = nil
        for observer in [interruptionObserver, routeChangeObserver] + (trackObservers as [NSObjectProtocol?]) {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        if let mediaResetObserver { systemNotices.removeObserver(mediaResetObserver) }
        interruptionObserver = nil
        routeChangeObserver = nil
        mediaResetObserver = nil
        trackObservers = []
        endedTrack = nil
        heldAhead = nil
        for observer in itemStatusObservers.values { observer.invalidate() }
        itemStatusObservers.removeAll()
        stallObserver?.invalidate()
        stallObserver = nil
        waitWatch?.cancel()
        placeWatch?.cancel()
        waitsOnTheStream = false
        player = nil
        endSyncLoop()
        sleepTask?.cancel()
        endChapterEntry()
        // The lock screen is cleared only by the model that wrote it last
        // (`NowPlayingOwner`): an older model stopping later leaves the
        // newer session's lock screen standing.
        if NowPlayingOwner.clears(stopping: ObjectIdentifier(self), lastWriter: Self.nowPlayingWriter) {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            Self.nowPlayingWriter = nil
        }
    }

    /// The model that wrote the lock screen last.
    static var nowPlayingWriter: ObjectIdentifier?
}

extension PlayerViewModel {
    /// A stream title as it arrives from the station: kept for the player
    /// and the lock screen, then the cover of the song is sought. A title
    /// that only repeats the station name is none: it clears the song
    /// before, and the station name stands.
    func receiveStreamTitle(_ value: String) {
        let shown = ICYMetadata.shownStreamTitle(value, station: self.item?.media.metadata?.title)
        guard self.icyStreamTitle != shown else { return }
        self.icyStreamTitle = shown
        self.updateNowPlayingInfo()
        // Try to resolve now-playing cover art for the song.
        self.refreshICYArtwork()
    }
}

/// ICY timed-metadata tap for live radio. AVFoundation calls the delegate
/// on OUR serial queue. Nonisolated by construction (a closure called off
/// the main actor must not inherit its isolation);
/// the value hops to the MainActor inside `onValue`.
private nonisolated final class ICYMetadataCollector: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private let onValue: @Sendable (String) -> Void
    init(onValue: @escaping @Sendable (String) -> Void) { self.onValue = onValue }

    /// Hands the metadata items into the async load. `@unchecked Sendable`
    /// is unchecked because `AVMetadataItem` is a reference type, but
    /// the items are transferred ONCE off the delegate's serial queue and never
    /// touched again there, and `load(_:)` is AVFoundation's designated async
    /// accessor. So there is no concurrent access.
    private struct ItemHandoff: @unchecked Sendable { let items: [AVMetadataItem] }

    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        let handoff = ItemHandoff(items: groups.flatMap(\.items))
        guard !handoff.items.isEmpty else { return }
        // `stringValue` is synchronous and iOS-16-deprecated. Load it
        // asynchronously. The delegate runs on our serial queue; the Task hops
        // off it, the value reaches the main actor through `onValue`.
        let onValue = self.onValue
        Task {
            for item in handoff.items {
                do {
                    if let value = try await item.load(.stringValue), !value.isEmpty {
                        onValue(value)
                        return
                    }
                } catch {
                    Logger.player.notice("RADIO stream title not read: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
    }
}
