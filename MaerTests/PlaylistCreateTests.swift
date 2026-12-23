// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Once a new playlist is created, the sheet closes, also when putting the
/// title in fails; then it says so, and the empty playlist stays. A second
/// tap can no longer make a second list.
struct PlaylistCreateTests {

    @Test("created but not added: the sheet closes and says the playlist stands without the title", .needsTheSources)
    func createdButNotAddedCloses() throws {
        let after = PlaylistPresenter.afterCreate(added: false)
        #expect(after.closes, "the sheet stays open over a playlist that already exists")
        #expect(after.sentence == String(localized: "Playlist created, but the title was not added."))
        #expect(try AnswerSentences.german("Playlist created, but the title was not added.")
                == "Playlist angelegt, der Titel wurde nicht hinzugefügt.")
    }

    @Test("created and added: the sheet closes without a sentence")
    func createdAndAddedCloses() {
        let after = PlaylistPresenter.afterCreate(added: true)
        #expect(after.closes)
        #expect(after.sentence == nil)
    }

    /// The form of the sheet over a server in memory, with one song to add.
    @MainActor
    private func create(on server: InMemoryMusicServer) async -> (closes: Bool, sentence: String?) {
        server.songs = ["sub:song:1": [InMemoryMusicServer.song("sub:song:1", "Lied")]]
        let presenter = PlaylistPresenter()
        let closes = await presenter.create(name: " Abend ", place: .server, server: .subsonic,
                                            ids: ["sub:song:1"], titles: [:], answering: server)
        return (closes, presenter.message)
    }

    @Test("the server's list takes the title and the sheet closes without a sentence")
    @MainActor func aServerListTakesTheTitle() async {
        let server = InMemoryMusicServer()
        let after = await create(on: server)
        #expect(after.closes && after.sentence == nil)
        #expect(Array(server.lists.values) == [.init(name: "Abend", songs: ["sub:song:1"])])
    }

    @Test("the server makes the list and refuses the title: the sheet closes, says so, and the list stands once")
    @MainActor func theServerWayAsksTheRule() async {
        let server = InMemoryMusicServer()
        server.refuses = [.add]
        let after = await create(on: server)
        #expect(after.closes, "the add's answer still decides whether the sheet closes")
        #expect(after.sentence == String(localized: "Playlist created, but the title was not added."))
        #expect(Array(server.lists.values) == [.init(name: "Abend", songs: [])])
    }

    @Test("a list the server does not make keeps the form open and says so")
    @MainActor func aListNotCreatedKeepsTheForm() async {
        let server = InMemoryMusicServer()
        server.refuses = [.create]
        let after = await create(on: server)
        #expect(!after.closes, "a playlist not created closes the form")
        #expect(after.sentence == String(localized: "Could not create the playlist."))
        #expect(server.calls == [.create], "something was added to a list that does not exist")
    }
}
#endif
