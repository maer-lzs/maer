// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
import UIKit
@testable import Maer

/// The image door says whether it has an image, whether the address names none,
/// or whether it has learned nothing. Only the clean no may be remembered by anyone as
/// „kein Bild“; everything else is asked again the next time.
///
/// Every case has a cache in a folder of its own behind the door
/// (`withOwnCache`), so the cases run side by side and leave the app's
/// covers alone.
@MainActor
struct ArtworkVerdictTests {
    /// Runs `body` with a cache of its own as the one the door reaches, in
    /// this task and the tasks it starts. The second attempt of a load
    /// follows at once instead of after the app's pause.
    static func withOwnCache(_ body: (ImageCache) async throws -> Void) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        try await Artwork.$testTiers.withValue(cache) {
            try await Artwork.$testRetryPause.withValue(0) { try await body(cache) }
        }
        await cache.settleDisk()
    }

    /// A host that answers every request alike.
    private static func host(_ status: Int, _ body: Data = Data()) async throws -> LoopbackServer {
        let answer = LoopbackServer.Answer(status: status, body: body)
        return try await LoopbackServer.start { _ in .answer(answer) }
    }

    private static func name(_ verdict: Artwork.Verdict) -> String {
        switch verdict {
        case .picture(let answer): return "picture:\(answer.pot)"
        case .absent: return "absent"
        case .unanswered: return "unanswered"
        }
    }

    private static func url(_ server: LoopbackServer, _ name: String) -> URL {
        server.url("/\(name)-\(UUID().uuidString).png")
    }

    private static func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    /// A picture exactly `pixels` wide, so the old and the new cover can be
    /// told apart on disk.
    private static func png(pixels: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: pixels, height: pixels)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// The persistent copy's pixel width, nil without one.
    private static func persistentWidth(_ url: URL, in cache: ImageCache) -> Int? {
        guard let data = cache.testPersistentBytes(url), let image = UIImage(data: data) else { return nil }
        return Int(image.size.width * image.scale)
    }

    /// The measured defect: pull-to-refresh on the music tab invalidated a
    /// downloaded album's cover, but the read paths found the persistent
    /// copy first, so the old cover stayed for good. Now the next display
    /// asks the server, and its picture replaces the persistent copy.
    @Test("after an invalidation a protected cover shows the image from the server and is protected as new afterwards")
    func anInvalidatedKeptCoverIsReplacedByTheServer() async throws {
        try await Self.withOwnCache { cache in
            let served = try await Self.host(200, Self.png(pixels: 24))
            defer { served.stop() }
            let url = Self.url(served, "kept")
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            #expect(Self.name(await Artwork.verdict(for: url)) == "picture:full", "the precondition: the kept cover answers")
            Artwork.invalidate(url)
            // The count in the message tells a failure apart: 0 means no request
            // reached the server, more means it was asked and its answer did not
            // arrive.
            let fresh = Self.name(await Artwork.verdict(for: url))
            #expect(fresh == "picture:net",
                    "the old kept cover answered after the invalidation: \(fresh), the server was asked \(served.requests.count) times")
            await cache.testDiskSettled(url)
            #expect(Self.persistentWidth(url, in: cache) == 24, "the server's picture did not replace the kept one")
            #expect(!cache.testIsRefreshing(url), "the address still waits for the network")
        }
    }

    /// Offline, or with a server that fails, the kept cover is not lost: it
    /// stays on disk and on screen, and the next display asks again.
    @Test("if loading fails after an invalidation, the old protected cover remains and stays visible")
    func aFailedLoadKeepsTheOldCover() async throws {
        try await Self.withOwnCache { cache in
            let broken = try await Self.host(403)
            defer { broken.stop() }
            let url = Self.url(broken, "kept-broken")
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            Artwork.invalidate(url)
            #expect(Self.name(await Artwork.verdict(for: url)) == "picture:kept", "a failed load left the placeholder")
            #expect(broken.requests.count == 2, "the server was not asked twice")
            #expect(Self.persistentWidth(url, in: cache) == 8, "the kept cover was lost")
            #expect(cache.testIsRefreshing(url), "the next display does not ask again")
        }
    }

    /// CarPlay and the widget read without the network (`Artwork.thumbnail`):
    /// after an invalidation they still get the kept picture, and their read
    /// does not answer the network gate's next look in its place.
    @Test("after an invalidation the read path without network delivers the protected version, and the network gate still asks the server")
    func aReaderWithoutTheNetworkStillGetsTheKeptCover() async throws {
        try await Self.withOwnCache { cache in
            let served = try await Self.host(200, Self.png(pixels: 24))
            defer { served.stop() }
            let url = Self.url(served, "kept-reader")
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            Artwork.invalidate(url)
            let read = await Artwork.thumbnail(for: url, maxPixel: 100)
            #expect(read.map { Int($0.size.width * $0.scale) } == 8, "CarPlay and the widget lost the kept cover")
            #expect(Self.name(await Artwork.verdict(for: url, thumbnail: 100)) == "picture:net", "the reader's look answered the network gate")
            await cache.testDiskSettled(url)
            #expect(Self.persistentWidth(url, in: cache) == 24)
        }
    }

    /// An answer to a request that left before the invalidation is the old
    /// picture: it does not become the new kept copy, and the address keeps
    /// waiting for a fresh one.
    @Test("an answer that started before the invalidation does not become the new protected version")
    func anAnswerOlderThanTheInvalidationIsNotKept() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/stale-\(UUID().uuidString).png")!
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            let startedAt = cache.invalidationCount(for: url)
            Artwork.invalidate(url)
            let stale = Self.png(pixels: 24)
            cache.set(try #require(UIImage(data: stale)), data: stale, for: url, startedAt: startedAt)
            // Every disk work queued so far has run: a write of the stale answer
            // would stand now.
            await cache.settleDisk()
            #expect(Self.persistentWidth(url, in: cache) == 8, "an answer from before the invalidation replaced the kept cover")
            #expect(cache.testIsRefreshing(url), "the address stopped waiting for a fresh picture")
            #expect(await cache.image(for: url, allowKept: false) == nil, "the stale answer was stored")
        }
    }

    /// True once `stream` yields, false after `seconds`: a witness that
    /// waits for a held stage must not hang when the stage never comes.
    private static func arrives(_ stream: AsyncStream<Void>, within seconds: Double = 5) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { for await _ in stream { return true }; return false }
            group.addTask {
                // bearable, because a cancelled sleep only ends the deadline early
                try? await Task.sleep(for: .seconds(seconds))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    /// The answer passed `set`'s entry, then a second pull invalidated
    /// before its background write began: nothing of it reaches the disk.
    @Test("an invalidation after the entry of set and before the write leaves neither cache nor protected version with the image from before")
    func anInvalidationBeforeTheWriteKeepsTheDiskClean() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/race-\(UUID().uuidString).png")!
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            let answer = Self.png(pixels: 24)
            cache.set(try #require(UIImage(data: answer)), data: answer, for: url,
                      startedAt: cache.invalidationCount(for: url))
            Artwork.invalidate(url)
            await cache.testDiskSettled(url)
            #expect(cache.testCacheBytes(url) == nil, "the overtaken write left its picture in the cache file")
            #expect(Self.persistentWidth(url, in: cache) == 8, "the overtaken write replaced the kept cover")
            #expect(cache.testIsRefreshing(url), "the address stopped waiting for a fresh picture")
            #expect(await cache.image(for: url, allowKept: false) == nil,
                    "the network gate found the picture from before the invalidation")
        }
    }

    /// The invalidation comes while the write runs, after its last look at
    /// the count: the removal runs after the write, as if the invalidation
    /// had come after a finished write.
    @Test("an invalidation during the write cleans up the cache file afterwards, and the memory stays empty")
    func anInvalidationDuringTheWriteRemovesWhatTheWriteLeft() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/race-hold-\(UUID().uuidString).png")!
            let key = cache.testKey(for: url)
            let (reached, reachedGo) = AsyncStream<Void>.makeStream()
            let (release, releaseGo) = AsyncStream<Void>.makeStream()
            let (written, writtenGo) = AsyncStream<Void>.makeStream()
            cache.testDiskHold = { stage, fileKey in
                if stage == "write", fileKey == key {
                    reachedGo.yield()
                    for await _ in release { break }
                }
                if stage == "written", fileKey == key { writtenGo.yield() }
            }
            defer {
                cache.testDiskHold = nil
                releaseGo.finish()
            }
            let answer = Self.png(pixels: 24)
            cache.set(try #require(UIImage(data: answer)), data: answer, for: url,
                      startedAt: cache.invalidationCount(for: url))
            try #require(await Self.arrives(reached), "the precondition: the write reached its first byte")
            Artwork.invalidate(url)
            releaseGo.yield()
            // Waits for the write itself, not through the order under test.
            try #require(await Self.arrives(written), "the precondition: the write finished")
            await cache.testDiskSettled(url)
            #expect(cache.testCacheBytes(url) == nil, "the removal ran before the write it interrupted")
            #expect(cache.testIsRefreshing(url), "the address stopped waiting for a fresh picture")
            #expect(await cache.image(for: url, allowKept: false) == nil,
                    "the network gate found the picture from before the invalidation")
        }
    }

    /// A read that began before an invalidation and ended after it holds
    /// the picture from before it: it is handed to its caller, not stored.
    @Test("a read across an invalidation does not put the image from before into memory")
    func aReadAcrossAnInvalidationIsNotStored() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/race-read-\(UUID().uuidString).png")!
            let key = cache.testKey(for: url)
            #expect(cache.testPlaceInCache(Self.png(pixels: 8), for: url), "the precondition: a cached cover")
            let (reached, reachedGo) = AsyncStream<Void>.makeStream()
            let (release, releaseGo) = AsyncStream<Void>.makeStream()
            cache.testDiskHold = { stage, fileKey in
                if stage == "read", fileKey == key {
                    reachedGo.yield()
                    for await _ in release { break }
                }
            }
            defer {
                cache.testDiskHold = nil
                releaseGo.finish()
            }
            let read = Task { await cache.thumbnail(for: url, maxPixelSize: 400) }
            try #require(await Self.arrives(reached), "the precondition: the read found the cached cover")
            Artwork.invalidate(url)
            releaseGo.yield()
            #expect(await read.value.map { Int($0.size.width * $0.scale) } == 8, "the read lost its own answer")
            await cache.testDiskSettled(url)
            #expect(await cache.thumbnail(for: url, maxPixelSize: 400, allowKept: false) == nil,
                    "a read across the invalidation answered the network gate with the picture from before it")
        }
    }

    /// Offline an invalidated address waits the whole session. Its kept
    /// picture stays in memory under its own name: the second look does not
    /// decode from disk again, and the network gate still never sees it.
    @Test("offline the second look at a waiting address hits the memory, the network gate never")
    func aWaitingAddressIsWarmForReadersButNotForTheGate() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/waiting-\(UUID().uuidString).png")!
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            Artwork.invalidate(url)
            let first = await Artwork.thumbnail(for: url, maxPixel: 400)
            #expect(first.map { Int($0.size.width * $0.scale) } == 8, "the precondition: the first look read the kept cover")
            #expect(cache.testRemovePersistent(named: cache.testKey(for: url)),
                    "the precondition: the disk no longer holds it")
            let second = await Artwork.thumbnail(for: url, maxPixel: 400)
            #expect(second.map { Int($0.size.width * $0.scale) } == 8, "the second look found nothing in memory")
            #expect(Artwork.cachedThumbnail(for: url, maxPixel: 400).map { Int($0.size.width * $0.scale) } == 8,
                    "the first frame of a cell shows the placeholder again")
            #expect(await cache.thumbnail(for: url, maxPixelSize: 400, allowKept: false) == nil,
                    "the kept picture in memory answered the network gate")
            #expect(cache.testIsRefreshing(url), "the address stopped waiting for a fresh picture")
        }
    }

    /// Holds the disk queue of `url` behind a write that waits at its first
    /// byte, so the removal an invalidation queues stays queued and the old
    /// cache file stands. The returned release lets the write and everything
    /// behind it run and waits for that.
    private static func holdQueue(of url: URL, in cache: ImageCache) async throws -> @MainActor () async -> Void {
        let key = cache.testKey(for: url)
        let (reached, reachedGo) = AsyncStream<Void>.makeStream()
        let (release, releaseGo) = AsyncStream<Void>.makeStream()
        let (written, writtenGo) = AsyncStream<Void>.makeStream()
        cache.testDiskHold = { stage, fileKey in
            if stage == "write", fileKey == key {
                reachedGo.yield()
                for await _ in release { break }
            }
            if stage == "written", fileKey == key { writtenGo.yield() }
        }
        let answer = Self.png(pixels: 24)
        cache.set(try #require(UIImage(data: answer)), data: answer, for: url,
                  startedAt: cache.invalidationCount(for: url))
        try #require(await Self.arrives(reached), "the precondition: the disk queue is held")
        return {
            releaseGo.finish()
            _ = await Self.arrives(written)
            await cache.testDiskSettled(url)
            cache.testDiskHold = nil
        }
    }

    /// A read after the invalidation and before its queued removal finds
    /// the old cache file first. The reader gets it, the waiting name does
    /// not: under it stand only bytes of the persistent copy.
    @Test("a read between invalidation and deletion does not put the old cache file under the waiting name")
    func theWaitingNameHoldsOnlyKeptBytes() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/window-\(UUID().uuidString).png")!
            #expect(cache.testPlaceInCache(Self.png(pixels: 8), for: url), "the precondition: an old cache file")
            #expect(cache.testPlacePersistent(Self.png(pixels: 16), for: url), "the precondition: a kept cover")
            let release = try await Self.holdQueue(of: url, in: cache)
            Artwork.invalidate(url)
            #expect(cache.testCacheBytes(url) != nil, "the precondition: the removal is still queued")
            let read = await cache.thumbnail(for: url, maxPixelSize: 400)
            #expect(read.map { Int($0.size.width * $0.scale) } == 8, "the precondition: the read found the old cache file")
            #expect(Artwork.cachedThumbnail(for: url, maxPixel: 400) == nil,
                    "the cache file from before the invalidation stands under the waiting name")
            await release()
        }
    }

    /// The wait ends during a read (a `set` lands and replaces the kept
    /// copy): the kept bytes the read holds are stored nowhere, so the
    /// network gate finds the new picture, not the old one under the plain
    /// name.
    @Test("if the waiting ends during a read, the network gate afterwards finds the new image, not the old one")
    func aWaitThatEndsDuringAReadStoresNothing() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/ended-\(UUID().uuidString).png")!
            let key = cache.testKey(for: url)
            #expect(cache.testPlacePersistent(Self.png(pixels: 8), for: url), "the precondition: an old kept cover")
            Artwork.invalidate(url)
            await cache.testDiskSettled(url)
            let (reached, reachedGo) = AsyncStream<Void>.makeStream()
            let (release, releaseGo) = AsyncStream<Void>.makeStream()
            cache.testDiskHold = { stage, fileKey in
                if stage == "read", fileKey == key {
                    reachedGo.yield()
                    for await _ in release { break }
                }
            }
            defer {
                cache.testDiskHold = nil
                releaseGo.finish()
            }
            let read = Task { await cache.thumbnail(for: url, maxPixelSize: 400) }
            try #require(await Self.arrives(reached), "the precondition: the read holds the kept cover")
            let answer = Self.png(pixels: 24)
            cache.set(try #require(UIImage(data: answer)), data: answer, for: url,
                      startedAt: cache.invalidationCount(for: url))
            await cache.testDiskSettled(url)
            #expect(!cache.testIsRefreshing(url), "the precondition: the set landed and ended the wait")
            // Finished, not yielded: the gate's read below passes the same stage
            // and must not be held a second time.
            releaseGo.finish()
            #expect(await read.value.map { Int($0.size.width * $0.scale) } == 8, "the precondition: the read held the old cover")
            let gate = await cache.thumbnail(for: url, maxPixelSize: 400, allowKept: false)
            #expect(gate.map { Int($0.size.width * $0.scale) } == 24, "the network gate found the old kept cover")
        }
    }

    /// A download that finishes while an invalidation's removal is queued
    /// does not lift the old cache file into the persistent tier.
    @Test("a download during the queued deletion does not lift the old cache file into the protected store")
    func makePersistentLeavesAWaitingCacheFileDown() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/persist-\(UUID().uuidString).png")!
            #expect(cache.testPlaceInCache(Self.png(pixels: 8), for: url), "the precondition: an old cache file")
            let release = try await Self.holdQueue(of: url, in: cache)
            Artwork.invalidate(url)
            await cache.makePersistent(coverURL: url)
            #expect(!cache.testIsPersistent(url), "the old cache file went up past its queued removal")
            await release()
        }
    }

    /// The sweep's lift of an active cover asks the same question.
    @Test("the sweep run does not lift the cache file of a waiting address")
    func theSweepLeavesAWaitingCacheFileDown() async throws {
        try await Self.withOwnCache { cache in
            let url = URL(string: "http://127.0.0.1:9/sweep-\(UUID().uuidString).png")!
            #expect(cache.testPlaceInCache(Self.png(pixels: 8), for: url), "the precondition: an old cache file")
            let release = try await Self.holdQueue(of: url, in: cache)
            Artwork.invalidate(url)
            await cache.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
            #expect(!cache.testIsPersistent(url), "the sweep lifted the old cache file past its queued removal")
            await release()
        }
    }

    /// A download moved to a new id takes its demoted cover up under the new
    /// name, but not the cache file of a waiting address. The rename runs in
    /// the disk chain of both addresses, so it waits for the removal the
    /// invalidation queued; nothing moves while that is held.
    @Test("a rename does not lift the cache file of a waiting address under the new name")
    func aRenameLeavesAWaitingCacheFileDown() async throws {
        try await Self.withOwnCache { cache in
            let old = URL(string: "http://127.0.0.1:9/rename-old-\(UUID().uuidString).png")!
            let new = URL(string: "http://127.0.0.1:9/rename-new-\(UUID().uuidString).png")!
            #expect(cache.testPlaceInCache(Self.png(pixels: 8), for: old), "the precondition: an old cache file")
            let release = try await Self.holdQueue(of: old, in: cache)
            Artwork.invalidate(old)
            cache.renamePersistent(from: old, to: new)
            #expect(!cache.testIsPersistent(new), "the rename ran past the held disk work of the old address")
            await release()
            await cache.testDiskSettled(new)
            #expect(!cache.testIsPersistent(new), "the old cache file went up under the new name")
        }
    }

    @Test("Door: a 404 is absent, a 403 and bytes without an image are unanswered and are asked again, an image is picture and lies on the disk afterwards")
    func theVerdictNamesWhatWasLearned() async throws {
        try await Self.withOwnCache { cache in
            let gone = try await Self.host(404, Data("{\"error\":\"none\"}".utf8))
            defer { gone.stop() }
            #expect(Self.name(await Artwork.verdict(for: Self.url(gone, "gone"))) == "absent")
            #expect(gone.requests.count == 1, "an absence was asked \(gone.requests.count) times")

            let refused = try await Self.host(403)
            defer { refused.stop() }
            #expect(Self.name(await Artwork.verdict(for: Self.url(refused, "refused"))) == "unanswered")
            #expect(refused.requests.count == 2, "a status that is no answer gets the second attempt")

            let garbage = try await Self.host(200, Data("{\"detail\":\"not a picture\"}".utf8))
            defer { garbage.stop() }
            #expect(Self.name(await Artwork.verdict(for: Self.url(garbage, "garbage"))) == "unanswered")

            let served = try await Self.host(200, Self.png())
            defer { served.stop() }
            let picture = Self.url(served, "picture")
            #expect(Self.name(await Artwork.verdict(for: picture)) == "picture:net")
            // The disk write lands after the verdict (measured in every one of
            // fifty repetitions); until then only the memory cache holds the
            // picture, and the system may empty that at any time. The claim is
            // the disk, so the case waits for the write.
            await cache.testDiskSettled(picture)
            #expect(cache.testCacheBytes(picture) != nil, "the picture did not reach the disk")
            #expect(await Artwork.full(for: picture) != nil, "the picture did not reach the cache")
            #expect(Self.name(await Artwork.verdict(for: picture)) == "picture:full", "the second look asked the network again")
        }
    }

    @Test("Door: a tile that disappears during its period gets unanswered, no no")
    func aTileThatLeftLearnsNothing() async throws {
        try await Self.withOwnCache { _ in
            let served = try await Self.host(404)
            defer { served.stop() }
            // The tile says when its question begins; it leaves after that,
            // never after a time.
            let (began, beginning) = AsyncStream.makeStream(of: Void.self)
            var questionBegan = began.makeAsyncIterator()
            let left = Self.url(served, "left")
            let leaving = Task {
                await TileDwell.standing {
                    beginning.yield(())
                    return Self.name(await Artwork.verdict(for: left))
                }
            }
            _ = await questionBegan.next()
            leaving.cancel()
            #expect(await leaving.value == "unanswered", "a tile that left took an answer about the picture along")
            // The address is asked after it by one that stays: the server holds
            // its requests in order, so a question of the tile would stand first.
            let stays = Self.url(served, "stays")
            #expect(Self.name(await Artwork.verdict(for: stays)) == "absent", "the precondition: the server answers")
            #expect(served.requests.map(\.path) == [stays.path], "a tile that left was asked")
        }
    }

    /// What a service that remembers "no cover" was asked, and what the
    /// picture door answers it, one verdict per question.
    private final class Door {
        var answers: [Artwork.Verdict]
        private(set) var asked: [URL] = []
        init(_ answers: [Artwork.Verdict]) { self.answers = answers }
        func verdict(_ url: URL) -> Artwork.Verdict {
            asked.append(url)
            return answers.isEmpty ? .unanswered : answers.removeFirst()
        }
    }

    @Test("the album cover archive remembers only an absence: an unanswered release is asked again and shows its cover", .ownStores)
    func theCoverArchiveRemembersOnlyAnAbsence() async throws {
        try #require(AppStorageKeys.musicHighResCoversValue && ExternalSources.isAllowed(ExternalSources.musicBrainz),
                     "the precondition: the source is switched on")
        try await Self.withOwnCache { _ in
            let picture = try #require(UIImage(data: Self.png()))
            let door = Door([.unanswered, .picture(Artwork.Answer(image: picture, pot: "net")), .absent, .picture(Artwork.Answer(image: picture, pot: "net"))])
            let archive = CoverArtArchive(verdict: { await door.verdict($0) })
            let release = "release-\(UUID().uuidString)"
            #expect(await archive.frontCover(mbid: release) == nil)
            #expect(await archive.frontCover(mbid: release) != nil, "an unanswered question was booked as no cover")
            let bare = "bare-\(UUID().uuidString)"
            #expect(await archive.frontCover(mbid: bare) == nil)
            #expect(await archive.frontCover(mbid: bare) == nil, "an absence was asked again")
            #expect(door.asked == [release, release, bare].compactMap { CoverArtArchive.frontURL(mbid: $0) })
        }
    }

    @Test("the radio's cover search remembers only an absence: an unanswered song is asked again and shows its cover", .ownStores)
    func theRadioRemembersOnlyAnAbsence() async throws {
        try #require(ExternalSources.isAllowed(ExternalSources.musicBrainz), "the precondition: the source is switched on")
        try await Self.withOwnCache { _ in
            let picture = try #require(UIImage(data: Self.png()))
            let door = Door([.unanswered, .picture(Artwork.Answer(image: picture, pot: "net")), .absent, .picture(Artwork.Answer(image: picture, pot: "net"))])
            let mbid = "release-\(UUID().uuidString)"
            let found = Data(#"{"recordings":[{"releases":[{"id":"\#(mbid)"}]}]}"#.utf8)
            let radio = RadioArtworkService(lookUp: { _ in (found, nil) }, verdict: { await door.verdict($0) })
            #expect(await radio.artwork(artist: "Artist", title: "First") == nil)
            #expect(await radio.artwork(artist: "Artist", title: "First") != nil, "an unanswered question was booked as no cover")
            #expect(await radio.artwork(artist: "Artist", title: "Second") == nil)
            #expect(await radio.artwork(artist: "Artist", title: "Second") == nil, "an absence was asked again")
            #expect(door.asked.count == 3, "the door was asked \(door.asked.count) times")
        }
    }
}
