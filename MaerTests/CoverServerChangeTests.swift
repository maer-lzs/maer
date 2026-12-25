// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import UIKit
@testable import Maer

/// Two music servers of one kind share the names of their covers: the cover
/// a download of one keeps stays its own while the other is signed in, and
/// nothing of a server that left lands in the shared cache. A download's
/// cover that does not come says why.
@MainActor
@Suite(.ownStores)
struct CoverServerChangeTests {
    private static let first = "https://gonic-a.example", second = "https://gonic-b.example"

    private static func cover(_ server: String, _ id: String) -> URL {
        URL(string: "\(server)/rest/getCoverArt.view?id=\(id)&size=600")!
    }

    private static func png(_ side: Int) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private static func signIn(_ server: String) throws {
        try #require(OwnStores.current).defaults.set(server, forKey: AppStorageKeys.subsonicServerURL)
    }

    /// A cache whose kept folder holds the cover of a download of the first
    /// server, with the second one signed in.
    private static func keptOfTheFirst(_ folder: OwnFolder, id: String, bytes: Data) async throws -> ImageCache {
        let cache = ImageCache(root: folder.url)
        try signIn(first)
        await cache.makePersistent(coverURL: cover(first, id), data: bytes)
        try signIn(second)
        try #require(cache.testPersistentBytes(cover(second, id)) == bytes, "the precondition: both servers share the name")
        return cache
    }

    @Test("a cover loaded under the second server leaves the kept cover of the first server's download as it is")
    func aLoadLeavesTheKeptCoverOfAnotherServer() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let old = Self.png(8), fresh = Self.png(16), url = Self.cover(Self.second, "al-1")
        let cache = try await Self.keptOfTheFirst(folder, id: "al-1", bytes: old)
        cache.set(try #require(UIImage(data: fresh)), data: fresh, for: url, startedAt: cache.invalidationCount(for: url))
        await cache.settleDisk()
        #expect(cache.testCacheBytes(url) == fresh, "the second server's cover is not in the cache")
        #expect(cache.testPersistentBytes(url) == old, "the second server's cover stands in for the first's offline")
    }

    @Test("a download of the first server deleted under the second takes its cover with it instead of handing it to the shared cache")
    func aDeletedDownloadOfAnotherServerLeavesNoCover() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let url = Self.cover(Self.second, "al-2")
        let cache = try await Self.keptOfTheFirst(folder, id: "al-2", bytes: Self.png(8))
        cache.removePersistent(coverURL: url)
        #expect(!cache.testIsPersistent(url), "the kept cover outlives its download")
        #expect(cache.testCacheBytes(url) == nil, "the second server's album shows the first's cover")
    }

    @Test("the kept cover of another server goes only when this server's picture is there", arguments: [true, false])
    func theKeptCoverWaitsForTheNewOne(answers: Bool) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let fresh = Self.png(16), old = Self.png(8)
        let server = try await LoopbackServer.start { _ in
            .answer(answers ? .file(fresh, type: "image/png") : .status(404))
        }
        defer { server.stop() }
        let cache = ImageCache(root: folder.url)
        try Self.signIn(Self.first)
        await cache.makePersistent(coverURL: Self.cover(Self.first, "al-7"), data: old)
        let kept = try #require(cache.testPersistentBytes(Self.cover(Self.first, "al-7")))
        let base = "http://127.0.0.1:\(server.port)"
        try Self.signIn(base)
        let url = Self.cover(base, "al-7"), fileKey = ImageCache.fileKey(for: url)
        try #require(ImageCache.isKeptForAnotherServer(fileKey), "the precondition: the kept cover is the first server's")
        await cache.makePersistent(coverURL: url)
        let now = try #require(cache.testPersistentBytes(url), "neither server's cover is kept")
        #expect((now != kept) == answers)
        #expect(ImageCache.isKeptForAnotherServer(fileKey) != answers, "the kept cover stands under the wrong server")
    }

    @Test("the sweep neither lifts a cover over the name of another server's nor lets that one down into the cache")
    func theSweepKeepsTheServersApart() {
        #expect(ImageCache.tierMoves(persistent: ["sub_a"], cache: [], active: [], knowsAll: true, isAnothers: { $0 == "sub_a" })
                == [.drop("sub_a")])
        #expect(ImageCache.tierMoves(persistent: [], cache: ["sub_a", "sub_b"], active: ["sub_a", "sub_b"], knowsAll: true,
                                     isAnothers: { $0 == "sub_a" }) == [.promote("sub_b")])
    }

    @Test("the sweep takes the kept cover of another server's gone download and hands it to nobody")
    func theSweepDropsAnotherServersOrphan() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let url = Self.cover(Self.second, "al-5")
        let cache = try await Self.keptOfTheFirst(folder, id: "al-5", bytes: Self.png(8))
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: true).value
        #expect(!cache.testIsPersistent(url), "the kept cover outlives its download")
        #expect(cache.testCacheBytes(url) == nil, "the second server's album shows the first's cover")
    }

    @Test("covers that clearing the cache cannot remove are one line with their count")
    func aCoverThatStaysIsSaid() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        let bytes = Self.png(8), url = Self.cover(Self.first, "al-6")
        cache.set(try #require(UIImage(data: bytes)), data: bytes, for: url, startedAt: cache.invalidationCount(for: url))
        await cache.settleDisk()
        try #require(cache.testCacheBytes(url) != nil, "the precondition: the cover is stored")
        let covers = folder.file("CoverCache").path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: covers)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: covers) }
        let since = Date()
        cache.clearCache()
        #expect(try !AppLogLines.library(since: since, prefix: "COVERCACHE cleared, covers that stayed=1").isEmpty)
    }

    @Test("a cover on its way when its server leaves is not stored for the next one")
    func anAnswerAfterTheServerLeftIsNotStored() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        let url = Self.cover(Self.first, "al-3"), other = URL(string: "https://archive.org/services/img/a_book")!
        let bytes = Self.png(8), image = try #require(UIImage(data: bytes))
        let started = cache.invalidationCount(for: url), otherStarted = cache.invalidationCount(for: other)
        cache.forgetCovers(of: .subsonic)
        cache.set(image, data: bytes, for: url, startedAt: started)
        cache.set(image, data: bytes, for: other, startedAt: otherStarted)
        await cache.settleDisk()
        #expect(cache.testCacheBytes(url) == nil && !cache.holdsFullCover(for: url), "the next server's album shows the former one's cover")
        #expect(cache.testCacheBytes(other) == bytes, "a cover of another source was refused with it")
    }

    @Test("a cover being written when its server leaves goes with it")
    func aRunningWriteIsFollowedByItsRemoval() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        let url = Self.cover(Self.first, "al-4"), bytes = Self.png(8)
        let (reached, reachedGo) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseGo) = AsyncStream.makeStream(of: Void.self)
        cache.testDiskHold = { stage, _ in
            if stage == "write" {
                reachedGo.finish()
                for await _ in release { break }
            }
        }
        defer { cache.testDiskHold = nil }
        cache.set(try #require(UIImage(data: bytes)), data: bytes, for: url, startedAt: cache.invalidationCount(for: url))
        for await _ in reached { break }
        cache.forgetCovers(of: .subsonic)
        releaseGo.finish()
        await cache.settleDisk()
        #expect(cache.testCacheBytes(url) == nil, "the write left the former server's cover for the next one")
    }

    @Test("a download's cover that does not come leaves a line: a refusal, and bytes that are no picture", arguments: [true, false])
    func aMissingOfflineCoverIsSaid(refused: Bool) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let server = try await LoopbackServer.start { _ in
            .answer(refused ? .status(404) : .file(Data("no picture".utf8), type: "image/png"))
        }
        defer { server.stop() }
        let cache = ImageCache(root: folder.url)
        let url = server.url("/cover-\(UUID().uuidString).png")
        let since = Date()
        await cache.makePersistent(coverURL: url)
        #expect(!cache.testIsPersistent(url))
        let lines = try AppLogLines.library(since: since, prefix: refused ? "COVERCACHE persist answer is no cover: status=404"
                                                                          : "COVERCACHE persist answer is no picture: bytes=10")
        #expect(!lines.isEmpty, "an offline book without its cover, and no line says why")
    }
}
#endif
