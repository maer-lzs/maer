// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Question 53, answered A: once a new playlist is created, the sheet
/// closes, also when putting the title in fails; then it says so, and the
/// empty playlist stays. A second tap can no longer make a second list.
struct PlaylistCreateTests {

    @Test("created but not added: the sheet closes and says the playlist stands without the title")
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

    @Test("the server's way asks the rule once the list exists, and a list not created keeps the form", .needsTheSources)
    func theServerWayAsksTheRule() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/Views/Music/AddToPlaylistSheet.swift")
        #expect(sheet.contains("let added = await addToServer(ids, playlistItemId: playlistItemId) let after = Self.afterCreate(added: added)"),
                "the server's way does not ask the rule after the add")
        #expect(!sheet.contains("return await addToServer(ids, playlistItemId: playlistItemId)"),
                "the add's answer still decides whether the sheet closes")
        #expect(sheet.contains("guard let playlistItemId = try? await music.createPlaylist(name: name) else { message = String(localized: \"Could not create the playlist.\") return false }"),
                "a playlist not created closes the form")
    }
}
#endif
