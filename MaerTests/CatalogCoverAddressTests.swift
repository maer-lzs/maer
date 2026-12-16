// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import UIKit
@testable import Maer

/// A catalogue cover keeps its small form in the grid and asks its largest
/// keyless form in the large views; where that names no picture, the image
/// door falls back to the smaller address, and a cover kept under the
/// smaller name stays readable offline.
@MainActor
@Suite(.serialized)
struct CatalogCoverAddressTests {
    @Test("the grid keeps the medium form, the large views ask for the scan")
    func theGridKeepsTheMediumFormTheLargeViewsTheScan() throws {
        let medium = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        #expect(medium.absoluteString == "https://www.gutenberg.org/cache/epub/1342/pg1342.cover.medium.jpg",
                "the grid asks the scan, more than three times the bytes")
        let scan = try #require(CoverAddressHistory.large(medium))
        #expect(scan.absoluteString == "https://www.gutenberg.org/cache/epub/1342/images/cover.jpg")
        #expect(CoverAddressHistory.formerAddress(of: scan) == medium)
        #expect(CoverAddressHistory.formerAddress(of: medium) == nil, "the medium form has no earlier one")
        #expect(CoverAddressHistory.largerAddress(of: scan) == nil, "the scan has no larger one")
        #expect(FreeCatalog.gutenbergScanURL(number: "13a") == nil)
        // An address without a larger form stays as it is, nil stays nil.
        let archive = URL(string: "https://archive.org/services/img/x")!
        #expect(CoverAddressHistory.large(archive) == archive)
        #expect(CoverAddressHistory.large(nil) == nil)
        #expect(CoverAddressHistory.formerAddress(of: archive) == nil)
    }

    @Test("the large views ask the large form", .needsTheSources)
    func theLargeViewsAskTheLargeForm() throws {
        func read(_ path: String) throws -> String {
            SyncContractFenceTests.stripped(try String(
                contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
        }
        #expect(try read("Sources/Views/BookDetailScreen.swift")
            .contains("hiresCover ?? router.largeCoverURL(entry.id)"))
        #expect(try read("Sources/Views/PlayerScreen.swift")
            .contains("coverURL: feedCovers[item.id] ?? router.largeCoverURL(item.id),"))
        #expect(try read("Sources/ViewModels/PlayerViewModel+NowPlaying.swift")
            .contains("songCoverURL ?? item.flatMap { provider.largeCoverURL(forItemId: $0.id) }"))
        #expect(try read("Sources/Providers/AudioProvider.swift")
            .contains("CoverAddressHistory.large(coverURL(forItemId: itemId))"), "the default asks the larger form")
    }

    @Test("Jamendo asks for 600 pixels everywhere, 300 is the earlier name", .needsTheSources)
    func jamendoAsksTheLargerSizeEverywhere() throws {
        let large = try #require(URL(string: "https://usercontent.jamendo.com?type=album&id=7&width=600&trackid=9"))
        #expect(CoverAddressHistory.formerAddress(of: large)?.absoluteString
                == "https://usercontent.jamendo.com?type=album&id=7&width=300&trackid=9")
        #expect(CoverAddressHistory.large(large) == large, "the grid already holds the larger one")
        let small = try #require(URL(string: "https://usercontent.jamendo.com?type=album&id=7&width=300&trackid=9"))
        #expect(CoverAddressHistory.formerAddress(of: small) == nil)
        #expect(ImageCache.shared.formerNames(for: large).first == ImageCache.shared.testKey(for: small))
        let clients = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/FreeCatalogClients.swift"), encoding: .utf8))
        #expect(clients.contains("URLQueryItem(name: \"imagesize\", value: String(FreeCatalog.jamendoCoverSize))"))
        #expect(JamendoClient.popularRule.hasSuffix("|\(FreeCatalog.jamendoCoverSize)"),
                "a stored answer with smaller covers is still found")
    }

    private static func file(_ name: String, source: String, format: String, bytes: Int) -> ArchiveFile {
        ArchiveFile(name: name, length: nil, title: nil, format: format, source: source, size: String(bytes))
    }

    @Test("archive.org: the largest original image under the limit, otherwise the service")
    func archiveTakesTheLargestOriginalPicture() throws {
        let files = [
            Self.file("cover small.jpg", source: "original", format: "JPEG", bytes: 80_000),
            Self.file("cover.png", source: "original", format: "PNG", bytes: 250_000),
            Self.file("scan.jpg", source: "original", format: "JPEG", bytes: FreeCatalog.archiveOriginalCoverCap + 1),
            Self.file("cover_thumb.jpg", source: "derivative", format: "JPEG", bytes: 300_000),
            Self.file("a.mp3", source: "original", format: "VBR MP3", bytes: 400_000),
        ]
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: files)?.absoluteString
                == "https://archive.org/download/rel/cover.png")
        let onlySmall = [Self.file("cover small.jpg", source: "original", format: "JPEG", bytes: 80_000)]
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: onlySmall)?.absoluteString
                == "https://archive.org/download/rel/cover%20small.jpg")
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: [files[2], files[3], files[4]]) == nil,
                "a picture past the cap, a derivative or a sound is no large cover")
        // Measured on Vkrsnl038: the back is larger than the front; on
        // STQK011 the only front is a "Book Cover".
        let backLarger = [Self.file("Talk-To-Me-front-cover.jpg", source: "original", format: "JPEG", bytes: 118_639),
                          Self.file("Talk-to-me-back-cover.jpg", source: "original", format: "JPEG", bytes: 137_055)]
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: backLarger)?.lastPathComponent
                == "Talk-To-Me-front-cover.jpg")
        let bookCover = [Self.file("STQK011_Cover.jpg", source: "original", format: "Book Cover", bytes: 148_170),
                         Self.file("STQK011_photo.jpg", source: "original", format: "JPEG", bytes: 300_000)]
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: bookCover)?.lastPathComponent
                == "STQK011_Cover.jpg", "a named front comes before a larger other picture")
        #expect(FreeCatalog.archiveOriginalCover(identifier: "rel", files: [backLarger[1]]) == nil, "a back side alone")
        let original = try #require(URL(string: "https://archive.org/download/rel/cover.png"))
        #expect(CoverAddressHistory.formerAddress(of: original) == FreeCatalog.archiveCoverURL(identifier: "rel"))
        #expect(CoverAddressHistory.formerAddress(of: URL(string: "https://archive.org/download/rel/a.mp3")!) == nil)
    }

    @Test("the large view takes the original as soon as the file list is read; the grid stays with the service")
    func theLargeViewTakesTheOriginalOnceTheFilesWereRead() async throws {
        let album = "lva:cover-witness-\(UUID().uuidString)"
        let identifier = try #require(FreeCatalog.archiveIdentifier(of: album))
        let provider = FreeCatalogProvider.shared
        let service = FreeCatalog.archiveCoverURL(identifier: identifier)
        #expect(provider.largeCoverURL(forItemId: album) == service, "the precondition: no files read yet")
        let json = """
            {"files": [{"name": "a.mp3", "length": "60", "format": "VBR MP3", "source": "original", "size": "900000"},
                       {"name": "front.jpg", "format": "JPEG", "source": "original", "size": "120000"}],
             "metadata": {"title": "Witness"}}
            """
        let meta = try ArchiveDecoder.decodeMetadata(Data(json.utf8))
        _ = await provider.releaseSongs(albumId: album) { _ in meta }
        #expect(provider.largeCoverURL(forItemId: album)?.absoluteString
                == "https://archive.org/download/\(identifier)/front.jpg")
        #expect(provider.coverURL(forItemId: album) == service, "the grid left the service")
    }

    /// Every place that names `largeCoverURL`, with how often: the large
    /// views ask it once each, the path that carries the question names it
    /// where it declares, routes and answers it. A grid or a row that asks
    /// it, or a large view that asks it a second time, changes a count.
    static let largeCoverStock: [String: (count: Int, reason: String)] = [
        "BookDetailScreen.swift": (1, reason: "the hero cover of a title's page"),
        "PlayerScreen.swift": (1, reason: "the full player's cover"),
        "PlayerViewModel+NowPlaying.swift": (3, reason: "the lock screen's cover, a LibriVox book's fallback without a feed cover, and the kept picture it shows while the feed is asked"),
        "MusicAlbumView.swift": (1, reason: "the album page's cover"),
        "CatalogSourcePage.swift": (1, reason: "the head of an archive release or series page"),
        "AudioProvider.swift": (2, reason: "the requirement and its default"),
        "AppSession.swift": (2, reason: "the routing function and its call into the provider"),
        "ItemRouterEnvironment.swift": (3, reason: "the closure, its live answer and the empty router"),
        "FreeCatalogProvider.swift": (1, reason: "the catalogue's answer"),
        "APIClient.swift": (1, reason: "the Audiobookshelf answer, the unscaled cover"),
        "ABSPodcastProvider.swift": (2, reason: "the podcast answer and its call to the show's cover"),
        "DownloadManager.swift": (3, reason: "a download keeps, sweeps and forgets the large cover"),
    ]

    @Test("only the large views ask largeCoverURL, each exactly as often as counted", .needsTheSources)
    func onlyTheLargeViewsAskTheLargeCover() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let count = code.components(separatedBy: "largeCoverURL").count - 1
            if count > 0 { counts[file.lastPathComponent] = count }
        }
        #expect(counts == Self.largeCoverStock.mapValues(\.count), "the large cover is asked elsewhere or more often: \(counts)")
    }

    @Test("large player and lock screen show the cover of the book page for LibriVox", .needsTheSources)
    func theLibriVoxPlayerShowsThePagesCover() throws {
        func read(_ path: String) throws -> String {
            SyncContractFenceTests.stripped(try String(
                contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
        }
        let page = try read("Sources/Views/BookDetailScreen.swift")
        #expect(page.contains("LibriVoxCoverLoader.hiresCover(forItemId: entry.id)"), "the page's own source moved")
        let player = try read("Sources/Views/PlayerScreen.swift")
        #expect(player.contains("feedCovers[item.id] ?? router.largeCoverURL(item.id)"))
        #expect(player.contains("await LibriVoxCoverLoader.hiresCover(forItemId: item.id)"))
        let lock = try read("Sources/ViewModels/PlayerViewModel+NowPlaying.swift")
        #expect(lock.contains("let cover = await self.libriVoxCover(id)"))
        // Two calls, one per path, and the declaration.
        #expect(lock.components(separatedBy: "loadArtwork(coverURL:").count - 1 == 3,
                "the lock screen loads one cover per path, never two under one key")
        let model = try read("Sources/ViewModels/PlayerViewModel.swift")
        #expect(model.contains("var feedCover: (String) async -> URL? = { await LibriVoxCoverLoader.hiresCover(forItemId: $0) }"))
    }

    @Test("Lock screen for LibriVox: the feed first, the large cover only without a feed, one answer")
    func theLockScreenAsksTheFeedFirst() async throws {
        let model = PlayerViewModel(provider: FreeCatalogProvider.shared, stats: OwnStats.make())
        let feed = try #require(URL(string: "https://archive.org/download/book/feed-cover.jpg"))
        var asked: [String] = []
        model.feedCover = { id in asked.append(id); return feed }
        #expect(await model.libriVoxCover("gut:1342") == feed, "the feed's cover answers first")
        #expect(asked == ["gut:1342"])
        model.feedCover = { _ in nil }
        let large = FreeCatalogProvider.shared.largeCoverURL(forItemId: "gut:1342")
        #expect(large != nil, "the precondition: a large cover to fall back to")
        #expect(await model.libriVoxCover("gut:1342") == large, "without a feed cover the large one stands")
    }

    /// A grey strip several times wider than tall, the waveform the item
    /// image service answers for an item without a picture.
    private static func waveformStrip() throws -> Data {
        let width = 120, height = 20
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        return try #require(UIImage(cgImage: image).pngData())
    }

    @Test("one rule for every way to the network: an answer outside 2xx or the archive's placeholder is no picture")
    func oneRuleTakesTheAnswer() throws {
        let picture = Self.png(pixels: 4)
        let cover = URL(string: "https://covers.example/a.png")!
        func answer(_ status: Int, _ url: URL) -> HTTPURLResponse { HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)! }
        #expect(Artwork.accepted(data: picture, response: answer(200, cover), url: cover) == picture)
        #expect(Artwork.accepted(data: picture, response: nil, url: cover) == picture, "a drawn cover has no answer")
        #expect(Artwork.accepted(data: picture, response: answer(404, cover), url: cover) == nil, "a 404 page that happens to decode")
        #expect(Artwork.accepted(data: picture, response: answer(503, cover), url: cover) == nil)
        let service = FreeCatalog.archiveCoverURL(identifier: "rel")!
        #expect(Artwork.accepted(data: try Self.waveformStrip(), response: answer(200, service), url: service) == nil)
    }

    @Test("the cover cache takes no answer past the rule", .needsTheSources)
    func theCacheAsksTheRule() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"))
        let fetches = text.components(separatedBy: "Artwork.bytes(from:").count - 1
        let asked = text.components(separatedBy: "Artwork.accepted(").count - 1
        #expect(fetches == 3, "the three ways of the cache: \(fetches)")
        #expect(asked == fetches, "a way of the cache keeps an answer the rule never saw")
    }

    @Test("an original is never remembered as a placeholder, the same strip from the service is")
    func anOriginalIsNeverAPlaceholder() throws {
        let strip = try Self.waveformStrip()
        let service = FreeCatalog.archiveCoverURL(identifier: "rel")!
        #expect(ArchiveServicePlaceholder.isPlaceholder(data: strip, url: service), "the precondition: the strip is one")
        let original = URL(string: "https://archive.org/download/rel/front.png")!
        #expect(!ArchiveServicePlaceholder.isPlaceholder(data: strip, url: original),
                "an uploader's own picture was judged a placeholder and would be remembered as none")
    }

    @Test("a cover under the small address stays readable offline")
    func theEarlierNameIsAReadCandidate() throws {
        let medium = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let scan = try #require(CoverAddressHistory.large(medium))
        #expect(ImageCache.shared.formerNames(for: scan).first == ImageCache.shared.testKey(for: medium))
    }

    private static func png(pixels: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: pixels, height: pixels)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.green.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    @Test("if the large address names no image, the earlier one comes and is stored under the large one")
    func anAbsentScanFallsBackToTheEarlierAddress() async throws {
        let missing = try await BulkImportTests.Stand.start(.answer(status: 404, body: Data()))
        defer { missing.stop() }
        let earlier = try await BulkImportTests.Stand.start(.answer(status: 200, body: Self.png(pixels: 12)))
        defer { earlier.stop() }
        let scan = URL(string: "http://127.0.0.1:\(missing.port)/scan-\(UUID().uuidString).jpg")!
        let medium = URL(string: "http://127.0.0.1:\(earlier.port)/medium-\(UUID().uuidString).jpg")!
        Artwork.testFormerAddress = { $0 == scan ? medium : nil }
        defer {
            Artwork.testFormerAddress = nil
            ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: scan))
        }
        guard case .picture = await Artwork.verdict(for: scan) else {
            Issue.record("the absent scan left no picture")
            return
        }
        #expect(await earlier.settledCount(expected: 1) == 1, "the earlier address was not asked")
        #expect(await ImageCache.shared.image(for: scan) != nil, "the picture is not kept under the scan's name")

        // Without an earlier address an absence stays an absence.
        let alone = URL(string: "http://127.0.0.1:\(missing.port)/alone-\(UUID().uuidString).jpg")!
        guard case .absent = await Artwork.verdict(for: alone) else {
            Issue.record("an address without an earlier one is no absence")
            return
        }
    }

    /// A source whose LibriVox book has a large and a grid address, as the
    /// catalogue builds them; the host does not exist.
    private final class LibriVoxCoverSource: AudioProvider {
        let large: URL
        let grid: URL
        init(tag: String) {
            large = URL(string: "https://covers.invalid/download/\(tag)/front.jpg")!
            grid = URL(string: "https://covers.invalid/services/img/\(tag)")!
        }
        var providerId: String { "librivox-cover" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            throw NSError(domain: "librivox-cover", code: 404)
        }
        func coverURL(forItemId itemId: String) -> URL? { grid }
        func largeCoverURL(forItemId itemId: String) -> URL? { large }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A plain JPEG of `side` pixels.
    private static func jpeg(_ side: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            .jpegData(withCompressionQuality: 0.85) { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            }
    }

    @Test("Lock screen for LibriVox: the image in the cache is there at once, the feed cover comes after, never the other way round")
    func theLockScreenShowsTheKeptPictureBeforeTheFeed() async throws {
        let tag = "lock-\(UUID().uuidString)"
        let source = LibriVoxCoverSource(tag: tag)
        let feed = try #require(URL(string: "https://covers.invalid/feed/\(tag).jpg"))
        let cache = ImageCache.shared
        #expect(cache.testPlacePersistent(Self.jpeg(300), for: source.large))
        #expect(cache.testPlacePersistent(Self.jpeg(600), for: feed))
        defer {
            for url in [source.large, feed] { _ = cache.testRemovePersistent(named: cache.testKey(for: url)) }
        }
        let model = PlayerViewModel(provider: source, stats: OwnStats.make())
        // The feed answers only when the witness lets it.
        final class Gate { var open = false }
        let gate = Gate()
        model.feedCover = { _ in
            while !gate.open { try? await Task.sleep(for: .milliseconds(10)) }
            return feed
        }
        model.item = LibraryItemDetail(id: FreeCatalog.librivoxPrefix + tag, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Lock", authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 60, chapters: nil, tracks: nil), userMediaProgress: nil)
        func width() -> Int { model.artworkImage?.cgImage?.width ?? 0 }
        func wait(for side: Int) async {
            for _ in 0..<300 where width() != side { try? await Task.sleep(for: .milliseconds(10)) }
        }

        model.loadNowPlayingArtwork()
        await wait(for: 300)
        #expect(width() == 300, "the kept picture stands while the feed is still asked")
        gate.open = true
        await wait(for: 600)
        #expect(width() == 600, "the feed's cover follows")
        // A negative window with its reason (F? of row 35): the artwork
        // loads in two tasks the player does not hand back
        // (`loadNowPlayingArtwork`, then `loadArtwork`), so nothing marks
        // that no step is left that could replace the cover.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(width() == 600, "nothing replaces the feed's cover afterwards")
    }
}
#endif
