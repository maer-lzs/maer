// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A server moved, the app named its new address, and the person entered it:
/// it is the same server. Everything this device keeps of it is there at once,
/// without a network. Every other address is another server, as before.
@MainActor
@Suite(.serialized, .ownStores)
struct NamedMoveTests {
    nonisolated enum Entered: CaseIterable, Sendable {
        case asNamed, underItsFolder, afterAnError
        case anotherHost, anotherFolder, anotherUser, neverNamed
        var isTheSame: Bool { [.asNamed, .underItsFolder, .afterAnError].contains(self) }
    }

    /// Signed in at a server in a folder that moved to `www.`; what the person
    /// enters then. `album` and `song` are of this run alone.
    private struct Stand {
        let run = UUID().uuidString.lowercased()
        var old: String { "https://\(run).example/music" }
        var album: String { "sub:album:\(run)" }
        var account: String { HeldPlayRule.account(service: "sub", server: old, user: "anna") }

        func address(_ entered: Entered) -> String {
            switch entered {
            case .asNamed, .neverNamed: "https://www.\(run).example"
            case .underItsFolder, .afterAnError, .anotherUser: "https://WWW.\(run).example/music/"
            case .anotherHost: "https://m.\(run).example/music"
            case .anotherFolder: "https://www.\(run).example/other"
            }
        }

        @MainActor func signedIn(_ entered: Entered) throws {
            AppStorageKeys.subsonicEnabledValue = false
            AppStorageKeys.subsonicServerURLValue = old
            AppStorageKeys.subsonicUsernameValue = "anna"
            AppStorageKeys.setSubsonicPassword("secret-7")
            let server = try #require(URL(string: old))
            if entered != .neverNamed { RedirectFindings.shared.note(.moved(to: "www.\(run).example"), server: server) }
            // Without a network the sentence goes, and the person read it.
            if entered == .afterAnError { RedirectFindings.shared.note(nil, server: server) }
        }

        @MainActor func enter(_ entered: Entered) {
            let user = entered == .anotherUser ? "ben" : "anna"
            let kept = SubsonicSourceView.storeAddress(serverURL: address(entered), username: user, password: "secret-7", passwordTyped: true).password
            AppStorageKeys.subsonicUsernameValue = user
            if !kept.isEmpty { AppStorageKeys.setSubsonicPassword(kept) }
        }
    }

    @Test("downloads, the queue, what plays next, the history and the places of a moved Navidrome are there at the address the app named, without a network; at every other one as before",
          arguments: Entered.allCases)
    func everythingIsThere(entered: Entered) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let stand = Stand()
        try stand.signedIn(entered)
        for kind in MusicRowKind.allCases { MusicServerStampBook.stamp(stand.album, kind: kind) }
        ListeningStore.record(stand.album, position: 50, duration: 600, atMs: RestoreAsksFirstTests.ago(20))
        AppStorageKeys.subsonicKnownLibraries = [.init(id: "1", name: "Music")]
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("moved-\(stand.run)", isDirectory: true)
        // bearable, because a leftover of a run lies in the temporary folder
        defer { try? FileManager.default.removeItem(at: home) }
        let downloads = try await Self.downloaded(stand.album, in: home)
        try #require(downloads.isDownloaded(itemId: stand.album), "the precondition: it plays before the move")

        stand.enter(entered)

        let there = MusicRowKind.allCases.filter { $0 != .stand && !MusicServerStampBook.isElsewhere(stand.album, kind: $0) }
        // Another user at the address named is another account, and it is not the server before either.
        #expect(there == (entered.isTheSame ? MusicRowKind.allCases.filter { $0 != .stand } : []))
        #expect(downloads.isDownloaded(itemId: stand.album) == entered.isTheSame, "the download of the same server does not play")
        #expect(ListeningStore.position(stand.album) == (entered.isTheSame ? 50 : nil))
        #expect(AppStorageKeys.subsonicKnownLibraries.isEmpty != entered.isTheSame, "what the person assigned is gone")
        #expect(AppStorageKeys.subsonicStoredPassword == Secret("secret-7"))
        // A later start finds the same.
        SubsonicProvider.shared.reloadConfig()
        HeldStands(defaults: AppStorageKeys.store).settle()
        #expect(ListeningStore.position(stand.album) == (entered.isTheSame ? 50 : nil))
        #expect(MusicServerStampBook.isElsewhere(stand.album, kind: .download) != entered.isTheSame)
    }

    @Test("what waits for the server goes out at the address the app named, also a place of an older version; at every other one it waits as before",
          arguments: Entered.allCases)
    func whatWaitsGoesOut(entered: Entered) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let stand = Stand(), older = "sub:album:older-\(UUID().uuidString)"
        try stand.signedIn(entered)
        let storage = SyncQueueSwitchTests.Storage()
        let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        #expect(await queue.enqueue(itemId: stand.album, currentTime: 50, duration: 600, isFinished: false, account: AccountStamp.now(.subsonic)))
        storage.dict[older] = SyncQueueSwitchTests.entry(ABSServerScope.identity(of: stand.old))
        HeldPlays.app.hold(HeldPlay(song: "s", account: stand.account, heardMs: 1_000, isUnderway: false))
        let playing = MusicAccountSwitch.stored(for: stand.album)

        stand.enter(entered)
        await queue.normalizeServers()

        let now = ABSServerScope.identity(of: stand.address(entered))
        for title in [stand.album, older] { #expect((storage.dict[title]?.server == now) == entered.isTheSame, "\(title)") }
        let account = HeldPlayRule.account(service: "sub", server: stand.address(entered), user: "anna")
        #expect(HeldPlays.app.waiting(for: account).count == (entered.isTheSame ? 1 : 0), "a play heard at the server is lost")
        #expect(HeldPlays.app.waiting(for: stand.account).isEmpty)
        #expect(MusicAccountSwitch.isLeft(playing, now: MusicAccountSwitch.stored(for: stand.album)) != entered.isTheSame,
                "the place of what plays is not written any more")
    }

    @Test("a moved Jellyfin keeps its places before it answers, and its access stays behind; at another address they wait for the sign-in",
          arguments: [true, false])
    func jellyfinToo(asNamed: Bool) throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let run = UUID().uuidString.lowercased(), title = "jf:album:\(run)"
        AppStorageKeys.jellyfinEnabledValue = false
        AppStorageKeys.jellyfinServerURLValue = "https://\(run).example"
        AppStorageKeys.jellyfinUsernameValue = "anna"
        AppStorageKeys.jellyfinUserIdValue = run.replacingOccurrences(of: "-", with: "")
        AppStorageKeys.setJellyfinToken("token-old")
        ListeningStore.record(title, position: 50, duration: 600, atMs: RestoreAsksFirstTests.ago(20))
        RedirectFindings.shared.note(.moved(to: "www.\(run).example"), server: try #require(URL(string: "https://\(run).example")))
        JellyfinSourceView.keep(serverURL: asNamed ? "https://www.\(run).example" : "https://m.\(run).example", username: "anna",
                                password: "secret-7", passwordTyped: true)
        #expect(ListeningStore.position(title) == (asNamed ? 50 : nil))
        #expect(AppStorageKeys.jellyfinStoredToken == nil, "the access of the address before goes along")
        #expect(AppStorageKeys.jellyfinUserIdValue.isEmpty)
    }

    /// What plays while the person enters the address, and whether the server
    /// there names songs for it.
    nonisolated enum Playing: CaseIterable, Sendable {
        case namedAndKnown, namedAndRefused, namedAndEmpty, elsewhereAndEmpty
        var isNamed: Bool { self != .elsewhereAndEmpty }
        func album(_ id: String) -> String {
            switch self {
            case .namedAndKnown: Self.songs(id)
            case .namedAndRefused: #""error":{"code":70,"message":"gone"}"#
            case .namedAndEmpty, .elsewhereAndEmpty: #""album":{"id":"\#(id)","name":"Album","song":[]}"#
            }
        }
        static func songs(_ id: String) -> String {
            #""album":{"id":"\#(id)","name":"Album","song":[{"id":"s1","title":"One","duration":300},{"id":"s2","title":"Two","duration":300}]}"#
        }
    }

    @Test("the place of an album that plays goes to the address the app named, with the songs it began with; one whose songs the server does not name is not taken for sent",
          arguments: Playing.allCases)
    func whatPlaysKeepsItsPlace(playing: Playing) async throws {
        defer { MusicSignInUnreadTests.sourcesReadTheAppAgain() }
        let run = UUID().uuidString.lowercased(), title = "sub:album:\(run)"
        let server = try await LoopbackServer.start { request in
            let isNew = request.header("Host")?.hasPrefix("localhost") == true
            let body = switch request.path.split(separator: "/").last.map({ $0.replacingOccurrences(of: ".view", with: "") }) {
            case "getAlbum": isNew ? playing.album(run) : Playing.songs(run)
            case "getBookmarks": #""bookmarks":{}"#
            default: #""type":"navidrome""#
            }
            return .answer(.json(#"{"subsonic-response":{"status":"\#(body.contains("error") ? "failed" : "ok")","version":"1.16.1",\#(body)}}"#))
        }
        defer { server.stop() }
        let old = server.url().absoluteString, new = server.url(host: "localhost").absoluteString
        AppStorageKeys.musicTabEnabledValue = true
        AppStorageKeys.subsonicEnabledValue = true
        AppStorageKeys.subsonicServerURLValue = old
        AppStorageKeys.subsonicUsernameValue = "anna"
        AppStorageKeys.setSubsonicPassword("secret-7")
        let provider = SubsonicProvider.shared
        provider.reloadConfig()
        _ = try await provider.fetchItemDetail(itemId: title)
        provider.notePlaybackStarted(itemId: title)
        try await provider.updateProgress(itemId: title, currentTime: 40, duration: 600, isFinished: false)
        try #require(server.requests.contains { $0.path.contains("createBookmark") }, "the precondition: a place goes out")

        if playing.isNamed { RedirectFindings.shared.note(.moved(to: "localhost:\(server.port)"), server: server.url()) }
        let kept = SubsonicSourceView.storeAddress(serverURL: new, username: "anna", password: "secret-7", passwordTyped: true).password
        if !kept.isEmpty { AppStorageKeys.setSubsonicPassword(kept) }
        provider.reloadConfig()

        var isTaken = true
        do {
            try await provider.updateProgress(itemId: title, currentTime: 350, duration: 600, isFinished: false)
        } catch {
            isTaken = false
        }
        let there = server.requests.filter { $0.path.contains("createBookmark") && $0.header("Host")?.hasPrefix("localhost") == true }
        #expect(isTaken == playing.isNamed, "a place nobody sent counts as sent, or one that went out waits")
        #expect(there.map { $0.query("id") } == (playing.isNamed ? ["s2"] : []))
        #expect(there.allSatisfy { $0.query("position") == "50000" })
    }

    /// A finished download of `id`, as a start finds it.
    private static func downloaded(_ id: String, in home: URL) async throws -> DownloadManager {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let folder = home.appendingPathComponent("Downloads", isDirectory: true).appendingPathComponent(DownloadManager.folderName(of: id), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: folder.appendingPathComponent("0.mp3"))
        try Data(id.utf8).write(to: folder.appendingPathComponent(".item-id"))
        let database = MaerDatabase(path: home.appendingPathComponent("maer.sqlite").path)
        let detail = LibraryItemDetail(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Album", authorName: nil, narratorName: nil, seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: 600, chapters: nil, tracks: nil), userMediaProgress: nil)
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
        _ = try await rows.apply(previous: [:], current: [id: detail])
        let manager = DownloadManager(documents: home, database: database)
        await manager.ensureScanned()
        return manager
    }
}
#endif
