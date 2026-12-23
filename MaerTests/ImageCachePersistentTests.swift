// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
import SwiftUI
@testable import Maer

/// The persistent cover of a downloaded item must be found by the same
/// read paths that serve every tile: one name, in both tiers and for
/// every reader.
///
/// Every case has a cache in a folder of its own, so a sweep runs here as the
/// app runs it, with a complete answer too.
@MainActor
final class ImageCachePersistentTests {
    private let folder: OwnFolder
    private let cache: ImageCache

    init() throws {
        folder = try OwnFolder()
        cache = ImageCache(root: folder.url)
    }

    deinit { folder.remove() }

    private func png(_ side: Int) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    /// An ABS-shaped address with a token as long as a real one, so the
    /// case also covers the digest path of the key.
    private func coverURL(_ tag: String) -> URL {
        URL(string: "https://abs.example.lan/api/items/li_\(tag)/cover?token="
            + String(repeating: "x", count: 220))!
    }

    @Test("a persisted cover is found by the preview and full-image paths")
    func persistedCoverIsFoundByTheReadPaths() async {
        let url = coverURL(UUID().uuidString)
        await cache.makePersistent(coverURL: url, data: png(64))
        #expect(await cache.thumbnail(for: url) != nil)
        #expect(await cache.image(for: url) != nil)
    }

    @Test("an invalidation during the fetch keeps the old picture out of the persistent folder")
    func anInvalidationDuringTheFetchWritesNothing() async {
        let url = coverURL(UUID().uuidString)
        let startedAt = cache.invalidationCount(for: url)
        cache.invalidate(url: url)
        await cache.makePersistent(coverURL: url, data: png(64), startedAt: startedAt)
        #expect(await cache.thumbnail(for: url) == nil, "the answer from before the invalidation was kept for good")
    }

    /// The server answers only once the case lets it, so the invalidation
    /// falls between the request and its answer.
    @Test("the fetch of the persistent way keeps no answer to a request sent before an invalidation", arguments: [true, false])
    func thePersistentFetchHandsItsCount(invalidated: Bool) async throws {
        let picture = png(64)
        let gate = DispatchSemaphore(value: 0)
        let server = try await LoopbackServer.start { _ in
            _ = gate.wait(timeout: .now() + 20)
            return .answer(.file(picture, type: "image/png"))
        }
        defer { gate.signal(); server.stop() }
        let url = server.url("/persist-\(UUID().uuidString).png")
        let cache = cache
        let kept = Task { await cache.makePersistent(coverURL: url) }
        #expect(await eventually("the cover is asked for") { !server.requests.isEmpty })
        if invalidated { cache.invalidate(url: url) }
        gate.signal()
        await kept.value
        #expect(cache.testIsPersistent(url) == !invalidated,
                "invalidated \(invalidated): the picture from before is kept, or a fresh one is not")
    }

    /// The cache file of a waiting address may be the picture from before
    /// its invalidation: a download takes its cover from the server instead.
    @Test("a download lifts no cache file of a waiting address; its cover comes from the server")
    func persistingAWaitingAddressAsksTheServer() async throws {
        let fresh = png(48)
        let server = try await LoopbackServer.start { _ in .answer(.file(fresh, type: "image/png")) }
        defer { server.stop() }
        let url = server.url("/waiting-\(UUID().uuidString).png")
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        let stale = png(64)
        #expect(cache.testPlaceInCache(stale, for: url), "the precondition: a stale file in the cache")
        await cache.makePersistent(coverURL: url)
        #expect(cache.testPersistentBytes(url) == fresh, "the kept cover is not the one the server gives now")
    }

    @Test("the sweep lifts no cache file of a waiting address, though a download names it")
    func theSweepLiftsNoWaitingFile() async {
        let url = coverURL(UUID().uuidString)
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        #expect(cache.testPlaceInCache(png(64), for: url), "the precondition: a stale file in the cache")
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(!cache.testIsPersistent(url), "the picture from before the invalidation went up")
    }

    /// Red probe: a different name is NOT found. The preview path
    /// reads only the disk, so nil here is a real absence.
    @Test("a different name is not found")
    func aDifferentNameIsNotFound() async {
        let url = coverURL(UUID().uuidString)
        await cache.makePersistent(coverURL: url, data: png(64))
        let other = coverURL(UUID().uuidString)
        #expect(await cache.thumbnail(for: other) == nil)
    }

    /// After the download is removed the image stays readable: the copy
    /// moves into the cache instead of disappearing.
    @Test("after removal the image stays readable from the cache")
    func unpersistedCoverStaysReadableFromTheCache() async {
        let url = coverURL(UUID().uuidString)
        await cache.makePersistent(coverURL: url, data: png(64))
        cache.removePersistent(coverURL: url)
        #expect(await cache.thumbnail(for: url) != nil)
    }

    /// A Navidrome-shaped cover address, the id in the query.
    private func navidromeCover(_ id: String) -> URL {
        URL(string: "https://nd.example.lan/rest/getCoverArt?id=\(id)&size=600")!
    }

    @Test("between the folders: an active cover only in the cache goes up, a protected one without a download goes down or drops")
    func theTierMoves() {
        let moves = ImageCache.tierMoves(persistent: ["kept", "orphan", "twin"],
                                         cache: ["active", "twin", "other"],
                                         active: ["kept", "active", "missing"], knowsAll: true)
        #expect(moves == [.promote("active"), .demote("orphan"), .drop("twin")])
        #expect(ImageCache.tierMoves(persistent: ["a"], cache: ["a"], active: ["a"], knowsAll: true).isEmpty,
                "a cover in both tiers that is active stays")
        let unsure = ImageCache.tierMoves(persistent: ["kept", "orphan", "twin"],
                                          cache: ["active", "twin", "other"],
                                          active: ["kept", "active", "missing"], knowsAll: false)
        #expect(unsure == [.promote("active")], "an incomplete answer only lifts, it demotes and drops nothing")
    }

    /// A download moved to a new id: its cover takes the new address
    /// without the network, and the read paths find it there.
    @Test("the protected cover of a moved download takes the new address, without network")
    func aMovedDownloadsCoverIsRenamed() async {
        let tag = UUID().uuidString
        let old = navidromeCover("old-\(tag)")
        let new = navidromeCover("new-\(tag)")
        await cache.makePersistent(coverURL: old, data: png(64))
        #expect(cache.testIsPersistent(old), "the precondition: kept under the old address")
        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "the cover stands under the new address")
        #expect(!cache.testIsPersistent(old))
        #expect(await cache.thumbnail(for: new) != nil, "the read paths find it under the new address")
    }

    /// A server picture of a download, kept, after the server moved to
    /// another host and base path: its name is the same, so the read finds
    /// it without the network (the new host does not answer).
    @Test("after a move of the server a download finds its cover without network")
    func aMovedServerKeepsTheCover() async {
        let tag = UUID().uuidString.prefix(8)
        let before = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T1&s=S1")!
        let after = URL(string: "https://moved.invalid/navidrome/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T2&s=S2")!
        await cache.makePersistent(coverURL: before, data: png(64))
        #expect(cache.testIsPersistent(after), "the moved address names another file")
        #expect(await cache.thumbnail(for: after) != nil, "the read did not find the kept cover")
    }

    /// A kept cover from before server pictures were named by their id
    /// stands under its name by address: it is read, and the sweep moves it
    /// to the name by id, without the network.
    @Test("a protected cover under the name by address is read and moves under the name by image in the sweep run")
    func aKeptCoverByAddressMovesToItsNameById() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T1&s=S1")!
        let byAddress = "music.example.lan__rest_getCoverArt.view_id=al-\(tag)_size=600"
        #expect(cache.testPlacePersistent(png(64), named: byAddress), "the precondition: kept by address")
        #expect(!cache.testIsPersistent(url), "the precondition: not yet under the name by id")
        #expect(await cache.thumbnail(for: url) != nil, "the kept cover was not read under its former name")
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(cache.testIsPersistent(url), "the sweep left it under the name by address")
        #expect(!cache.testIsPersistent(named: byAddress))
    }

    /// The id move of a music server right after the update: the kept cover
    /// still stands under its name by address and takes the new name by id.
    @Test("a rekey also renames a cover that is still under the name by address")
    func anIdMoveRenamesACoverStillByAddress() async {
        let tag = UUID().uuidString.prefix(8)
        let old = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=old-\(tag)&size=600&t=T1")!
        let new = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=new-\(tag)&size=600&t=T2")!
        let byAddress = "music.example.lan__rest_getCoverArt.view_id=old-\(tag)_size=600"
        #expect(cache.testPlacePersistent(png(64), named: byAddress), "the precondition: kept by address")
        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "the cover did not take the new name")
        #expect(!cache.testIsPersistent(named: byAddress))
    }

    /// Two servers of one kind after each other hand out the same id for
    /// different pictures. When the first leaves, the purgeable covers of
    /// its kind go, so the second's address reads nothing of the first's;
    /// other kinds, public addresses and the kept folder stay. In a folder
    /// of its own: the real purgeable folder is shared with parallel
    /// witnesses.
    @Test("after the switch to a second server of the same kind its address reads nothing from the clearable store of the first")
    func aSecondServerOfTheKindReadsNothingOfTheFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = URL(string: "https://gonic-a.example/rest/getCoverArt.view?id=al-12&size=600&t=T1&s=S1")!
        let second = URL(string: "https://gonic-b.example/rest/getCoverArt.view?id=al-12&size=600&t=T2&s=S2")!
        let stay = [URL(string: "https://jf.example/Items/al-12/Images/Primary?maxWidth=600")!,
                    URL(string: "https://archive.org/services/img/librivox_book")!]
        for url in [first] + stay {
            try png(8).write(to: folder.appendingPathComponent(ImageCache.fileKey(for: url)))
        }
        let read = { (url: URL) in FileManager.default.fileExists(atPath: folder.appendingPathComponent(ImageCache.fileKey(for: url)).path) }
        #expect(read(second), "the precondition: the second server's address reads the first's cover")

        #expect(ImageCache.removeCovers(of: .subsonic, in: folder) == 1)
        #expect(!read(second), "the second server's address still reads the first's cover")
        for url in stay { #expect(read(url), "\(url) went with the server") }
    }

    /// The colors taken from a cover are kept by its name too: the second
    /// server's album would take the first's colors for the player.
    @Test("after the switch to a second server of the same kind its address carries no colors of the first")
    func aSecondServerOfTheKindTakesNoColorsOfTheFirst() {
        let tag = UUID().uuidString.prefix(8)
        let first = URL(string: "https://gonic-a.example/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T1&s=S1")!
        let second = URL(string: "https://gonic-b.example/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T2&s=S2")!
        let stay = [URL(string: "https://jf.example/Items/al-\(tag)/Images/Primary?maxWidth=600")!,
                    URL(string: "https://archive.org/services/img/librivox_\(tag)")!]
        for url in [first] + stay {
            CoverColorLoader.colorCache[ImageCache.fileKey(for: url)] = (.red, .green, .blue)
        }
        defer { for url in stay { CoverColorLoader.colorCache[ImageCache.fileKey(for: url)] = nil } }
        let held = { (url: URL) in CoverColorLoader.colorCache[ImageCache.fileKey(for: url)] != nil }
        #expect(held(second), "the precondition: the second server's address finds the first's colors")

        CoverColorLoader.forgetColors(of: .subsonic)
        #expect(!held(second), "the second server's address still finds the first's colors")
        for url in stay { #expect(held(url), "the colors of \(url) went with the server") }
    }

    @Test("forgetting the covers of a kind takes their files and their colors, and leaves the other kinds and the kept covers")
    func forgettingTheCoversOfAKindForgetsTheirColors() async {
        let tag = UUID().uuidString.prefix(8)
        let gone = URL(string: "https://gonic.example/rest/getCoverArt.view?id=al-\(tag)&size=600")!
        let stays = URL(string: "https://jf.example/Items/al-\(tag)/Images/Primary?maxWidth=600")!
        let kept = URL(string: "https://gonic.example/rest/getCoverArt.view?id=kept-\(tag)&size=600")!
        for url in [gone, stays] {
            #expect(cache.testPlaceInCache(png(8), for: url))
            CoverColorLoader.colorCache[ImageCache.fileKey(for: url)] = (.red, .green, .blue)
        }
        defer { CoverColorLoader.colorCache[ImageCache.fileKey(for: stays)] = nil }
        #expect(cache.testPlacePersistent(png(8), for: kept))
        cache.forgetCovers(of: .subsonic)
        #expect(CoverColorLoader.colorCache[ImageCache.fileKey(for: gone)] == nil, "the colors of the kind stay when its covers go")
        #expect(CoverColorLoader.colorCache[ImageCache.fileKey(for: stays)] != nil, "the colors of another kind went too")
        #expect(cache.testCacheBytes(gone) == nil && cache.testCacheBytes(stays) != nil)
        #expect(cache.testIsPersistent(kept), "the cover of a download went with the server")
    }

    /// A kept cover an older build named with the key in it: the next sweep
    /// renames it, without the network, and it stays kept under today's name.
    /// The key in the old name is one the server no longer knows (the user
    /// made a new one since), so the rename must not depend on today's key.
    @Test("a protected cover with a key in the name stands under the name without it after the next sweep run")
    func aKeptCoverLosesTheKeyInItsName() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://nc.example.lan/rest/getCoverArt.view?apiKey=NEWKEY2&id=al-\(tag)&size=600")!
        let old = "nc.example.lan__rest_getCoverArt.view_apiKey=SECRETKEY1_id=al-\(tag)_size=600"
        #expect(cache.testPlacePersistent(png(64), named: old), "the precondition: kept under the old name")
        #expect(!cache.testIsPersistent(url), "the precondition: not yet under today's name")
        // An incomplete answer leaves the cover at the name by address; a
        // complete one would move it on to the name by image.
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: false).value
        #expect(cache.testIsPersistent(named: ImageCache.addressName(for: url)),
                "the cover stands kept under the name without the key")
        #expect(!cache.testIsPersistent(named: old), "no name carries the key any more")
        #expect(await cache.thumbnail(for: url) != nil, "the read does not find it under its former name")
    }

    /// The kept cover of a downloaded episode with a foreign cover address
    /// stands under the name the earlier rule gave it (without its `t`); the
    /// next sweep moves it to today's name, without the network, and a
    /// foreign name of today that carries `t=` is left as it is.
    @Test("a protected foreign cover moves under today's name without network, a today's name with t stays")
    func aKeptForeignCoverMovesToTodaysName() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/image.jpg?t=1700000001&size=3000")!
        let old = ImageCache.legacyName(for: url)
        #expect(old != cache.testKey(for: url), "the precondition: the earlier rule gave another name")
        #expect(cache.testPlacePersistent(png(64), named: old), "the precondition: kept under the old name")
        let today = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/other.jpg?t=1700000002")!
        #expect(cache.testPlacePersistent(png(64), for: today), "the precondition: a foreign name of today with t")
        // An incomplete answer moves nothing; the first step still runs and
        // must leave `today` alone.
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
        #expect(cache.testIsPersistent(named: old), "an incomplete pass moved a name")
        #expect(cache.testIsPersistent(today), "a foreign name of today lost its t")
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(cache.testIsPersistent(url), "the kept foreign cover is not under today's name")
        #expect(!cache.testIsPersistent(named: old), "the old name stayed")
    }

    /// Episode A has its own picture with a `t`, episode B of the same show
    /// falls back to the show's picture without it; both are downloaded. The
    /// earlier rule's name for A is today's name of B: the move leaves B's
    /// kept cover where it is and hands A nothing of it.
    @Test("the move never takes the name of another active address: B keeps its cover, A does not inherit it")
    func theMoveNeverTakesTheNameOfAnotherActiveAddress() async throws {
        let tag = UUID().uuidString.prefix(8)
        let episodeA = URL(string: "https://cdn.example.org/\(tag)/x.jpg?t=2")!
        let episodeB = URL(string: "https://cdn.example.org/\(tag)/x.jpg")!
        #expect(ImageCache.legacyName(for: episodeA) == cache.testKey(for: episodeB),
                "the precondition: A's old name is B's name of today")
        let bytesB = png(48)
        #expect(cache.testPlacePersistent(bytesB, for: episodeB), "the precondition: B's cover is kept")
        // The move of a complete pass.
        await cache.performMaintenance(activeCoverURLs: [episodeA, episodeB], knowsAll: true).value
        #expect(cache.testPersistentBytes(episodeB) == bytesB, "B lost its kept cover")
        #expect(cache.testPersistentBytes(episodeA) == nil, "A carries B's picture")
        // A already kept: the move would have deleted B's file.
        let bytesA = png(64)
        #expect(cache.testPlacePersistent(bytesA, for: episodeA))
        await cache.performMaintenance(activeCoverURLs: [episodeA, episodeB], knowsAll: true).value
        #expect(cache.testPersistentBytes(episodeB) == bytesB, "B's cover was deleted")
        #expect(cache.testPersistentBytes(episodeA) == bytesA)
    }

    /// Two active sizes of one picture share the earlier rule's name: which
    /// one would inherit is a matter of order, so neither moves.
    @Test("two active sizes with one old name: neither moves")
    func twoSizesWithOneOldNameDoNotMove() async throws {
        let tag = UUID().uuidString.prefix(8)
        let small = URL(string: "https://cdn.example.org/\(tag)/y.jpg?s=600")!
        let large = URL(string: "https://cdn.example.org/\(tag)/y.jpg?s=1400")!
        let old = ImageCache.legacyName(for: small)
        #expect(old == ImageCache.legacyName(for: large), "the precondition: one old name")
        #expect(cache.testKey(for: small) != cache.testKey(for: large),
                "the precondition: two names of today")
        let moves = ImageCache.legacyMoves(for: [small, large], knowsAll: true) { cache.testKey(for: $0) }
        #expect(moves[old] == nil, "an ambiguous old name moves: \(moves)")
        #expect(cache.testPlacePersistent(png(48), named: old), "the precondition: kept under the old name")
        await cache.performMaintenance(activeCoverURLs: [small, large], knowsAll: true).value
        #expect(cache.testPersistentBytes(small) == nil, "the small size inherited")
        #expect(cache.testPersistentBytes(large) == nil, "the large size inherited")
    }

    /// A kept cover whose address this pass could not build (a download of
    /// a show no longer followed) is missing from the list, while an active
    /// neighbour carries its name as its old name. An incomplete pass moves
    /// nothing: the cover stays where it is, and nothing is handed over.
    @Test("a protected cover without a buildable address survives an incomplete run, even if an active neighbor carries its name as an old one")
    func anIncompletePassMovesNoName() async throws {
        let tag = UUID().uuidString.prefix(8)
        let neighbour = URL(string: "https://cdn.example.org/\(tag)/z.jpg?t=7")!
        let unresolved = URL(string: "https://cdn.example.org/\(tag)/z.jpg")!
        #expect(ImageCache.legacyName(for: neighbour) == cache.testKey(for: unresolved),
                "the precondition: the neighbour's old name is the unresolved cover's name")
        #expect(!ImageCache.legacyMoves(for: [neighbour], knowsAll: true) { self.cache.testKey(for: $0) }.isEmpty,
                "the precondition: a complete pass with this list would move it")
        let bytes = png(48)
        #expect(cache.testPlacePersistent(bytes, for: unresolved), "the precondition: the cover is kept")
        await cache.performMaintenance(activeCoverURLs: [neighbour], knowsAll: false).value
        #expect(cache.testPersistentBytes(unresolved) == bytes, "the unresolved cover was moved away")
        #expect(cache.testPersistentBytes(neighbour) == nil, "the neighbour carries the unresolved cover")
        #expect(ImageCache.legacyMoves(for: [neighbour], knowsAll: false) { self.cache.testKey(for: $0) }.isEmpty)
    }

    /// A cover an earlier sweep already demoted stands in the cache under the
    /// old name. The move finds it there and puts it up under the new one.
    @Test("an already demoted cover of a moved download is found in the cache and afterwards stands protected under the new address")
    func aDemotedCoverOfAMovedDownloadIsRenamedToo() async {
        let tag = UUID().uuidString
        let old = navidromeCover("demoted-old-\(tag)")
        let new = navidromeCover("demoted-new-\(tag)")
        #expect(cache.testPlaceInCache(png(64), for: old), "the precondition: the cover stands in the cache")
        #expect(!cache.testIsPersistent(old))
        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "the demoted cover went up under the new address")
    }

    /// A cover that was demoted once (the sweep ran before the download
    /// moved) is protected again by the next sweep, because it is active.
    @Test("an active cover that stands only in the cache is protected again by the next sweep run")
    func theSweepPromotesAnActiveCover() async throws {
        let url = navidromeCover("active-\(UUID().uuidString)")
        #expect(cache.testPlaceInCache(png(64), for: url), "the precondition: the cover stands in the cache")
        #expect(!cache.testIsPersistent(url))
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(cache.testIsPersistent(url), "the active cover went up into the persistent tier")
    }

    /// A cover demoted by an earlier sweep keeps its old moment; the TTL
    /// step of the same pass would delete it. It goes up first.
    @Test("a demoted cover at 31 days comes up before the deadline deletes it")
    func anOldDemotedCoverGoesUpBeforeTheTTL() async {
        let url = navidromeCover("old-active-\(UUID().uuidString)")
        let monthAgo = Date().addingTimeInterval(-31 * 86_400)
        #expect(cache.testPlaceInCache(png(64), for: url, modified: monthAgo),
                "the precondition: a cover older than the TTL stands in the cache")
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
        #expect(cache.testIsPersistent(url), "the active cover went up instead of being deleted")
    }

    /// A pass that cannot name every download's cover (the scan is not done,
    /// or a music title without its client) demotes nothing.
    @Test("a sweep run without a complete answer leaves a protected cover in place")
    func anIncompleteAnswerDemotesNothing() async {
        let url = navidromeCover("unnamed-\(UUID().uuidString)")
        #expect(cache.testPlacePersistent(png(64), for: url), "the precondition: a persistent cover")
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: false).value
        #expect(cache.testIsPersistent(url), "the cover nobody could name stays protected")
        // The control: a complete answer that does not name it demotes it.
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: true).value
        #expect(!cache.testIsPersistent(url) && cache.testCacheBytes(url) != nil, "an orphan stayed up after a complete answer")
    }

    /// The active covers come after the downloads' scan, and a download
    /// whose cover address cannot be built makes the answer incomplete.
    @Test("the active covers come after the scan, a download without an address makes the answer incomplete")
    func theActiveCoversWaitForTheScan() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("active-covers-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await NavidromeRekeyTests.plant([("li_book", [NavidromeRekeyTests.old]),
                                             ("sub:album:a", [NavidromeRekeyTests.old])], in: directory)
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        // Asked right after construction: the answer waits for the scan.
        let all = await manager.activeCovers(address: { URL(string: "https://example.lan/cover/\($0)") }, largeAddress: { _ in nil },
                                             idMovePending: { false })
        #expect(all.urls.count == 2 && all.knowsAll, "both downloads were known, the scan was awaited")
        let noClient = await manager.activeCovers(
            address: { $0.hasPrefix("sub:") ? nil : URL(string: "https://example.lan/cover/\($0)") }, largeAddress: { _ in nil },
            idMovePending: { false })
        #expect(noClient.urls.count == 1 && noClient.unresolved == 1 && !noClient.knowsAll,
                "a music title without its client makes the answer incomplete")
    }

    /// Between "the server reports 0.64" and the id move, the address built
    /// now names the new form while the kept cover stands under the old
    /// one: a music download makes the answer incomplete. A book does not
    /// wait on the move.
    @Test("an open move makes the answer incomplete with a music download, not without one")
    func aPendingMoveMakesTheAnswerIncomplete() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("move-pending-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await NavidromeRekeyTests.plant([("li_book", [NavidromeRekeyTests.old]),
                                             ("sub:album:a", [NavidromeRekeyTests.old])], in: directory)
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let address: (String) -> URL? = { URL(string: "https://example.lan/cover/\($0)") }
        let pending = await manager.activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { true })
        #expect(pending.urls.count == 2 && pending.unresolved == 0, "the precondition: every address can be built")
        #expect(pending.movePending && !pending.knowsAll, "a music download waiting for the move holds the sweep")
        let done = await manager.activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { false })
        #expect(done.knowsAll, "after the move the answer is complete again")

        let bookOnly = FileManager.default.temporaryDirectory
            .appendingPathComponent("move-pending-books-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bookOnly) }
        try await NavidromeRekeyTests.plant([("li_book", [NavidromeRekeyTests.old])], in: bookOnly)
        let books = DownloadManager(documents: bookOnly,
                                    database: MaerDatabase(path: bookOnly.appendingPathComponent("maer.sqlite").path))
        let booksAnswer = await books.activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { true })
        #expect(!booksAnswer.movePending && booksAnswer.knowsAll, "a book does not wait on Navidrome's move")
    }

    /// One pass between the folders counts all four directions, a removal
    /// too; failures are counted with the first reason in the one summary
    /// line, which speaks as soon as any count is not zero.
    @Test("the run between the folders counts all four directions")
    func theTierPassCountsAllFourDirections() async throws {
        let root = try NavidromeRekeyTests.temporaryDirectory("tiers-tally")
        defer { try? FileManager.default.removeItem(at: root) }
        let persistent = root.appendingPathComponent("persistent", isDirectory: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: persistent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: persistent.appendingPathComponent("gone"))
        try Data("down".utf8).write(to: persistent.appendingPathComponent("down"))
        try Data("up".utf8).write(to: cache.appendingPathComponent("up"))
        let tally = await ImageCache.applyTierMoves(
            [.drop("gone"), .demote("down"), .promote("up"), .demote("missing"), .promote("held")],
            persistent: persistent, cache: cache, isWaiting: { $0 == "held" })
        let counts: [Int] = [tally.promoted, tally.demoted, tally.dropped, tally.failed, tally.waiting]
        #expect(counts == [1, 1, 1, 1, 1])
        #expect(tally.firstFailure != nil, "a failure without its reason")
        #expect(!FileManager.default.fileExists(atPath: persistent.appendingPathComponent("gone").path))
        #expect(ImageCache.TierTally().line == nil, "a pass that did nothing speaks")
        #expect(ImageCache.TierTally(dropped: 1).line?.contains("dropped=1") == true,
                "a pass that only removed stays silent")
        // Two failures in one pass: one count, the first reason, one line.
        let twice = await ImageCache.applyTierMoves([.demote("missing-a"), .demote("missing-b")],
                                                    persistent: persistent, cache: cache, isWaiting: { _ in false })
        #expect(twice.failed == 2)
        let line = try #require(twice.line)
        let first = try #require(twice.firstFailure)
        #expect(line.contains("failed=2") && line.hasSuffix(" first=\(first)"), "line: \(line)")
        #expect(ImageCache.renameLine("foreign names moved", renamed: 1, failed: 2, held: 0, firstFailure: "full")
                == "COVERCACHE foreign names moved=1 failed=2 waiting=0 first=full")
        #expect(ImageCache.renameLine("foreign names moved", renamed: 0, failed: 0, held: 0, firstFailure: nil) == nil)
    }

    /// A walk that could not list the folder, or a start that could not read
    /// the marks, knows no downloads: that is a blind spot, not "none", and
    /// the sweep must not demote every kept cover on it.
    @Test("a scan that could not read is no empty answer")
    func anUnreadableScanIsNoEmptyAnswer() async throws {
        let address: (String) -> URL? = { URL(string: "https://example.lan/cover/\($0)") }
        // The folder: a file stands where the download folder belongs.
        let blocked = try NavidromeRekeyTests.temporaryDirectory("scan-blocked")
        defer { try? FileManager.default.removeItem(at: blocked) }
        try Data("x".utf8).write(to: blocked.appendingPathComponent("Downloads"))
        #expect(!DownloadManager.scanDownloads(downloadsDir: blocked.appendingPathComponent("Downloads"),
                                               marked: []).readable)
        let manager = DownloadManager(documents: blocked,
                                      database: MaerDatabase(path: blocked.appendingPathComponent("maer.sqlite").path))
        let walked = await manager.activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { false })
        #expect(walked.urls.isEmpty && walked.unreadable && !walked.knowsAll,
                "an unlisted folder answered as no downloads")

        // The marks: the start could not read its rows.
        let unread = try NavidromeRekeyTests.temporaryDirectory("scan-unread")
        defer { try? FileManager.default.removeItem(at: unread) }
        let database = try await NavidromeRekeyTests.unreadableDatabase(
            ["download_meta"], at: unread.appendingPathComponent("maer.sqlite").path)
        let marks = await DownloadManager(documents: unread, database: database)
            .activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { false })
        #expect(marks.unreadable && !marks.knowsAll, "unread marks answered as no downloads")

        // The marks: the start read them, but one row did not decode.
        let half = try NavidromeRekeyTests.temporaryDirectory("scan-half")
        defer { try? FileManager.default.removeItem(at: half) }
        let halfBase = MaerDatabase(path: half.appendingPathComponent("maer.sqlite").path)
        _ = try await KeyedRowStore<LibraryItemDetail>(connection: try halfBase.connection(), table: .downloadMeta)
        _ = try await halfBase.connection().run("INSERT INTO download_meta (key, payload) VALUES (?, ?)",
                                                [.text("later-form"), .blob(Data("not a mark".utf8))])
        let halfRead = await DownloadManager(documents: half, database: halfBase)
            .activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { false })
        #expect(halfRead.unreadable && !halfRead.knowsAll, "a start with a mark that did not decode answered as all known")

        // A readable empty folder is the honest "none".
        let empty = try NavidromeRekeyTests.temporaryDirectory("scan-empty")
        defer { try? FileManager.default.removeItem(at: empty) }
        let none = await DownloadManager(documents: empty,
                                         database: MaerDatabase(path: empty.appendingPathComponent("maer.sqlite").path))
            .activeCovers(address: address, largeAddress: { _ in nil }, idMovePending: { false })
        #expect(!none.unreadable && none.knowsAll, "an empty readable folder is a complete answer")
    }

    /// The window itself: the kept cover under the old form, the active
    /// address in the new one, the move open. The sweep with that answer
    /// demotes nothing; the move's rename then puts the cover under the new
    /// form, where a complete answer keeps it.
    @Test("in the window before the move the cover stays protected under the old form, afterwards it stands under the new one")
    func theWindowBeforeTheMoveKeepsTheCover() async throws {
        let tag = UUID().uuidString
        let old = navidromeCover("old-\(tag)")
        let new = navidromeCover("new-\(tag)")
        #expect(cache.testPlacePersistent(png(64), for: old), "the precondition: kept under the old form")

        let window = DownloadManager.ActiveCovers(urls: [new], unresolved: 0, movePending: true)
        #expect(!window.knowsAll)
        // The rule over names: kept under the old form, active by the new.
        #expect(ImageCache.tierMoves(persistent: ["old"], cache: [], active: ["new"], knowsAll: true) == [.demote("old")],
                "the danger: a complete answer by the new form would demote the kept cover")
        await cache.performMaintenance(activeCoverURLs: window.urls, knowsAll: window.knowsAll).value
        #expect(cache.testIsPersistent(old), "the sweep in the window demoted nothing")

        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "after the move the cover stands under the new form")
        #expect(ImageCache.tierMoves(persistent: ["new"], cache: [], active: ["new"], knowsAll: true).isEmpty,
                "and a complete answer keeps it there")
    }

    @Test("the move is open as long as the rule applies, a server is there and the mark is missing")
    func theMoveIsPendingUntilItsMarker() throws {
        let suite = "move-pending-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!NavidromeRekeyRun.isPending(server: "nd.example.lan", applies: false, defaults: defaults), "no rule, no move")
        #expect(!NavidromeRekeyRun.isPending(server: nil, applies: true, defaults: defaults), "no server, no move")
        #expect(NavidromeRekeyRun.isPending(server: "nd.example.lan", applies: true, defaults: defaults))
        defaults.set(true, forKey: NavidromeRekey.markerKey(server: "nd.example.lan"))
        #expect(!NavidromeRekeyRun.isPending(server: "nd.example.lan", applies: true, defaults: defaults),
                "the marker of a whole pass ends it")
    }

    // MARK: - No move feeds the network gate of a waiting address

    /// What the network gate of an address asks first: the purgeable tier
    /// alone while the address waits (`allowKept: false`).
    private func gate(_ url: URL) async -> UIImage? {
        await cache.thumbnail(for: url, maxPixelSize: 64, allowKept: false)
    }

    /// A kept cover, then an invalidation: the address waits, and its gate
    /// finds nothing, so it asks the server.
    private func keptAndWaiting(_ url: URL) async {
        await cache.makePersistent(coverURL: url, data: png(64))
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
    }

    @Test("removing a download does not put the protected cover of a waiting address where the network gate reads")
    func removingADownloadKeepsAWaitingCopyFromTheGate() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        #expect(cache.testIsRefreshing(url), "the precondition: the address waits")
        #expect(await gate(url) == nil, "the precondition: the gate finds nothing and asks the server")
        cache.removePersistent(coverURL: url)
        #expect(await gate(url) == nil, "the gate answers with the picture from before the invalidation")
        #expect(cache.testCacheBytes(url) == nil)
        #expect(await cache.thumbnail(for: url, maxPixelSize: 64) != nil, "every other reader still finds the kept copy")
    }

    @Test("the protected cover of a waiting address moves along, and the new address waits: the network gate finds nothing")
    func renamingAWaitingCopyKeepsTheNewAddressWaiting() async {
        let tag = UUID().uuidString
        let old = navidromeCover("old-\(tag)")
        let new = navidromeCover("new-\(tag)")
        await keptAndWaiting(old)
        #expect(await gate(new) == nil, "the precondition: nothing stands under the new address")
        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "the kept copy follows the download")
        #expect(cache.testIsRefreshing(new), "the new address waits like the old one")
        #expect(await gate(new) == nil, "the gate of the new address answers with the picture from before the invalidation")
        #expect(await cache.thumbnail(for: new, maxPixelSize: 64) != nil, "every other reader finds the kept copy")
    }

    @Test("the sweep run does not demote the protected cover of a waiting address; one that does not wait, it does")
    func theSweepKeepsAWaitingCopyUp() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: true).value
        #expect(cache.testIsPersistent(url), "the kept copy of a waiting address went down")
        #expect(await gate(url) == nil, "the gate answers with the picture from before the invalidation")

        let other = coverURL(UUID().uuidString)
        await cache.makePersistent(coverURL: other, data: png(64))
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: true).value
        #expect(!cache.testIsPersistent(other) && cache.testCacheBytes(other) != nil,
                "the control: a copy that does not wait goes down")
    }

    @Test("an old name in the cache folder does not move under the name of a waiting address; without waiting it moves")
    func aLegacyNameDoesNotMoveOntoAWaitingName() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/image.jpg?t=1700000001&size=3000")!
        let free = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/free.jpg?t=1700000003&size=3000")!
        for each in [url, free] {
            #expect(ImageCache.legacyName(for: each) != cache.testKey(for: each), "the precondition: an earlier name")
            #expect(cache.testPlaceInCache(png(64), named: ImageCache.legacyName(for: each)))
        }
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        await cache.performMaintenance(activeCoverURLs: [url, free], knowsAll: true).value
        // At the place, not at the gate: the clearing after the step would
        // make the gate empty too, so the gate alone could not tell which
        // rule held.
        #expect(cache.testIsInCache(named: ImageCache.legacyName(for: url)), "the old name moved")
        #expect(!cache.testIsInCache(named: cache.testKey(for: url)),
                "the old bytes landed under the name of a waiting address")
        #expect(await gate(free) != nil, "the control: an old name moves where no address waits")
    }

    /// Fresh bytes of the new address in the cache: the carried copy from
    /// before the old address's invalidation is the one too many and goes,
    /// and the new address does not wait, so every reader finds the fresh
    /// bytes (an invalidation would remove exactly those). They go up under
    /// the new name in the same step: the moved download keeps a persistent
    /// copy, not only from the next sweep on.
    @Test("a rename never makes fresh bytes of the new address invisible and lifts them up for the download")
    func renamingKeepsFreshBytesOfTheNewAddress() async {
        let tag = UUID().uuidString
        let old = navidromeCover("old-\(tag)")
        let new = navidromeCover("new-\(tag)")
        await keptAndWaiting(old)
        let fresh = png(32)
        #expect(cache.testPlaceInCache(fresh, for: new), "the precondition: fresh bytes under the new name")
        cache.renamePersistent(from: old, to: new)
        await cache.testDiskSettled(new)
        #expect(cache.testPersistentBytes(new) == fresh,
                "the fresh bytes did not go up, or the copy from before the invalidation took the new name")
        #expect(cache.testCacheBytes(new) == nil, "the fresh bytes stand twice")
        #expect(!cache.testIsRefreshing(new), "the new address waits although fresh bytes stand")
        #expect(await gate(new) != nil, "the network gate of the new address finds no picture")
        #expect(!cache.testIsPersistent(old), "the carried copy stayed under the old name")
    }

    /// An invalidation during step 0: the waiting names as the step began do
    /// not hold the address, so a rename puts an old name's file under its
    /// name; the sweep clears it when it is done, behind the disk work of
    /// that address. A file the step did not put there is not its matter.
    @Test("after the renames the sweep run clears a file that they put under a name that has meanwhile started waiting")
    func theSweepClearsAWaitingNameFromTheCache() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/late.jpg?t=1700000005&size=3000")!
        let old = ImageCache.legacyName(for: url)
        #expect(old != cache.testKey(for: url), "the precondition: an earlier name")
        #expect(cache.testPlaceInCache(png(64), named: old), "the precondition: the old name in the cache")
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        // As the step began, the address did not wait yet.
        await cache.testMoveLegacyNames(activeCoverURLs: [url], waitingAtStart: [])
        await cache.testDiskSettled(url)
        #expect(!cache.testIsInCache(named: old), "the precondition: the step moved the old name")
        #expect(cache.testCacheBytes(url) == nil, "the file the step put under the waiting name stayed")
        #expect(await gate(url) == nil, "the gate answers instead of the network")
    }

    /// The clearing after step 0 asks only the names the renames placed: a
    /// file under a waiting name that came another way (fresh bytes of a
    /// load whose replacing of the kept copy failed) is not its matter.
    @Test("a file under a waiting name that step 0 did not put there is left in place by the sweep run")
    func theSweepLeavesAFileItDidNotPlace() async {
        let url = coverURL(UUID().uuidString)
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        #expect(cache.testIsRefreshing(url), "the precondition: the address waits")
        let fresh = png(48)
        #expect(cache.testPlaceInCache(fresh, for: url), "the precondition: bytes under the waiting name")
        await cache.testMoveLegacyNames(activeCoverURLs: [url], waitingAtStart: [])
        await cache.testDiskSettled(url)
        #expect(cache.testCacheBytes(url) == fresh, "step 0 cleared a file it did not place")
    }

    @Test("the sweep run leaves the protected version of a waiting address in place, even if the cache holds the same name")
    func theSweepDropsNoWaitingCopy() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        #expect(cache.testPlaceInCache(png(64), for: url), "the precondition: the cache holds the same name")
        await cache.performMaintenance(activeCoverURLs: [], knowsAll: true).value
        #expect(cache.testIsPersistent(url), "the kept copy of a waiting address was dropped")
    }

    /// The disk chain of the address is held while the step runs: what the
    /// clearing does to a file happens in the chain, so nothing happens yet.
    @Test("the clearing after step 0 touches its file in the disk chain, not on the main actor")
    func theSweepAsksNoFileOnTheMainActor() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/held.jpg?t=1700000006&size=3000")!
        #expect(cache.testPlaceInCache(png(64), named: ImageCache.legacyName(for: url)))
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        let release = cache.testHoldDisk(url)
        await cache.testMoveLegacyNames(activeCoverURLs: [url], waitingAtStart: [])
        #expect(cache.testCacheBytes(url) != nil, "the clearing did not wait for the disk work of the address")
        release()
        await cache.testDiskSettled(url)
        #expect(cache.testCacheBytes(url) == nil, "the file under the waiting name stayed")
    }

    /// The file lands only after the clearing was asked for and before its
    /// turn in the chain: a clearing that looked for it on the main actor
    /// found none and leaves it.
    @Test("the clearing after step 0 looks for its file in the disk chain, not on the main actor")
    func theClearingLooksInTheDiskChain() async {
        let url = coverURL(UUID().uuidString)
        cache.invalidate(url: url)
        await cache.testDiskSettled(url)
        let release = cache.testHoldDisk(url)
        cache.clearWaitingFromCache(names: [cache.testKey(for: url)])
        #expect(cache.testPlaceInCache(png(64), for: url))
        release()
        await cache.testDiskSettled(url)
        #expect(cache.testCacheBytes(url) == nil, "the clearing looked for its file before its turn")
    }

    /// The old cover lands only after the rename was asked for and before
    /// its turn in the chain: a rename that looked for the file on the main
    /// actor found none and moves nothing.
    @Test("a rename looks for its files in the disk chain, not on the main actor")
    func theRenameAsksNoFileOnTheMainActor() async {
        let old = navidromeCover("late-old-\(UUID().uuidString)")
        let new = navidromeCover("late-new-\(UUID().uuidString)")
        let release = cache.testHoldDisk(old)
        cache.renamePersistent(from: old, to: new)
        #expect(cache.testPlacePersistent(png(64), for: old))
        release()
        await cache.testDiskSettled(new)
        #expect(cache.testIsPersistent(new), "the rename looked for its file before its turn")
        #expect(!cache.testIsPersistent(old))
    }

    @Test("the question in which folder a file stands has an answer for slash and dot")
    func theFolderQuestionHasOneAnswer() {
        let file = URL(fileURLWithPath: "/a/b/c.png")
        #expect(ImageCache.stands(file, in: URL(fileURLWithPath: "/a/b", isDirectory: true)))
        #expect(ImageCache.stands(file, in: URL(fileURLWithPath: "/a/b", isDirectory: false)))
        #expect(ImageCache.stands(file, in: URL(fileURLWithPath: "/a/./b/")))
        #expect(!ImageCache.stands(file, in: URL(fileURLWithPath: "/a")))
        #expect(!ImageCache.stands(file, in: URL(fileURLWithPath: "/a/bb")))
    }

    /// The sweep as the app starts it: whether the downloads could name all
    /// their covers decides whether an orphan goes down.
    @Test("the sweep hands on whether the downloads named every cover", arguments: [true, false])
    func theSweepHandsOnWhatTheDownloadsKnow(readable: Bool) async throws {
        let documents = try OwnFolder()
        defer { documents.remove() }
        // A file where the download folder belongs: nobody can list it.
        if !readable { try documents.write(Data("x".utf8), to: "Downloads") }
        let downloads = DownloadManager(documents: documents.url, database: documents.database())
        let orphan = coverURL(UUID().uuidString)
        #expect(cache.testPlacePersistent(png(64), for: orphan))
        await Artwork.$testTiers.withValue(cache) { await Artwork.sweep(over: downloads, onlyWhenOverCap: false) }
        #expect(cache.testIsPersistent(orphan) == !readable, "readable \(readable): the orphan stands in the wrong tier")
    }
}
#endif
