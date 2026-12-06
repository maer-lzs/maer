// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The failure of a song fetch was one mark per album, shared by every
/// fetch of it: two fetches of one album at once took each other's mark,
/// and the one whose songs came could say they did not, or the other way
/// round. Each fetch now has its own note, held by its task.
@MainActor
struct SongsFailureNoteTests {
    @Test("a failure marks the note of its own fetch, not the one beside it")
    func eachFetchHasItsNote() async {
        let failing = MusicSongsFailure.Note(), fine = MusicSongsFailure.Note()
        await MusicSongsFailure.$note.withValue(failing) {
            MusicSongsFailure.log(itemId: "album", URLError(.timedOut))
        }
        await MusicSongsFailure.$note.withValue(fine) {}
        #expect(failing.failed, "the failure did not reach its fetch")
        #expect(!fine.failed)
    }

    @Test("the pool reads its own note, no shared mark is left", .needsTheSources)
    func thePoolReadsItsNote() throws {
        let songs = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/CollectionSongs.swift"))
        #expect(songs.contains("MusicSongsFailure.$note.withValue(note)"))
        #expect(!songs.contains("MusicSongsFailure.take("))
    }
}
#endif
