// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Catalog audiobooks can be kept offline where the source allows a copy:
/// LibriVox always, a Gutenberg reading whose record says public domain,
/// an archive.org item with a stated licence, never a Jamendo track. The
/// one rule is pure; the catalog answers it per title, every offer asks
/// it, and the downloader asks it again.
@MainActor
struct CatalogOfflineTests {
    @Test("the rule per source: LibriVox yes, Gutenberg in the public domain, archive.org with a stated licence, Jamendo never")
    func rulePerSource() {
        func keeps(_ id: String, licence: Bool = false, publicDomain: Bool = false) -> Bool {
            FreeCatalog.mayKeepOffline(itemId: id, statedLicence: licence, gutenbergPublicDomain: publicDomain)
        }
        #expect(keeps("lv:42"))
        #expect(keeps("gut:5884", publicDomain: true))
        #expect(!keeps("gut:5884"), "a Gutenberg reading whose rights are unknown or copyrighted")
        #expect(keeps("lva:some-item", licence: true))
        #expect(!keeps("lva:some-item"), "an archive item without a stated licence")
        #expect(!keeps("jam:1848357", licence: true, publicDomain: true), "Jamendo never")
        #expect(!keeps("rss:feed:1", licence: true, publicDomain: true), "no other source through this rule")
    }

    @Test("a Gutenberg record is public domain only when its rights say so")
    func gutenbergRights() {
        #expect(FreeCatalog.gutenbergIsPublicDomain("Public domain in the USA."))
        #expect(!FreeCatalog.gutenbergIsPublicDomain("Copyrighted. Read the copyright notice inside this book for details."))
        #expect(!FreeCatalog.gutenbergIsPublicDomain(nil))
        #expect(!FreeCatalog.gutenbergIsPublicDomain(""))
    }

    /// A provider over a home whose bar document reads empty: the case of
    /// a device whose bars were written. Without a document every title of
    /// archive.org is held until the index answers (`IndexBarRestartTests`).
    private static func provider() throws -> FreeCatalogProvider {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: directory.appendingPathComponent(FreeCatalogProvider.barsDocument))
        return FreeCatalogProvider(ablage: Ablage(directory: directory))
    }

    private static func archive(_ identifier: String, licence: String?, year: String? = nil) -> ArchivePopularDoc {
        ArchivePopularDoc(identifier: identifier, title: ArchiveStringList(["T"]), creator: nil, downloads: nil, runtime: nil,
                          licenseurl: licence, year: year.map { ArchiveStringList([$0]) }, subject: nil)
    }

    @Test("the catalog answers per remembered title; a recording old enough to be public domain by its year is no stated licence")
    func catalogAnswersPerTitle() throws {
        let provider = try Self.provider()
        let book = provider.remember(book: LibriVoxBook(id: "42", title: "T", language: nil, totaltimesecs: nil, url_iarchive: nil,
                                                        url_librivox: nil, url_rss: nil, authors: nil, sections: [], genres: nil))
        #expect(provider.mayKeep(itemId: book.id))
        let licensed = try #require(provider.remember(popular: Self.archive("with-licence", licence: "https://creativecommons.org/licenses/by/4.0/")))
        #expect(provider.mayKeep(itemId: licensed.id))
        let unstated = try #require(provider.remember(popular: Self.archive("without-licence", licence: nil, year: "1920")))
        #expect(!provider.mayKeep(itemId: unstated.id), "the year makes a label, not a stated licence")
        let track = try #require(provider.remember(track: JamendoTrackByIdTests.track))
        #expect(!provider.mayKeep(itemId: track.id))
        #expect(!provider.mayKeep(itemId: "lva:never-seen"), "an archive item whose licence is not known here")
        #expect(provider.capabilities.contains(.downloadable), "the catalog can download, title by title")
    }

    @Test("a netlabel or 78 release with a stated licence offers its download, one without does not; its page carries the entry as an album")
    func archiveMusicOffersItsDownload() throws {
        let provider = try Self.provider()
        let licensed = try #require(provider.remember(popular: Self.archive("netlabel-with-licence", licence: "https://creativecommons.org/licenses/by-nc-sa/3.0/")))
        #expect(MediaDownloadOffer.isPossible(provider.capabilities, mayKeep: provider.mayKeep(itemId: licensed.id)))
        let unstated = try #require(provider.remember(popular: Self.archive("78-without-licence", licence: nil, year: "1928")))
        #expect(!MediaDownloadOffer.isPossible(provider.capabilities, mayKeep: provider.mayKeep(itemId: unstated.id)),
                "a record without a stated licence offers its download")
        #expect(ArchiveSeriesPage.offersMusicDownload(licensed.id, isAlbum: true), "the page of a release has no download entry")
        #expect(!ArchiveSeriesPage.offersMusicDownload(licensed.id, isAlbum: false), "a reading of the archive is no music")
        #expect(ArchiveSeriesPage.offersMusicDownload("mso:1", isAlbum: false))
    }

    @Test("the shared menu of a catalogue music tile offers the download of its title")
    func theSharedMenuOffersTheDownload() {
        let title = LibraryItem(id: FreeCatalog.archivePrefix + "release", media: nil, addedAt: nil)
        let menu = CollectionMenuItems.catalog(title, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        #expect(menu.musicDownload == title.id)
        #expect(menu.catalogDetails == title.id)
    }

    @Test("an offer needs a source that downloads and a title it may keep; a server title is kept as before")
    func offer() {
        #expect(MediaDownloadOffer.isPossible([.downloadable], mayKeep: true))
        #expect(!MediaDownloadOffer.isPossible([.downloadable], mayKeep: false))
        #expect(!MediaDownloadOffer.isPossible([], mayKeep: true))
        #expect(MockProvider().mayKeep(itemId: "rss:feed:1"), "a source without a rule keeps every title")
    }

    /// A source that may keep nothing and notes what it was asked.
    final class Withholding: AudioProvider {
        private(set) var asked: [String] = []
        var providerId: String { "withholding" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func mayKeep(itemId: String) -> Bool { false }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw URLError(.resourceUnavailable) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            asked.append(contentPath)
            return nil
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("the downloader asks the rule again: a title its source may not keep is not fetched")
    func downloaderAsksAgain() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-withheld-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = DownloadManager(documents: directory, database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        await manager.ensureScanned()
        let source = Withholding()
        await manager.download(item: TrackFileSizeTests.book("jam:withheld-\(UUID().uuidString)", path: "track.mp3", size: 10),
                               provider: source, kind: nil)
        #expect(source.asked.isEmpty, "the downloader asked for a track it may not keep: \(source.asked)")
    }
}
#endif
