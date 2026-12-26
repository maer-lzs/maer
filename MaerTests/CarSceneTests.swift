// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CarPlay
import Combine
import Foundation
import Testing
import UIKit
@testable import Maer

/// The car's stack as a list: what the scene lays on, goes back to and shows.
@MainActor
final class ListedCarStack: CarStack {
    private(set) var templates: [CPTemplate] = []
    private(set) var changes: [String] = []
    private(set) var hint: CPAlertTemplate?
    var topTemplate: CPTemplate? { templates.last }

    func change(_ change: CarStackChange, animated: Bool, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        switch change {
        case .root(let template): changes.append("root"); templates = [template]
        case .push(let template): changes.append("push"); templates.append(template)
        case .back(let template):
            changes.append("back")
            if let index = templates.firstIndex(where: { $0 === template }) { templates = Array(templates[...index]) }
        case .present(let template): changes.append("present"); hint = template as? CPAlertTemplate
        case .dismiss: changes.append("dismiss"); hint = nil
        }
        completion(true, nil)
    }

    /// A list the car shows, for a stack a case starts from.
    func lay(_ template: CPTemplate) { templates.append(template) }
    var topList: CPListTemplate? { topTemplate as? CPListTemplate }
}

/// The scene of the car as it runs: connected to a listed stack, with
/// titles, stations, lists and a player of the case's own.
@MainActor
@Suite(.serialized)
struct CarSceneTests {
    /// What a list of the car shows in these cases.
    private static let mostRows = 12
    private static let mostSections = 5
    private static let rowPicture = CGSize(width: 90, height: 60)

    /// A connected scene. Its tabs are Start alone and hold nothing, unless
    /// `prepared` says otherwise before the connect.
    private static func scene(_ prepared: (CarPlaySceneDelegate) -> Void = { _ in }) async -> (CarPlaySceneDelegate, ListedCarStack) {
        let scene = CarPlaySceneDelegate()
        let player = CoordinatorRig.make(provider: MockProvider())
        scene.reads.prepare = { _ in }
        scene.reads.layout = { _, _ in ([.start], false) }
        scene.reads.sections = { _, _ in [] }
        scene.reads.follow = { _ in }
        scene.reads.player = { player }
        scene.reads.coverAddress = { _ in nil }
        scene.reads.picture = { _ in nil }
        // Outside a car the system need not name what a list can show.
        scene.reads.items = { Self.mostRows }
        scene.reads.sectionCount = { Self.mostSections }
        scene.reads.pictureSize = { Self.rowPicture }
        prepared(scene)
        let stack = ListedCarStack()
        scene.connect(stack)
        // may be nil: a car without a stack connects nothing, and the checks on the lists follow
        await scene.connectTask?.value
        return (scene, stack)
    }

    private static func title(_ id: String, _ name: String) -> Maer.LibraryItem { CatalogDatabaseTests.item(id, title: name) }

    private static func rows(_ list: CPListTemplate?) -> [CPListItem] {
        (list?.sections ?? []).flatMap(\.items).compactMap { $0 as? CPListItem }
    }

    /// A tap on a row, waited for until the row says it is done.
    private static func tap(_ row: CPListItem?) async throws {
        let row = try #require(row, "there is no such row")
        let handler = try #require(row.handler, "the row does nothing on a tap")
        await withCheckedContinuation { done in handler(row) { done.resume() } }
    }

    private static func image(_ width: CGFloat, _ height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    // MARK: The tab bar

    @Test("the tab bar stands at connect, each tab loading; the build fills the same bar and drops an empty area")
    func theTabBarStandsAtConnect() async throws {
        var atConnect: [[String]] = []
        var asked: [Bool] = []
        let (scene, stack) = await Self.scene { scene in
            scene.reads.layout = { _, read in
                asked.append(read)
                return (read ? [.start, .podcasts] : [.start, .podcasts, .music], false)
            }
            scene.reads.prepare = { _ in
                let bar = scene.tabBar
                atConnect = (bar?.templates ?? []).map { ($0 as? CPListTemplate)?.emptyViewTitleVariants ?? [] }
            }
            scene.reads.sections = { _, tab in
                tab == .start ? [CPListSection(items: [CPListItem(text: "Row", detailText: nil)])] : []
            }
        }
        defer { scene.disconnect() }
        #expect(atConnect == Array(repeating: [String(localized: "Loading…")], count: 3),
                "the car waits for its content before it shows the tabs, or a tab does not say it loads")
        #expect(asked == [false, true], "connect and build choose their tabs by the same knowledge")
        #expect(stack.changes == ["root"], "the bar is set in a second place: \(stack.changes)")
        let bar = try #require(stack.templates.first as? CPTabBarTemplate)
        let tabs = bar.templates.compactMap { $0 as? CPListTemplate }
        #expect(tabs.map(\.title) == [String(localized: "Home"), String(localized: "Podcasts")])
        #expect(tabs.first?.sections.count == 1, "the build did not fill the tab")
        #expect(tabs.map(\.emptyViewTitleVariants) == [CarPlayLayout.Tab.start, .podcasts].map {
            CarPlayLayout.emptyTitle(.tab($0)).map { [$0] } ?? []
        }, "a filled tab still says it loads")
    }

    @Test("a disconnect while the first build prepares reads nothing more, and one while it reads sets nothing")
    func aDisconnectEndsTheFirstBuild() async {
        var read = 0
        var followed = 0
        let (_, first) = await Self.scene { scene in
            scene.reads.prepare = { $0.disconnect() }
            scene.reads.sections = { _, _ in read += 1; return [] }
            scene.reads.follow = { _ in followed += 1 }
        }
        #expect(read == 0 && followed == 0, "the build of a scene that is gone goes on")
        #expect(first.changes == ["root"])

        var second: CarPlaySceneDelegate?
        let (_, stack) = await Self.scene { scene in
            second = scene
            scene.reads.layout = { _, read in (read ? [.start] : [.start, .music], false) }
            scene.reads.sections = { scene, _ in scene.disconnect(); return [] }
            scene.reads.follow = { _ in followed += 1 }
        }
        #expect(followed == 0, "a scene that is gone follows the app")
        #expect((stack.templates.first as? CPTabBarTemplate)?.templates.count == 2, "the bar changes after the disconnect")
        #expect(second?.connectTask == nil, "a disconnect leaves the first build held")
    }

    // MARK: What the scene follows

    @Test("a change of the listening, the shows, the downloads, the stations, Up Next or the first unlock rebuilds the lists",
          arguments: ["listening", "shows", "downloads", "stations", "up next", "unlock"])
    func theCarFollows(_ what: String) async {
        var builds = 0
        let (scene, _) = await Self.scene { scene in
            let follow = CarPlaySceneDelegate.Reads().follow
            scene.reads.follow = follow
            scene.reads.settling = .zero
            scene.reads.sections = { _, _ in builds += 1; return [] }
        }
        defer { scene.disconnect() }
        // Each subscription answers once with what stands: that build first.
        await eventually("the build of the subscription itself") { builds >= 2 }
        let before = builds
        switch what {
        case "listening": ListeningRevision.shared.objectWillChange.send()
        case "shows": PodcastSubscriptions.shared.objectWillChange.send()
        case "downloads": DownloadManager.shared.stock.objectWillChange.send()
        case "stations": NotificationCenter.default.post(name: .radioStationsChanged, object: nil)
        case "up next": await Leftover.queue {}
        default: NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        }
        await eventually("a rebuild after \(what)") { builds > before }
    }

    @Test("play and pause rebuild from the kept answers; a failure is asked again, a cancelled rebuild keeps nothing")
    func theServersAnswersStand() async {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba"])
        let (scene, _) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.musicOn = { true }
            scene.reads.sections = { scene, _ in
                _ = await scene.recentAlbums()
                _ = await scene.keptPlaylists()
                return []
            }
        }
        defer { scene.disconnect() }
        #expect(music.asked == ["shelf", "playlists"], "the precondition: the first build asks the server")
        await scene.rebuild()
        #expect(music.asked == ["shelf", "playlists"], "a rebuild without a new title asks the server again")
        // Another title plays: asked anew, and this time in vain.
        let other = CoordinatorRig.make(provider: MockProvider())
        scene.disconnect()
        scene.reads.player = { other }
        let stack = ListedCarStack()
        music.fails = true
        scene.connect(stack)
        // may be nil: a car without a stack connects nothing, and the checks on the lists follow
        await scene.connectTask?.value
        #expect(music.asked.count == 4, "a new connect does not ask")
        music.fails = false
        await scene.rebuild()
        #expect(music.asked.count == 6, "a failed answer stands until the title changes")
        await scene.rebuild()
        #expect(music.asked.count == 6)
    }

    @Test("an answer a cancelled rebuild fetched is not kept for the newer one")
    func aCancelledRebuildKeepsNoAnswer() async {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba"])
        let (scene, _) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.musicOn = { true }
        }
        defer { scene.disconnect() }
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            _ = await scene.recentAlbums()
            _ = await scene.keptPlaylists()
        }
        await cancelled.value
        _ = await scene.recentAlbums()
        _ = await scene.keptPlaylists()
        #expect(music.asked == ["shelf", "playlists", "shelf", "playlists"], "the cancelled answer stands: \(music.asked)")
        _ = await scene.recentAlbums()
        #expect(music.asked.count == 4, "a whole answer is asked again")
    }

    // MARK: The stack

    @Test("a list goes on the stack while there is room, the player lies in it once and is gone back to")
    func theStackKeepsItsRules() async {
        let (scene, stack) = await Self.scene()
        defer { scene.disconnect() }
        let player = CPNowPlayingTemplate.shared
        scene.showNowPlaying()
        #expect(stack.topTemplate === player, "the player is not laid on")
        scene.showNowPlaying()
        #expect(stack.changes == ["root", "push"], "the player on top is laid on again: \(stack.changes)")
        scene.push(CPListTemplate(title: "Late", sections: []))
        scene.showNowPlaying()
        #expect(stack.changes == ["root", "push", "push", "back"] && stack.topTemplate === player,
                "the car does not go back to the player under a list: \(stack.changes)")
        while stack.templates.count < CarPlayLayout.stackLimit { stack.lay(CPListTemplate(title: "Level", sections: [])) }
        scene.push(CPListTemplate(title: "One too many", sections: []))
        #expect(stack.templates.count == CarPlayLayout.stackLimit, "a list goes on beyond the limit")
        let (other, full) = await Self.scene()
        defer { other.disconnect() }
        while full.templates.count < CarPlayLayout.stackLimit { full.lay(CPListTemplate(title: "Level", sections: [])) }
        other.showNowPlaying()
        #expect(full.changes == ["root"], "the player goes on beyond the limit")
    }

    @Test("a second tap on Up Next lays no second list")
    func upNextTwicePushesOneList() async {
        let (scene, stack) = await Self.scene()
        defer { scene.disconnect() }
        await scene.pushUpNext()
        #expect(stack.topList?.title == String(localized: "Up Next"), "the precondition: the list is on top")
        await scene.pushUpNext()
        #expect(stack.changes == ["root", "push"], "a second tap lays a second list: \(stack.changes)")
    }

    @Test("a second tap on Up Next while the first list waits for its pictures lays no second list")
    func upNextTwiceBeforeTheListStands() async {
        let player = CoordinatorRig.make(provider: MockProvider())
        player.context.replace(ids: (1...3).map { "\(FreeCatalog.librivoxPrefix)90000\($0)" }, source: "Shelf")
        var asked = 0
        var held: CheckedContinuation<Void, Never>?
        let (scene, stack) = await Self.scene { scene in
            scene.reads.player = { player }
            scene.reads.coverAddress = { _ in URL(string: "https://covers.example/a") }
            scene.reads.picture = { _ in
                asked += 1
                if asked == 1 { await withCheckedContinuation { held = $0 } }
                return nil
            }
        }
        defer { scene.disconnect() }
        let first = Task { await scene.pushUpNext() }
        await eventually("the first list waits for a picture") { held != nil }
        await scene.pushUpNext()
        #expect(stack.changes == ["root"], "the second tap lays a list before the first: \(stack.changes)")
        held?.resume()
        await first.value
        #expect(stack.changes == ["root", "push"], "an impatient second tap lays a second list: \(stack.changes)")
    }

    // MARK: An open

    @Test("an open that started nothing shows the app's sentence with OK, one that runs shows the player")
    func anOpenShowsThePlayerOrTheSentence() async throws {
        let (scene, stack) = await Self.scene()
        defer { scene.disconnect() }
        let player = scene.reads.player()
        await scene.openThenShow("li_a") { player.loadError = "Offline." }
        #expect(stack.hint?.titleVariants == ["Offline."], "the player would show another title")
        #expect(stack.hint?.actions.count == 1, "the sentence has no OK")
        #expect(stack.topTemplate !== CPNowPlayingTemplate.shared)
        player.loadError = nil
        await scene.openThenShow("li_a") {}
        #expect(stack.topTemplate === CPNowPlayingTemplate.shared, "an open without a sentence keeps no player")
    }

    /// A list is judged by the title active BEFORE its open: a sentence left
    /// from before does not beat a title that now runs.
    @Test("a list whose title runs shows the player, whatever sentence stands")
    func aListIsJudgedByTheTitleBefore() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let source = OrdersWaitForProgressTests.DeadOrAliveProvider(file: try own.write(SilentAudio.wav(seconds: 1), to: "a.wav"))
        let player = CoordinatorRig.make(provider: source)
        player.route = { _ in source }
        let (scene, stack) = await Self.scene { $0.reads.player = { player } }
        defer {
            player.viewModel?.stop()
            scene.disconnect()
        }
        let id = "car-\(UUID().uuidString)"
        await Reachability.$assumed.withValue(true) {
            await scene.openThenShow(nil) {
                await player.open(item: Self.title(id, "Alpha"), autoplay: false)
                player.loadError = "stale"
            }
        }
        #expect(player.activeItem?.id == id, "the precondition: the list's title runs")
        #expect(stack.hint == nil && stack.topTemplate === CPNowPlayingTemplate.shared, "a list that runs shows a sentence")
    }

    @Test("a list starts as the store holds it at the tap; one that left the store starts nothing")
    func aListStartsAsItStands() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = MaerPlaylists(database: own.database())
        var started: [[String]] = []
        let (scene, stack) = await Self.scene { scene in
            scene.reads.lists = { store }
            scene.reads.startList = { list, _, _ in started.append(list.itemIds) }
        }
        defer { scene.disconnect() }
        let list = store.create(name: "Runde", itemIds: ["sub:song:1"])
        let row = scene.playlistRow(list)
        _ = store.add(itemId: "sub:song:2", to: list.id)
        try await Self.tap(row)
        #expect(started == [["sub:song:1", "sub:song:2"]], "the list starts as it stood when the tab was built: \(started)")
        #expect(stack.topTemplate === CPNowPlayingTemplate.shared, "the start does not go through the car's open")
        store.delete(playlistId: list.id)
        try await Self.tap(row)
        #expect(started.count == 1, "a list that left the store starts")
    }

    /// The start is the app's own here, not a stand-in.
    @Test("a list with nothing to play now says so in the car instead of the player as it was", .ownStores,
          arguments: ["show:unknown-here", "rule:newest:unknown-here"])
    func aListWithNothingToPlaySaysSo(entry: String) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = MaerPlaylists(database: own.database())
        let player = CoordinatorRig.make(provider: MockProvider(),
                                         notices: PlaybackNotices(ablage: Ablage(directory: own.file("notices"))))
        let (scene, stack) = await Self.scene { scene in
            scene.reads.lists = { store }
            scene.reads.player = { player }
        }
        defer { scene.disconnect() }
        let row = scene.playlistRow(store.create(name: "Runde", itemIds: [entry]))
        try await Reachability.$assumed.withValue(false) { try await Self.tap(row) }
        #expect(stack.hint?.titleVariants.isEmpty == false, "the tap says nothing")
        #expect(stack.topTemplate !== CPNowPlayingTemplate.shared, "the player appears as it was")
    }

    // MARK: The pages

    @Test("a page whose question failed says so with its code, an empty one says it holds nothing")
    func aFailedPageIsNoEmptyOne() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: [])
        let (scene, stack) = await Self.scene { $0.reads.music = { music } }
        defer { scene.disconnect() }
        await scene.pushAlbums()
        let empty = try #require(stack.topList)
        #expect(empty.sections.isEmpty)
        let nothing = try #require(CarPlayLayout.emptyTitle(.albums))
        #expect(empty.emptyViewTitleVariants == [nothing])
        music.fails = true
        await scene.pushAlbums()
        let failed = try #require(stack.topList)
        #expect(failed !== empty, "a page that failed is not shown")
        #expect(failed.emptyViewTitleVariants.first?.hasPrefix(String(localized: "The source did not answer.")) == true,
                "a failed page reads as an empty library: \(failed.emptyViewTitleVariants)")
        stack.change(.back(to: empty), animated: false) { _, _ in }
        await scene.pushArtists()
        #expect(stack.topList?.emptyViewTitleVariants.first?.hasPrefix(String(localized: "The source did not answer.")) == true)
    }

    @Test("the pictures of a page are asked once each, counted, and stand in the row in their proportions")
    func aRowsPictureFitsTheCar() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba", "Cure"])
        var asked: [String] = []
        let maximum = Self.rowPicture
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.coverAddress = { URL(string: "https://covers.example/\($0.suffix(4))") }
            scene.reads.picture = { address in
                asked.append(address.lastPathComponent)
                return Self.image(maximum.width * 4, maximum.height * 4)
            }
        }
        defer { scene.disconnect() }
        let before = scene.coversAsked
        await scene.pushAlbums()
        let rows = Self.rows(stack.topList)
        #expect(rows.map(\.text) == ["Abba", "Cure"])
        #expect(asked.sorted() == ["Abba", "Cure"])
        #expect(scene.coversAsked - before == 2, "a cover past the counting way")
        for row in rows {
            let size = try #require(row.image?.size, "a row without its picture")
            // The list item lays a picture into its own measure, whatever it
            // is given; that no row hands one over in its own size is held by
            // `CarPlayCostTests`.
            #expect(abs(size.width / size.height - maximum.width / maximum.height) < 0.01, "the picture lost its proportions: \(size)")
        }
    }

    @Test("an artist opens a page of every title, a section per album, and says how many albums did not load")
    func anArtistOpensItsPage() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: [])
        var played: [String] = []
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.artistAlbums = { artist in
                #expect(artist.itemId == "sub:artist:1", "another artist is asked")
                return [Self.title("al_1", "First"), Self.title("al_2", "Lost"), Self.title("al_3", "Third")]
            }
            scene.reads.detail = { id in
                if id == "al_2" { throw URLError(.timedOut) }
                let chapters = (0..<2).map { ABSChapter(id: $0, start: Double($0) * 100, end: Double($0 + 1) * 100, title: "\(id)-\($0)") }
                return LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 200, chapters: chapters, tracks: nil),
                                         userMediaProgress: nil)
            }
            scene.reads.playAlbum = { item, start, _ in played.append("\(item.id)@\(Int(start))") }
        }
        defer { scene.disconnect() }
        await scene.pushArtists()
        try await Self.tap(Self.rows(stack.topList).first)
        let page = try #require(stack.topList)
        #expect(page.title == "Cure")
        #expect(page.sections.map(\.header) == ["First", "Third", nil], "the page is not a section per album")
        #expect(Self.rows(page).map(\.text) == ["al_1-0", "al_1-1", "al_3-0", "al_3-1", CarPlayLayout.missingAlbums(1)],
                "an album that did not load is dropped without a word")
        #expect(stack.templates.count == 3, "a title is out of reach under the album's own page")
        try await Self.tap(Self.rows(page).dropFirst(3).first)
        #expect(played == ["al_3@100"], "a title does not play its album from itself: \(played)")
        #expect(stack.topTemplate === CPNowPlayingTemplate.shared)
    }

    @Test("a title on an album's own page plays the album from it")
    func aTitleOfAnAlbumPlaysFromIt() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba"])
        var played: [String] = []
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.detail = { id in
                let chapters = (0..<2).map { ABSChapter(id: $0, start: Double($0) * 100, end: Double($0 + 1) * 100, title: "t\($0)") }
                return LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 200, chapters: chapters, tracks: nil),
                                         userMediaProgress: nil)
            }
            scene.reads.playAlbum = { item, start, _ in played.append("\(item.id)@\(Int(start))") }
        }
        defer { scene.disconnect() }
        await scene.pushAlbums()
        try await Self.tap(Self.rows(stack.topList).first)
        #expect(Self.rows(stack.topList).map(\.text) == ["t0", "t1"])
        try await Self.tap(Self.rows(stack.topList).last)
        #expect(played == ["sub:album:Abba@100"], "\(played)")
    }

    @Test("All Books shows the whole library whatever the app filters, and not over a screen opened meanwhile", .ownStores)
    func allBooksIgnoresTheFilter() async throws {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        library.entries = [LibraryEntry(item: Self.title("li_b", "Beta"), progress: nil),
                           LibraryEntry(item: Self.title("li_a", "Alpha"), progress: nil)]
        library.filterOption = .fertig
        try #require(library.sortedFilteredEntries.isEmpty, "the precondition: the app's filter hides both")
        var opensAnother: (() -> Void)?
        let (scene, stack) = await Self.scene { scene in
            scene.reads.library = { library }
            scene.reads.coverAddress = { _ in URL(string: "https://covers.example/a") }
            scene.reads.picture = { _ in
                opensAnother?()
                return nil
            }
        }
        defer { scene.disconnect() }
        let page = try #require(scene.pages(for: .audiobooks).first { $0.title == String(localized: "All Books") })
        await page.open()
        #expect(Set(Self.rows(stack.topList).compactMap(\.text)) == ["Alpha", "Beta"], "the car inherits the app's filter")
        // The person opens another screen while the covers load.
        let root = try #require(stack.templates.first)
        stack.change(.back(to: root), animated: false) { _, _ in }
        let other = CPListTemplate(title: "Another", sections: [])
        opensAnother = {
            if stack.topTemplate !== other { stack.lay(other) }
        }
        await page.open()
        #expect(stack.topTemplate === other, "a late list is pushed over the screen opened since")
    }

    @Test("the sort of All Books leaves the main thread free")
    func theSortLeavesTheMainThread() async {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        library.entries = (0..<2_000).map { LibraryEntry(item: Self.title("li_\($0)", "Book \($0 * 7_919 % 2_000)"), progress: nil) }
        var ran = false
        Task { ran = true }
        #expect(await library.sortedEntriesOffMain().count == 2_000)
        #expect(ran, "what waited on the main thread waits for the whole sort")
    }

    @Test("an artist's page asks no more albums than the car can show")
    func anArtistsPageAsksWhatItShows() async throws {
        let most = Self.mostSections
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: [])
        var asked = 0
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.artistAlbums = { _ in (0..<most + 3).map { Self.title("al_\($0)", "Album \($0)") } }
            scene.reads.detail = { _ in
                asked += 1
                throw URLError(.timedOut)
            }
        }
        defer { scene.disconnect() }
        await scene.pushArtists()
        try await Self.tap(Self.rows(stack.topList).first)
        #expect(asked == most, "\(asked) albums are asked for \(most) sections")
        #expect(stack.topList?.emptyViewTitleVariants.first?.hasPrefix(String(localized: "The source did not answer.")) == true,
                "a page without an album that loaded reads as an empty one")
    }

    @Test("the list of the shows loads eight pictures at once and never more, and keeps every show in its order", .ownStores)
    func theShowsLoadEightPicturesAtOnce() async throws {
        let names = (0..<Self.mostRows).map { "Show \($0)" }
        let timer = HandTimer()
        var held = true
        var asked: Set<String> = []
        let (scene, stack) = await Self.scene { scene in
            scene.reads.shows = {
                names.enumerated().map { index, name in
                    var show = OwnPodcastStore.show("https://feeds.example/\(index)", title: name)
                    show.artworkURL = "https://covers.example/\(index)"
                    return show
                }
            }
            scene.reads.picture = { address in
                asked.insert(address.lastPathComponent)
                if held { await timer.pause(1) }
                return nil
            }
        }
        defer { scene.disconnect() }
        let page = try #require(scene.pages(for: .podcasts).first { $0.title == String(localized: "Shows") })
        let opening = Task { await page.open() }
        await eventually("eight pictures load") { timer.seconds.count >= 8 }
        // Every load that is let in has begun before they are counted.
        for _ in 0..<50 { await Task.yield() }
        #expect(timer.seconds.count == 8, "\(timer.seconds.count) pictures load at once")
        held = false
        timer.end()
        await opening.value
        #expect(asked.count == names.count, "a show's picture was not asked")
        #expect(Self.rows(stack.topList).map(\.text) == names)
    }

    // MARK: The stations

    @Test("the radio tab fits both sections into one list, favourites first, each station once and by the app's name")
    func theRadioTabFits() async throws {
        let most = Self.mostRows
        func station(_ index: Int) -> RadioStation {
            RadioStation(id: "radio:rb:\(index)", name: "Sender \(index)", streamURL: "https://stream.example/\(index)")
        }
        var kept: (favorites: [RadioStation], recents: [RadioStation]) = ([], [])
        let picture = Self.image(10, 10)
        let (scene, _) = await Self.scene { scene in
            scene.reads.stations = { kept }
            scene.reads.stationPicture = { _, _ in picture }
        }
        defer { scene.disconnect() }
        kept = ([station(1)], [station(1), station(2)])
        let both = await scene.radioSections()
        #expect(both.map(\.header) == [String(localized: "Favorites"), String(localized: "Recently Played")])
        #expect(both.map(\.items.count) == [1, 1], "a favourite stands twice")
        #expect((both.first?.items.first as? CPListItem)?.text == RadioMapping.displayName("Sender 1"))
        kept = ((0..<most - 1).map { station($0) }, (most..<most + 5).map { station($0) })
        #expect(await scene.radioSections().map(\.items.count) == [most - 1, 1], "each section is cut by itself")
        kept.favorites = (0..<most + 3).map { station($0) }
        #expect(await scene.radioSections().map(\.items.count) == [most])
    }

    @Test("a station's picture comes through the gate: a wide logo gives way to the square icon of the same address")
    func theStationsPictureKeepsTheGate() async {
        let wide = Self.image(300, 60)
        let square = Self.image(64, 64)
        var past = 0
        var asked: [String] = []
        var logo: UIImage? = wide
        var icon: UIImage? = square
        let (scene, _) = await Self.scene { scene in
            scene.reads.picture = { _ in past += 1; return square }
            scene.reads.stationPicture = { address, id in asked.append("logo \(address?.absoluteString ?? "") \(id)"); return logo }
            scene.reads.stationIcon = { address, id in asked.append("icon \(address?.absoluteString ?? "") \(id)"); return icon }
        }
        defer { scene.disconnect() }
        let station = RadioStation(id: "radio:rb:1", name: "Sender", streamURL: "https://stream.example/1",
                                   faviconURL: "https://icons.example/1.png")
        #expect(await scene.stationImage(station) === square, "a word mark stands as a line in the row")
        #expect(asked == ["logo https://icons.example/1.png radio:rb:1", "icon https://icons.example/1.png radio:rb:1"])
        icon = wide
        let onGround = await scene.stationImage(station).size
        #expect(onGround.width == onGround.height, "a word mark without a square icon is not laid on a square: \(onGround)")
        logo = square
        #expect(await scene.stationImage(station) === square)
        logo = nil
        #expect(await scene.stationImage(station).size.width > 0, "a station without a logo has no placeholder")
        #expect(past == 0, "a picture of a station came past the gate")
    }

    // MARK: The player's buttons

    @Test("a song with two titles waiting has the shuffle button, a song alone has none")
    func aSongWithARestHasTheShuffle() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let source = OrdersWaitForProgressTests.DeadOrAliveProvider(file: try own.write(SilentAudio.wav(seconds: 1), to: "a.wav"))
        let player = CoordinatorRig.make(provider: source)
        player.route = { _ in source }
        let (scene, _) = await Self.scene { $0.reads.player = { player } }
        defer {
            player.viewModel?.stop()
            scene.disconnect()
        }
        await Reachability.$assumed.withValue(true) {
            await player.open(item: Self.title("sub:song:car", "Song"), autoplay: false)
        }
        try #require(player.activeItem?.id == "sub:song:car", "the precondition: a song is the title")
        func shuffles() -> Bool {
            scene.updatePlayerExtras()
            return CPNowPlayingTemplate.shared.nowPlayingButtons.contains { $0 is CPNowPlayingShuffleButton }
        }
        #expect(!shuffles(), "a song alone has a shuffle")
        player.context.replace(ids: ["sub:song:1", "sub:song:2", "sub:song:3"], source: "Album")
        #expect(shuffles(), "a song with a rest behind it has no shuffle")
    }

    @Test("a page that waits for its pictures is not laid over a screen opened meanwhile")
    func aLatePageStaysOff() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba"])
        var opens: (() -> Void)?
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.coverAddress = { _ in URL(string: "https://covers.example/a") }
            scene.reads.picture = { _ in opens?(); return nil }
        }
        defer { scene.disconnect() }
        opens = { stack.lay(CPListTemplate(title: "Opened meanwhile", sections: [])) }
        await scene.pushAlbums()
        #expect(stack.topList?.title == "Opened meanwhile", "a late page covers the screen opened after it")
        opens = nil
        await scene.pushAlbums()
        #expect(stack.topList?.title == String(localized: "Albums"), "a page nobody overtook does not show")
    }

    nonisolated enum LatePage: CaseIterable { case shows, playlists, titles, artists }

    /// Every page of the car that waits before it shows.
    @Test("no page is laid over a screen opened while it was asked, and each shows when nothing came between", arguments: LatePage.allCases)
    func everyLatePageStaysOff(_ page: LatePage) async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: ["Abba"])
        var opens: (() -> Void)?
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { opens?(); return music }
            scene.reads.shows = { opens?(); return [] }
            scene.reads.detail = { id in
                opens?()
                return LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 1, chapters: nil, tracks: nil),
                                         userMediaProgress: nil)
            }
        }
        defer { scene.disconnect() }
        let album = Self.title("sub:album:1", "Album")
        func push() async -> String {
            switch page {
            case .shows: await scene.pushShows(); return String(localized: "Shows")
            case .playlists: await scene.pushPlaylists(); return String(localized: "Playlists")
            case .titles: await scene.pushTitles(of: album); return album.title
            case .artists: await scene.pushArtists(); return String(localized: "Artists")
            }
        }
        opens = { stack.lay(CPListTemplate(title: "Opened meanwhile", sections: [])) }
        _ = await push()
        #expect(stack.topList?.title == "Opened meanwhile", "a late page covers the screen opened after it")
        opens = nil
        let title = await push()
        #expect(stack.topList?.title == title, "a page nobody overtook does not show")
    }

    @Test("an artist's page is not laid over a screen opened while its albums were asked")
    func aLateArtistStaysOff() async throws {
        let music = MusicUnionTests.Stand(prefix: "sub:", titles: [])
        var opens: (() -> Void)?
        let (scene, stack) = await Self.scene { scene in
            scene.reads.music = { music }
            scene.reads.artistAlbums = { _ in opens?(); return [] }
        }
        defer { scene.disconnect() }
        opens = { stack.lay(CPListTemplate(title: "Opened meanwhile", sections: [])) }
        await scene.pushArtists()
        try await Self.tap(Self.rows(stack.topList).first)
        #expect(stack.topList?.title == "Opened meanwhile", "a late page covers the screen opened after it")
    }

    @Test("the first unlock after a restart has the car read again what it could not read, until it disconnects")
    func theUnlockReadsAgain() async {
        var reads = 0
        let center = NotificationCenter()
        let (scene, _) = await Self.scene { $0.reads.rereadAccess = { reads += 1 } }
        scene.followUnlock(in: center)
        center.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await eventually("the access is read again") { reads == 1 }
        scene.disconnect()
        center.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        for _ in 0..<20 { await Task.yield() }
        #expect(reads == 1, "a car that is gone reads on")
    }
}
#endif
