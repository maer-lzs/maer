// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Whether a model plays without a mini player for it, pure: it sounds
/// while it is not the session, or while the session names no title (the
/// bar draws only with both).
nonisolated enum SoundWithoutBar {
    static func strays(isPlaying: Bool, isSession: Bool, hasTitle: Bool) -> Bool {
        isPlaying && !(isSession && hasTitle)
    }
}

/// A model the coordinator watches without keeping it alive.
struct WeakPlayerModel {
    weak var model: PlayerViewModel?
}

/// Holds the currently running playback session, regardless of whether the full
/// player screen is visible or not. This is the prerequisite for the mini-player
/// bar: the player used to stop when leaving the screen, now it keeps running
/// until the user explicitly closes it or opens another book.
@MainActor
final class PlayerCoordinator: ObservableObject {
    @Published private(set) var viewModel: PlayerViewModel? {
        didSet {
            // Mirror the active session's play state so list rows (e.g. podcast
            // episode rows) can show a live play/pause button without each
            // observing the nested view model.
            isPlayingCancellable = viewModel?.$isPlaying.sink { [weak self] in self?.isPlaying = $0 }
            // Same reason as above, one level further: a tile reading
            // `viewModel.icyDisplayLine` while observing only THIS object never
            // hears the title arrive. A nested ObservableObject publishes to
            // its own observers, not to ours. Measured: the mini bar carried
            // the running title while every tile line stayed empty, and the
            // line only appeared once something else redrew the row. That is
            // exactly "we get new info at the moment we click".
            icyCancellable = viewModel?.$icyStreamTitle.sink { [weak self] raw in
                // The INCOMING value through the shared derivation: a sink runs
                // before the property is set, so reading `icyDisplayLine` back
                // here would publish the previous song.
                self?.nowPlayingLine = PlayerViewModel.displayLine(fromStreamTitle: raw)
            }
            // Another title, or none, takes the old one's stopping error with
            // it. FIRST, before the new model's notices arrive: the sink
            // below delivers the notice standing at the attach at once, and a
            // stopping error of the new title's load must outlive the change.
            if viewModel !== oldValue { notices.titleChanged() }
            // Every notice the model says goes into the one channel, which
            // keeps the pill, its timer and the log; every start of playback
            // lets a stopping error fall there. The value present at the
            // attach counts too: the model is attached after its load, and a
            // notice of the load (position adopted, title not playable)
            // stands there already.
            hintCancellable = viewModel?.$sourceHint.compactMap { $0 }.sink { [weak self] notice in
                self?.notices.show(notice, title: self?.viewModel?.item?.media.metadata?.title, itemId: self?.viewModel?.item?.id)
            }
            startsCancellable = viewModel?.playbackStarts.sink { [weak self] in self?.notices.played() }
            // An order of Up Next goes at its title's first progress, and
            // stays when its stream fails before it.
            progressCancellable = viewModel?.firstProgress.sink { [weak self] in self?.titleProgressed($0) }
            failureCancellable = viewModel?.failedBeforeProgress.sink { [weak self] in self?.titleFailedBeforeProgress($0) }
            // A failure in the load came before this sink: the model is
            // attached after its load. Its state at the attach counts.
            if viewModel !== oldValue, let failed = viewModel?.failedBeforeProgressId { titleFailedBeforeProgress(failed) }
            // A wait on the stream goes to the channel as a state; the
            // channel times the hint and lets it go when the wait ends.
            waitCancellable = viewModel?.$waitsOnTheStream.removeDuplicates().sink { [weak self] waits in
                self?.notices.streamWaits(waits, title: self?.viewModel?.item?.media.metadata?.title, itemId: self?.viewModel?.item?.id)
            }
            if viewModel == nil { isPlaying = false; nowPlayingLine = nil }
            listenForSoundWithoutBar()
        }
    }

    /// The one channel of playback notices (pill above the mini bar, pill in
    /// the full player, the log).
    let notices: PlaybackNotices

    /// The running ICY line of the active item, mirrored for list surfaces
    /// (radio tiles/cards) that must not each observe the nested view model.
    @Published private(set) var nowPlayingLine: String?
    @Published private(set) var activeItem: LibraryItem? {
        didSet { listenForSoundWithoutBar() }
    }
    /// The models this run built, newest last, each with its play state
    /// watched: a model that sounds while the bar shows no session for it
    /// is a line (`SoundWithoutBar`). Seen on a device: music played on
    /// after a title change and the mini player stayed gone.
    private var builtModels: [(model: WeakPlayerModel, watch: AnyCancellable)] = []
    private var soundWithoutBarSaid: ObjectIdentifier?
    /// The door's last answer to continue listening, so the sentence for
    /// nothing found names the case the view or the command just met. Only
    /// `resume(namedItemId:by:)` writes it.
    var lastResumeTarget: ResumeTarget?
    /// The songs this session played before the running one, newest last:
    /// the title button's way back. In memory only, never saved, never shown;
    /// the queue itself keeps no played titles.
    private(set) var songsBefore: [LibraryItem] = []
    static let songsBeforeLimit = 50
    /// The steps of the way back whose song has not opened yet, oldest
    /// first: the title each one left and the song it goes to. A press while
    /// one is on its way adds the next.
    private var stepsBack: [(left: String?, to: LibraryItem)] = []
    /// Counts the presses: only the newest ends the way.
    private var backPresses = 0
    /// While the way back opens its song, that song's leaving title is not
    /// remembered as the one before it.
    private var goingBack: Bool { !stepsBack.isEmpty }
    /// The orders, reached in one place: the app's Up Next, or a witness's
    /// own (`init`), so a witness never reads what an earlier run left.
    let orders: PlayQueue
    /// The context, reached in one place; the car reads it here too.
    let context: PlaybackContext
    private var session: AppSession { AppSession.shared }
    /// The source an open asks for a title: the session's router. A witness
    /// that plays a file of its own puts its source here.
    var route: @MainActor (String) -> any AudioProvider = { AppSession.shared.provider(for: $0) }
    /// The title an advance names for an id: the session's answer. A witness
    /// with titles of its own names them here.
    var known: @MainActor (String) -> LibraryItem? = { AppSession.shared.playableItem(forId: $0) }
    /// The book of a chapter entry where a witness names its own; without
    /// it the session answers.
    var resolveBook: (@MainActor (String) async -> LibraryItem?)?
    /// The chapters and stands of the books, and the detail they are read
    /// from: the session's, or a witness's own.
    var bookChapters: BookChapterSource { chapterSource ?? session.bookChapters }
    var chapterSource: BookChapterSource?
    var readChapterDetail: (@MainActor (String) async throws -> LibraryItemDetail)?
    /// Whether the advance may name a title that is not on the device.
    var isOnline: @MainActor () -> Bool = { NetworkMonitor.shared.isConnected }
    /// The line of an open whose server left; a witness hears it itself.
    var saysWithdrawn: @MainActor (String) -> Void = {
        Logger.player.notice("OPEN withdrawn: its server left, item=\($0, privacy: .private(mask: .hash))")
    }
    /// The model an open is loading, before it is the session's.
    private var loadingModel: PlayerViewModel?
    @Published private(set) var isLoading = false
    /// Set while the end of a title opens the next one, across the titles
    /// it skips (`advance(to:)`).
    @Published private(set) var isAdvancing = false
    /// Titles that did not open, or whose stream failed before they played:
    /// the advance passes them for the rest of the process, until the person opens one (that
    /// one) or the network changes (all).
    private(set) var unstartable: Set<String> = []
    /// Orders of Up Next whose stream failed before they played. When the
    /// title plays after all in the same player (a tap on play, the
    /// network's return), the order leaves. Apart from `unstartable`,
    /// which only steers the advance: a change of the network clears that
    /// one, not this.
    private var failedOrders: Set<String> = []
    /// An order of Up Next whose title opened and has not played yet: it
    /// stays in the list until the first progress; `byAdvance` when the end
    /// of a title opened it, which then goes on past it if it fails.
    private var pendingOrder: (id: String, byAdvance: Bool)?
    /// The songs in a row that could not be reached and were left out.
    private var songsLostInARow = 0
    /// The title a failure has left already: its other failures open nothing.
    private var goneOnFrom: String?
    /// The starts of a collection whose context is not set yet, and the song
    /// that was lost meanwhile: what follows it is known only then.
    private var listsThatBegin = 0
    private var lostAtTheBegin: String?
    /// The title a press on next goes to, from the press until its open
    /// ends: the open itself begins only after the press.
    private var hoppingTo: String?
    private var progressCancellable: AnyCancellable?
    private var failureCancellable: AnyCancellable?

    /// A change of the network asks every passed stream again.
    func networkChanged() {
        guard !unstartable.isEmpty else { return }
        Logger.player.notice("ADVANCE skips cleared: the network changed, \(self.unstartable.count) titles are asked again")
        unstartable.removeAll()
    }

    /// The first progress of a title: an order waiting for it leaves the
    /// list now, and a passed stream is asked again. An order whose stream
    /// failed before it played (no longer waiting) and which then plays in
    /// the same player on a second try (a tap on play, the network's
    /// return) leaves too: no new open took it as an order again.
    private func titleProgressed(_ id: String) {
        songsLostInARow = 0
        unstartable.remove(id)
        let failedOrder = failedOrders.remove(id) != nil && orders.contains(id)
        guard pendingOrder?.id == id || failedOrder else { return }
        pendingOrder = nil
        orders.remove(id)
        context.leftUpNext(id)
    }

    /// The stream of an order failed before it played: it stays in Up Next,
    /// the advance passes it for the process, and when the end of a title
    /// opened it, the advance goes on to the next one.
    private func titleFailedBeforeProgress(_ id: String) {
        // A song that is to play is left by its own start, which counts it.
        if viewModel?.leavesItsLostSong == true { return }
        guard let byAdvance = passesTheOrder(id), byAdvance, let next = resolveAdvance(after: id) else { return }
        goneOnFrom = id
        Task { await self.advance(to: next) }
    }

    /// The order that opened and does not play stays in Up Next, and the
    /// advance passes it. Answers whether the end of a title opened it; nil
    /// when `id` is no order that waits for its first progress.
    private func passesTheOrder(_ id: String) -> Bool? {
        guard let pending = pendingOrder, pending.id == id else { return nil }
        pendingOrder = nil
        unstartable.insert(id)
        failedOrders.insert(id)
        Logger.player.notice("ADVANCE passes item=\(id, privacy: .private(mask: .hash)): its stream failed before it played, it stays in Up Next")
        return pending.byAdvance
    }

    /// The song in the player cannot be reached: the title after it opens, as
    /// at its end, but the song is not finished and does not repeat. Answers
    /// whether one opens; not without a network, after too many songs in a
    /// row, or where a sleep timer ends with the title.
    private func goesPastTheSong(_ id: String) -> Bool {
        if goneOnFrom == id { return true }
        guard activeItem?.id == id, let model = viewModel, isOnline(),
              !Self.sleepEndsWithTitle(untilChapterEnd: model.sleepUntilChapterEnd, untilTrackEnd: model.sleepUntilTrackEnd) else { return false }
        if listsThatBegin > 0 {
            lostAtTheBegin = id
            return true
        }
        songsLostInARow += 1
        guard songsLostInARow < Self.unstartedSkipLimit else {
            Logger.player.notice("ADVANCE stops: \(self.songsLostInARow) songs in a row could not be reached")
            songsLostInARow = 0
            model.stopsTheList = true
            // An order is passed later on, but nothing opens in its place now.
            _ = passesTheOrder(id)
            return false
        }
        if passesTheOrder(id) == nil { unstartable.insert(id) }
        guard let next = resolveAdvance(after: id, natural: false) else { return false }
        goneOnFrom = id
        Logger.player.notice("ADVANCE leaves out item=\(id, privacy: .private(mask: .hash)): the song cannot be reached")
        advanceAfterFinish(finishedItemId: id, resolved: .some(next), leftLists: true)
        return true
    }

    /// The context of a collection start stands: a song lost while it began
    /// is left now, or playback stops at it.
    private func goesPastTheSongLostAtTheBegin() {
        guard listsThatBegin == 0, let lost = lostAtTheBegin else { return }
        lostAtTheBegin = nil
        guard activeItem?.id == lost, !goesPastTheSong(lost) else { return }
        viewModel?.stopsAtTheLostSong()
    }
    /// A title is on its way: what shows a session holds the one it showed.
    var isChangingTitle: Bool { isLoading || isAdvancing }
    /// The titles in a row the advance skips when they do not start.
    static let unstartedSkipLimit = FailedLoad.lostSongLimit
    @Published private(set) var isPlaying = false
    @Published var loadError: String?

    private var isPlayingCancellable: AnyCancellable?
    private var icyCancellable: AnyCancellable?
    private var hintCancellable: AnyCancellable?
    private var startsCancellable: AnyCancellable?
    private var waitCancellable: AnyCancellable?
    private var standbyCancellable: AnyCancellable?
    /// One progress refresh per foreign-claimed library item, then one
    /// per minute at most (see `ClaimRefreshThrottle`).
    private var claimRefresh = ClaimRefreshThrottle()

    let provider: any AudioProvider

    /// Set by the library screen (owner of the series data): returns the
    /// next unfinished book of the same series. Basis for the auto-play-
    /// next setting when a book finishes.
    var nextInSeriesProvider: ((String) -> LibraryItem?)?

    /// Set by the library screen. Called when an item was started over and
    /// its first second was heard, so the library can clear its local
    /// 'finished' flag.
    var onItemRestarted: ((String) -> Void)?

    /// Remembers the last played item id across app restarts so the book is
    /// ready in the mini-player right away on the next launch.
    private let lastItemKey = AppStorageKeys.lastPlayedItemId
    /// The standby as it stood before the running open attempt, the
    /// pointer and the title heard last as one pair, kept only until that
    /// attempt is decided; nil while nothing is pending. `owner` counts
    /// whose choices they were (`UserChoiceCloudSync.ownerTurn`); each title
    /// names the user of its server.
    private var standbyBeforeOpen: (pointer: HeldStands.UsersTitle?, heardLast: HeldStands.UsersTitle?, owner: Int)?
    /// The reading of the Musopen catalog begun with a movement.
    private let musopenPrefetch = MusopenPrefetch()

    /// The app's channel follows the account like the families: built with
    /// the coordinator at launch, enrolled, and handed to the account signed
    /// in now. A witness hands in its own files, account and register.
    static func appNotices(ablage: Ablage = .documents, shelf: RestingShelf? = MaerDatabase.restingShelf,
                           identity: @escaping () -> String? = { AccessFollowers.identity },
                           enroll: (PlaybackNotices) -> PlaybackNotices = { AccessFollowers.enrolled($0) }) -> PlaybackNotices {
        let own = enroll(PlaybackNotices(ablage: ablage, shelf: shelf, identity: identity))
        own.followAtStart()
        return own
    }

    /// Hears the changes of the network from `onChange`: the app's monitor,
    /// or a witness's own.
    func followNetwork(_ onChange: (@escaping @MainActor (MaerSyncPath) -> Void) -> Void = { NetworkMonitor.shared.onChange($0) }) {
        // A load failure that stopped playback is built anew once the
        // network carries again, without starting: the next play then plays.
        onChange { [weak self] path in
            self?.viewModel?.rebuildAfterPathChange(path)
            // A stream passed for failing is asked again on another network.
            self?.networkChanged()
        }
    }

    /// `notices`: a witness hands in a channel of its own (own log file).
    /// `orders` and `context`: the app's own when not given.
    init(provider: any AudioProvider, notices: PlaybackNotices? = nil,
         orders: PlayQueue? = nil, context: PlaybackContext? = nil) {
        self.provider = provider
        self.orders = orders ?? PlayQueue.shared
        self.context = context ?? PlaybackContext.shared
        if let notices {
            self.notices = notices
        } else {
            self.notices = Self.appNotices()
        }
        followNetwork()
        // Takeover: a foreign claim on the item THIS device is
        // playing means another device took over on explicit play. This
        // side stands down by itself and pushes its final state (pause()
        // force-syncs). No remote control, no locks; the claim age in the
        // log line is the latency witness for the device pair.
        let sync = PlaybackClaimSync.shared
        sync.onForeignClaim = { [weak self] claim in
            guard let self else { return }
            let nowMs = Date().timeIntervalSince1970 * 1000
            let age = WholeNumber.logged((nowMs - claim.t) / 1000)
            let held = self.viewModel?.isPlaying == true ? self.activeItem?.id : nil
            // Second witness: the own fresh claim. Written only while
            // playing, so it says "this device plays X" even when the
            // coordinator's view of itself does not.
            let playing = PlaybackClaimRules.playingItem(
                held: held, ownClaim: sync.lastOwnClaim,
                ownDeviceId: SyncHistoryStore.deviceId, nowMs: nowMs)
            // The start of THIS playback, from whoever plays: the writer
            // of the own claim first, the held view model as fallback.
            let ownStart = ((sync.lastWriter as? PlayerViewModel) ?? self.viewModel)?
                .playbackStartedAtMs ?? 0
            let pause = PlaybackClaimRules.shouldPause(
                claim: claim, ownDeviceId: SyncHistoryStore.deviceId,
                playingItemId: playing, nowMs: nowMs, ownStartedAtMs: ownStart)
            // Every foreign claim leaves a line, above all the ones that
            // change nothing: a takeover that never stops this device is
            // invisible otherwise, and the age is the latency witness.
            let verdict = pause ? "takeover"
                : claim.released ? "released"
                : playing == nil ? "not playing"
                : claim.playTime <= ownStart ? "older play"
                : "stale"
            // The three inputs of `playing`, spelled out: which view model
            // this coordinator holds, whether it says it plays, and which
            // item is active. A takeover that never stops this device is
            // decided in one of these three, and the verdict alone cannot
            // say which.
            let heldVM = self.viewModel.map { PlaybackClaimSync.instanceTag($0) } ?? "nil"
            // Item ids are listening behaviour: hashed in the persistent
            // log, still comparable between the lines of one archive.
            Logger.player.notice("CLAIM seen item=\(claim.itemId, privacy: .private(mask: .hash)) age=\(age)s playing=\(playing ?? "-", privacy: .private(mask: .hash)) verdict=\(verdict, privacy: .public) device=\(claim.deviceId.prefix(8), privacy: .public) vm=\(heldVM, privacy: .public) vmPlaying=\(self.viewModel?.isPlaying == true) active=\(self.activeItem?.id ?? "nil", privacy: .private(mask: .hash)) coord=\(PlaybackClaimSync.instanceTag(self), privacy: .public)")
            // A foreign claim on a LIBRARY item (a book, a server podcast
            // episode): its stand lives on the server, and the listening
            // rows see it only after the progress refresh the scene runs
            // when it becomes active. The claim runs that refresh now, one
            // per claimed item and then one per minute at most, so the
            // heartbeat never becomes a server round trip per beat; a
            // second pass fifteen seconds later catches the other device's
            // push when it landed after the first; the revision bump
            // afterwards lets every row follow.
            if !claim.released, claim.deviceId != SyncHistoryStore.deviceId,
               let library = ClaimRefreshThrottle.library(of: claim.itemId) {
                let pass = self.claimRefresh.admittedPass(itemId: claim.itemId, nowMs: nowMs)
                Logger.player.notice("CLAIM refresh library=\(String(describing: library), privacy: .public) admitted=\(pass != nil) pass=\(pass ?? 0)")
                if pass != nil {
                    Task { @MainActor in
                        switch library {
                        case .books: await self.session.libraryViewModel.refreshProgress()
                        case .serverPodcasts: await ABSPodcastProvider.shared.refreshProgress()
                        }
                        ListeningRevision.shared.bump("claim refresh")
                    }
                }
            }
            // No catch-up once playing: a jump while listening is the
            // disturbance, a few seconds heard twice are not. The start
            // takes the freshest stand known at that moment, and that is it.
            guard pause else { return }
            // The pause goes to whoever wrote the claim: that is the view
            // model that plays. The held one is the fallback, never the
            // only target.
            let writer = sync.lastWriter as? PlayerViewModel
            guard let target = writer ?? self.viewModel else { return }
            Logger.player.notice("CLAIM pause via=\(writer != nil ? "writer" : "held", privacy: .public) vm=\(PlaybackClaimSync.instanceTag(target), privacy: .public)")
            target.pause(caller: "takeover", byThePerson: false)
        }
        // The standby follows the fresh truth while the app runs. A
        // pointer adoption and every deliberate progress change re-ask the
        // standby question (both fire rarely; the refresh guards itself).
        NotificationCenter.default.addObserver(
            self, selector: #selector(choicesAdoptedForStandby),
            name: .userChoicesAdopted, object: nil)
        // The listening revision carries every store event (the podcast
        // store's bumps included), so the standby follows all of them.
        standbyCancellable = ListeningRevision.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in await self?.refreshStandbyFromTruth() }
            }
    }

    @objc private nonisolated func choicesAdoptedForStandby(_ note: Notification) {
        let adopted = note.userInfo?["keys"] as? [String] ?? []
        guard !adopted.isEmpty else { return }
        Task { @MainActor in
            // The idle bar reads both titles and shows what the player tells.
            if adopted.contains(AppStorageKeys.heardLastItemId) { self.objectWillChange.send() }
            guard adopted.contains(AppStorageKeys.lastPlayedItemId) else { return }
            await self.refreshStandbyFromTruth()
        }
    }

    #if DEBUG
    /// UI-test only: install a PRESENTATION-ONLY session. A view model
    /// with item/chapters set but no AVPlayer. So the harness can open the full
    /// player and screenshot its title/chapter layout without a real audio
    /// stream. Must live here because `viewModel`/`activeItem` are `private(set)`.
    /// `openedHere` makes the seeded session count as opened on this
    /// device, like a gesture would. The UI harness needs that: the standby
    /// refresh reads a held title without an own opening and without a
    /// pointer as a foreign tombstone, where the pointer's stamp is left,
    /// and stops it.
    /// The standby witnesses leave it false, because they build exactly that
    /// foreign shape on purpose.
    func _seedActivePlayerForUITest(item: LibraryItem, detail: LibraryItemDetail,
                                    chapters: [ABSChapter], currentChapterIndex: Int,
                                    isFallback: Bool, openedHere: Bool = false,
                                    noticeBeforeAttach: PlaybackNotice? = nil) {
        let vm = PlayerViewModel(provider: provider)
        vm.item = detail
        vm.chapters = chapters
        vm.currentChapter = chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex] : nil
        vm.chaptersAreFallback = isFallback
        vm.duration = detail.media.duration ?? 0
        vm.currentTime = vm.currentChapter?.start ?? 0
        // As in `start(detail:)`: a notice of the load is said before the
        // model is attached.
        if let noticeBeforeAttach { vm.showSourceHint(noticeBeforeAttach) }
        viewModel = vm
        activeItem = item
        if openedHere {
            ownOpenedAtMs = Date().timeIntervalSince1970 * 1000
            ownOpenedId = item.id
        }
    }

    /// Witness only: how often the question of what follows was asked.
    private(set) var _testAdvanceQuestions = 0

    /// Witness only: this model is the running session.
    func _testAdopt(_ model: PlayerViewModel) { viewModel = model }

    /// Witness only: runs inside an open right after its network question,
    /// where a newer open can overtake it in the app.
    var _testAfterNetworkQuestion: (() async -> Void)?
    /// Witness only: the same after the network question of an open whose
    /// title could not be fetched.
    var _testAfterFailureQuestion: (() async -> Void)?

    /// Witness only: runs after a second tap moved the place of a title that
    /// waits, where a tap on another title can come in the app.
    var _testAfterChosenPlace: (() async -> Void)?

    /// Witness only: a newer open draws its generation, as a tap on another
    /// title does.
    func _testBeginNewerOpen(itemId: String) {
        _ = openGate.begin(itemId: itemId, restart: true)
    }
    #endif

    /// Whether opening a title starts from the beginning. An explicit
    /// restart always does; a finished title does when it is a deliberate play
    /// (autoplay). There is nothing to resume; a silent restore never does (it
    /// must not reset a finished book's position just by relaunching).
    nonisolated static func resolvesToRestart(explicitRestart: Bool, autoplay: Bool, isFinished: Bool) -> Bool {
        explicitRestart || (autoplay && isFinished)
    }

    /// Whether a title counts as finished when it opens. The server's word
    /// wins where it has one. Where it has none (a Jellyfin or Navidrome
    /// song, a catalogue item), the LOCAL mark decides, the same witness the
    /// player takes its start position from (the backup, else the flushed
    /// one). Asking only the server let a heard song open at its end
    /// position and end at once: `at=272`, then `item ended at=272`. Where the
    /// device keeps a stand the server has not answered for yet, younger than
    /// the server's entry (`serverWord`), the local mark decides too.
    nonisolated static func isFinishedAtOpen(serverFinished: Bool?, localMark: [Double]?,
                                             duration: Double) -> Bool {
        if let serverFinished { return serverFinished }
        guard let localMark else { return false }
        // The TRUE end: a title that only counts as played by the person's
        // tail resumes where it stood, so the last minute can be heard.
        // A length the stand names itself is believed: an end taken from
        // elsewhere can lie past it. Today's length is not, once the place
        // is past it: a feed can name too short a one.
        if let own = ProgressMark.markedDuration(localMark) {
            return ProgressMark.reachedEnd(stored: localMark, currentDuration: own)
        }
        return SyncRules.standsAtItsEnd(position: localMark.first ?? 0, duration: duration, markedDuration: nil)
    }

    /// The server's word on a finished title, or nil where the device's own
    /// unsent stand is younger than it: the player starts from that stand,
    /// so the question of its end is asked of the same one. Only a title
    /// whose server keeps its place has two stands to compare.
    nonisolated static func serverWord(_ progress: MediaProgress?, backup: [Double]?, serverPlace: ServerPlace) -> Bool? {
        guard let progress else { return nil }
        if serverPlace.isAsked, let backup, backup.count >= 2, backup[1] > (progress.lastUpdate ?? 0) { return nil }
        return progress.isFinished
    }

    /// Whether the end of a title is where a running sleep ends: one bound
    /// to the end of the chapter or track ends at the latest with the
    /// title, and nothing opens after it. Fixed minutes carry on instead.
    nonisolated static func sleepEndsWithTitle(untilChapterEnd: Bool, untilTrackEnd: Bool) -> Bool {
        untilChapterEnd || untilTrackEnd
    }

    /// A running FIXED-minutes sleep timer carries across an item change
    /// (auto-continue / manual open). It means "stop after X min of listening",
    /// independent of the title. A position-based mode (until chapter/track end)
    /// is bound to the current item and does not carry (it fires at that boundary).
    nonisolated static func carriedSleepRemaining(remaining: TimeInterval?, untilChapterEnd: Bool,
                                                  untilTrackEnd: Bool) -> TimeInterval? {
        guard let remaining, remaining > 0, !untilChapterEnd, !untilTrackEnd else { return nil }
        return remaining
    }

    /// Every `open()` draws a GENERATION. After each await the call
    /// asks "am I still the current one?". A stale return cleans itself up
    /// (including a player it already built) instead of starting a second
    /// audio track. Without this, hammering play on a bad connection queued
    /// several calls in the network timeouts, and when the connection came
    /// back they ALL returned and started: overlapping playback. The
    /// `viewModel?.stop()` at the top cannot help there, because the racers
    /// are long past it.
    private var openGate = OpenGate()

    /// How often a person asked for something to play: every open by a
    /// gesture, counted at the tap, and every start that waits before it
    /// opens (`askToStart`).
    private var asks = 0

    /// The player and its holds at the newest ask.
    private var askedUnder: WaitWindow?

    private func noteAsk() {
        asks += 1
        askedUnder = waitWindow
    }

    /// A start that waits for its titles takes its mark here, before the
    /// wait, and asks `isNewestAsk` after it. `WaitWindow` alone would not
    /// serve: a title that follows by itself changes its item and its
    /// player, and cancels no start a person asked for.
    func askToStart() -> Int {
        noteAsk()
        return asks
    }

    /// Whether nothing was asked for since the mark, and nothing was paused:
    /// a pause wins over a start that waits, here as in `WaitWindow`
    /// (`WaitWindow.held`).
    func isNewestAsk(_ mark: Int) -> Bool {
        mark == asks && !WaitWindow.held(since: askedUnder, now: waitWindow)
    }

    /// The title an advance opens now: it follows by itself, nobody asked.
    private var advancingTo: String?

    /// What is left of a fixed-minutes sleep timer between the end of the
    /// old session and the player of the next title.
    private var sleepOnItsWay: TimeInterval?

    private var openGeneration: Int { openGate.current }

    /// Where an open comes from. Only a GESTURE (the person tapped:
    /// library, row, queue, CarPlay, widget, deep link) is a user event
    /// the standby pointer travels on; the mirror's swap and the restore
    /// at start are mechanics and never note (mechanics never stamp "now",
    /// or a tombstone from the other device loses).
    enum OpenOrigin: Equatable, Sendable {
        case gesture
        case restore
        case mirror

        /// Whether a failed open is said to the person. Only a gesture is:
        /// the mirror and the restore run without anyone asking, and a
        /// sentence then answers a question nobody put. Measured on an iPad
        /// that only stood ready for the other device's episode and showed
        /// an error for it.
        nonisolated var saysFailure: Bool {
            switch self {
            case .gesture: return true
            case .restore, .mirror: return false
            }
        }
    }

    /// The one exit of a failed open: always a line, a sentence only after
    /// a gesture. The sentence is the channel's pill, like every other
    /// notice; `loadError` carries it for the full player's screen as long.
    private func openFailed(_ sentence: String, reason: String, item: LibraryItem, origin: OpenOrigin,
                            cause: NoticeCause) {
        Logger.player.notice("OPEN failed origin=\(String(describing: origin), privacy: .public) reason=\(reason, privacy: .public) item=\(item.id, privacy: .private(mask: .hash))")
        guard origin.saysFailure else { return }
        sayOpenFailure(sentence, cause: cause, title: item.title, itemId: item.id)
    }

    /// A tap that opens nothing says why, in the channel; the full player's
    /// screen shows the same sentence for the pill's time.
    func sayOpenFailure(_ sentence: String, cause: NoticeCause, title: String?, itemId: String? = nil) {
        notices.show(.openFailed(sentence, cause), title: title, itemId: itemId)
        loadError = sentence
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.loadError == sentence { self?.loadError = nil }
        }
    }

    /// Opens an id through the one resolver (the seam); a view need not
    /// hold the session for it. Nothing plays when nothing resolves, and a
    /// line says so: a tap that starts nothing is otherwise without a trace.
    func open(itemId: String) async {
        let mark = askToStart()
        guard let item = await AppSession.shared.resolveItem(forId: itemId) else {
            Logger.player.notice("OPEN unresolved item=\(itemId, privacy: .private(mask: .hash)), nothing plays")
            return
        }
        guard isNewestAsk(mark) else {
            Logger.player.notice("OPEN dropped, something else was asked for while it resolved item=\(itemId, privacy: .private(mask: .hash))")
            return
        }
        await open(item: item)
    }

    /// Opens a title and jumps inside it. The jump belongs to the open: it
    /// hits only the title that was opened. An open that is refused,
    /// overtaken or folded into one already on its way leaves another title
    /// as the session's; that title is neither moved nor written. A finished
    /// title this open starts over is told with the first heard second of
    /// that place. A title that is loaded for the open begins there
    /// (`begins`); in one that was open before the jump counts at once,
    /// unless that title still waits for its first second: a second tap only
    /// moves the place, and of two taps the later one counts.
    func open(item: LibraryItem, thenSeekTo position: Double) async {
        chosenPlace = (item.id, position)
        let wasOpen = activeItem?.id == item.id && viewModel != nil
        let waited = wasOpen && viewModel?.startsOverUnheard == true
        // The place first, or the old one plays on while the server is asked.
        if waited, let model = viewModel, !model.needsLoadAgain {
            chosenPlace = nil
            let before = model.waitWindow
            // Another title tapped while the place moves is the later wish.
            let mark = askToStart()
            await model.startOver(at: position)
            #if DEBUG
            await _testAfterChosenPlace?()
            #endif
            guard WaitWindow.stillStands(before, model.waitWindow), isNewestAsk(mark) else { return }
            await open(item: item)
            return
        }
        // A title that stands here paused: the open takes over the lists,
        // and the jump comes before the start.
        if wasOpen, !waited, let model = viewModel, !model.isPlaying {
            chosenPlace = nil
            await open(item: item, autoplay: false)
            guard viewModel === model else { return }
            await model.play(from: position, caller: "open with a jump")
            return
        }
        await open(item: item)
        guard Self.jumpStands(opened: item.id, active: activeItem?.id, loaded: viewModel?.item?.id),
              let model = viewModel else {
            // Folded into an open on its way, which begins at the place.
            if chosenPlace?.itemId == item.id { return }
            Logger.player.notice("OPEN jump dropped, the open does not stand: item=\(item.id, privacy: .private(mask: .hash))")
            return
        }
        // The load built nothing and said so: a jump would load it once more.
        guard !model.needsLoadAgain else { return }
        // The start of the title began there, or a later tap went to its own
        // place.
        guard let place = chosenPlace, place.itemId == item.id else { return }
        chosenPlace = nil
        if waited, model.startsOverUnheard {
            await model.startOver(at: place.position)
        } else {
            await model.seek(to: place.position)
        }
    }

    /// The place the last open with a jump asked for, until one goes there
    /// or its title does not open. A tap folded into an open on its way
    /// leaves its place to that one.
    private var chosenPlace: (itemId: String, position: Double)?

    /// Plays a title that was just loaded: from the place chosen with its
    /// open, so the place it was left at does not sound first, else from
    /// where it stands.
    private func begins(_ model: PlayerViewModel, item: LibraryItem) async {
        guard let place = chosenPlace, place.itemId == item.id else { return await model.playWithServerCheck() }
        chosenPlace = nil
        guard model.startsOverUnheard else { return await model.play(from: place.position, caller: "open with a jump") }
        // A pause or a stop while the place moves wins over the start.
        let before = model.waitWindow
        await model.startOver(at: place.position)
        guard WaitWindow.stillStands(before, model.waitWindow) else { return }
        await model.playWithServerCheck()
    }

    /// Opens a title from its beginning, wherever it stands.
    func startOver(_ item: LibraryItem) async { await open(item: item, restart: true) }

    /// A title that started over was heard: the library takes its finished
    /// mark back, and an episode at its true end is marked as unheard, with
    /// its copies at the server and in the feed. Asked before the new stand
    /// is written, whichever button, list or device key began it.
    private func startOverWasHeard(_ item: LibraryItem) {
        onItemRestarted?(item.id)
        if ItemNamespace.isPodcastEpisode(item.id), podcastRestartsOnPlay(item) { podcastSetPlayed(item, false) }
    }

    /// Whether a jump that belongs to an open may happen: the opened title
    /// is the session's and the one its player holds.
    nonisolated static func jumpStands(opened: String, active: String?, loaded: String?) -> Bool {
        active == opened && loaded == opened
    }

    /// After each await before the teardown: an open that a newer one has
    /// overtaken meanwhile returns here, before it stops the player or says
    /// anything, and writes a line.
    private func stillCurrent(_ generation: Int, item: LibraryItem, after step: String) -> Bool {
        guard openGate.isCurrent(generation) else {
            Logger.player.notice("OPEN overtaken after=\(step, privacy: .public) item=\(item.id, privacy: .private(mask: .hash)), nothing torn down")
            return false
        }
        return true
    }

    /// An open that lost its standing while its model loads: the model stops
    /// now, not when its load returns, so what it still waits for never
    /// takes the lock screen or the keys from the title opened after it.
    private func stopOvertakenLoad() {
        guard let overtaken = loadingModel else { return }
        loadingModel = nil
        Logger.player.notice("OPEN overtaken while its title loads, the load is stopped item=\(overtaken.item?.id ?? "-", privacy: .private(mask: .hash))")
        overtaken.stop(caller: "overtaken open")
    }

    /// Opens a book. If it is already active, nothing happens except possibly
    /// resuming playback. If another book is active, its session is cleanly ended
    /// (incl. a final sync) before the new one is loaded.
    /// - Parameter autoplay: true on a deliberate open by the user (starts
    ///   playback right after loading), false on a silent restore after app
    ///   start (stays paused).
    /// `preservesContext`: true only where the start is NOT a fresh user
    /// intent: the auto-advance (it consumes the context), the collection
    /// start itself (it replaces it right after), and the session restore
    /// (an overnight album keeps its rest). Every other open is a user
    /// start and kills the old context; the orders are never touched.
    func open(item: LibraryItem, autoplay: Bool = true, restart: Bool = false,
              preservesContext: Bool = false, origin: OpenOrigin = .gesture) async {
        // Counted before any wait: the tap is the wish, not its answer. A
        // title that follows by itself is nobody's.
        if origin == .gesture, ItemNamespace.bookOrSelf(item.id) != advancingTo { noteAsk() }
        // The person opens a passed stream: it is asked again, this one only.
        if origin == .gesture && !isAdvancing {
            unstartable.remove(item.id)
            songsLostInARow = 0
        }
        // A chapter entry of Up Next opens its book at the chapter.
        if let entry = ItemNamespace.chapterEntry(item.id) {
            await openChapter(entryId: item.id, bookId: entry.bookId, startMs: entry.startMs,
                              autoplay: autoplay, preservesContext: preservesContext, origin: origin)
            return
        }
        // Coalesce + draw a generation. The rule itself lives in `OpenGate`
        // (pure, tested): the same title already on its way answers nil.
        guard let generation = openGate.begin(itemId: item.id, restart: restart, autoplay: autoplay) else { return }
        defer {
            openGate.finish(generation)
            // A title that does not open leaves no place for a later open.
            if chosenPlace?.itemId == item.id, openGate.openingItemId != item.id,
               viewModel?.item?.id != item.id || viewModel?.needsLoadAgain == true { chosenPlace = nil }
        }
        // The beginning is the later wish than a place chosen before it.
        if restart, chosenPlace?.itemId == item.id { chosenPlace = nil }
        stopOvertakenLoad()
        // Only the CURRENT open ends the loading, at every way out: an open
        // it overtook may have set it and finds itself stale. A stale open
        // returning while a newer one still loads would otherwise leave the
        // player with no session, no load and no error; a newer open that
        // returns before its own load (offline, a title not on the device)
        // ended nothing and left the older open's loading standing.
        defer { if openGate.isCurrent(generation) { isLoading = false } }
        // A restart must reload (start at 0) even if it's the active item. Don't
        // take the "already open, just resume" shortcut.
        if !restart, activeItem?.id == item.id, viewModel != nil {
            // The book opened as a book: a chapter's range no longer holds it.
            viewModel?.endChapterEntry()
            takeOver(item.id, preservesContext: preservesContext)
            if autoplay { await viewModel?.playWithServerCheck() }
            return
        }

        // Launch window: playing right after a cold start (session restore,
        // CarPlay) must not race the startup download scan. An empty id set
        // would make a downloaded book stream (or fail offline) instead of
        // playing its local files. No-op once the scan has merged.
        let downloads = DownloadManager.shared
        await downloads.ensureScanned()
        guard stillCurrent(generation, item: item, after: "scan") else { return }

        // Offline, a title that is not on the device cannot play. Say
        // so clearly, and BEFORE tearing anything down: the running session
        // (mini player) must survive the rejected tap, otherwise it looks like
        // a crash. The hint is rendered both in the player and as a banner in
        // the library (the player screen may not be mounted).
        // The one question before the network (`Reachability`): in the app
        // the path monitor's answer, and a witness can ask the offline side.
        let connected = await Reachability.isConnected()
        #if DEBUG
        await _testAfterNetworkQuestion?()
        #endif
        guard stillCurrent(generation, item: item, after: "network") else { return }
        if MediaAvailability.offlineUnavailable(
            isConnected: connected,
            isDownloaded: downloads.isDownloaded(itemId: item.id)) {
            openFailed(String(localized: "Offline. This title is not downloaded."),
                       reason: "offlineNotDownloaded", item: item, origin: origin, cause: .network)
            // Without a player nothing is left for a timer to end, and a
            // title still named is the one this open overtook while it
            // loaded: it builds nothing any more, as after a failed fetch.
            if viewModel == nil {
                sleepOnItsWay = nil
                if activeItem != nil {
                    activeItem = nil
                    withdrawOwnSession()
                }
            }
            return
        }
        // The lists are taken over only where the open stands (`start`): a
        // tap turned away here, a detail that cannot be fetched or an open
        // overtaken by a newer one leaves the context and Up Next as they were.

        // Capture a running fixed-minutes sleep timer BEFORE tearing down the
        // old session, so it can continue on the next title. Without a
        // session the timer an overtaken open carried goes on.
        let carriedSleep: TimeInterval? = viewModel.map {
            Self.carriedSleepRemaining(remaining: $0.sleepTimerRemaining, untilChapterEnd: $0.sleepUntilChapterEnd,
                                       untilTrackEnd: $0.sleepUntilTrackEnd)
        } ?? sleepOnItsWay
        sleepOnItsWay = carriedSleep

        viewModel?.stop()
        viewModel = nil
        beginOwnSession(item, origin: origin)
        loadError = nil
        isLoading = true

        // Determine the item's source (server vs. local files): the session's
        // router (`route`), which a witness replaces with its own source.
        let itemProvider = route(item.id)
        // DOWNLOADED means LOCAL FIRST. Not only when
        // the monitor says "offline". The degraded case (connected but
        // unusable, one bar of LTE) ran into the network timeouts although
        // the book AND its detail were on the device. This is no new code
        // path: the offline route becomes the DOWNLOAD route, and the
        // network state only decides whether a background reconciliation
        // follows.
        if downloads.isDownloaded(itemId: item.id),
           let cached = downloads.loadCachedDetail(forItemId: item.id) {
            // If the cached detail carries NO progress, the local
            // route would show a confident "00:00" until someone presses play.
            // And that invitation is the dangerous one. So ask the server
            // FIRST in that case, with the same 1.5 s patience the play path
            // uses. Only the silent case pays the wait; a cached detail with a
            // position opens as immediately as before.
            var detail = cached
            var detailIsKept = true
            // may be nil: a file of this device belongs to no account
            let account = AccountStamp.now(of: item.id)
            if cached.userMediaProgress == nil,
               Self.asksBeforeItOpens(itemId: item.id, autoplay: autoplay, place: itemProvider.serverPlace(itemId: item.id)),
               let fresh = await Self.boundedDetail(provider: itemProvider, itemId: item.id) {
                detail = fresh
                detailIsKept = false
                if account?.isCurrent() ?? true {
                    await downloads.updateCachedProgress(
                        itemId: item.id, progress: fresh.userMediaProgress ?? MediaProgress(
                            currentTime: 0, duration: nil, progress: nil,
                            isFinished: nil, lastUpdate: nil))
                }
            }
            guard generation == openGeneration else { return }
            await start(detail: detail, item: item, provider: itemProvider,
                        offlineFallback: true, detailIsKept: detailIsKept, autoplay: autoplay, restart: restart,
                        carriedSleep: carriedSleep, preservesContext: preservesContext, generation: generation)
            // The server side follows AFTERWARDS and corrects the position
            // through the existing server-wins/echo-guard mechanics. It must
            // never hard-jump a RUNNING playback (that rule lives in
            // `playWithServerCheck`, which is exactly what runs here).
            return
        }
        do {
            let detail = try await itemProvider.fetchItemDetail(itemId: item.id)
            guard generation == openGeneration else { return }
            await start(detail: detail, item: item, provider: itemProvider,
                        offlineFallback: false, detailIsKept: false, autoplay: autoplay, restart: restart,
                        carriedSleep: carriedSleep, preservesContext: preservesContext, generation: generation)
        } catch {
            // The playback start is where liveness is LEARNED, when the
            // detail is fetched fresh; a catalogue detail answered from the
            // session store throws nothing and learns nothing (a failed
            // playback forgets that answer, so the next start asks again).
            // When the source says the title is gone, that is recorded,
            // otherwise the dead item stands in the row again tomorrow. A
            // mere transport error records NOTHING: a dead spot is no
            // verdict about the title.
            if FreeCatalog.isGone(error), FreeCatalog.isCatalogId(item.id) {
                DeadCatalogItems.note(.dead, for: item.id)
                Logger.player.notice("FREECAT play \(LogId.of(item.id), privacy: .public) → gone")
            }
            // Server unreachable (e.g. offline on the go). If the book is
            // downloaded, continue with the book details saved at download time
            // instead of failing entirely. Without this even a long-downloaded
            // book would need a working server connection just to open.
            // Asked before the generation: an open overtaken during the
            // question says nothing and takes nothing from the newer one.
            let online = await Reachability.isConnected()
            #if DEBUG
            await _testAfterFailureQuestion?()
            #endif
            guard generation == openGeneration else { return }
            if let cached = downloads.loadCachedDetail(forItemId: item.id) {
                await start(detail: cached, item: item, provider: itemProvider,
                            offlineFallback: true, detailIsKept: true, autoplay: autoplay, restart: restart,
                            carriedSleep: carriedSleep, preservesContext: preservesContext, generation: generation)
            } else {
                openFailed(ErrorSentence.of(error),
                           reason: FailureReason.of(error), item: item, origin: origin,
                           cause: NoticeCause.of(error, online: online))
                activeItem = nil
                sleepOnItsWay = nil
                // The item never opened, so the pointer that went out at
                // the gesture is withdrawn with it. `activeItem` was
                // already cleared here; the pointer was not, and it is the
                // half that reached the other devices.
                withdrawOwnSession()
            }
        }
    }

    /// The server answer with a deadline. Same 1.5 s as `playWithServerCheck`,
    /// same reason: an unreachable server must not hold the player hostage.
    /// nil means "did not answer in time" or "its progress did not read",
    /// never "there is no progress".
    static func boundedDetail(provider: any AudioProvider, itemId: String, limit: Double = 1.5) async -> LibraryItemDetail? {
        // Not a task group: it would wait for the request it cancelled.
        await SourceBudget.value(default: nil, label: "the detail of a downloaded title", budget: limit) {
            do {
                let detail = try await provider.fetchItemDetail(itemId: itemId)
                return detail.progressIsUnread ? nil : detail
            } catch {
                Logger.player.notice("OPEN the server gave no detail, the kept one stands: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        }
    }

    /// Whether a downloaded title whose kept detail names no place asks its
    /// server before it opens. Music that plays at once does not: its play
    /// asks the same question before the first sound, and two waits would
    /// stand one behind the other.
    nonisolated static func asksBeforeItOpens(itemId: String, autoplay: Bool, place: ServerPlace) -> Bool {
        place.isAsked && !(autoplay && MusicSourceRule.isServerMusic(itemId))
    }

    /// The ONE start path for both routes (server detail and local detail).
    /// It was duplicated before, which is why the generation check would have
    /// had to be written twice. Every await is followed by the generation
    /// question: a stale return stops the player it built instead of leaving
    /// a second track running. `offlineFallback` is the way of the open,
    /// `detailIsKept` whether the detail is the one kept with the download:
    /// that way takes a fresh one where the kept one names no stand.
    private func start(detail: LibraryItemDetail, item: LibraryItem,
                       provider: any AudioProvider, offlineFallback: Bool, detailIsKept: Bool,
                       autoplay: Bool, restart: Bool,
                       carriedSleep: TimeInterval?, preservesContext: Bool, generation: Int) async {
        let newViewModel = PlayerViewModel(provider: provider)
        // The server gave this detail: an old place it does not prove
        // begins nothing.
        if !detailIsKept {
            HeldStands(defaults: AppStorageKeys.store).judgeOld(where: { $0 == item.id }) { _ in detail.userMediaProgress?.currentTime }
        }
        // A finished title has nothing left to resume. Its saved
        // position is the end. A deliberate play (autoplay) therefore restarts
        // from the beginning via the existing restart mechanic; a silent
        // restore (autoplay == false) leaves it untouched.
        let effectiveRestart = Self.resolvesToRestart(
            explicitRestart: restart, autoplay: autoplay,
            isFinished: Self.isFinishedAtOpen(
                serverFinished: Self.serverWord(detail.userMediaProgress, backup: ListeningStore.backup(item.id),
                                                serverPlace: provider.serverPlace(itemId: item.id)),
                localMark: ListeningStore.storedEntry(item.id),
                duration: detail.media.duration ?? 0))
        loadingModel = newViewModel
        newViewModel.onStartOverHeard = { [weak self] in self?.startOverWasHeard(item) }
        await newViewModel.load(item: detail, isOfflineFallback: offlineFallback, detailIsKept: detailIsKept,
                                restart: effectiveRestart, restartIsConcluded: !restart)
        if loadingModel === newViewModel { loadingModel = nil }
        guard generation == openGeneration else { newViewModel.stop(); return }
        // The one point where the open stands: only here are the lists
        // taken over (`takeOver`), never before a refusal or a failed fetch.
        takeOver(item.id, preservesContext: preservesContext)
        attachBookEndHandler(to: newViewModel)
        viewModel = newViewModel
        watchForSoundWithoutBar(newViewModel)
        // The open stands. What the pointer said before it is no longer
        // needed, and the next gesture starts again from a title that
        // really played.
        confirmOwnSession()
        // The pointer and its note went out at `beginOwnSession`, for a
        // gesture only; nothing is re-noted here.
        sleepOnItsWay = nil
        if let carriedSleep { newViewModel.startSleepTimer(minutes: carriedSleep / 60, remember: false) }
        // A load that built no queue said its sentence; the next start loads
        // the title again, not this one, which would ask twice in a row. A
        // song that was to play is left for the one after it.
        if newViewModel.needsLoadAgain {
            guard autoplay || openGate.playWasAsked(generation) else { return }
            await newViewModel.goesPastTheUnbuiltSong()
            guard generation == openGeneration else { newViewModel.stop(); return }
            if newViewModel.needsLoadAgain { return }
        }
        // A play asked while this open ran (a tap, the widget's command)
        // plays it too, also when the open itself began without playing.
        if autoplay || openGate.playWasAsked(generation) {
            await begins(newViewModel, item: item)
            guard generation == openGeneration else { newViewModel.stop(); return }
            // A load that failed started nothing, and nothing is counted.
            guard newViewModel.isPlaying else { return }
            // THE point at which something is deliberately being listened to.
            // After the generation guard, so a start that was superseded does
            // not leave a mark. A source that keeps play statistics books here;
            // resolving a detail must never count, because the same resolution
            // also serves restore, refresh and the bounded server check.
            provider.notePlaybackStarted(itemId: item.id)
            // A book heard now downloads while it plays, on its switch.
            if MediaFamily.of(item.id) == .book {
                Task { await AudiobookPreloader.run(started: item.id) }
            }
        } else {
            // Nothing plays yet, so no play asks the server about a start
            // it has not answered.
            Task { await newViewModel.askAboutHeldStart() }
        }
    }

    /// Shuffle-play a set of playable items in random order. The whole
    /// music library, a playlist and an album all funnel here. Each supplies its
    /// own pool, the shared `MediaShuffle` sets the order. The first item starts
    /// now; the shuffled tail becomes the Up-Next context and plays through the
    /// existing cross-media auto-continue. An empty pool is a no-op.
    /// `resuming` goes on to `playInOrder` as it came, whatever the order.
    func shufflePlay(items: [LibraryItem], contextSource: String? = nil, resuming: Set<String> = []) async {
        await playInOrder(items: MediaShuffle.shuffled(items),
                          contextSource: contextSource ?? String(localized: "Shuffle"),
                          resuming: resuming)
    }

    /// Play a set of items in the ORDER given. The shared tail of every
    /// "play this collection" surface: the first item starts now, the rest
    /// becomes the CONTEXT (never the queue: a collection start used to
    /// overwrite the hand-placed orders, and hours-old music won against
    /// the next episode). Shuffle is the same path with a shuffled order,
    /// so the two do not drift apart. An empty set is a no-op. Whether the
    /// first item starts from the beginning is `restartsFirst`.
    func playInOrder(items: [LibraryItem], contextSource: String? = nil, resuming: Set<String> = []) async {
        guard let first = items.first else { return }
        listsThatBegin += 1
        defer {
            listsThatBegin -= 1
            goesPastTheSongLostAtTheBegin()
        }
        await open(item: first, restart: Self.restartsFirst(items, resuming: resuming), preservesContext: true)
        var begun = 0
        while !Self.takesContext(opened: items[begun].id, active: activeItem?.id) {
            guard startsWithTheNextSong(after: items[begun].id, tried: begun + 1, of: items.count) else {
                Logger.player.notice("CONTEXT kept: the collection's open did not stand, item=\(items[begun].id, privacy: .private(mask: .hash))")
                return
            }
            begun += 1
            await open(item: items[begun], restart: Self.restartsFirst(Array(items[begun...]), resuming: resuming), preservesContext: true)
        }
        context.replace(ids: items.dropFirst(begun + 1).map(\.id), source: contextSource, whole: items.map(\.id))
    }

    /// Whether a collection whose song did not open begins with the one after
    /// it: only a song is left out, only with a network, and only while its
    /// refused open left the player empty. A title that stands or loads there
    /// is one the person wants instead.
    private func startsWithTheNextSong(after id: String, tried: Int, of count: Int) -> Bool {
        nothingOpens && isOnline() && tried < min(count, Self.unstartedSkipLimit)
            && MediaFamily.isMusicByForm(id, markedForm: ListeningStore.startedForm(id))
    }

    /// Whether a collection start takes its context: only when its open
    /// stood, the opened title being the active one afterwards. An open
    /// turned away or overtaken leaves the running title's context as it was.
    nonisolated static func takesContext(opened: String, active: String?) -> Bool { active == opened }

    /// The first item of a collection start begins from the beginning,
    /// unless it is one of `resuming`: an episode a routine's rule picked
    /// resumes where it stands, in order or shuffled. Every other first item
    /// restarts and writes its position from zero.
    nonisolated static func restartsFirst(_ items: [LibraryItem], resuming: Set<String>) -> Bool {
        guard let first = items.first else { return true }
        return !resuming.contains(first.id)
    }

    /// Auto-continue when an item plays to its end. Order:
    /// 1. The ORDERS ("Up Next"), CROSS-MEDIA and in order (a queued book,
    ///    episode or album plays next regardless of what just finished).
    /// 2. The CONTEXT of what was running (the rest of a collection start).
    /// 3. Both empty → type-specific fallback: podcasts binge on (next unheard
    ///    of the same show, then other subs); audiobooks continue the series
    ///    (only if the setting is on).
    private func attachBookEndHandler(to viewModel: PlayerViewModel) {
        viewModel.onBookFinished = { [weak self] finishedItemId in
            self?.advanceAfterFinish(finishedItemId: finishedItemId)
        }
        viewModel.onSongUnreachable = { [weak self, weak viewModel] id in
            guard let self, self.viewModel === viewModel else { return false }
            return self.goesPastTheSong(id)
        }
        // The title button's hop to the next title. SKIPPING IS NOT FINISHING:
        // the natural-end path above finalises the item as heard. A skip must
        // not, or every skipped song joins the freshly healed class anew. This
        // path shares the first two stages of the end's resolution (the
        // orders, then the context) and nothing else; the skipped item keeps
        // its position and its unheard state.
        viewModel.onQueueSkipRequested = { [weak self] in
            guard let self else { return false }
            // A title on its way or not heard yet still stands in its list:
            // a press goes past it, and it does not come again after that.
            // An order left for another title before it sounded is not passed.
            let unheard = self.pendingOrder.flatMap { $0.id == self.activeItem?.id ? $0.id : nil }
            let waiting = self.hoppingTo ?? self.openGate.openingItemId ?? unheard
            guard let next = self.nextPlayableTitle(after: waiting) else { return false }
            if let waiting {
                if self.pendingOrder?.id == waiting { self.pendingOrder = nil }
                self.leaveBothLists(waiting)
            }
            self.hoppingTo = next.item.id
            // A hop into the orders is a user start: the abandoned title's
            // context dies with it. A hop along the context keeps it, so a
            // shuffled list or an album played song by song goes on, and so
            // does the hop to one of its songs that "back" left.
            Task {
                await self.open(item: next.item, preservesContext: next.keepsContext)
                if self.hoppingTo == next.item.id { self.hoppingTo = nil }
            }
            return true
        }
        // The way back, as in the system's music app: the song this session
        // played before starts from its beginning, and the album or list it
        // belonged to stays as it is. The song it left waits at the front of
        // the orders, so "next" brings it back.
        viewModel.hasSongBefore = { [weak self] in !(self?.songsBefore.isEmpty ?? true) }
        viewModel.onSongBeforeRequested = { [weak self] in
            guard let self, let previous = self.songsBefore.popLast() else { return false }
            // A press while the song before is still opening passes that one.
            self.stepsBack.append((left: self.stepsBack.last?.to.id ?? self.activeItem?.id, to: previous))
            self.backPresses += 1
            let press = self.backPresses
            Task {
                await self.open(item: previous, restart: true, preservesContext: true)
                if press == self.backPresses { self.endTheWayBack() }
            }
            return true
        }
    }

    /// The way back ends at the song that is open. The songs left on the way
    /// to it wait in front, the one next to it first; the songs it did not
    /// reach are the ones before again.
    private func endTheWayBack() {
        let steps = stepsBack
        stepsBack = []
        let reached = steps.lastIndex { Self.wentBack(opened: activeItem?.id, to: $0.to.id) }.map { $0 + 1 } ?? 0
        for step in steps.prefix(reached) {
            orders.returnForNext(leaving: step.left)
            if let left = step.left, orders.contains(left) { context.noteLeftByBack(left) }
        }
        songsBefore += steps.dropFirst(reached).reversed().map { $0.to }
    }

    /// Whether an open of the advance started its title: the title itself
    /// is active, a load is on its way, or a newer title took over the
    /// session. The old title left standing by an open that refused before
    /// it took it down is no start. A chapter entry started when it is the
    /// one that runs (`running`): the active title is its book, before and
    /// after alike when the entry before it was of the same book.
    nonisolated static func started(_ itemId: String, activeBefore: String?, activeAfter: String?,
                                    loading: Bool, running: String? = nil) -> Bool {
        if activeAfter == itemId || running == itemId || loading { return true }
        guard let activeAfter else { return false }
        return activeAfter != activeBefore
    }

    /// Whether the way back reached the earlier title: only when it is the
    /// one opened. Otherwise it goes back on its list and the orders stay,
    /// where an opening that failed lost it and moved the orders.
    nonisolated static func wentBack(opened: String?, to previous: String) -> Bool { opened == previous }

    /// What starting a title does to the lists: a start that brings no
    /// context of its own ends the old one, and whatever you START playing
    /// leaves both lists (audiobooks, podcasts and music alike). Called where
    /// the open stands (`start`, and the shortcut for the title already
    /// open), never before a refusal, a failed fetch or an overtaken open.
    /// An order of Up Next leaves its list only at its title's first
    /// progress (`titleProgressed`): a stream that fails before it stays.
    private func takeOver(_ id: String, preservesContext: Bool) {
        goneOnFrom = nil
        dropHeardChapters()
        if !preservesContext { context.clear() }
        if orders.contains(id) {
            pendingOrder = (id, isAdvancing)
            context.remove(id)
        } else {
            leaveBothLists(id)
        }
        // A new title ends a running chapter entry; the open of a chapter
        // and the restore set it again after this (`watchEntry`).
        orders.running = nil
    }

    /// What starts or finishes leaves BOTH lists, the orders and the
    /// context: the running title is never in either ("launchpad, not
    /// playlist"), and what already ran is never offered again. The start
    /// and the end call this one door, so the invariant is written once.
    /// The one exception is a running chapter entry: it stays in the orders
    /// until its end, hidden from every list (`PlayQueue.shownIds`).
    private func leaveBothLists(_ id: String) {
        orders.remove(id)
        context.remove(id)
        context.leftUpNext(id)
    }

    /// A chapter entry: the book opens, the entry leaves the context and
    /// stays in Up Next until its end, playback starts in the chapter
    /// (`ChapterEntryRules.startPoint`) and runs to the chapter's end, where
    /// the next entry starts and the book stays unheard. The book's one
    /// position moves with it, through the backward guard. An open
    /// that does not stand, or a book without that chapter any more, leaves
    /// the entry where it was and plays nothing.
    private func openChapter(entryId: String, bookId: String, startMs: Int,
                             autoplay: Bool, preservesContext: Bool, origin: OpenOrigin) async {
        let mark = asks, asked = origin == .gesture && bookId != advancingTo
        let before = activeItem?.id
        let named: LibraryItem?
        if let resolveBook { named = await resolveBook(bookId) } else { named = await session.resolveItem(forId: bookId) }
        guard let book = named else {
            Logger.player.notice("CHAPTER entry not opened, its book does not resolve: entry=\(entryId, privacy: .private(mask: .hash))")
            return
        }
        // A chapter that follows by itself gives way only to a title that
        // stands or loads: a wish that still waits opens over it later.
        let stands = asked ? isNewestAsk(mark) : mark == asks || (activeItem?.id == before && !isLoading)
        guard stands else {
            Logger.player.notice("CHAPTER entry dropped, something else was asked for while its book resolved: entry=\(entryId, privacy: .private(mask: .hash))")
            return
        }
        // A book that stands here unbuilt is not loaded by the open below.
        let stoodUnbuilt = activeItem?.id == bookId && viewModel?.needsLoadAgain == true
        await open(item: book, autoplay: false, preservesContext: preservesContext, origin: origin)
        guard Self.jumpStands(opened: bookId, active: activeItem?.id, loaded: viewModel?.item?.id),
              let model = viewModel else {
            Logger.player.notice("CHAPTER entry not opened, the book does not stand: entry=\(entryId, privacy: .private(mask: .hash))")
            return
        }
        if stoodUnbuilt {
            await model.loadAgainIfUnbuilt()
            guard model === viewModel else { return }
        }
        // The load built nothing and said so: the entry stays in Up Next.
        guard !model.needsLoadAgain else { return }
        // A chain plays the chapter the book's position holds now, a single
        // entry its own chapter.
        guard let chapter = ChapterEntryRules.playChapter(entryId: entryId, chapters: model.chapters,
                                                          bookPosition: model.currentTime) else {
            Logger.player.notice("CHAPTER entry names no chapter of the book, it stays: entry=\(entryId, privacy: .private(mask: .hash)) chapters=\(model.chapters.count)")
            return
        }
        let starts = await model.startChapterEntry(chapter)
        // Another title may have taken the session during the jump and the
        // write of the stand: its lists are not this entry's any more.
        guard viewModel === model, !model.isStopped else {
            Logger.player.notice("CHAPTER entry overtaken before it played: entry=\(entryId, privacy: .private(mask: .hash))")
            return
        }
        // Its file cannot be loaded, which is said: nothing plays, and the
        // entry stays where it was.
        guard starts else { return }
        // The entry stays in Up Next until its end, so a restart finds it;
        // only the context forgets it now.
        context.remove(entryId)
        watchEntry(entryId, chapter: chapter, model: model)
        if autoplay { await model.playWithServerCheck() }
    }

    /// The one watch of a running chapter entry, for the open and the
    /// restore alike: the queue learns which entry plays and hides it from
    /// every list and from the advance; a jump out of the chapter takes the
    /// entry out of Up Next, and its end starts what follows.
    private func watchEntry(_ entryId: String, chapter: ABSChapter, model: PlayerViewModel) {
        orders.running = entryId
        // Every end of the entry in the player, a stop or the end of the
        // session among them, makes it visible again unless another entry
        // runs by then; the entry stays in Up Next, it was not heard to its end.
        model.onChapterEntryEnd = { [weak self] in
            guard let self, self.orders.running == entryId else { return }
            self.orders.running = nil
        }
        let finishes = ChapterEntryRules.finishesBook(entryId: entryId, chapter: chapter, chapters: model.chapters)
        model.watchChapterRange(chapter, finishesBook: finishes, onLeave: { [weak self, weak model] in
            guard let self, let model, model === self.viewModel else { return }
            self.orders.running = nil
            self.leaveBothLists(entryId)
        }, onEnd: { [weak self, weak model] in
            guard let self, let model, model === self.viewModel else { return }
            self.chapterRangeEnded(entryId, chapter: chapter, model: model)
        })
    }

    /// Puts ONE chapter of a book at the end of Up Next (`AddChapterRule.next`):
    /// the chapter of the stand, or the one after the last added. The
    /// chapters are the known ones; a book whose chapters no list carries
    /// has its detail asked first. A book with fewer than two chapters, or
    /// none left to add, says so. The stand is the rows' one
    /// (`BookChapterSource.position`), or the card's (`known`) when the card
    /// lies outside the loaded lists.
    func addChapter(bookId: String, title: String, known: Double? = nil) async {
        var chapters = bookChapters.chapters(of: bookId)
        if chapters == nil {
            do {
                let detail: LibraryItemDetail
                if let readChapterDetail { detail = try await readChapterDetail(bookId) } else { detail = try await session.chapterDetail(bookId) }
                let read = ChapterModel.resolved(detail: detail).chapters
                bookChapters.note(read, of: bookId)
                chapters = read
            } catch {
                Logger.player.notice("CHAPTER not added, the detail failed: \(FailureReason.of(error), privacy: .public)")
                sayOpenFailure(ErrorSentence.of(error), cause: .unknown, title: title, itemId: bookId)
                return
            }
        }
        guard let chapters, chapters.count >= 2 else {
            sayOpenFailure(String(localized: "This book has no chapters to go through one by one."), cause: .unknown, title: title, itemId: bookId)
            return
        }
        guard let next = AddChapterRule.next(bookId: bookId, chapters: chapters,
                                             position: bookChapters.position(of: bookId, known: known),
                                             queue: orders.ids) else {
            Logger.player.notice("CHAPTER not added, none left to add")
            sayOpenFailure(String(localized: "No chapter follows from here."), cause: .unknown, title: title, itemId: bookId)
            return
        }
        orders.playLast(ItemNamespace.chapterEntryId(bookId: bookId, startMs: ChapterEntryRules.ms(next.start)))
    }

    /// A chapter waiting in Up Next that the book has been heard past falls
    /// out (`AddChapterRule.heard`); the one that plays now stays.
    func dropHeardChapters() {
        let heard = orders.ids.filter { id in
            guard id != orders.running, let entry = ItemNamespace.chapterEntry(id),
                  let chapters = bookChapters.chapters(of: entry.bookId) else { return false }
            return AddChapterRule.heard(entryId: id, chapters: chapters,
                                        bookPosition: bookChapters.position(of: entry.bookId))
        }
        guard !heard.isEmpty else { return }
        Logger.player.notice("CHAPTER heard entries leave Up Next: \(heard.count, privacy: .public)")
        heard.forEach { orders.remove($0) }
    }

    /// The end of a chapter entry's range: the book pauses at the chapter's
    /// end, which writes its position like any pause, the entry leaves Up
    /// Next and a chain's next chapter joins its end, and what follows
    /// starts, as at the end of a title. The book is not heard.
    private func chapterRangeEnded(_ entryId: String, chapter: ABSChapter, model: PlayerViewModel) {
        Logger.player.notice("CHAPTER entry ends at the chapter's end, the next entry starts")
        if model.isPlaying {
            // Nobody's pause: a start that waits stays the newest wish,
            // unless a sleep ends here too.
            let sleeps = Self.sleepEndsWithTitle(untilChapterEnd: model.sleepUntilChapterEnd,
                                                 untilTrackEnd: model.sleepUntilTrackEnd)
            let waits = !sleeps && isNewestAsk(asks)
            model.pause(caller: "chapter entry ends")
            if waits { askedUnder = waitWindow }
        }
        orders.running = nil
        orders.chapterEnded(entryId, chapters: model.chapters, played: chapter)
        advanceAfterFinish(finishedItemId: entryId)
    }

    /// The advance at a title's end, shared by the real end-of-item handler
    /// and the manual "mark as played": the finished item leaves the lists,
    /// then the next playable item starts.
    /// `resolved` and `leftLists`: a caller that already asked the advance
    /// and left the lists hands that on, so the question is answered once.
    private func advanceAfterFinish(finishedItemId: String, resolved: LibraryItem?? = nil, leftLists: Bool = false) {
        // The next book of a finished series downloads on its switch.
        if MediaFamily.of(finishedItemId) == .book {
            Task { await AudiobookPreloader.run(finished: finishedItemId) }
        }
        dropHeardChapters()
        // Invariant "heard = flies out": the finished item leaves both lists.
        // It was already removed when it started, but a restored-session item
        // (never opened via `open`) would otherwise linger.
        if !leftLists { leaveBothLists(finishedItemId) }
        // The natural finish is a truth change the mounted Continue rows must
        // see WITHOUT a tab switch. One deliberate bump; every surface
        // recomputes through its existing scope/revision.
        PodcastProgressStore.shared.reload()

        // A sleep until the end of the chapter or track ends here when the
        // title ends before its own tick saw the boundary.
        if let model = viewModel, Self.sleepEndsWithTitle(untilChapterEnd: model.sleepUntilChapterEnd,
                                                          untilTrackEnd: model.sleepUntilTrackEnd) {
            model.cancelSleepTimer()
            if model.isPlaying { model.pause(caller: "sleep ends with the title") }
            Logger.player.notice("SLEEP ends with the title, nothing opens after it")
            return
        }

        // The WHOLE cascade (orders, context, medium continuation) is the
        // ONE rule shared with the player's what-plays-next line. The jump
        // preserves the context: an advance is consumption, never a fresh
        // user intent.
        guard let next = resolved ?? resolveAdvance(after: finishedItemId) else {
            reloadMusopen(after: finishedItemId)
            return
        }
        // The list starts again: its rest is the whole list after its first title.
        if context.ids.isEmpty, AppStorageKeys.musicRepeatModeValue == .all, next.id == context.whole.first {
            context.replace(ids: Array(context.whole.dropFirst()), source: context.sourceTitle, whole: context.whole)
        }
        Task { await self.advance(to: next) }
    }

    /// A Musopen movement ended and nothing follows: read the catalog once
    /// and ask the advance again (`MusopenReload`), unless another title
    /// began meanwhile.
    private func reloadMusopen(after finishedId: String) {
        guard MusopenCoverArt.applies(to: finishedId), activeItem?.id == finishedId,
              let title = activeItem?.title else { return }
        Task {
            var found: LibraryItem?
            _ = await MusopenReload.run(
                title: title, readToEnd: MusopenLoader.musopenReadToEnd,
                read: { [weak self] in
                    guard let self else { return false }
                    return await self.musopenPrefetch.result { await MusopenLoader.readsToEnd() }
                },
                stillEnded: { [weak self] in
                    guard let self else { return false }
                    return !self.isChangingTitle && (self.activeItem?.id ?? finishedId) == finishedId
                        && self.viewModel?.isPlaying != true
                },
                resolve: { [weak self] in
                    found = self?.resolveAdvance(after: finishedId)
                    return found?.id
                },
                start: { [weak self] _ in
                    if let found { await self?.advance(to: found) }
                },
                log: { Logger.player.notice("\($0, privacy: .public)") })
        }
    }

    /// Watches a model this run attached; the last four are kept, an older
    /// one was stopped long before.
    private func watchForSoundWithoutBar(_ model: PlayerViewModel) {
        let watch = model.$isPlaying.removeDuplicates().dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.listenForSoundWithoutBar() } }
        builtModels.append((WeakPlayerModel(model: model), watch))
        if builtModels.count > 4 { builtModels.removeFirst() }
    }

    /// One line per model that sounds while the bar shows no session for it.
    private func listenForSoundWithoutBar() {
        let stray = builtModels.lazy.compactMap(\.model.model).first {
            SoundWithoutBar.strays(isPlaying: $0.isPlaying, isSession: $0 === self.viewModel,
                                   hasTitle: self.activeItem != nil)
        }
        guard let stray else { soundWithoutBarSaid = nil; return }
        guard soundWithoutBarSaid != ObjectIdentifier(stray) else { return }
        soundWithoutBarSaid = ObjectIdentifier(stray)
        Logger.player.error("PLAYER sound without bar vm=\(PlaybackClaimSync.instanceTag(stray), privacy: .public) session=\(stray === self.viewModel ? "this" : (self.viewModel.map { PlaybackClaimSync.instanceTag($0) } ?? "none"), privacy: .public) title=\(self.activeItem == nil ? "none" : "set", privacy: .public) loading=\(self.isChangingTitle)")
    }

    /// Opens what the end of a title resolved. A title that does not start
    /// ends nothing: its open said why, it is passed (`passesUnopened`) and
    /// the advance goes on to the one after it, at most `unstartedSkipLimit`
    /// in a row. Measured: one dead catalogue title ended a shuffle with
    /// seven titles left, and the mini player with it.
    private func advance(to first: LibraryItem) async {
        isAdvancing = true
        defer { isAdvancing = false }
        await Self.advance(from: first, limit: Self.unstartedSkipLimit,
                           open: { item in
                               let before = self.activeItem?.id, asked = self.asks
                               let title = ItemNamespace.bookOrSelf(item.id)
                               self.advancingTo = title
                               await self.open(item: item, preservesContext: true)
                               if self.advancingTo == title { self.advancingTo = nil }
                               // The person asked for another title meanwhile:
                               // this one did not fail, it keeps its place in
                               // the lists, and nothing follows it by itself.
                               if self.asks != asked { return true }
                               // Started, or a newer open owns the session.
                               return Self.started(item.id, activeBefore: before, activeAfter: self.activeItem?.id,
                                                   loading: self.isLoading, running: self.orders.running)
                           },
                           leave: { self.passesUnopened($0) },
                           after: { self.resolveAdvance(after: $0) })
    }

    /// A title the advance could not open. The server may answer again, so an
    /// order the person placed stays in Up Next and is passed, as one whose
    /// stream fails (`passesTheOrder`); a title its catalog no longer has, and
    /// one of the playing list, leaves.
    private func passesUnopened(_ id: String) {
        guard orders.contains(id), !DeadCatalogItems.isDead(id) else { return leaveBothLists(id) }
        unstartable.insert(id)
        context.remove(id)
        Logger.player.notice("ADVANCE passes item=\(id, privacy: .private(mask: .hash)): it did not open, it stays in Up Next")
    }

    /// The advance's walk, apart from the session so a witness can drive
    /// it: open, and on a title that did not start, leave it and open the
    /// one after it until one starts, none follows or `limit` titles in a
    /// row did not start. Answers the ids that did not start.
    @discardableResult
    static func advance(from first: LibraryItem, limit: Int,
                        open: (LibraryItem) async -> Bool,
                        leave: (String) -> Void,
                        after: (String) -> LibraryItem?) async -> [String] {
        var next = first
        var unstarted: [String] = []
        while !(await open(next)) {
            unstarted.append(next.id)
            leave(next.id)
            guard unstarted.count < limit else {
                Logger.player.notice("ADVANCE stops: \(unstarted.count) titles in a row did not start")
                return unstarted
            }
            guard let following = after(next.id) else { return unstarted }
            Logger.player.notice("ADVANCE skips unstarted item=\(next.id, privacy: .private(mask: .hash)) next=\(following.id, privacy: .private(mask: .hash))")
            next = following
        }
        return unstarted
    }

    /// The ONE resolution of "what plays after this title". The advance
    /// OPENS its answer, the player line NAMES it; both call this, so the
    /// line can never promise something the end would not play.
    /// `saysNone`: an end writes a line when no entry can start; the line of
    /// the player asks often and writes none.
    func resolveAdvance(after finishedId: String, natural: Bool = true, saysNone: Bool = true) -> LibraryItem? {
        #if DEBUG
        _testAdvanceQuestions += 1
        #endif
        let inputs = advanceInputs()
        let queueIds = inputs.queueIds
        let contextIds = inputs.contextIds
        let offline = inputs.offline
        // Stage 3 answers ITEMS (binge/series providers); the pure rule
        // speaks ids. The memo carries the resolved items across.
        var memo: [String: LibraryItem] = [:]
        let hit = PlaybackAdvance.resolveNext(
            after: finishedId,
            queueIds: queueIds,
            contextIds: contextIds,
            isPlayable: inputs.isPlayable,
            resolves: inputs.resolves,
            isPodcast: ItemNamespace.isPodcastEpisode,
            bingeNext: { id in
                guard let item = PodcastAutoContinue.next(after: id) else { return nil }
                memo[item.id] = item
                return item.id
            },
            workNext: { id in
                guard let item = FreeCatalogProvider.shared.nextMovement(after: id) else { return nil }
                memo[item.id] = item
                return item.id
            },
            seriesEnabled: ChapterEntryRules.seriesMayFollow(finishedId, enabled: AppStorageKeys.autoPlayNextInSeriesValue),
            seriesNext: { [weak self] id in
                guard let item = self?.nextInSeriesProvider?(id) else { return nil }
                memo[item.id] = item
                return item.id
            })
        // Repeat in music decides before the usual way on: the same song,
        // or what was started from its first title when nothing follows.
        let step = RepeatRule.step(
            mode: AppStorageKeys.musicRepeatModeValue,
            isMusic: RemoteCommandRule.kind(forItem: finishedId, markedForm: ListeningStore.startedForm(finishedId)) == .songs,
            natural: natural, cascadeFound: hit != nil, wholeCount: context.whole.count)
        switch step {
        case .same: return inputs.item(finishedId) ?? (activeItem?.id == finishedId ? activeItem : nil)
        case .restart: return context.whole.first.flatMap(inputs.item)
        case .cascade: break
        }
        guard let hit else {
            // The end has a REASON, and it is told apart: empty lists are
            // normal, entries that cannot start now are a finding.
            if saysNone, !queueIds.isEmpty || !contextIds.isEmpty {
                Logger.library.notice("ADVANCE ends: orders=\(queueIds.count) context=\(contextIds.count), none playable (offline=\(offline))")
            }
            return nil
        }
        return memo[hit.id] ?? inputs.item(hit.id)
    }

    /// What both resolutions read: the orders, the context, and the questions
    /// every candidate answers. One place, so the skip and the end of a
    /// title cannot read different lists.
    private func advanceInputs() -> (queueIds: [String], contextIds: [String], offline: Bool,
                                     isPlayable: (String) -> Bool, resolves: (String) -> Bool,
                                     item: (String) -> LibraryItem?) {
        let offline = !isOnline()
        let bookChapters = self.bookChapters
        let downloads = DownloadManager.shared
        return (orders.shownIds, context.shownIds, offline,
                // A stream that failed before it played is passed for the process.
                { !self.unstartable.contains($0)
                    && MediaAvailability.canPlayNow(isConnected: !offline,
                                                    isDownloaded: downloads.isDownloaded(itemId: $0)) },
                // Resolution on demand: a catalogue id and a music server song
                // are self-describing (`SyncCarried.resolvesOnDemand`), the
                // session cache is only a shortcut; `open` fetches the detail.
                // A chapter entry resolves through its book and its chapter.
                { id in
                    let bookId = ItemNamespace.bookOrSelf(id)
                    guard self.known(bookId) != nil else { return false }
                    return ChapterEntryRules.resolves(id, bookChapters: bookChapters.chapters(of: bookId) ?? [],
                                                      bookPosition: bookChapters.position(of: bookId))
                },
                { self.known($0) })
    }

    /// What plays after the ACTIVE title, for the player line. Same rule,
    /// no consumption.
    func upNextPreview() -> LibraryItem? {
        // A live stream has no end, and a chapter entry ends as itself.
        guard let active = activeItem, viewModel?.isLiveStream != true else { return nil }
        return resolveAdvance(after: orders.running ?? active.id, saysNone: false)
    }

    /// Mark the ACTIVE item as played AS IF it ended naturally.
    /// Playback stops (its progress is finalized as finished so the stop's final
    /// sync writes "finished", not the current position) and the auto-continue
    /// logic advances to the next item (or the session just ends if there is
    /// none). A NON-active item is a no-op here: the callers already drop it from
    /// the queue themselves, and advancing would interrupt whatever is playing.
    ///
    /// When something follows, the stopped session stays on screen until the
    /// next open replaces it, as at a natural end: the full player closes on
    /// an empty session, and marking a title from inside it must hand over
    /// to the next one, not close.
    func markPlayedAndAdvance(itemId: String) {
        guard activeItem?.id == itemId, let vm = viewModel else { return }
        vm.finalizeAsFinished()
        vm.stop()
        // Out of both lists FIRST, so the question below never answers the
        // finished title itself.
        leaveBothLists(itemId)
        // One answer to the question, handed on: the end of the title asked
        // and left the lists a second time.
        // A sleep until the end of the chapter or track is fulfilled by the
        // end of the title: nothing follows it.
        let sleeps = Self.sleepEndsWithTitle(untilChapterEnd: vm.sleepUntilChapterEnd, untilTrackEnd: vm.sleepUntilTrackEnd)
        if sleeps { Logger.player.notice("SLEEP ends with the title marked as played, nothing opens after it") }
        let next = sleeps ? nil : resolveAdvance(after: itemId)
        if next == nil {
            viewModel = nil
            activeItem = nil
        }
        advanceAfterFinish(finishedItemId: itemId, resolved: .some(next), leftLists: true)
    }

    /// The title a skip goes to: the first entry of the orders that can start
    /// now, else the first of the context, by the same rule as the end of a
    /// title (`PlaybackAdvance.next`). The context is where a shuffled list
    /// or an album started song by song keeps its rest; reading only the
    /// orders made "next song" do nothing there. Offline only downloaded
    /// entries are candidates (an undownloaded handoff would be rejected
    /// mid-transition and read like a crash); entries that do not resolve
    /// are skipped.
    /// `waiting` is the title a press before this one opens; it is passed.
    private func nextPlayableTitle(after waiting: String?) -> (item: LibraryItem, keepsContext: Bool)? {
        let inputs = advanceInputs()
        guard let hit = PlaybackAdvance.next(queueIds: inputs.queueIds.filter { $0 != waiting },
                                             contextIds: inputs.contextIds.filter { $0 != waiting },
                                             isPlayable: inputs.isPlayable, resolves: inputs.resolves),
              let item = inputs.item(hit.id) else {
            // The end has a REASON, and it is told apart: empty lists are
            // normal, entries that cannot start now are a finding.
            if !inputs.queueIds.isEmpty || !inputs.contextIds.isEmpty {
                Logger.library.notice("SKIP ends: orders=\(inputs.queueIds.count) context=\(inputs.contextIds.count), none playable (offline=\(inputs.offline))")
            }
            return nil
        }
        return (item, hit.origin == .context || context.leftByBack.contains(hit.id))
    }

    /// Whether no title is open and none is on its way: an open names its
    /// title only after the download scan and the network question.
    private var nothingOpens: Bool { viewModel == nil && activeItem == nil && openGate.openingItemId == nil }

    /// Restores the last played session on app start. Paused, so nothing plays
    /// by itself. The book appears right in the mini-player. Called from the
    /// library once the list is available (so we have the matching LibraryItem).
    func restoreLastSession(from entries: [LibraryEntry]) async {
        guard nothingOpens else { return }
        guard let lastId = AppStorageKeys.lastPlayedItemIdValue else { return }
        guard choices().settles() else {
            Logger.player.notice("STANDBY restore held: the choices are still those of another sync account")
            return
        }
        // The mini player offers NOTHING that is
        // finished by its own knowledge. The continue rule, applied to the
        // standby. Judged by the NUMBERS (the one derived finished rule),
        // never only a flag; an empty standby is honest. The event gate is
        // untouched. This path still writes no position.
        if Self.standbyCountsAsFinished(ListeningStore.mark(lastId)) {
            clearStandbyAsHeard(lastId)
            Logger.player.notice("STANDBY cleared: \(LogId.of(lastId), privacy: .public) counts as finished")
            return
        }
        if let item = await resolveStandbyItem(lastId, entries: entries, allowsShowNewest: true) {
            // The answer can take the server's time: a title opened meanwhile
            // is the person's, and the restore opens nothing over it.
            guard nothingOpens else {
                Logger.player.notice("STANDBY restore dropped: another title was opened while \(lastId, privacy: .private(mask: .hash)) resolved")
                return
            }
            guard isStillTheLastTitle(lastId) else { return }
            await open(item: item, autoplay: false, preservesContext: true, origin: .restore)
            // A book that played as a chapter entry before the restart plays
            // as that entry again, when it still heads Up Next and its
            // chapter holds the restored position.
            if let model = viewModel, model.item?.id == item.id,
               let found = ChapterEntryRules.restoredEntry(queueIds: orders.ids, bookId: item.id,
                                                           position: model.currentTime, chapters: model.chapters) {
                Logger.player.notice("CHAPTER entry restored at the head of Up Next")
                model.playsChapterEntry = true
                watchEntry(found.entryId, chapter: found.chapter, model: model)
            }
        }
    }

    /// The start of a launch, the same for the app's library and for the
    /// car started alone: the stored library first and the last session
    /// paused from it, then the network load and the restore again for a
    /// title only the fresh list names. A session already open stays.
    func restoreAtColdStart(library: LibraryViewModel) async {
        if library.entries.isEmpty {
            await library.showCachedLibraryIfAvailable()
            await restoreLastSession(from: library.entries)
            await library.loadLibrary()
        }
        await restoreLastSession(from: library.entries)
    }

    #if DEBUG
    /// Witness only: answers a title in place of the chain below, and may
    /// let another title in while it does.
    var _testStandbyAnswer: (@MainActor (String) async -> LibraryItem?)?
    #endif

    /// The standby pointer's resolution chain, shared by the start restore,
    /// the live refresh, the play on a foreign claim and the door that
    /// continues listening (`resume`). Every exit writes one line: what was
    /// asked, what was taken, by which rung.
    func resolveStandbyItem(_ lastId: String,
                            entries: [LibraryEntry] = [],
                            allowsShowNewest: Bool) async -> LibraryItem? {
        #if DEBUG
        if let _testStandbyAnswer { return await _testStandbyAnswer(lastId) }
        #endif
        // Podcast episodes resolve through the subscriptions' episode index,
        // which loads asynchronously at startup. Wait for it, otherwise a
        // cold-start restore of a podcast episode races the disk load.
        if ItemNamespace.isPodcastEpisode(lastId) {
            await PodcastSubscriptions.shared.ensureLoaded()
        }
        let (item, via) = await standbyLadder(lastId, entries: entries, allowsShowNewest: allowsShowNewest)
        Logger.player.notice("STANDBY open claim=\(LogId.of(lastId), privacy: .public) resolved=\(LogId.of(item?.id ?? "none"), privacy: .public) via=\(via, privacy: .public)")
        return item
    }

    private func standbyLadder(_ lastId: String, entries: [LibraryEntry],
                               allowsShowNewest: Bool) async -> (LibraryItem?, String) {
        // The last played item can come from ANY source. The loaded library
        // list answers first (it carries the freshest progress), then THE
        // resolver of the session: the seam, and a detail fetch for an id
        // the session cache does not carry (sub: albums and songs). A
        // successful open() re-writes lastItemKey, healing a stale value.
        if let item = entries.first(where: { $0.id == lastId })?.item { return (item, "library") }
        if let item = await session.resolveItem(forId: lastId) { return (item, "seam") }
        guard ItemNamespace.isRSS(lastId) else { return (nil, "none") }
        let subscriptions = PodcastSubscriptions.shared
        // The same episode followed here under another feed key (the show
        // moved hosts, a premium twin): the twin is the same episode.
        if let twin = subscriptions.twinEpisode(of: lastId, showTitle: PodcastShowSources.knownTitle(forShowId: PodcastIdentity.showId(ofEpisode: lastId) ?? "")),
           let item = await session.resolveItem(forId: twin) {
            return (item, "twin")
        }
        guard let showId = Self.showId(forEpisodeId: lastId),
              let show = subscriptions.shows.first(where: { $0.id == showId }) else { return (nil, "none") }
        // The show is followed here, the episode not fetched yet (the other
        // device refreshed first): one fetch of that feed names it.
        var fetched: LibraryItem?
        if let url = PodcastFeedAddress.requestURL(show.feedURL) {
            fetched = await Self.fetchedEpisode(lastId, showId: showId, from: url, into: subscriptions)
        }
        // Not in the feed: the show's older episodes, the same way the
        // person's "load more" goes, before anything is called missing.
        if fetched == nil, let added = await subscriptions.loadFullHistory(showId: showId), added > 0,
           let found = subscriptions.episode(guid: lastId) {
            return (podcastLibraryItem(show: found.show, episode: found.episode), "history")
        }
        let items = show.episodes.map { podcastLibraryItem(show: show, episode: $0) }
        let newest = items.max(by: { ($0.addedAt ?? 0) < ($1.addedAt ?? 0) })
        return Self.standbyTail(fetched: fetched, showNewest: newest, allowsShowNewest: allowsShowNewest)
    }

    /// The episode as one fetch of its show's feed names it; nil when the
    /// feed does not. `fetch` is a seam for the witness.
    static func fetchedEpisode(_ episodeId: String, showId: String, from url: URL, into subscriptions: PodcastSubscriptions,
                               fetch: (URL) async -> PodcastShow? = { await PodcastSubscriptions.fetchAndParse(feedURL: $0) })
        async -> LibraryItem? {
        guard let fresh = await fetch(url) else { return nil }
        let fetched = fresh.episodes.first(where: { $0.guid == episodeId }).map { podcastLibraryItem(show: fresh, episode: $0) }
        // What the fetch found goes into the stock the resolver reads,
        // so the open that follows asks the network no second time.
        // Measured: the ladder found the episode, the resolver did not,
        // and the iPad showed an error for an episode it had in hand.
        if fetched != nil { await subscriptions.absorb(fresh, showId: showId) }
        return fetched
    }

    /// The tail of the ladder, pure. The fetched episode is the episode. A
    /// neighbour (the show's newest) is taken ONLY by the start restore,
    /// for an episode that left a rotating feed; the mirror and the play on
    /// a foreign claim never take one (otherwise the takeover plays the
    /// episode next to the one the other device played).
    nonisolated static func standbyTail(fetched: LibraryItem?, showNewest: LibraryItem?,
                                        allowsShowNewest: Bool) -> (LibraryItem?, String) {
        if let fetched { return (fetched, "feed") }
        if allowsShowNewest, let showNewest { return (showNewest, "show-newest") }
        return (nil, "none")
    }

    /// The claim this device could not name, for the mini player's line.
    @Published private(set) var claimNotKnownHere: String?

    /// Play in the mini player: while another device plays something else,
    /// the tap opens EXACTLY that episode at the claim's stand; otherwise
    /// it toggles the session on the bar.
    func miniPlayTapped(_ viewModel: PlayerViewModel) {
        let action = PlaybackClaimRules.miniPlayAction(
            claim: PlaybackClaimSync.shared.hint, ownDeviceId: SyncHistoryStore.deviceId,
            ownLast: PlaybackClaimSync.shared.lastOwnClaim,
            ownItemId: viewModel.item?.id, isPlaying: viewModel.isPlaying,
            nowMs: Date().timeIntervalSince1970 * 1000)
        switch action {
        case .toggle:
            viewModel.togglePlayPause()
        case .openClaim(let itemId):
            Task { await self.playForeignClaim(itemId) }
        }
    }

    /// What a wait of the coordinator remembers and asks again after
    /// (`WaitWindow`): the open title, its player and the holds it saw.
    var waitWindow: WaitWindow {
        WaitWindow(itemId: activeItem?.id, player: viewModel.map(ObjectIdentifier.init), holds: viewModel?.holds ?? 0)
    }

    /// Opens the claimed episode through the ladder without the neighbour
    /// rung; an episode this device cannot name is said, not replaced. A
    /// title opened or asked for, a pause or a stop while it resolves wins
    /// over it.
    func playForeignClaim(_ itemId: String) async {
        claimNotKnownHere = nil
        let before = waitWindow
        let mark = askToStart()
        if let item = await resolveStandbyItem(itemId, allowsShowNewest: false) {
            guard WaitWindow.stillStands(before, waitWindow), isNewestAsk(mark) else {
                Logger.player.notice("CLAIM open dropped: another title, a pause or a stop came while it resolved")
                return
            }
            await open(item: item, autoplay: true, origin: .gesture)
        } else {
            claimNotKnownHere = itemId
        }
    }

    /// Under the MIRROR rule two devices at rest show the SAME piece
    /// within one reconcile beat. A fresher foreign pointer swaps the paused
    /// mini player (the choice family already decided by event time; the
    /// mirror follows), a held pointer that turned finished clears it. Only a
    /// PLAYING session is untouchable (it claims, and its own open-note wins
    /// the merge anyway). Never auto-plays. The finished-clear stays silent
    /// mechanics (each device derives it; the adoption guard is the twin).
    func refreshStandbyFromTruth() async {
        // A pointer still owed to another sync account names their title.
        guard choices().settles() else {
            Logger.player.notice("STANDBY kept: the choices are still those of another sync account")
            return
        }
        let stored = AppStorageKeys.lastPlayedItemIdValue
        let held = activeItem?.id
        // Unknown stamps are not a missing stamp: the standby stays as it is.
        guard let stamps = choiceStamps() else {
            Logger.player.notice("STANDBY kept: the stamps of the choices are not read")
            return
        }
        let verdict = Self.standbyVerdict(
            stored: stored, held: held,
            isPlaying: viewModel?.isPlaying == true,
            ownOpenedAtMs: ownOpenedAtMs,
            foreignStampMs: stamps[lastItemKey],
            heldFinished: held.map {
                Self.standbyCountsAsFinished(ListeningStore.mark($0), openedAtMs: $0 == ownOpenedId ? ownOpenedAtMs : nil)
            } ?? false,
            storedFinished: stored.map { Self.standbyCountsAsFinished(ListeningStore.mark($0)) } ?? false)
        switch verdict {
        case .keep:
            // Every revision passes here, the adoption from the pot and a
            // foreign claim among them: the silent player follows a later
            // stand of its title without a fetch of its own.
            viewModel?.followStoredStand()
            return
        case .clearFinished:
            viewModel?.stop(); viewModel = nil; activeItem = nil
            clearStandbyAsHeard(held)
            Logger.player.notice("STANDBY cleared live: \(LogId.of(held ?? "-"), privacy: .public) counts as finished")
        case .clearTombstone:
            // Foreign tombstone adopted. "nothing on standby" travels.
            viewModel?.stop(); viewModel = nil; activeItem = nil
            Logger.player.notice("STANDBY cleared live: foreign tombstone")
        case .swap(let target):
            // A play or another title that came while the title resolved
            // wins over the swap: asked again after the wait.
            let before = waitWindow
            if let item = await resolveStandbyItem(target, allowsShowNewest: false) {
                guard WaitWindow.stillStands(before, waitWindow), viewModel?.isPlaying != true else {
                    Logger.player.notice("STANDBY swap dropped: a play, a hold or another title came while it resolved")
                    return
                }
                guard isStillTheLastTitle(target) else { return }
                Logger.player.notice("STANDBY swapped live: \(LogId.of(target), privacy: .public)")
                await open(item: item, autoplay: false, origin: .mirror)
            }
        }
    }

    /// Whether a title that took its time to resolve is still the last one of
    /// whoever is signed in now. Another account can come in that time, and
    /// with nothing open no player ends that would say so.
    private func isStillTheLastTitle(_ id: String) -> Bool {
        if choices().settles(), AppStorageKeys.lastPlayedItemIdValue == id { return true }
        Logger.player.notice("STANDBY dropped: \(id, privacy: .private(mask: .hash)) is the last title no more since it was asked for")
        return false
    }

    /// The stamps of the choices, nil while they are not read; a witness
    /// hands in its own.
    var choiceStamps: () -> [String: Double]? = { UserChoiceCloudSync.shared.localStamps() }

    /// The runner of the choices the standby pointer is noted at; a witness
    /// hands in its own.
    var choices: () -> UserChoiceCloudSync = { UserChoiceCloudSync.shared }

    /// What the mirror does, pure. `stored` is the adopted pointer, `held`
    /// the session on the mini player.
    enum StandbyVerdict: Equatable {
        case keep
        case clearFinished
        case clearTombstone
        case swap(String)
    }

    /// The mirror's decision. A PLAYING session is untouchable. A session
    /// this run opened itself is untouchable too, as long as its open is
    /// younger than the adopted foreign pointer's stamp: a start that
    /// still waits for the server is this device's session, not a paused
    /// standby (otherwise the mirror can swap the book against the other
    /// device's episode in the 1.5 s before `play()`, and it never starts).
    nonisolated static func standbyVerdict(stored: String?, held: String?, isPlaying: Bool,
                                           ownOpenedAtMs: Double?, foreignStampMs: Double?,
                                           heldFinished: Bool, storedFinished: Bool) -> StandbyVerdict {
        if isPlaying { return .keep }
        if let held {
            if stored == held { return heldFinished ? .clearFinished : .keep }
            // Own open younger than (or unstamped against) the foreign
            // pointer: the session is this device's, waiting or paused.
            if let ownOpenedAtMs, (foreignStampMs ?? 0) <= ownOpenedAtMs { return .keep }
            // A tombstone is a statement and carries its stamp. Without one
            // nobody said a word about the pointer: the choices went with
            // the sync account before, and the new one names no last title.
            // The title then only leaves once it is finished.
            if stored == nil { return foreignStampMs != nil ? .clearTombstone : heldFinished ? .clearFinished : .keep }
        }
        guard let stored, stored != held else { return .keep }
        guard !storedFinished else { return .keep }
        return .swap(stored)
    }

    /// The moment this run last opened a session itself (ms since 1970);
    /// nil until the first own open.
    private(set) var ownOpenedAtMs: Double?
    /// The title of that opening.
    private var ownOpenedId: String?
    /// The title in the player where the person chose it in this run: opened
    /// it, or lets it play. None for one the start only put there again.
    var ownTitle: String? {
        guard let held = activeItem?.id, held == ownOpenedId || viewModel?.isPlaying == true else { return nil }
        return held
    }

    /// The standby pointer, kept and sent in one move: a value kept here and
    /// not sent leaves the other devices on the old title, a value sent and
    /// not kept leaves this one. Sent first: the note may hand the choices
    /// over to a new sync account, which replaces the pointer kept here and
    /// lays the title heard last to rest with its person.
    /// Answers what both said in between, those of the account the note went
    /// to.
    @discardableResult
    private func setStandbyPointer(_ id: String?) -> (pointer: String?, heardLast: String?) {
        choices().noteScalar(key: lastItemKey, value: id)
        let before = (pointer: AppStorageKeys.lastPlayedItemIdValue, heardLast: AppStorageKeys.heardLastItemIdValue)
        // A start chooses anew: what ended before is no longer the one
        // heard last.
        AppStorageKeys.heardLastItemIdValue = nil
        AppStorageKeys.lastPlayedItemIdValue = id
        return before
    }

    /// The session becomes ours HERE, before any wait for the server. A
    /// gesture notes the pointer and its stamp at once (no revision
    /// burst between here and `play()` may read the adopted foreign
    /// pointer as the fresher truth); the mirror and the restore only take
    /// the item and note nothing, and `ownOpenedAtMs` stays as it was, so a
    /// fresher foreign pointer still swaps a restored, paused standby.
    func beginOwnSession(_ item: LibraryItem, origin: OpenOrigin) {
        // Another title than those of the way back ends the way here.
        if goingBack, !stepsBack.contains(where: { $0.to.id == item.id }) { endTheWayBack() }
        if !goingBack, let previous = activeItem,
           RemoteCommandRule.remembersForBack(leaving: previous.id, starting: item.id,
                                              markedForm: ListeningStore.startedForm(previous.id)) {
            songsBefore.append(previous)
            if songsBefore.count > Self.songsBeforeLimit { songsBefore.removeFirst() }
        }
        activeItem = item
        // A numbered Musopen movement begins the reading of the catalog
        // now, so its end does not wait 6.6 s for it.
        if MusopenCoverArt.applies(to: item.id) {
            musopenPrefetch.begin(title: item.title, readToEnd: MusopenLoader.musopenReadToEnd) {
                await MusopenLoader.readsToEnd()
            }
        }
        guard origin == .gesture else { return }
        ownOpenedAtMs = Date().timeIntervalSince1970 * 1000
        ownOpenedId = item.id
        // What the pointer said before this attempt. The note goes out
        // BEFORE the item is loaded (the other devices must learn of
        // the takeover at the gesture, not when the bytes arrive), and an
        // attempt that fails has to take it back. Otherwise the standby
        // pointer of EVERY device names a title that never played.
        // Only when nothing of this sync account is pending. A gesture that OVERTAKES another
        // would otherwise make the overtaken title into "what stood
        // before", and that title never played either: A plays, a gesture
        // on B moves the pointer, a gesture on C overtakes B, C fails, and
        // the standby of every device would name B.
        // The title heard last goes with it: the start below forgets it,
        // and a failed attempt has to give it back.
        let before = setStandbyPointer(item.id)
        let owner = choices().ownerTurn
        if standbyBeforeOpen?.owner != owner {
            standbyBeforeOpen = (before.pointer.map(HeldStands.UsersTitle.init), before.heardLast.map(HeldStands.UsersTitle.init), owner)
        }
    }

    /// The open stands: the withdrawal has nothing left to take back.
    func confirmOwnSession() { standbyBeforeOpen = nil }

    /// The open failed: the pointer says again what it said before, and
    /// the title heard last is again the one heard last.
    ///
    /// Not nil, which would be a second wrong statement: the title before
    /// is still the honest standby, it was played. Noted again so the other
    /// devices hear the correction, on the same channel that carried the
    /// claim out. Once another sync account owns the choices, the claim
    /// left with the account before and nothing of it is noted here, nor is
    /// the title that person heard last named to the next.
    func withdrawOwnSession() {
        guard let before = standbyBeforeOpen else { return }
        standbyBeforeOpen = nil
        if choices().settledOwnerTurn() == before.owner {
            // The gesture forgot it: what stands here now came since, with
            // another user of a server.
            let since = AppStorageKeys.heardLastItemIdValue
            setStandbyPointer(before.pointer?.id)
            // Somebody else may be signed in at the server of a title since:
            // the other devices hear which one waits, here it waits for its
            // user.
            let places = HeldStands(defaults: AppStorageKeys.store)
            if let title = before.pointer, let user = title.user, title.isHeld {
                places.keepLastTitles(waiting: title.id, heardLast: nil, for: user)
                AppStorageKeys.lastPlayedItemIdValue = nil
            }
            if let title = before.heardLast, let user = title.user, title.isHeld {
                places.keepLastTitles(waiting: nil, heardLast: title.id, for: user)
                AppStorageKeys.heardLastItemIdValue = since
            } else {
                AppStorageKeys.heardLastItemIdValue = since ?? before.heardLast?.id
            }
        } else {
            Logger.player.notice("STANDBY pointer not taken back: another sync account owns the choices")
        }
    }

    /// A title heard to its end leaves the standby (nothing finished is
    /// offered to continue, and the clear notes nothing: each device
    /// derives it), and stays this device's title heard last, which the
    /// idle mini player names.
    private func clearStandbyAsHeard(_ id: String?) {
        AppStorageKeys.lastPlayedItemIdValue = nil
        AppStorageKeys.heardLastItemIdValue = id
    }

    /// The standby question, pure: finished by local knowledge? Duration
    /// unknown = not finished (a standby is only cleared on evidence).
    /// `openedAtMs` is the moment this device opened the title itself, nil
    /// where it did not. A heard title opened again keeps its old mark until
    /// something of it is heard, so only a mark younger than the opening
    /// finishes it; one without a moment (0) is not younger. Where nobody
    /// opened it here, the numbers alone decide.
    nonisolated static func standbyCountsAsFinished(_ mark: ListeningStore.Mark?, openedAtMs: Double? = nil) -> Bool {
        guard let mark, let duration = mark.duration else { return false }
        guard SyncRules.isFinished(currentTime: mark.position, duration: duration) else { return false }
        guard let openedAtMs else { return true }
        return mark.updatedAtMs > openedAtMs
    }

    /// "rss:<feedKey>:<originalGuid>" → the show id "feed:<feedKey>" used by
    /// the subscriptions store. Original guids may contain ':' (URLs), so at
    /// most the first two separators split.
    nonisolated static func showId(forEpisodeId id: String) -> String? {
        let parts = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "rss", !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        return "feed:\(parts[1])"
    }

    /// A server signed out or another one took its place: a player on one
    /// of its titles ends with the mini bar, as when the library view goes,
    /// so it writes no snapshot of that title again. The standby pointer
    /// stays at a sign out, which chooses nothing to hear, so nothing travels;
    /// where another user signs in it rests with the one who left
    /// (`HeldStands.takeLastTitles`).
    /// An open of one of its titles still on its way is withdrawn: after
    /// its next await it finds itself overtaken and builds nothing.
    /// `replaced`: another account holds the source now, so the title's stand
    /// goes neither to the server nor into the queue. `caller` names the end
    /// in the log.
    func endPlayback(ownedBy owns: (String) -> Bool, replaced: Bool = false,
                     caller: String = "its server signed out") {
        if let opening = openGate.openingItemId, owns(opening) {
            openGate.withdraw()
            if replaced {
                loadingModel?.accountReplaced = true
                // The title never played. What waited before it stands again
                // and rests with the user who leaves, where it is theirs.
                withdrawOwnSession()
            }
            stopOvertakenLoad()
            isLoading = false
            saysWithdrawn(opening)
        }
        guard let id = activeItem?.id ?? viewModel?.item?.id, owns(id) else { return }
        if replaced { viewModel?.accountReplaced = true }
        endSession(caller: caller)
    }

    /// Another account of Mär Sync takes the stock of the device, now: the
    /// title in the bar or on its way there belongs to the person before.
    /// Their last word is recorded under them first (`holdForAccountSwitch`);
    /// what of it does not get out waits there and holds nothing up. Then the
    /// player ends, whatever the title, since the next play would begin at
    /// its place and write it into the next account; a title asked for and
    /// not found yet is asked for no more, and the widget lets it go. The
    /// next account's own last title follows with its choices
    /// (`refreshStandbyFromTruth`).
    func endForAnotherAccount() {
        viewModel?.holdForAccountSwitch()
        endPlayback(ownedBy: { _ in true }, caller: "another sync account")
        noteAsk()
        Task { await ContinueRowsWriter.forgetServer({ _ in true }, allRows: true) }
    }

    /// The end of a session with its mini bar: the player stops, and the
    /// title, a sleep timer on its way and the sentence of a failed load go
    /// with it.
    private func endSession(caller: String) {
        viewModel?.stop(caller: caller)
        viewModel = nil
        activeItem = nil
        sleepOnItsWay = nil
        loadError = nil
    }
}
