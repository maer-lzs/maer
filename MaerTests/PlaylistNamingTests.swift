// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One rule says what a typed playlist name comes to, for the device's
/// lists and the server's; both rename dialogs and the store ask it, and
/// the album page shows the name the rename gave.
struct PlaylistNamingTests {
    @Test("a typed name keeps its letters, a name of only spaces or line breaks is none")
    func aTypedName() {
        #expect(PlaylistNaming.name(typed: "   ") == nil, "a name of spaces counts as a name")
        #expect(PlaylistNaming.name(typed: "\n") == nil, "a line break counts as a name")
        #expect(PlaylistNaming.name(typed: " Abend \n") == "Abend", "the spaces around a name stay in it")
    }

    @Test("both rename dialogs and the store ask the one rule, and the album page shows the new name", .needsTheSources)
    @MainActor func everyRenameAsksTheRule() throws {
        let album = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicAlbumView.swift")
        let card = try FetchAnswerTests.squeezedSource("Sources/Views/Music/PlaylistCard.swift")
        let store = try FetchAnswerTests.squeezedSource("Sources/Providers/MaerPlaylists.swift")
        #expect(album.contains(".disabled(PlaylistNaming.name(typed: renameText) == nil)"),
                "the album page renames a server list to a blank name")
        #expect(card.contains(".disabled(PlaylistNaming.name(typed: renameText) == nil)"),
                "the card renames a server list to a blank name")
        #expect(album.contains("DetailHeader(title: renamedTitle ?? item.title)"),
                "the album page keeps the old name after a rename")
        #expect(store.contains("PlaylistNaming.name(typed: name)"), "the store trims the name by a rule of its own")
    }
}
#endif
