// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
@testable import Maer

/// The app "GPodder Sync" of a Nextcloud: found by itself, signed in to with
/// the fields that are there, and held to what it does otherwise than a
/// gpodder server.
@MainActor
@Suite(.ownStores)
struct GPodderNextcloudTests {
    private nonisolated static let feed = "https://feeds.example/a.xml", other = "https://feeds.example/b.xml", third = "https://feeds.example/c.xml"
    private nonisolated static let audio = "\(feed).mp3"
    /// The one episode of the show `OwnPodcastStore` hands out.
    private static var episode: String { OwnPodcastStore.show(feed).episodes[0].guid }
    private nonisolated static let app = NextcloudHost.appPath
    /// Yesterday in whole seconds, the moment most stands are counted from.
    private nonisolated static let day = Int(Date().timeIntervalSince1970) - 86_400

    private func client(_ host: NextcloudHost, password: Secret = "gp-value-7", byPerson: Bool = false) -> GPodderClient {
        GPodderClient(config: GPodderConfig(baseURL: host.server.url(host.folder), username: "anna", password: password, deviceId: "d"), byPerson: byPerson)
    }

    /// A device that follows `feeds`, signed in at `host`.
    private func device(_ host: NextcloudHost, feeds: [String], _ body: (PodcastSubscriptions, GPodderSync) async throws -> Void) async throws {
        host.signIn()
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true), "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)")) }
            for feed in feeds { _ = await subs.subscribe(urlString: feed, notesCloud: false) }
            try #require(Set(subs.shows.map(\.feedURL)) == Set(feeds), "the precondition: the feeds are followed")
            try await body(subs, GPodderSync())
        }
    }

    private func hears(_ position: Double, at second: Int) {
        ListeningStore.store(Self.episode, entry: [position, Double(second) * 1000, 1800], epoch: nil)
    }

    private func stand(_ position: Int, at second: Int) -> NextcloudHost.Stand {
        NextcloudHost.Stand(podcast: Self.feed, episode: Self.audio, at: second, position: position)
    }

    // MARK: - Finding it

    @Test("the address of a Nextcloud, also in a folder, is found by its open page without the sign-in, and once", arguments: ["", "/nextcloud"])
    func itIsFound(folder: String) async throws {
        let host = try await NextcloudHost.start(folder: folder)
        defer { host.stop() }
        try await client(host).login()
        #expect(host.asked == ["POST /api/2/auth/anna/login.json", "GET /status.php", "GET \(Self.app)subscriptions"])
        #expect(host.server.requests.first { $0.path.hasSuffix("/status.php") }?.header("Authorization") == nil, "the open page was asked with the sign-in")
        try await client(host).login()
        #expect(host.asked.dropFirst(3) == ["GET \(Self.app)subscriptions"], "it is looked for again")
    }

    @Test("four marks make the page of a Nextcloud, whatever its product is called; any other body is none")
    func thePageOfANextcloud() {
        #expect(NextcloudServer.isStatus(Data(NextcloudHost.status.utf8)))
        #expect(NextcloudServer.isStatus(Data(NextcloudHost.status.replacingOccurrences(of: #""productname":"Nextcloud""#, with: #""productname":"Our cloud""#).utf8)))
        for mark in ["installed", "maintenance", "needsDbUpgrade", "versionstring"] {
            #expect(!NextcloudServer.isStatus(Data(NextcloudHost.status.replacingOccurrences(of: "\"\(mark)\"", with: "\"x\"").utf8)), "\(mark)")
        }
        for body in ["", "[]", "{}", "<html>Nextcloud</html>"] { #expect(!NextcloudServer.isStatus(Data(body.utf8)), "\(body)") }
    }

    @Test("the answers of the app read as they came")
    func theAnswersRead() throws {
        let feeds = #"{"add":["https:\/\/feeds.example.org\/a.xml"],"remove":["https:\/\/feeds.example.org\/b.xml"],"timestamp":1798310516}"#
        #expect(try GPodderClient.parseSubscriptions(Data(feeds.utf8)) == ["https://feeds.example.org/a.xml"], "a removed feed is in the list")
        let places = #"{"actions":[{"podcast":"https:\/\/feeds.example.org\/a.xml","episode":"https:\/\/media.example.org\/eins.mp3","timestamp":"2026-12-20T10:00:00+00:00","guid":null,"position":100,"started":0,"total":3600,"action":"PLAY"}],"timestamp":1798310516}"#
        let read = try GPodderClient.decodeActions(Data(places.utf8)).actions
        #expect(read.map(\.position) == [100] && read.first?.episode == "https://media.example.org/eins.mp3")
        #expect(GPodderClient.moments(of: read) == [PodcastSubscriptions.normalizeEnclosure("https://media.example.org/eins.mp3"): 1_797_760_800_000])
    }

    @Test("a gpodder server is asked as before: a round never looks for a Nextcloud, and a path it does not know stays its own error")
    func aGpodderServerStaysAsItIs() async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try await OwnPodcastStore.run { _ in
            let report = await GPodderSync().reconcile()
            #expect(report.error == nil)
        }
        #expect(!server.requests.isEmpty && server.requests.allSatisfy { $0.path.hasPrefix("/api/2/") }, "\(server.requests.map(\.path))")
        server.reply { _ in .answer(.status(404)) }
        let asked = GPodderClient(config: GPodderConfig(baseURL: server.url(), username: "anna", password: "gp-value-7", deviceId: "d"))
        let error = await #expect(throws: GPodderError.self) { try await asked.login() }
        #expect(error?.reportedCode == 404)
        #expect(!server.requests.contains { $0.path.contains("gpoddersync") }, "a server that is no Nextcloud was asked like one")
    }

    @Test("a round at a Nextcloud asks for no device, and no cookie of the server comes back to it")
    func noDeviceAndNoCookie() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            let report = await sync.reconcile()
            #expect(report.error == nil, "\(report.error ?? "")")
            #expect(host.feeds == [Self.feed])
            #expect(!host.asked.contains { $0.contains("/devices/") })
            #expect(host.server.requests.filter { $0.path.contains("gpoddersync") }.allSatisfy { $0.header("Cookie") == nil }, "the session of a cookie answers for the password")
        }
    }

    // MARK: - Refusals

    @Test("a Nextcloud without the app says so, never that something was not found")
    func theAppIsMissing() async throws {
        let host = try await NextcloudHost.start(.init(hasApp: false))
        defer { host.stop() }
        let error = await #expect(throws: GPodderError.self) { try await client(host).login() }
        #expect(error.map { ErrorSentence.of($0) } == String(localized: "Your Nextcloud needs the app “GPodder Sync”. Turn it on there, then try again.") + " (404)")
        host.change { $0.hasApp = true }
        try await client(host).login()
        host.change { $0.hasApp = false }
        let later = await #expect(throws: GPodderError.self) { _ = try await client(host).subscriptions() }
        #expect(later?.errorDescription == error?.errorDescription, "an app switched off later has another sentence")
    }

    @Test("a refused password is sent once, and nothing asks with it again by itself; the person asks once more, and the right one frees the way")
    func aRefusalIsNeverRepeated() async throws {
        let host = try await NextcloudHost.start(.init(taken: "gp-value-8"))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            let first = await sync.reconcile()
            #expect(first.error?.hasSuffix(" (401)") == true, "\(first.error ?? "no error")")
            #expect(host.now.refusals == 1, "the refused password went out \(host.now.refusals) times")
            for _ in 0..<3 {
                let again = await sync.reconcile()
                #expect(again.error == first.error)
            }
            sync.notePlayback(itemId: Self.episode, position: 100, duration: 1800)
            #expect(host.now.refusals == 1, "asked again by itself")
            _ = await sync.testConnection()
            #expect(host.now.refusals == 2, "the person's own try did not go out, or more than once")
            AppStorageKeys.setGpodderPassword("gp-value-8")
            #expect(await sync.testConnection() == nil)
            let after = await sync.reconcile()
            #expect(after.error == nil && host.feeds == [Self.feed], "the way stays closed: \(after.error ?? "")")
        }
    }

    @Test("the refusal of a password that was replaced meanwhile says nothing about the new one; the one of the password in use is kept",
          arguments: ["gp-value-8", "gp-value-7"])
    func aLateRefusalLeavesTheNewSignIn(inUse: String) async throws {
        let host = try await NextcloudHost.start(.init(taken: "gp-value-8"))
        defer { host.stop() }
        host.signIn()
        AppStorageKeys.setGpodderPassword(inUse)
        try await client(host, password: "gp-value-8", byPerson: true).login()
        await #expect(throws: GPodderError.self) { _ = try await client(host).subscriptions() }
        try #require(host.now.refusals == 1, "the precondition: the server refused the password before")
        #expect(GPodderClient.isRefused(client(host).config) == (inUse == "gp-value-7"))
    }

    @Test("a disabled account is called so and no wrong password, also where the server is asked for the first time", arguments: [true, false])
    func aDisabledAccount(isKnown: Bool) async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        if isKnown { try await client(host).login() }
        host.change { $0.isDisabled = true }
        let before = host.asked.count
        let error = await #expect(throws: GPodderError.self) { try await client(host).login() }
        #expect(error.map { ErrorSentence.of($0) } == String(localized: "This account is locked on the server. Ask whoever runs the server.") + " (401)")
        #expect(host.asked.count - before == (isKnown ? 1 : 2), "the refused sign-in was repeated: \(host.asked.dropFirst(before))")
        let kept = await #expect(throws: GPodderError.self) { try await client(host).login() }
        #expect(kept?.errorDescription == error?.errorDescription, "the reason was forgotten")
    }

    /// Another host that answers everything with `status`; `localhost` is one
    /// beside the server's `127.0.0.1`.
    private func anotherHost(_ status: Int) async throws -> (server: LoopbackServer, address: String, sentence: String) {
        let server = try await LoopbackServer.start { _ in .answer(.json(#"{"message":"","add":[],"remove":[],"timestamp":1,"actions":[]}"#, status: status)) }
        return (server, server.url(host: "localhost").absoluteString, ForeignRedirect.moved(to: "localhost:\(server.port)").sentence)
    }

    @Test("what another host answers after a redirect says nothing about the sign-in, the app or the server: it is told as the redirect it is",
          arguments: [401, 404, 429, 200])
    func anotherHostSaysNothing(status: Int) async throws {
        let host = try await NextcloudHost.start(), other = try await anotherHost(status), there = other.address
        defer { host.stop(); other.server.stop() }
        try await client(host).login()
        host.change { $0.sendsOn = ("/", there) }
        let error = await #expect(throws: GPodderError.self) { _ = try await client(host).subscriptions() }
        #expect(error.map { ErrorSentence.of($0) } == other.sentence)
        #expect(!GPodderClient.isRefused(client(host).config), "the refusal of another host counts as one of the server")
        #expect(GPodderClient.isKnownNextcloud(client(host).config.baseURL), "the server is no Nextcloud any more")
        #expect(other.server.requests.isEmpty, "the other host was asked: \(other.server.requests.map(\.path))")
        host.change { $0.sendsOn = nil }
        #expect(try await client(host).subscriptions().isEmpty, "nothing asks by itself any more")
    }

    @Test("the refusal of another host at the first sign-in, before the server is known as a Nextcloud, is not kept either")
    func anotherHostAtTheFirstSignIn() async throws {
        let host = try await NextcloudHost.start(), other = try await anotherHost(401), there = other.address
        defer { host.stop(); other.server.stop() }
        host.change { $0.sendsOn = ("/api/", there) }
        let error = await #expect(throws: GPodderError.self) { try await client(host).login() }
        #expect(error.map { ErrorSentence.of($0) } == other.sentence)
        #expect(!GPodderClient.isRefused(client(host).config))
        host.change { $0.sendsOn = nil }
        try await client(host).login()
    }

    @Test("a round whose question for the places is sent to another host says so and keeps the feeds; the next one goes by itself once that is over")
    func aRoundSentToAnotherHost() async throws {
        let host = try await NextcloudHost.start(), other = try await anotherHost(401), there = other.address
        defer { host.stop(); other.server.stop() }
        try await device(host, feeds: [Self.feed]) { subs, sync in
            try #require(await sync.reconcile().error == nil, "the precondition: the round goes")
            host.change { $0.sendsOn = ("/episode_action", there) }
            #expect(await sync.reconcile().error == other.sentence)
            #expect(subs.shows.map(\.feedURL) == [Self.feed])
            host.change { $0.sendsOn = nil }
            let after = await sync.reconcile()
            #expect(after.error == nil, "the round does not go by itself: \(after.error ?? "")")
        }
    }

    @Test("a lock-out has its own sentence and is not asked again at once")
    func theLockOut() async throws {
        let host = try await NextcloudHost.start(.init(refusals: 10))
        defer { host.stop() }
        let error = await #expect(throws: GPodderError.self) { try await client(host).login() }
        #expect(error.map { ErrorSentence.of($0) } == String(localized: "The server is not taking sign-ins right now. Try again in a few minutes.") + " (429)")
        #expect(host.asked.count { $0.contains("gpoddersync") } == 1)
    }

    @Test("neither the password nor what carries it stands in the log")
    func theLogNamesNoPassword() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        let since = Date()
        try await client(host).login()
        await #expect(throws: GPodderError.self) { try await client(host, password: "gp-value-9").login() }
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ours = NSPredicate(format: "subsystem == %@", AppLogSubsystem.value)
        let lines = try store.getEntries(at: store.position(date: since), matching: ours).map(\.composedMessage)
        #expect(lines.contains { $0.contains("is a Nextcloud") }, "the precondition: the lines stand")
        for word in ["gp-value-7", "gp-value-9", Data("anna:gp-value-7".utf8).base64EncodedString(), Data("anna:gp-value-9".utf8).base64EncodedString()] {
            #expect(!lines.contains { $0.contains(word) })
        }
    }

    // MARK: - Subscriptions

    @Test("the first round removes nothing on either side, though the server names old removals")
    func theFirstRoundRemovesNothing() async throws {
        let host = try await NextcloudHost.start(.init(feeds: [Self.other: (true, Self.day), Self.feed: (false, Self.day)]))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { subs, sync in
            for _ in 0..<3 { _ = await sync.reconcile() }
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.feed, Self.other], "an old removal took a feed that was followed since")
            #expect(host.feeds == [Self.feed, Self.other])
        }
    }

    @Test("a feed left while gpodder was off leaves the server too; a server that names every feed as changed keeps it", arguments: [true, false])
    func leftWhileOff(heedsSince: Bool) async throws {
        let host = try await NextcloudHost.start(.init(heedsSince: heedsSince, feeds: [Self.feed: (true, Self.day), Self.other: (true, Self.day)]))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { subs, sync in
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            AppStorageKeys.set([Self.feed, Self.other].map(GPodderVisibleSubscriptions.form), for: AppStorageKeys.gpodderLastSyncedFeeds)
            PodcastSubscriptions.recordUserRemovedFeed(GPodderVisibleSubscriptions.form(Self.other), leftOffMs: Double(Self.day + 3_600) * 1000)
            for _ in 0..<2 { _ = await sync.reconcile() }
            let left: Set = heedsSince ? [Self.feed] : [Self.feed, Self.other]
            #expect(host.feeds == left && Set(subs.shows.map(\.feedURL)) == left)
        }
    }

    @Test("a feed left on another device leaves here too, and both lists go along with every change")
    func aRemovalArrives() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed, Self.other, Self.third]) { subs, sync in
            _ = await sync.reconcile()
            try #require(host.feeds == [Self.feed, Self.other, Self.third], "the precondition: the three are there")
            host.change { $0.feeds[Self.other] = (false, Self.day) }
            for _ in 0..<2 { _ = await sync.reconcile() }
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.feed, Self.third])
            subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == Self.third }).id, notesCloud: false)
            for _ in 0..<2 { _ = await sync.reconcile() }
            #expect(host.feeds == [Self.feed], "the removal did not reach the server")
        }
        let bodies = try host.server.requests.filter { $0.path.hasSuffix("subscription_change/create") }
            .map { try #require(try JSONSerialization.jsonObject(with: $0.body) as? [String: [String]]) }
        #expect(!bodies.isEmpty && bodies.allSatisfy { Set($0.keys) == ["add", "remove"] })
    }

    @Test("a yes that kept nothing counts as not sent: a feed stays here, one that was left stays away, and both go out again")
    func aYesIsNoReceipt() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed, Self.other]) { subs, sync in
            _ = await sync.reconcile()
            try #require(host.feeds == [Self.feed, Self.other], "the precondition: both are there")
            host.change { $0.keeps = false }
            _ = await subs.subscribe(urlString: Self.third, notesCloud: false)
            subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == Self.other }).id, notesCloud: false)
            for _ in 0..<3 {
                let report = await sync.reconcile()
                #expect(report.pushedToServer == 0, "called sent, and the server does not show it")
                #expect(Set(subs.shows.map(\.feedURL)) == [Self.feed, Self.third])
            }
            host.change { $0.keeps = true }
            for _ in 0..<2 { _ = await sync.reconcile() }
            #expect(host.feeds == [Self.feed, Self.third], "what was not kept did not go out again")
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.feed, Self.third])
        }
    }

    @Test("another podcast of the same compared form that stays does not read as a removal the server refused, and nothing is sent again")
    func theOtherOfTheSameFormIsNoRefusal() async throws {
        let one = "https://both.example/feed.xml?pid=1", two = "https://both.example/feed.xml?pid=2"
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed, one]) { subs, sync in
            _ = await sync.reconcile()
            try #require(host.feeds == [Self.feed, one], "the precondition: both are there")
            host.change { $0.feeds[two] = (true, Self.day) }
            subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == one }).id, notesCloud: false)
            let sent = { host.asked.filter { $0.hasSuffix("subscription_change/create") }.count }, before = sent()
            let report = await sync.reconcile()
            #expect(report.removedFromServer == 1, "a removal the server kept reads as refused")
            for _ in 0..<2 { _ = await sync.reconcile() }
            #expect(host.feeds == [Self.feed, two], "\(host.feeds)")
            #expect(sent() == before + 1, "the removal was sent again")
        }
    }

    @Test("a choice of the conflict page the server took with a yes and did not keep is said as that, not as an error it never answered with")
    func aChoiceNotKeptIsSaid() async throws {
        let host = try await NextcloudHost.start(.init(keeps: false))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            let form = GPodderVisibleSubscriptions.form(Self.feed)
            let actions = GPodderConflictResolution.resolve(local: [form], server: [], choices: [:])
            try #require(actions.addToServer == [form], "the precondition: the feed goes to the server")
            let said = await sync.applyConflictResolution(actions, snapshot: GPodderSync.ConflictSnapshot(
                localNorms: [form], serverNorms: [], localRaw: [form: Self.feed], serverRaw: [:]), rest: .runs)
            #expect(host.feeds.isEmpty, "the precondition: the server kept nothing")
            #expect(said == String(localized: "The server did not keep the change. Try again later."))
        }
    }

    // MARK: - Places

    @Test("two devices, one of them without a network: its older place never goes over the newer one, and it takes that one over")
    func theOlderDeviceReportsLater() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            hears(900, at: Self.day + 7_200)
            _ = await sync.reconcile()
        }
        try #require(host.now.stands == [stand(900, at: Self.day + 7_200)], "the precondition: the newer place is there")
        let late = OwnStores()
        defer { late.remove() }
        try await late.run {
            try await device(host, feeds: [Self.feed]) { _, sync in
                hears(100, at: Self.day)
                let report = await sync.reconcile()
                #expect(host.now.stands == [stand(900, at: Self.day + 7_200)], "the older place went over the newer one")
                #expect(report.historyPulled == 1 && report.historyPushed == 0)
                #expect(ListeningStore.backup(Self.episode)?.first == 900, "the late device keeps its older place")
            }
        }
    }

    @Test("what another device heard before the last round and sent after it arrives all the same")
    func aPlaceSentLateArrives() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            _ = await sync.reconcile()
            host.change { $0.stands = [NextcloudHost.Stand(podcast: Self.feed, episode: Self.audio, at: Self.day, position: 700)] }
            let report = await sync.reconcile()
            #expect(report.historyPulled == 1 && ListeningStore.backup(Self.episode)?.first == 700, "the place is missing for good")
            let again = await sync.reconcile()
            #expect(again.historyPulled == 0 && again.historyPushed == 0, "the same place counts as news")
            #expect(host.server.requests.filter { $0.path.hasSuffix("episode_action") }.allSatisfy { $0.query("since") == "0" })
        }
    }

    @Test("a place the server did not keep is not called sent and goes out again; one it keeps goes out once")
    func aPlaceNotKeptGoesAgain() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            _ = await sync.reconcile()
            host.change { $0.keeps = false }
            hears(300, at: Self.day)
            let lost = await sync.reconcile()
            #expect(lost.error == nil && lost.historyPushed == 0, "called sent, and the server does not show it")
            host.change { $0.keeps = true }
            let sent = await sync.reconcile(), after = await sync.reconcile()
            #expect(sent.historyPushed == 1 && host.now.stands == [stand(300, at: Self.day)])
            #expect(after.historyPushed == 0)
        }
    }

    nonisolated enum Held: CaseIterable, Sendable { case nothing, older, newer }

    @Test("a place heard now asks what the server holds and goes out only over an older one, its moment as text with a zone and without a device",
          arguments: Held.allCases)
    func aPlaceWhilePlaying(_ held: Held) async throws {
        let there: [NextcloudHost.Stand] = switch held {
        case .nothing: []
        case .older: [NextcloudHost.Stand(podcast: Self.feed, episode: Self.audio, at: Self.day - 60, position: 50)]
        case .newer: [NextcloudHost.Stand(podcast: Self.feed, episode: Self.audio, at: Self.day + 60, position: 950)]
        }
        let host = try await NextcloudHost.start(.init(stands: there))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, _ in
            hears(400, at: Self.day)
            let action: [String: Any] = ["podcast": Self.feed, "episode": Self.audio, "device": "d", "action": "play", "started": 0, "position": 400,
                                         "total": 1800, "timestamp": String(Date(timeIntervalSince1970: Double(Self.day)).formatted(.iso8601).dropLast())]
            try await client(host).uploadStand(action, heardAtMs: Double(Self.day) * 1000)
        }
        #expect(host.now.stands == (held == .newer ? there : [stand(400, at: Self.day)]))
        let sent = try host.server.requests.filter { $0.path.hasSuffix("episode_action/create") }
            .flatMap { try #require(try JSONSerialization.jsonObject(with: $0.body) as? [[String: Any]]) }
        #expect(sent.count == (held == .newer ? 0 : 1))
        #expect(sent.allSatisfy { ($0["timestamp"] as? String)?.hasSuffix("+00:00") == true && $0["device"] == nil }, "\(sent)")
    }

    @Test("a place heard while an episode plays reaches the server by itself")
    func aTickReachesTheServer() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            hears(400, at: Self.day)
            sync.notePlayback(itemId: Self.episode, position: 400, duration: 1800)
            await eventually("the place is there") { host.now.stands == [stand(400, at: Self.day)] }
        }
    }

    /// The places a play sent, in the order they came.
    private func placesSent(to host: NextcloudHost) throws -> [Int] {
        try host.server.requests.filter { $0.path.hasSuffix("episode_action/create") }
            .flatMap { try #require(try JSONSerialization.jsonObject(with: $0.body) as? [[String: Any]]) }
            .compactMap { $0["position"] as? Int }
    }

    @Test("two jumps within one second: the later place stands at the server, and the same one goes out once")
    func aSecondJumpInTheSameSecond() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, _ in
            let moment = String(Date(timeIntervalSince1970: Double(Self.day)).formatted(.iso8601).dropLast())
            for (place, afterMs) in [(400, 100.0), (800, 700.0), (800, 900.0)] {
                let action: [String: Any] = ["podcast": Self.feed, "episode": Self.audio, "action": "play", "started": 0, "position": place,
                                             "total": 1800, "timestamp": moment]
                try await client(host).uploadStand(action, heardAtMs: Double(Self.day) * 1000 + afterMs)
            }
        }
        #expect(host.now.stands == [stand(800, at: Self.day)], "the server keeps the place before the last jump")
        #expect(try placesSent(to: host) == [400, 800])
    }

    @Test("a place that was overtaken while the server was asked is not written, so it cannot land behind the newer one")
    func anOvertakenPlaceStaysHere() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        let gate = DispatchSemaphore(value: 0)
        try await device(host, feeds: [Self.feed]) { _, sync in
            defer { gate.signal() }
            _ = await sync.reconcile()
            let before = host.server.requests.count { $0.path.hasSuffix("/episode_action") }
            host.change { $0.holdsNextStands = gate }
            hears(400, at: Self.day)
            sync.notePlayback(itemId: Self.episode, position: 400, duration: 1800)
            await eventually("the first place asks") { host.server.requests.count { $0.path.hasSuffix("/episode_action") } > before }
            hears(800, at: Self.day + 1)
            sync.notePlayback(itemId: Self.episode, position: 800, duration: 1800)
            gate.signal()
            await eventually("the later place is there") { host.now.stands == [stand(800, at: Self.day + 1)] }
            let sent = try placesSent(to: host)
            #expect(sent == [800], "the overtaken place was written too: \(sent)")
        }
    }

    @Test("the action in capitals reads, and a length the server never heard of is none")
    func theFormsThatComeBack() async throws {
        let host = try await NextcloudHost.start(.init(stands: [NextcloudHost.Stand(podcast: Self.feed, episode: Self.audio, at: Self.day, position: 77, started: -1, total: -1)]))
        defer { host.stop() }
        try await device(host, feeds: [Self.feed]) { _, sync in
            let read = try await client(host).episodeActions(since: 5).actions
            #expect(read.map(\.action) == ["PLAY"] && read.first?.position == 77)
            #expect(read.first?.total == nil && read.first?.started == nil, "a length of -1 was taken for one")
            _ = await sync.reconcile()
            let entry = try #require(ListeningStore.backup(Self.episode), "the place did not arrive")
            #expect(entry.first == 77 && entry.allSatisfy { $0 >= 0 }, "\(entry)")
        }
    }

    @Test("a place goes only over one heard before it, counted in whole seconds as the server keeps them")
    func whatGoesOver() {
        #expect(GPodderPushRules.goesOver(5_000, held: nil))
        #expect(GPodderPushRules.goesOver(6_000, held: 5_000))
        #expect(!GPodderPushRules.goesOver(5_900, held: 5_000), "the same second goes out again and again")
        #expect(!GPodderPushRules.goesOver(4_000, held: 5_000))
        #expect(!GPodderPushRules.goesOver(4_000, held: .infinity), "written over a place whose moment does not read")
    }

    @Test("a moment is sent as text with its zone, one that names a zone stays", arguments: [
        ("2026-12-20T10:00:00", "2026-12-20T10:00:00+00:00"), ("2026-12-20T10:00:00Z", "2026-12-20T10:00:00Z"),
        ("2026-12-20T10:00:00+01:00", "2026-12-20T10:00:00+01:00"),
    ])
    func theMomentNamesItsZone(plain: String, sent: String) {
        #expect(NextcloudServer.zoned(plain) == sent)
    }

    @Test("signing out forgets what the server was and that it refused")
    func signingOutForgets() {
        AppStorageKeys.set("https://cloud.example", for: AppStorageKeys.gpodderNextcloudAddress)
        AppStorageKeys.set(["https://cloud.example", "anna", ""], for: AppStorageKeys.gpodderRefusedSignIn)
        GPodderSync().disconnect(shelf: nil)
        #expect(AppStorageKeys.string(AppStorageKeys.gpodderNextcloudAddress) == nil)
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderRefusedSignIn) == nil)
    }
}
#endif
