// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
import UIKit
@testable import Maer

/// A catalogue cover keeps its small form in the grid and asks its largest
/// keyless form in the large views; where that names no picture, the image
/// door falls back to the smaller address, and a cover kept under the
/// smaller name stays readable offline.
@MainActor
@Suite(.ownCatalog)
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
    }

    @Test("a source without a large form of its own answers the larger one of its grid cover")
    func theDefaultAsksTheLargerForm() throws {
        let medium = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let source = CoverSource(grid: medium)
        #expect(source.largeCoverURL(forItemId: "gut:1342") == CoverAddressHistory.large(medium))
        #expect(source.largeCoverURL(forItemId: "gut:1342") != medium)
    }

    @Test("the lock screen loads the large form of a title, not the one of the grid")
    func theLockScreenAsksTheLargeForm() async throws {
        let medium = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let scan = try #require(CoverAddressHistory.large(medium))
        try await ArtworkVerdictTests.withOwnCache { cache in
            let source = CoverSource(grid: medium)
            #expect(cache.testPlacePersistent(Self.png(pixels: 24), for: scan))
            #expect(cache.testPlacePersistent(Self.png(pixels: 12), for: medium))
            let model = PlayerViewModel(provider: source, stats: OwnStats.make())
            model.item = Self.detail("gut:1342")
            model.loadNowPlayingArtwork()
            await eventually("the lock screen has a cover") { model.artworkImage != nil }
            #expect(model.artworkImage?.cgImage?.width == 24, "the lock screen shows the cover of the grid")
        }
    }

    private static func detail(_ id: String) -> LibraryItemDetail {
        LibraryItemDetail(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Lock", authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 60, chapters: nil, tracks: nil), userMediaProgress: nil)
    }

    @Test("Jamendo asks for 600 pixels everywhere, 300 is the earlier name")
    func jamendoAsksTheLargerSizeEverywhere() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let large = try #require(URL(string: "https://usercontent.jamendo.com?type=album&id=7&width=600&trackid=9"))
        #expect(CoverAddressHistory.formerAddress(of: large)?.absoluteString
                == "https://usercontent.jamendo.com?type=album&id=7&width=300&trackid=9")
        #expect(CoverAddressHistory.large(large) == large, "the grid already holds the larger one")
        let small = try #require(URL(string: "https://usercontent.jamendo.com?type=album&id=7&width=300&trackid=9"))
        #expect(CoverAddressHistory.formerAddress(of: small) == nil)
        #expect(cache.formerNames(for: large).first == cache.testKey(for: small))
        // Both questions of the source: a chart or shelf, and one track.
        let chart = JamendoClient.popularURL(clientId: "witness", limit: 12, alleTags: ["jazz", "piano"], offset: 24, filter: .none)
        for asked in [chart, JamendoClient.trackURL(id: "9", clientId: "witness")] {
            let items = URLComponents(url: try #require(asked), resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.first { $0.name == "imagesize" }?.value == "600", "a smaller cover is asked: \(items)")
        }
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

    @Test("the large player shows the cover of the book page for LibriVox, and the lock screen asks the same source", .needsTheSources)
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

    /// The three ways of the cache to the network: the radio's picture with
    /// its size, a download's kept cover, the cover fetched ahead.
    @Test("no way of the cover cache keeps a picture that came with an error status")
    func theCacheAsksTheRule() async throws {
        let picture = Self.png(pixels: 12)
        let server = try await LoopbackServer.start { request in
            .answer(LoopbackServer.Answer(status: request.path.hasPrefix("/there") ? 200 : 404, body: picture))
        }
        defer { server.stop() }
        try await ArtworkVerdictTests.withOwnCache { cache in
            let ways: [(name: String, go: (URL) async -> Void)] = [
                ("loaded", { _ = await cache.loadedImage(for: $0) }),
                ("kept", { await cache.makePersistent(coverURL: $0) }),
                ("ahead", { await cache.preload($0) }),
            ]
            for way in ways {
                let there = server.url("/there-\(way.name).png"), gone = server.url("/gone-\(way.name).png")
                await way.go(there)
                await way.go(gone)
                await cache.settleDisk()
                #expect(await cache.image(for: there) != nil, "\(way.name): the precondition, a picture that is there is kept")
                #expect(await cache.image(for: gone) == nil, "\(way.name): the picture of an error page is kept")
            }
            #expect(server.requests.count == 6, "a way asked no server: \(server.requests.map(\.path))")
        }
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
    func theEarlierNameIsAReadCandidate() async throws {
        let medium = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let scan = try #require(CoverAddressHistory.large(medium))
        try await ArtworkVerdictTests.withOwnCache { cache in
            #expect(cache.testPlacePersistent(Self.png(pixels: 12), for: medium))
            #expect(await cache.image(for: scan)?.cgImage?.width == 12, "the kept cover of the small address is lost")
        }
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
        let picture = Self.png(pixels: 12)
        let server = try await LoopbackServer.start { request in
            .answer(LoopbackServer.Answer(status: request.path == "/medium.jpg" ? 200 : 404, body: picture))
        }
        defer { server.stop() }
        let scan = server.url("/scan.jpg"), medium = server.url("/medium.jpg")
        try await ArtworkVerdictTests.withOwnCache { cache in
            await Artwork.$testFormerAddress.withValue({ $0 == scan ? medium : nil }) {
                if case .picture = await Artwork.verdict(for: scan) {} else { Issue.record("the absent scan left no picture") }
                #expect(server.requests.filter { $0.path == "/medium.jpg" }.count == 1, "the earlier address is asked once")
                await cache.settleDisk()
                #expect(cache.testPersistentBytes(scan) != nil || cache.testCacheBytes(scan) != nil, "the picture is not kept under the scan's name")

                // Without an earlier address an absence stays an absence.
                if case .absent = await Artwork.verdict(for: server.url("/alone.jpg")) {} else {
                    Issue.record("an address without an earlier one is no absence")
                }
            }
        }
    }

    /// A source that names the cover of its grid and has no large form of
    /// its own.
    private final class CoverSource: AudioProvider {
        let grid: URL
        init(grid: URL) { self.grid = grid }
        var providerId: String { "cover-source" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            throw NSError(domain: "cover-source", code: 404)
        }
        func coverURL(forItemId itemId: String) -> URL? { grid }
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
        let grid = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let large = try #require(CoverAddressHistory.large(grid))
        let feed = try #require(URL(string: "https://covers.invalid/feed.jpg"))
        try await ArtworkVerdictTests.withOwnCache { cache in
            #expect(cache.testPlacePersistent(Self.jpeg(300), for: large))
            #expect(cache.testPlacePersistent(Self.jpeg(600), for: feed))
            let model = PlayerViewModel(provider: CoverSource(grid: grid), stats: OwnStats.make())
            @MainActor func width() -> Int { model.artworkImage?.cgImage?.width ?? 0 }
            // The kept picture stands before the feed is asked, in the same
            // task, so it can never land after the feed's.
            var shownWhenAsked: Int?
            model.feedCover = { _ in shownWhenAsked = width(); return feed }
            model.item = Self.detail(FreeCatalog.librivoxPrefix + "lock")
            model.loadNowPlayingArtwork()
            await eventually("the feed's cover follows") { width() == 600 }
            #expect(shownWhenAsked == 300, "the kept picture does not stand while the feed is asked")
        }
    }

    /// Two loads for one title let a slower small picture replace the
    /// feed's, on the lock screen and in the widget.
    @Test("Lock screen for LibriVox: with a feed cover the network is asked for that one picture alone")
    func theLockScreenLoadsOneCover() async throws {
        let grid = try #require(FreeCatalog.gutenbergCoverURL(number: "1342"))
        let feed = try #require(URL(string: "https://covers.invalid/feed.jpg"))
        let picture = Self.jpeg(600)
        let asked = Mutex<[URL]>([])
        try await ArtworkVerdictTests.withOwnCache { _ in
            await Artwork.$testAnswer.withValue({ url in
                asked.withLock { $0.append(url) }
                guard let image = UIImage(data: picture) else { return Artwork.Fetched.absent }
                return Artwork.Fetched.picture(image)
            }) {
                let model = PlayerViewModel(provider: CoverSource(grid: grid), stats: OwnStats.make())
                model.feedCover = { _ in feed }
                model.item = Self.detail(FreeCatalog.librivoxPrefix + "lock")
                model.loadNowPlayingArtwork()
                await eventually("the feed's cover stands") { model.artworkImage != nil }
            }
        }
        #expect(asked.withLock { $0 } == [feed])
    }
}
#endif
