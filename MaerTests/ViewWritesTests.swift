// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Views that write or delete the wrong thing. The decisions stand in pure
/// rules; that the views ask them is held by `SurfaceRuleCallersFenceTests` in
/// `tools/fences`.
struct ViewWritesTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    @Test("point 1: a page stores only an address the person committed")
    func onlyACommittedAddressIsStored() throws {
        #expect(SourcePageWrite.addressToStore(field: "https://nav", committed: false) == nil,
                "a half typed address is stored when a switch moves")
        #expect(SourcePageWrite.addressToStore(field: "https://music.example", committed: true) == "https://music.example")
    }

    @Test("point 2: opening and closing a page writes no switch")
    func anUnchangedSwitchIsNotWritten() {
        #expect(SourcePageWrite.switchToWrite(readAtOpen: true, onPage: true) == nil,
                "closing the page writes back the switch it read when it opened")
        #expect(SourcePageWrite.switchToWrite(readAtOpen: false, onPage: false) == nil)
        #expect(SourcePageWrite.switchToWrite(readAtOpen: false, onPage: true) == true)
    }

    @Test("point 3: disconnecting gpodder turns its switch off", .needsTheSources)
    func disconnectTurnsTheSwitchOff() throws {
        let page = try source("Sources/Views/GPodderSettingsView.swift")
        let start = try #require(page.range(of: "GPodderSync.shared.disconnect()"), "the disconnect is gone")
        #expect(page[start.upperBound...].prefix(300).contains("enabled = false"),
                "the switch stays on after the disconnect and is written on again when the page closes")
    }

    @Test("point 4: Pinchflat stores nothing before the server answered with a channel list", .ownStores)
    @MainActor
    func pinchflatTriesBeforeItStores() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        let url = server.url()
        let host = try #require(url.host)
        do {
            _ = try await PinchflatClient.signIn(url: url, typedToken: "typed-token", typedUser: "anna", password: "typed-password")
            Issue.record("a refused sign-in passed")
        } catch PinchflatClient.FetchError.unauthorized {
            // The server's no, as the form says it.
        }
        #expect(PinchflatClient.serverURL == nil, "the address is stored before any answer of the server")
        #expect(PinchflatClient.routeToken(host: host) == nil && PinchflatClient.credentials(host: host) == nil,
                "the access is stored before any answer of the server")

        server.reply { _ in
            .answer(.json(#"<opml version="2.0"><body><outline type="rss" text="Channel" xmlUrl="https://tube.example/sources/1/feed.xml"/></body></opml>"#))
        }
        let kept = try await PinchflatClient.signIn(url: url, typedToken: "typed-token", typedUser: "anna", password: "typed-password")
        #expect(kept)
        #expect(PinchflatClient.serverURL == url)
        #expect(PinchflatClient.routeToken(host: host) == "typed-token")
        #expect(PinchflatClient.credentials(host: host)?.password == "typed-password")

        #expect(try await PinchflatClient.signIn(url: url, typedToken: "", typedUser: "anna", password: ""))
        #expect(PinchflatClient.credentials(host: host)?.password == "typed-password", "a name typed alone emptied the kept password")
    }

    @Test("point 5 and others: an answer belongs only to what was asked")
    func anAnswerForAnotherQuestionIsNotCurrent() {
        #expect(!AskedStill.current(asked: "https://a.example", now: "https://b.example"),
                "an answer for another address counts as current")
        #expect(AskedStill.current(asked: "https://a.example", now: "https://a.example"))
    }

    @Test("the line of a search stands only while the page asks that question, and only its own end takes it away")
    func theLineOfASearch() {
        var running = RunningQuestion()
        #expect(!running.shows(now: nil) && !running.shows(now: "apple|abc"))
        running.begins("apple|abc")
        #expect(running.shows(now: "apple|abc"))
        #expect(!running.shows(now: nil), "the field is empty or holds one character, and the line stands")
        #expect(!running.shows(now: "podcastIndex|abc"), "another directory is chosen, and the line of the one before stands")
        // A new search while the old one runs.
        running.begins("apple|abcd")
        running.ends("apple|abc")
        #expect(running.shows(now: "apple|abcd"), "an overtaken search took the line of the newer one away")
        running.ends("apple|abcd")
        #expect(!running.shows(now: "apple|abcd"))
        // Back to a term whose search was given up.
        running.begins("apple|abc")
        running.ends("apple|abc")
        #expect(!running.shows(now: "apple|abc"))
    }

    @Test("point 5: a changed key stands under the address that was asked, and under none once the field says another")
    func theKeyChangeKeepsTheAskedAddress() throws {
        typealias KeyChange = MaerSyncSettingsView.KeyChange
        let event = try #require(KeyChange.event(held: "old", offered: "new", asked: "https://a.example", now: "https://a.example"))
        #expect(event == KeyChange(held: "old", offered: "new", address: "https://a.example"))
        #expect(event.stands(forAddress: "https://a.example") && !event.stands(forAddress: "https://b.example"))
        #expect(KeyChange.event(held: "old", offered: "new", asked: "https://a.example", now: "https://b.example") == nil,
                "the key change of one service stands under the address of another")
    }

    @Test("point 6: an empty list of libraries keeps the chosen one")
    func anEmptyAnswerKeepsTheLibrary() {
        #expect(LibraryChoice.kept(selected: "lib1", answer: []) == "lib1", "an empty answer replaced the choice with none")
        #expect(LibraryChoice.kept(selected: "", answer: ["a", "b"]) == "a")
        #expect(LibraryChoice.kept(selected: "gone", answer: ["a"]) == "gone",
                "a list without the stored library replaced the choice for good")
    }

    @Test("the page shows the library the load takes: the stored one when listed, else the first")
    func thePageShowsWhatTheLoadTakes() {
        #expect(LibraryChoice.shown(selected: "gone", answer: ["a", "b"]) == "a", "the page shows a library nobody loads")
        #expect(LibraryChoice.shown(selected: "b", answer: ["a", "b"]) == "b")
    }

    @Test("kept books stand for the chosen library when they are its own, of the one loaded in its place, or do not say whose they are")
    func keptBooksStandForTheChosenLibrary() {
        #expect(!LibraryChoice.shows(booksOf: "a", selected: "b", inPlace: []), "the books of another library stand for the chosen one")
        #expect(LibraryChoice.shows(booksOf: "b", selected: "b", inPlace: []))
        #expect(LibraryChoice.shows(booksOf: "a", selected: "gone", inPlace: ["gone", "a"]), "the library loaded in place of the chosen one is hidden")
        #expect(!LibraryChoice.shows(booksOf: "a", selected: "b", inPlace: ["gone", "a"]), "a new choice takes over what stood for the old one")
        for selected in [nil, ""] as [String?] { #expect(LibraryChoice.shows(booksOf: "a", selected: selected, inPlace: [])) }
        #expect(LibraryChoice.shows(booksOf: nil, selected: "b", inPlace: []))
    }

    @Test("point 7: loading the libraries does not put back the assignment saved before it")
    func theAssignmentSurvivesTheLoad() {
        let before = SourceLibraryAssignment(byLibrary: ["lib1": .music])
        let picked = SourceLibraryAssignment(byLibrary: ["lib1": .audiobooks])
        let pruned = SourceLibraryAssignment()
        let made = SourcePageWrite.afterLoad(before: before, onPage: picked, stored: pruned)
        #expect(made.page == picked && made.write == picked,
                "a choice made while the libraries load is overwritten with the one saved before")
        let untouched = SourcePageWrite.afterLoad(before: before, onPage: before, stored: pruned)
        #expect(untouched.page == pruned && untouched.write == nil, "a library that is gone keeps its assignment")
    }

    /// The test of a source form is the one that remembers; that no form
    /// remembers its field is held by `SurfacePlaceFenceTests` in `tools/fences`.
    @Test("point 8: a known server is the address that was tested, not the field, and only one that answered")
    @MainActor
    func theTestedAddressIsKnown() async {
        let own = OwnDefaults()
        defer { own.remove() }
        let tested = "https://tested.example", field = "https://typed-meanwhile.example"
        _ = await SourceConnectionTest.run(service: .subsonic, storedAddress: tested, fieldAddress: field, defaults: own.defaults) { nil }
        #expect(KnownServers.all(defaults: own.defaults).map(\.url) == [tested])
    }

    @Test("point 9: a feed with a typed login is not handed to the server's subscription, whatever the switches")
    func aLoginStaysOnTheDevice() {
        for on in [false, true] {
            #expect(!FeedSubscribeWay.goesToServer(reason: .login, subscribesOnServer: true, privateFeedsOn: on),
                    "the server subscribes a feed without the login typed for it")
        }
        #expect(FeedSubscribeWay.goesToServer(reason: nil, subscribesOnServer: true, privateFeedsOn: false))
    }

    /// Before the first unlock the token cannot be read: the choices and the
    /// premium sign-ins still belong to the service, and no page may offer a
    /// new sign-in for it. That no place folds the answer again is held by
    /// `SurfacePlaceFenceTests` in `tools/fences`.
    @Test("point 10: an unreadable access to the service is not 'not set up'", .ownStores)
    func anUnreadableAccessIsNotAbsent() throws {
        let own = try #require(OwnStores.current)
        AppStorageKeys.store.set("https://sync.example.net", forKey: AppStorageKeys.maerSyncURL)
        KeychainStore.save("a-token", forKey: KeychainKey.maerSyncToken)
        #expect(MaerSyncAccess.read().access != nil, "the precondition: the access reads")
        own.keychain.lock()
        #expect(MaerSyncAccess.stored() == nil, "the precondition: the token does not read")
        #expect(MaerSyncAccess.read() == .unknown && MaerSyncAccess.read().servesFamilies)
    }

    @Test("point 12 (b, c): titles that give no songs are counted, those that do keep their order")
    @MainActor
    func theSheetKeepsThePickAndSaysTheMissing() async {
        let answers = ["album": ["song-1", "song-2"], "gone": [], "single": ["song-3"]]
        let added = await PlaylistPresenter.songs(of: ["album", "gone", "single"]) { answers[$0] ?? [] }
        #expect(added.songIds == ["song-1", "song-2", "song-3"])
        #expect(added.unloaded == 1, "titles that could not be loaded drop out in silence")
    }

    @Test("point 13: a bookmark is deleted by what was swiped, not by an index read later", .needsTheSources)
    func theSwipedBookmarkIsDeleted() throws {
        #expect(try source("Sources/Views/BookmarksSheet.swift")
                    .contains(".onDelete { offsets in let swiped = offsets.map { bookmarks[$0] } Task { await delete(swiped) } }"),
                "the indexes are read after a reload may have changed the list")
    }

    @Test("point 14: before the disk was read, and while a download begins, the automation keeps its episodes")
    func theSweepKeepsWhatItCannotKnow() {
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a", "b"], present: [], scanned: false, begun: []) == ["a", "b"],
                "an episode counts as gone before the disk was read")
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a", "b"], present: [], scanned: true, begun: ["b"]) == ["b"],
                "an episode whose download just began counts as gone")
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a"], present: ["a"], scanned: true, begun: []) == ["a"])
    }

    /// The second run starts while the first waits for its first answer.
    @Test("point 15: two runs of the automatic downloads do not overlap", .ownStores)
    @MainActor
    func oneRunAtATime() async {
        let disk = AutoDownloadByHandTests.Disk()
        var first = 0, second = 0, later = 0
        // A run of another test may be going: then this one is skipped too.
        await eventually("the first run goes on") {
            await PodcastAutoDownload.run(shows: [], disk: disk, wifi: {
                first += 1
                await PodcastAutoDownload.run(shows: [], disk: disk, wifi: { second += 1; return true })
                return true
            })
            return first > 0
        }
        #expect(first == 1 && second == 0, "a second run starts beside the first")
        await eventually("after the first run another one starts") {
            await PodcastAutoDownload.run(shows: [], disk: disk, wifi: { later += 1; return true })
            return later > 0
        }
    }

    /// Cancelled before it begins, the fetch asks nothing outside.
    @Test("point 16: a cancelled world fetch is no empty list")
    @MainActor
    func radioAppliesOnlyTheCurrentAnswer() async {
        let run = Task { await RadioView.nationalPopular(nil) }
        run.cancel()
        let answer = await run.value
        #expect(answer.failed && answer.stations.isEmpty && answer.code == nil, "a cancelled world fetch counts as an empty success")
    }
}
#endif
