// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The rights of a song of an archive release: the source states them for
/// the release, and the player asks under the song's own id.
@MainActor
struct SongRightsTests {
    /// A release a row showed, and its first song as the player gets it.
    private func song(licence: String?, year: String?, in provider: FreeCatalogProvider) async throws -> LibraryItem {
        let shown = provider.remember(popular: ArchivePopularDoc(
            identifier: "release", title: ArchiveStringList(["Release"]), creator: nil, downloads: nil, runtime: nil,
            licenseurl: licence, year: year.map { ArchiveStringList([$0]) }, subject: nil))
        let release = try #require(shown)
        let meta = try ArchiveDecoder.decodeMetadata(Data("""
        {"files": [{"name": "a.mp3", "length": "60", "title": "A", "format": "VBR MP3"}], "metadata": {"title": "Release"}}
        """.utf8))
        let songs = await provider.albumSongs(albumId: release.id, count: 1) { _ in meta }.songs
        return try #require(songs.first)
    }

    private func line(_ item: LibraryItem, in provider: FreeCatalogProvider) -> CatalogRightsLine {
        CatalogRightsLine.of(itemId: item.id, licence: provider.licence(forItemId: item.id),
                             year: item.media?.metadata?.publishedYear?.value, currentYear: 2026)
    }

    @Test("a song names the licence its release states, and else what the release's year says", arguments: [
        ("https://creativecommons.org/licenses/by-nc-sa/3.0/", "2009", CatalogRightsLine.stated("CC BY-NC-SA")),
        (nil, "1950", .termsApply(year: "1950")),
        (nil, nil, .unknown),
    ] as [(String?, String?, CatalogRightsLine)])
    func aSongAnswersForItsRelease(licence: String?, year: String?, expected: CatalogRightsLine) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        let song = try await song(licence: licence, year: year, in: provider)
        #expect(CatalogSongID.isSong(song.id), "the precondition: the song has an id of its own")
        let release = try #require(provider.libraryItem(forId: CatalogSongID.album(of: song.id)))
        #expect(line(release, in: provider) == expected, "the precondition: the release's page names it")
        #expect(line(song, in: provider) == expected)
    }

    @Test("a song of a release nobody showed claims nothing")
    func anUnknownReleaseStaysUnknown() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        _ = try await song(licence: "https://creativecommons.org/licenses/by/4.0/", year: nil, in: provider)
        #expect(provider.licence(forItemId: "lva:another#0") == nil)
    }
}
#endif
