// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Views that write or delete the wrong thing. The decisions
/// stand in pure rules; the source witnesses say the views ask them.
struct ViewWritesTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    @Test("point 1: a page stores only an address the person committed")
    func onlyACommittedAddressIsStored() throws {
        #expect(SourcePageWrite.addressToStore(field: "https://nav", committed: false) == nil,
                "a half typed address is stored when a switch moves")
        #expect(SourcePageWrite.addressToStore(field: "https://music.example", committed: true) == "https://music.example")
    }

    @Test("point 1: the Subsonic page asks the rule before it stores an address", .needsTheSources)
    func theSubsonicPageAsksTheAddressRule() throws {
        #expect(try source("Sources/Views/SubsonicSourceView.swift").contains("SourcePageWrite.addressToStore("))
    }

    @Test("point 2: opening and closing a page writes no switch")
    func anUnchangedSwitchIsNotWritten() {
        #expect(SourcePageWrite.switchToWrite(readAtOpen: true, onPage: true) == nil,
                "closing the page writes back the switch it read when it opened")
        #expect(SourcePageWrite.switchToWrite(readAtOpen: false, onPage: false) == nil)
        #expect(SourcePageWrite.switchToWrite(readAtOpen: false, onPage: true) == true)
    }

    @Test("point 2: the gpodder, Subsonic and Jellyfin pages ask the switch rule", .needsTheSources)
    func thePagesAskTheSwitchRule() throws {
        for path in ["Sources/Views/GPodderSettingsView.swift", "Sources/Views/SubsonicSourceView.swift",
                     "Sources/Views/JellyfinSourceView.swift"] {
            #expect(try source(path).contains("SourcePageWrite.switchToWrite("), "\(path) writes its switch back unasked")
        }
        #expect(try !source("Sources/Views/JellyfinSourceView.swift").contains("AppStorageKeys.jellyfinEnabledValue = enabled"),
                "the Jellyfin page writes its switch on every save")
    }

    @Test("point 3: disconnecting gpodder turns its switch off", .needsTheSources)
    func disconnectTurnsTheSwitchOff() throws {
        let page = try source("Sources/Views/GPodderSettingsView.swift")
        let start = try #require(page.range(of: "GPodderSync.shared.disconnect()"), "the disconnect is gone")
        #expect(page[start.upperBound...].prefix(300).contains("enabled = false"),
                "the switch stays on after the disconnect and is written on again when the page closes")
    }

    @Test("point 4: Pinchflat stores nothing before the connection was tried", .needsTheSources)
    func pinchflatTriesBeforeItStores() throws {
        let page = try source("Sources/Views/PodcastSourceView.swift")
        let parsed = try #require(page.range(of: "guard let url = PinchflatClient.normalizedServerURL(from: pinchflatURL)"))
        let rest = page[parsed.upperBound...]
        let stores = try #require(rest.range(of: "PinchflatClient.setServer("), "the store is gone")
        let tries = rest.range(of: "try await")
        #expect(tries.map { $0.lowerBound < stores.lowerBound } ?? false,
                "address and access are stored before any answer of the server")
    }

    @Test("point 5 and others: an answer belongs only to what was asked")
    func anAnswerForAnotherQuestionIsNotCurrent() {
        #expect(!AskedStill.current(asked: "https://a.example", now: "https://b.example"),
                "an answer for another address counts as current")
        #expect(AskedStill.current(asked: "https://a.example", now: "https://a.example"))
    }

    @Test("point 5: a changed key is pinned under the address that was asked", .needsTheSources)
    func theKeyChangeKeepsTheAskedAddress() throws {
        #expect(try !source("Sources/Views/MaerSyncSettingsView.swift").contains("offered: offered, address: serverURL)"),
                "the key change takes the address in the field when the answer arrives")
    }

    @Test("point 6: an empty list of libraries keeps the chosen one", .needsTheSources)
    func anEmptyAnswerKeepsTheLibrary() throws {
        #expect(LibraryChoice.kept(selected: "lib1", answer: []) == "lib1", "an empty answer replaced the choice with none")
        #expect(LibraryChoice.kept(selected: "", answer: ["a", "b"]) == "a")
        #expect(LibraryChoice.kept(selected: "gone", answer: ["a"]) == "gone",
                "a list without the stored library replaced the choice for good")
        #expect(try source("Sources/Views/ABSSourceView.swift").contains("LibraryChoice.kept("))
    }

    @Test("the page shows the library the load takes: the stored one when listed, else the first")
    func thePageShowsWhatTheLoadTakes() {
        #expect(LibraryChoice.shown(selected: "gone", answer: ["a", "b"]) == "a", "the page shows a library nobody loads")
        #expect(LibraryChoice.shown(selected: "b", answer: ["a", "b"]) == "b")
    }

    @Test("Fence: the library picker writes the choice only when the person picks", .needsTheSources)
    func thePickerWritesOnlyAPick() throws {
        let page = try source("Sources/Views/ABSSourceView.swift")
        #expect(!page.contains("Picker(selection: $selectedLibraryId)") && page.contains("LibraryChoice.shown("),
                "the picker is bound to the stored choice itself")
    }

    @Test("point 7: loading the libraries does not put back the assignment saved before it", .needsTheSources)
    func theAssignmentSurvivesTheLoad() throws {
        let page = try source("Sources/Views/SubsonicSourceView.swift")
        #expect(count("assignment = AppStorageKeys.subsonicAssignment", in: page) == 1,
                "a choice made while the libraries load is overwritten with the one saved before")
    }

    @Test("point 8: a known server is the address that was tested, not the field", .needsTheSources)
    func theTestedAddressIsKnown() throws {
        for path in ["Sources/Views/SubsonicSourceView.swift", "Sources/Views/GPodderSettingsView.swift"] {
            #expect(try !source(path).contains("KnownServers.remember(serverURL"), "\(path) remembers the field after the await")
        }
    }

    @Test("point 9: a feed with a typed login is not handed to the server's subscription", .needsTheSources)
    func aLoginStaysOnTheDevice() throws {
        #expect(!FeedSubscribeWay.mayGoToServer(withLogin: true), "the server subscribes a feed without the login typed for it")
        #expect(FeedSubscribeWay.mayGoToServer(withLogin: false))
        #expect(try source("Sources/Views/PodcastSourceView.swift").contains("FeedSubscribeWay.mayGoToServer("))
    }

    @Test("point 10: an unreadable access to the service is not 'not set up'", .needsTheSources)
    func anUnreadableAccessIsNotAbsent() throws {
        for path in ["Sources/Networking/PodcastFeedAuth.swift", "Sources/Views/MaerSyncSettingsView.swift",
                     "Sources/Views/SettingsView.swift"] {
            #expect(try !source(path).contains("MaerSyncAccess.stored() != nil"), "\(path) folds unreadable into none")
        }
    }

    @Test("point 12 (b, c): the playlist sheet keeps the server picked meanwhile and says what it could not add", .needsTheSources)
    func theSheetKeepsThePickAndSaysTheMissing() throws {
        let sheet = try source("Sources/Views/Music/AddToPlaylistSheet.swift")
        #expect(sheet.contains("AskedStill.current("), "the preselection overrides a server picked during the load")
        #expect(!sheet.contains("songIds.append(contentsOf: await music.songIds(forItemId: id))"),
                "titles that could not be loaded drop out in silence")
    }

    @Test("point 13: a bookmark is deleted by what was swiped, not by an index read later", .needsTheSources)
    func theSwipedBookmarkIsDeleted() throws {
        #expect(try !source("Sources/Views/BookmarksSheet.swift").contains("Task { await delete(at: offsets) }"),
                "the indexes are read after a reload may have changed the list")
    }

    @Test("point 14: before the disk was read, and while a download begins, the automation keeps its episodes", .needsTheSources)
    func theSweepKeepsWhatItCannotKnow() throws {
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a", "b"], present: [], scanned: false, begun: []) == ["a", "b"],
                "an episode counts as gone before the disk was read")
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a", "b"], present: [], scanned: true, begun: ["b"]) == ["b"],
                "an episode whose download just began counts as gone")
        #expect(PodcastAutoDownloadRules.stillOwned(owned: ["a"], present: ["a"], scanned: true, begun: []) == ["a"])
        #expect(try source("Sources/Views/Podcasts/PodcastHelpers.swift").contains("PodcastAutoDownloadRules.stillOwned("))
    }

    @Test("point 15: two runs of the automatic downloads do not overlap", .needsTheSources)
    func oneRunAtATime() throws {
        let helpers = try source("Sources/Views/Podcasts/PodcastHelpers.swift")
        let start = try #require(helpers.range(of: "static func run(shows: [PodcastShow]"))
        #expect(helpers[start.upperBound...].prefix(900).contains("isRunning"), "a second run starts beside the first")
    }

    @Test("point 16: radio applies a region's answer only while it is asked, and a cancelled fetch is no empty list", .needsTheSources)
    func radioAppliesOnlyTheCurrentAnswer() throws {
        let radio = try source("Sources/Views/Radio/RadioView.swift")
        #expect(radio.contains("AskedStill.current("), "an answer for an earlier region is applied and kept")
        #expect(!radio.contains("isCancellation else { return ([], false) }"), "a cancelled world fetch counts as an empty success")
        #expect(try source("Sources/Views/Radio/RadioGenreView.swift").contains("AskedStill.current("),
                "a genre list for an earlier key is applied")
    }

    /// A search of the podcast sources answers only the question still
    /// standing: a late answer for an earlier term or directory is dropped.
    @Test("the podcast search applies an answer only for the term and directory still asked", .needsTheSources)
    func thePodcastSearchAnswersTheStandingQuestion() throws {
        #expect(try source("Sources/Views/PodcastSourceView.swift")
                    .contains("AskedStill.current(asked: asked, now: \"\\(source)|\\(SourcePageWrite.typed(searchText))\")"),
                "a late answer for an earlier term overwrites the newer one")
    }
}
#endif
