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

    @Test("the store renames by the rule: a blank name leaves the list as it is, a typed one loses the spaces around it")
    @MainActor func everyRenameAsksTheRule() throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        let store = MaerPlaylists(database: folder.database(), defaults: settings.defaults)
        let list = store.create(name: "Morgens")
        store.rename(playlistId: list.id, to: " \n ")
        #expect(store.playlist(id: list.id) == list, "a blank name renamed or stamped the list")
        store.rename(playlistId: list.id, to: " Abend \n")
        #expect(store.playlist(id: list.id)?.name == "Abend")
        #expect(store.playlist(id: list.id)?.nameUpdatedAt != nil)
    }

    @Test("the page of a list shows the name its rename gave, before one the name it was opened with")
    func thePageShowsTheNewName() {
        #expect(PlaylistNaming.shown(renamed: nil, opened: "Morgens") == "Morgens")
        #expect(PlaylistNaming.shown(renamed: "Abend", opened: "Morgens") == "Abend")
    }
}
#endif
