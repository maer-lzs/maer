// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// What the APP has to do at launch and on every scene change, under a name
/// that says so.
///
/// All of this lived in `LibraryView`: fourteen singleton grips in a view
/// whose actual job is hosting the tabs. It was there for one reason only,
/// that the library happens to be the first screen, and the consequence was
/// that the app's start-up ORDER was a detail of a 1584-line view body and
/// could not be stated, tested or fenced anywhere.
///
/// The order is the point, not the tidiness. It follows the same rule the
/// catalog runs follow: **housekeeping comes after the
/// content the person is waiting for.** The library, the mini-player and a
/// pending resume request go first; queues, services and maintenance follow.
@MainActor
enum AppHousekeeping {

    /// The order of the start: the content the person is waiting for, then
    /// the queues and the services, the maintenance LAST.
    static func start(content: @MainActor () async -> Void, queues: @MainActor () async -> Void,
                      services: @MainActor () async -> Void = { await AppHousekeeping.startServices() },
                      upkeep: @MainActor () -> Void = { AppHousekeeping.maintenance() }) async {
        await content()
        await queues()
        await services()
        upkeep()
    }

    /// Progress and bookmarks that could not be sent last time (the app was
    /// closed offline). Must run BEFORE the sync-status line is refreshed,
    /// which is why it is its own step instead of being folded into the rest.
    /// The queues and the notices are the app's; a test hands in its own.
    static func flushQueues(provider: any AudioProvider, sync: SyncQueue? = nil, bookmarks: BookmarkQueue? = nil,
                            notices: PlaybackNotices? = nil, auth: AuthViewModel? = nil) async {
        let (queue, marks, session) = (sync ?? SyncQueue.shared, bookmarks ?? BookmarkQueue.shared, AppSession.shared)
        // What waits goes out only to the person it is of: a question at
        // the sign-in that failed is asked again, once per pass.
        await (auth ?? session.authViewModel).learnUser()
        // Before the stands go: their pass drops the notes it no longer needs.
        let left = LeftAccounts(defaults: AppStorageKeys.store)
        marks.rejoin(changes: left.changes(.same))
        left.changesTaken()
        // Per entry the provider that owns the id. For an id nobody owns
        // the router answers with a provider that REFUSES, and that one
        // stays out here: an entry without an owner is kept, never offered
        // to anyone.
        await queue.flush(targetFor: session.progressTarget)
        // Songs heard while their music server took no plays. Beside the
        // rest: a thousand of them would keep the bookmarks and the start.
        Task { await sendHeldPlays(to: session.playCountingServers) }
        // A bookmark the server refused for good is said under Notices too,
        // with its book where this device knows it; the sync history that
        // says it as well shows only in builds from Xcode.
        marks.onRefused = { refused in
            (notices ?? session.playerCoordinator.notices).bookmarksRefused(refused.map {
                (itemId: $0.itemId, title: session.libraryItem(forId: $0.itemId)?.media?.metadata?.title)
            })
        }
        await marks.flush(provider: provider)
    }

    /// The plays that wait, to one server after the other.
    static func sendHeldPlays(to servers: [any MusicProvider]) async {
        for server in servers { await server.sendHeldPlays() }
    }

    private static var unlockObserverAttached = false

    /// The first unlock after a restart gives the keychain's device id to a
    /// process that started without it. Returns whether it attached now.
    /// Once per process: the services start from a view's task, which runs
    /// again when the view comes back, and each run attached one more.
    @discardableResult
    static func attachUnlockObserverOnce() -> Bool {
        guard !unlockObserverAttached else { return false }
        unlockObserverAttached = true
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SyncHistoryStore.rereadDeviceIdIfUnknown(by: "first unlock") }
        }
        return true
    }

    /// Does the server have podcast libraries, and the iCloud services.
    static func startServices() async {
        attachUnlockObserverOnce()
        // The podcast tab appears even without local RSS subscriptions
        // (1 request, no full load).
        await AppSession.shared.absPodcastProvider.refreshAvailability()
        // The quota watch stands BEFORE the services and does not depend on
        // any of them. It is the one place that asks why the key-value store
        // changed, and the case worth catching (the channel fills because
        // podcastProgress fills it) must not hang on a service that may be
        // switched off.
        CloudQuotaWatch.shared.start()
        // Reconcile podcast progress via iCloud (across devices).
        pot.start()
        ListeningStatsStore.shared.start()
        // Podcast lists become folders on this device, with or without sync.
        PodcastFolderMigration.run()
        // Books of Continue Listening download on Wi-Fi when the switch is
        // on; finished automatic books go a day later either way.
        Task { await AudiobookPreloader.run() }
        // Same switch, same store, same moment. The playlists travel with the
        // podcast progress or not at all.
        MaerPlaylistCloudSync.shared.start()
        // The travelling user choices (sorts, browse choices, favorites,
        // per-show settings, …). One mechanism, same switch.
        UserChoiceCloudSync.shared.start()
        // Takeover channel: who is playing what (self-pause + hint line).
        PlaybackClaimSync.shared.start()
        // The feed credentials over the service, sealed. The seventh runner
        // starts where the six start; until this line nobody started it,
        // and the page showed a code that carried nothing.
        FeedAuthSync.shared.startIfConfigured(by: "housekeeping")
        // The listen log, the listening history and the places over estimated
        // durations follow the account like the families: enrolled before any sign-in can come, so they hear
        // the change at its moment.
        PodcastListenLog.shared.followAtStart()
        ListenHistory.shared.followAtStart()
        EstimatedPlace.shared.followAtStart()
        // MetricKit feeds only the diagnostics page, so it runs only in
        // builds from Xcode, never in a release build. The gate may ask the
        // App Store for the environment, so in its own task: nothing here
        // waits on the network.
        #if DEBUG
        Task { await MetricReceiver.startIfAllowed() }
        #endif
        // The catalogue stock runs start with the app, not with a page:
        // every collection whose source is on, continuing what an earlier
        // run (or an earlier version) reached, so a page is whole the first
        // time it opens. In their own task: nothing here waits.
        if !Self.catalogRunsMustStaySilent {
            Task { await CatalogStockService.shared.startRuns() }
        }
    }

    /// The podcast pot's iCloud carrier, as the start and both scene
    /// changes reach it: one grip for the file instead of three.
    private static var pot: PodcastCloudSync { PodcastCloudSync.shared }

    /// The test host and the UI harness never reach the catalogues from the
    /// start: a suite that mounts the library would otherwise download a
    /// collection in the middle of a run. The same rule the shared carriers
    /// follow.
    static var catalogRunsMustStaySilent: Bool {
        #if DEBUG
        TestProcess.isUnderTest
        #else
        false
        #endif
    }

    /// Cover cache and the Navidrome id move.
    ///
    /// LAST on purpose. Each hands its work to a background task
    /// straight away, but each ARGUMENT is still built on the main actor, and
    /// they used to stand ahead of `showCachedLibraryIfAvailable`: the person
    /// waited on the cover list of every download before seeing their library.
    /// Nothing here is worth a single frame of that.
    static func maintenance() {
        // Cover maintenance (TTL, size limit, orphaned persistent covers),
        // after the downloads' scan, inside the sweep's own task.
        Artwork.sweep()
        // An export whose share did not close in its run may carry the
        // access of a private feed: it goes at the start, off the main thread.
        Task { await LocalAddress.clearExportsAtStart() }
        // Once per server address: this device's stores take Navidrome's
        // new ids, after the server reported 0.64 or later.
        Task { await NavidromeRekeyRun.runIfDue(by: "maintenance") }
    }

    /// The book server's access could not be read at start (before the first
    /// unlock after a restart): every return reads it again, and once it
    /// reads as signed in the library loads, without a force-quit. The
    /// return is the occasion: a process started before the first unlock
    /// reaches the person only through it.
    static func rereadUnknownAccess(auth: AuthViewModel, load: @escaping @MainActor () async -> Void) {
        guard auth.rereadIfUnknown() else { return }
        Task { await load() }
    }

    /// What a process started before the first unlock could not read, read
    /// again for the car, which has no return of its own.
    static func rereadAfterUnlock() {
        SyncHistoryStore.rereadDeviceIdIfUnknown(by: "first unlock")
        if AccessFollowers.followOnceTheAccessReads(by: "first unlock") {
            Task { await FreeCatalogStore.shared.indexOnceTheAccessReads() }
        }
        let session = AppSession.shared
        rereadUnknownAccess(auth: session.authViewModel) { await session.libraryViewModel.loadLibrary() }
        session.rereadUnknownMusicAccess()
    }

    /// The carriers fetch on the way back. An older service is asked once
    /// more, before the refresh that would otherwise find the rounds
    /// stopped. A test hands in a session and a refresh of its own.
    @discardableResult
    static func refreshCarriersOnReturn(session: MaerSyncSession = MaerSyncCarriers.session,
                                        refresh: @escaping @MainActor () async -> Void = {
                                            await CarrierRefreshers.refreshAll(by: "scene active")
                                        }) -> Task<Void, Never> {
        session.askAgainOnReturn()
        return Task { await refresh() }
    }

    /// The app-level half of a scene change. The VIEW keeps its own half (its
    /// library reload, progress refresh, quick actions), because those need
    /// view state and this does not.
    static func sceneChanged(to phase: ScenePhase) {
        // Drive mode idle-timer discipline: background always releases it.
        // Asked for EVERY phase, `.inactive` included, so it stays outside
        // the two branches below.
        DriveModeController.shared.scenePhaseChanged(active: phase == .active)
        switch phase {
        case .active:
            // The device id the keychain did not give at start is read
            // again: the writers that held send under it.
            SyncHistoryStore.rereadDeviceIdIfUnknown(by: "scene active")
            // First: a sync access unreadable at start is read again, so the
            // pull below already goes over the service.
            if AccessFollowers.followOnceTheAccessReads(by: "scene active") {
                // The index waited on the unknown access; the read decides now.
                Task { await FreeCatalogStore.shared.indexOnceTheAccessReads() }
            }
            // Pull only: coming back is not an occasion to write the pot.
            let stands = pot
            stands.reconcile(pushing: false, caller: "scene active")
            Task { await stands.pull(by: "scene active") }
            // The other CloudKit families (statistics, playlists, choices)
            // fetch here too. The pot's CloudKit carrier is asked twice and
            // fetches once: its refresh coalesces while one is running.
            refreshCarriersOnReturn()
            // Recheck the active sources and reconnect silently. An outage
            // must never require a force-quit to recover.
            let session = AppSession.shared
            session.musicProvider.reconnectIfNeeded()
            // Estimated durations whose read failed are read again.
            Task { await session.playerCoordinator.viewModel?.readRealDurationsAgain(by: "scene active") }
            rereadUnknownAccess(auth: session.authViewModel) { await session.libraryViewModel.loadLibrary() }
            // The music sign-ins the same way: read again while unknown.
            session.rereadUnknownMusicAccess()
            // The cover cap on returning is NOT here: it hangs on the calm
            // gate, and „when is the scrolling calm" is the view's question.
            // A type that is no view and schedules UI work is exactly the
            // layering violation `ScrollCalmFenceTests` counts down, and
            // moving it in here would raise that stock.
        case .background:
            pot.reconcile(caller: "scene background")
            // Re-run the cover-cache cap on backgrounding, not only at
            // launch. Otherwise a long session's cover growth stays uncapped
            // until the next cold start.
            Artwork.sweep()
            // One line per foreign service for the session so far, so a
            // device run brings the numbers of the courtesy rule.
            Task { await HostCourtesy.shared.report() }
        default:
            break
        }
    }
}
