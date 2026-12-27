// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import UIKit
import CarPlay
import CloudKit
import OSLog

/// Central types/signals for "resume" from outside (home-screen quick action,
/// Siri shortcut): both only set a pending flag + notification; the library
/// (owner of list + coordinator) carries it out.
enum ResumeRequest {
    static let quickActionType = "resumeLastBook"
    /// Set by quick action / Siri intent, consumed by the library screen.
    static var pending = false {
        didSet { if pending { askedAt = Date() } }
    }
    /// Specific book requested via Siri ("Play <book>"); takes precedence
    /// over the plain "continue last book" request.
    static var pendingItemId: String? {
        didSet { if pendingItemId != nil { askedAt = Date() } }
    }
    /// When the newest title or continue request was made: one that still
    /// waits after `ResumeAsk.standsAtMost` goes (`ResumeAsk.stillStands`).
    static var askedAt: Date?
    /// A routine requested via Siri or Shortcuts ("Start <routine>"), by
    /// the id of its list.
    static var pendingRoutineId: String?

    /// One caller runs a resume request at a time; a second that comes while
    /// the first waits for its title comes back instead of running it again.
    private static var taken = false
    static func take() -> Bool {
        guard !taken else { return false }
        taken = true
        return true
    }
    static func release() { taken = false }
    /// Runs `work` for the one caller that takes the request, and gives the
    /// request back when it ended, also when it ended early.
    static func whileTaken(_ work: () async -> Void) async {
        guard take() else { return }
        defer { release() }
        await work()
    }

    /// The one way to ask "continue": a later continue replaces a named
    /// title that still waits, so the title heard last starts, not the one
    /// named earlier.
    static func askContinue() {
        pendingItemId = nil
        pending = true
    }

    /// Ends a routine request that waits for its list. A later request
    /// ends it (the routine's intent clears the others when it sets its
    /// own, so one beside it came later), and so does leaving the
    /// foreground: an old request must not start hours later at some
    /// change of the lists.
    static func endRoutineWait(_ reason: String) {
        guard let id = pendingRoutineId else { return }
        pendingRoutineId = nil
        Logger.library.notice("ROUTINE request \(LogId.of(id), privacy: .public) stops waiting: \(reason, privacy: .public)")
    }

    /// What the library does with the requests that stand.
    nonisolated enum Order: Equatable {
        /// Only a routine is asked: it starts or waits for its list.
        case routine(String)
        /// A title or "continue" is asked; `endsRoutine` when a routine
        /// waits beside it, which then gave way to the later request.
        case resume(endsRoutine: Bool)
        case nothing
    }

    /// The order of the requests. The routine's intent clears the others
    /// when it sets its own, so a request beside a routine came later.
    nonisolated static func order(routineId: String?, pending: Bool, itemId: String?) -> Order {
        let asksResume = pending || itemId != nil
        if let routineId, !asksResume { return .routine(routineId) }
        return asksResume ? .resume(endsRoutine: routineId != nil) : .nothing
    }

    /// The requests that stand, by kind, for the line of the one that
    /// replaces them; nil when none stands.
    nonisolated static func standing(routineId: String?, pending: Bool, itemId: String?) -> String? {
        let kinds = [routineId.map { "routine \(LogId.of($0))" }, itemId == nil ? nil : "title", pending ? "continue" : nil]
            .compactMap { $0 }
        return kinds.isEmpty ? nil : kinds.joined(separator: ", ")
    }
}

/// Same shape for "open what the message was about": the tap only leaves a
/// pending target + a signal, the library carries it out. One mechanism for
/// every outside trigger. Quick action, Siri, widget, notification.
@MainActor
enum PodcastOpenRequest {
    static var pending: NewEpisodeDigest.Target?
}

extension Notification.Name {
    static let resumeLastBookRequested = Notification.Name("resumeLastBookRequested")
    static let podcastNewEpisodesTapped = Notification.Name("podcastNewEpisodesTapped")
}

/// Background download events + scene configuration (quick actions need their
/// own scene delegate with the SwiftUI lifecycle).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The first line of every process names the code it runs. An
        // installation is not the running stand: a device once kept the
        // old process alive across an install, and every log line after
        // it belonged to code that was no longer on the device.
        let info = Bundle.main.infoDictionary ?? [:]
        Logger.library.notice("APP start version=\(info["CFBundleShortVersionString"] as? String ?? "?", privacy: .public) build=\(info["CFBundleVersion"] as? String ?? "?", privacy: .public) sha=\(info["GitSHA"] as? String ?? "?", privacy: .public)")
        // Register BGTask handler. Must happen before launch finishes.
        PodcastRefreshService.registerBackgroundTask()
        // Silent pushes need a registered device; the ones we ask for
        // carry no alert, so this asks nobody for permission.
        application.registerForRemoteNotifications()
        // Without a delegate a tap is delivered nowhere: the app opens
        // wherever it was left. Assigned here because a launch FROM a tap
        // delivers the response right after this call.
        UNUserNotificationCenter.current().delegate = self
        // Signed out, no list and no library asks the search again, so the
        // books of the server left go here.
        if #available(iOS 27, *) { SpotlightIndex.removeOwedAtStart() }
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        FileDownloader.shared.backgroundCompletionHandler = completionHandler
    }

    /// A silent push from one of the CloudKit zones. It carries NOTHING but
    /// the zone: the fetch by token brings what changed, and the register
    /// asks the carrier of that zone (every carrier when the zone is
    /// missing). An accelerator, not a promise: measured on 06.09.2026
    /// nothing arrived while the device was locked and idle, so the
    /// ten-second poll while playing stays the way a takeover reaches the
    /// other device; on 14.09.2026 a takeover reached a locked, playing
    /// device in about a second, the deliverer unmeasured.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        let zone = (CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKRecordZoneNotification)?
            .recordZoneID?.zoneName
        return Self.pushResult(asked: await CarrierRefreshers.refresh(zone: zone, by: "push"))
    }

    /// What a silent push answers the system: new data only when a carrier
    /// was asked to fetch. Pure.
    nonisolated static func pushResult(asked: Int) -> UIBackgroundFetchResult {
        asked > 0 ? .newData : .noData
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        // Two scene roles: the CarPlay template scene gets its own delegate,
        // everything else stays the SwiftUI window scene (quick actions).
        // The car config is resolved BY NAME from Info.plist. Assigning
        // sceneClass/delegateClass here in code gets overridden by SwiftUI's
        // own scene delegate, which crashes on CarPlay connect.
        if connectingSceneSession.role == .carTemplateApplication {
            return UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
        }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// The tap on a new-episode message.
///
/// `nonisolated` by the same contract as the background-task handler: the
/// system calls this off the main queue, and under the project's MainActor
/// default an implicitly isolated conformance would trap at exactly the moment
/// nobody tests. The first real tap. The untyped payload is read before the
/// hop (`NewEpisodeDigest.target(payload:)`), and only the target crosses it.
extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let target = NewEpisodeDigest.target(payload: response.notification.request.content.userInfo)
        Task { @MainActor in
            PodcastOpenRequest.pending = target
            NotificationCenter.default.post(name: .podcastNewEpisodesTapped, object: nil)
        }
        completionHandler()
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Whether the hinge is closed (the folded iPhone Duo); nil without a hinge.
    private var hingeClosed: Bool?
    /// The interaction that reads the hinge, once on the scene's window.
    private var hingeReader: NSObject?

    /// Cold start via quick action: the shortcut arrives in the connection
    /// options, not via performActionFor.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if connectionOptions.shortcutItem?.type == ResumeRequest.quickActionType {
            ResumeRequest.askContinue()
        }
    }

    /// The window exists once the scene is active: the hinge reader goes on it.
    func sceneDidBecomeActive(_ scene: UIScene) {
        guard hingeReader == nil, let windowScene = scene as? UIWindowScene,
              let window = windowScene.windows.first else { return }
        if #available(iOS 27.1, *) {
            let reader = UIHingeInteraction { [weak self, weak windowScene] _, update in
                let closed = update.hinge.map { $0.status == .closed }
                guard let self, closed != self.hingeClosed else { return }
                self.hingeClosed = closed
                windowScene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            window.addInteraction(reader)
            hingeReader = reader
        }
    }

    /// Folded, the Duo stays upright (`FoldOrientation`).
    @available(iOS 27.0, *)
    func supportedInterfaceOrientations(for windowScene: UIWindowScene) -> UIInterfaceOrientationMask {
        if FoldOrientation.uprightOnly(hingeClosed: hingeClosed) { return .portrait }
        // Open, every turn: the root controller's own set narrows it (no
        // upside down on a phone), so no answer here asks the device.
        return .all
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if shortcutItem.type == ResumeRequest.quickActionType {
            ResumeRequest.askContinue()
            NotificationCenter.default.post(name: .resumeLastBookRequested, object: nil)
        }
        completionHandler(true)
    }
}

@main
struct MaerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // UI-test harness only (compiles out of Release, no-op without -uitest):
        // bypass login + seed deterministic content BEFORE the first render.
        UITestSeed.applyIfRequested()
        UITestSeed.applySetupProbeIfRequested()
        UITestSeed.applySourcesOnIfRequested()
        FrameProbe.shared.startIfRequested()
        #endif
        // A Subsonic server at a foreign port finds what it kept under the
        // key without the port, before the first client reads it.
        SubsonicKeyMove.run()
        // A key kept in the password field moves to its own field, once.
        SubsonicApiKeyMove.run()
        // A login an earlier build stored inside an address moves to the
        // keychain and out of the settings.
        PinchflatClient.takeLoginFromAddress()
        GPodderSync.takeLoginFromAddress()
        ServerGate.takeFromAddress()
        // A process that starts plays nothing: a widget left playing by an
        // end without the system's notice (the system ended the app, a
        // crash, a suspended app swiped away) pauses at its last step.
        Self.stopWidgetPlayback()
        Self.seedCleartextConsents()
        // The first start of this build, before any feed is asked: a feed
        // login this device stored before it is the old form.
        CleartextConsent.noteBuildStart()
        // The widget's play command runs in this process, also when the
        // system starts it in the background for the command alone.
        ResumeListeningIntent.handler = { itemId in
            let target = await AppSession.shared.playerCoordinator.resume(namedItemId: itemId, by: .command)
            return !target.findsNothing
        }
        ResumeListeningIntent.saysNothing = { AppSession.shared.playerCoordinator.sayNothingToResume() }
        // Clear orphaned import temp (partial downloads/upload
        // bodies of a killed import). No invisible MB; freed size in the log.
        LibriVoxImporter.sweepOrphanTemp()
        // A stock nothing reads any more leaves the device (`retiredSurfaces`).
        // Off the main actor: the sweep reads a directory and removes files.
        Task(priority: .utility) { @concurrent in CatalogStockStore.shared.removeRetired() }
        // Row switches that one key used to share start from the old
        // choice, before the first render reads them.
        AppRows.carryOldChoices()
        // A sign-out of the sync service whose token stayed is deleted again
        // and read back; under its mark no session takes the token anyway.
        MaerSyncSignIn.repeatSignOutAtStart()
        // The listening stock and its tables: installs the synchronous read of
        // the tables and loads the stock from them (from the old keys once, on
        // the first start of the move), so every write from here on lands in
        // the rows. The writes, the move and the retirement of the old keys
        // run on the mirror's own chain, off the start path.
        StandMirror.shared.start()
        // Before a carrier takes a stand in or a title is loaded.
        RunningPlay.comesBack(in: AppStorageKeys.store)
        // Before the first page reads a position nobody can tell whose it is.
        // What an older build left waiting is of the one signed in now.
        HeldStands(defaults: AppStorageKeys.store).reviewOld(waiting: SyncQueue.shared)
        BookmarkQueue.shared.nameOwn()
        // Last, over the stock read above, and before anything plays or syncs.
        AccessFollowers.makeUpAtStart()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // The end of the start for the start's lines.
                .onAppear { Logger.library.notice("STARTUP first view") }
                // App-wide accent color: the dark-gray brand accent
                // instead of system blue.
                .tint(AppTheme.accent)
                // Switches are the ONE control the brand accent may
                // not colour. Measured: the grey is not set anywhere. It IS
                // the accent (anthracite), inherited by every one of the
                // app's toggles, none of which tints itself. On a switch that
                // costs the state its readability: "on" and "off" differ by a
                // brightness nuance and the knob position, and a state
                // indicator you have to search for is not one.
                //
                // A capsule shows a CHOICE among visible alternatives. There
                // the accent works, because the alternatives calibrate it. A
                // switch shows a two-valued state with nothing to compare it
                // to. Different jobs, different means; that is why this stops
                // at toggles and the tab capsules keep the accent.
                //
                //
                // Deliberately NOT solved here: both root-level routes (a
                // `.toggleStyle` on this view, the UISwitch appearance proxy)
                // were built and MEASURED not to arrive. The settings sheet is
                // its own presentation host. The switch colour lives in the
                // shared `AppSwitch` building block instead, with a source
                // fence that no bare `Toggle` slips back in.
                //
                // The appearance itself takes the same lesson: the root and
                // every presented leaf carry the ONE building block, because
                // a presentation host does not inherit the preference.
                .followsAppearanceChoice()
                // The one host of the question before a download by hand
                // uses cellular data; pages and menus hand it their start.
                .cellularDownloadHost()
                // On moving to the background, schedule the next podcast refresh.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    Self.settleRows()
                    Self.stopWidgetPlayback()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        PodcastRefreshService.schedule()
                        Self.settleRows()
                    }
                    if phase == .active { Self.seedCleartextConsents() }
                }
        }
    }

    /// A source set up over plain public http before this build keeps
    /// working: it has the consent, once, before the first client sends, and
    /// on the first return after a start that could not read the keychain.
    /// Two steps, each under its own mark: every source, and the signed in
    /// Audiobookshelf server for a device whose first step did not know it.
    static func seedCleartextConsents() {
        let marks = [AppStorageKeys.cleartextConsentsSeeded, AppStorageKeys.cleartextSignedInServerSeeded]
        guard !marks.allSatisfy({ AppStorageKeys.store.bool(forKey: $0) }) else { return }
        guard let signedIn = addressesOfTheUpdate(configured: [],
                                                  server: KeychainStore.read(forKey: KeychainKey.serverURL),
                                                  token: KeychainStore.read(forKey: KeychainKey.apiToken)) else {
            Logger.library.notice("CLEARTEXT consents of the update wait: keychain not readable")
            return
        }
        CleartextConsent.seedFromConfigured(KnownServers.configuredAddresses().map(\.url) + signedIn)
        CleartextConsent.seedSignedInServer(signedIn.first)
    }

    /// The addresses the step of the update counts as allowed. A server
    /// signed in under an older build stands only in the keychain until
    /// `AuthViewModel` notes it, which comes later. Nil while the keychain
    /// does not answer: the step is done once and must not miss it.
    static func addressesOfTheUpdate(configured: [String], server: KeychainRead, token: KeychainRead) -> [String]? {
        let signIn = SignInState.of(url: server, token: token)
        if signIn.unknown { return nil }
        guard signIn.signedIn, let stored = server.secret?.reveal() else { return configured }
        return configured + [stored]
    }

    /// The app's two ends (going to background, terminating), one door. The
    /// totals write at most every 30 s, and a swiped-away or system-killed
    /// app never reaches pause or stop, so their counted seconds go to their
    /// chain first, and the place of a jump that still waits goes to the
    /// device; playback itself continues in the background. Then every row
    /// chain lands, and the rows' journal is written back into the file:
    /// iOS ends the app without a clean close, and a copy of the file alone
    /// would lose the journal. All of it runs under time asked of the
    /// system: without it, iOS suspends the app seconds after the move to
    /// the background, and a chain stood still halfway. Terminating stays
    /// best effort, the system gives no time there. `background` is the
    /// system's and `player` the app's; a witness hands in its own.
    @MainActor
    static func settleRows(under background: any BackgroundWork = SystemBackgroundWork.app, player: PlayerCoordinator? = nil) {
        (player ?? AppSession.shared.playerCoordinator).viewModel?.keepWaitingJump()
        ListeningStatsStore.shared.flush()
        let work = background.begin("Settle rows") {
            Logger.library.notice("DB settle: the system's time ran out before the rows landed")
        }
        Task {
            await RowKeepers.awaitAll()
            await MaerDatabase.shared.checkpoint()
            background.end(work)
        }
    }

    /// The playback ends with the app: the widget's snapshot stops at the
    /// step it reached, so the widget does not run on by itself.
    @MainActor
    static func stopWidgetPlayback() {
        guard let snapshot = WidgetSnapshot.load(), snapshot.isPlaying else { return }
        snapshot.stopped(at: Date()).save()
        ContinueRowsWriter.reload()
    }

}

/// Central place for app-wide colors. To change the accent color, adjust it
/// here.
enum AppTheme {
    typealias RGB = (r: Double, g: Double, b: Double)
    /// One gray candidate: a light-scheme tone and a dark-scheme tone. The
    /// accent MUST be adaptive. A fixed dark gray would vanish on the
    /// always-dark player/hero surfaces.
    typealias GrayShade = (light: RGB, dark: RGB)

    /// The accent is DARK GRAY/anthracite (a brand decision). Orange
    /// lives on ONLY as the audiobook TYPE color at the tab selector
    /// (`MediaType.tint`). Adaptive by design (a fixed dark gray would vanish
    /// on the always-dark player/hero surfaces); the tone is hard-set after the
    /// on-device trial.
    private static let currentShade: GrayShade = ((0.24, 0.26, 0.29), (0.78, 0.80, 0.83))

    static var accent: Color { Color(accentUIColor) }

    /// The ON colour of every switch. The system green, not the brand
    /// accent. A switch has to be readable at a glance, and the anthracite
    /// accent made "on" look like "off": four switches, two states, one
    /// brightness nuance apart.
    static var switchOn: Color { Color(UIColor.systemGreen) }

    /// The accent as a DYNAMIC UIColor. Also for UIKit-backed views (AirPlay
    /// route button): `UIColor(Color)` flattens to one trait at init, this
    /// provider keeps the light/dark adaptation alive.
    static var accentUIColor: UIColor {
        let shade = currentShade
        // @Sendable: UIKit resolves dynamic colors on
        // ARBITRARY threads (SwiftUI's AsyncRenderer included). A closure
        // inheriting the project's MainActor default trips the executor check
        // there and traps. Captures are plain Double tuples.
        return UIColor { @Sendable trait in
            let c = trait.userInterfaceStyle == .dark ? shade.dark : shade.light
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
        }
    }
}
