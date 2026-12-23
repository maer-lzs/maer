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

    /// One album fetched twice at once, from a server that refuses and one
    /// that answers.
    @Test("the pool reads the note of its own fetch")
    func thePoolReadsItsNote() async throws {
        let fine = try await SubsonicStand.start(["getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One"}]}"#])
        let refusing = try await SubsonicStand.start()
        defer { fine.stop(); refusing.stop() }
        refusing.block("getAlbum")
        async let good = CollectionSongs.serverPool("sub:album:a", from: fine.provider)
        async let bad = CollectionSongs.serverPool("sub:album:a", from: refusing.provider)
        let answers = await (good, bad)
        guard case .songs = answers.0 else { Issue.record("the songs that came say they did not"); return }
        guard case .unavailable = answers.1 else { Issue.record("the failure is not in the pool"); return }
    }
}
#endif
