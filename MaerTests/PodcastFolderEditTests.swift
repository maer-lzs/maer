// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A folder is edited in the sheet it was made in: its name and its shows,
/// chosen and unchosen among the subscriptions. Saving changes that folder
/// and makes no second one. The sheet's confirming button stands where iOS
/// puts it, so it reads as a button and not as a line of the form; the
/// footer of the folds says what the switch does in plain words.
@MainActor
struct PodcastFolderEditTests {
    private func withStore(_ body: (MaerPlaylists) -> Void) throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        body(MaerPlaylists(database: folder.database(), defaults: settings.defaults))
    }

    private static func folders(_ store: MaerPlaylists) -> [MaerPlaylists.Playlist] {
        store.playlists.filter { PodcastFolder.isFolder($0.itemIds) }
    }

    @Test("an edit: the chosen shows join in the order of the subscriptions, an unchosen one leaves, a show that is no subscription stays")
    func theRule() {
        let edit = PodcastFolder.edit(["show:a", "show:b", "show:gone"], candidates: ["a", "b", "c", "d"], chosen: ["a", "d", "c"])
        #expect(edit.join == ["c", "d"])
        #expect(edit.leave == ["b"])
        #expect(PodcastFolder.remaining(["show:a", "show:b", "show:gone"], after: edit) == 4)
        let none = PodcastFolder.edit(["show:a"], candidates: ["a", "b"], chosen: ["a"])
        #expect(none.join.isEmpty && none.leave.isEmpty, "nothing chosen differently changes nothing")
        let all = PodcastFolder.edit(["show:a"], candidates: ["a"], chosen: [])
        #expect(PodcastFolder.remaining(["show:a"], after: all) == 0, "the last show unchosen leaves nothing to save")
    }

    @Test("saving an edit adds and removes shows and renames that folder; no second folder")
    func saveChangesTheFolder() throws {
        try withStore { store in
            let folder = store.createFolder(name: "Morgens", show: "a")
            store.file(show: "b", into: folder.id)
            store.editFolder(id: folder.id, name: "  Abends ", join: ["c"], leave: ["a"])
            #expect(Self.folders(store).count == 1, "the edit made a second folder")
            let edited = store.playlist(id: folder.id)
            #expect(edited?.itemIds == ["show:b", "show:c"])
            #expect(edited?.name == "Abends")
        }
    }

    @Test("an edit that leaves the name keeps it and its clock; the folder is never empty on the way")
    func nameStays() throws {
        try withStore { store in
            let folder = store.createFolder(name: "Morgens", show: "a")
            let clock = store.playlist(id: folder.id)?.nameUpdatedAt
            store.editFolder(id: folder.id, name: "Morgens", join: ["b"], leave: ["a"])
            #expect(store.playlist(id: folder.id)?.name == "Morgens")
            #expect(store.playlist(id: folder.id)?.nameUpdatedAt == clock, "an unchanged name took a new clock")
            #expect(store.playlist(id: folder.id)?.itemIds == ["show:b"], "the folder went while its only show was swapped")
            #expect(Self.folders(store).count == 1)
        }
    }

    @Test("saving the sheet: the shows checked join, the ones unchecked leave, a show that is no subscription stays, and it is still the one folder")
    func savingTheSheetChangesTheFolder() throws {
        try withStore { store in
            let folder = store.createFolder(name: "Morgens", show: "a")
            store.file(show: "gone", into: folder.id)
            guard let opened = store.playlist(id: folder.id) else { Issue.record("no folder"); return }
            store.editFolder(opened, name: "Abends", candidates: ["a", "b", "c"], chosen: ["c", "b"])
            let edited = store.playlist(id: folder.id)
            #expect(edited?.itemIds == ["show:gone", "show:b", "show:c"])
            #expect(edited?.name == "Abends")
            #expect(Self.folders(store).count == 1, "the edit made a second folder")
        }
    }
}
#endif
