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
/// read paths that serve every tile. It once was not: the persistent
/// name came from the item id without host, the read paths looked for
/// the URL key with host, and the offline cover of a downloaded book
/// did not exist for seven weeks without any test noticing.
@MainActor
@Suite(.serialized)
struct ImageCachePersistentTests {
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
        await ImageCache.shared.makePersistent(coverURL: url, data: png(64))
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        #expect(await ImageCache.shared.thumbnail(for: url) != nil)
        #expect(await ImageCache.shared.image(for: url) != nil)
    }

    @Test("an invalidation during the fetch keeps the old picture out of the persistent folder")
    func anInvalidationDuringTheFetchWritesNothing() async {
        let url = coverURL(UUID().uuidString)
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        let startedAt = ImageCache.shared.invalidationCount(for: url)
        ImageCache.shared.invalidate(url: url)
        await ImageCache.shared.makePersistent(coverURL: url, data: png(64), startedAt: startedAt)
        #expect(await ImageCache.shared.thumbnail(for: url) == nil, "the answer from before the invalidation was kept for good")
    }

    @Test("the fetch of the persistent way hands its invalidation count to the write", .needsTheSources)
    func thePersistentFetchHandsItsCount() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"))
        #expect(text.contains("await makePersistent(coverURL: coverURL, data: data, startedAt: startedAt)"))
    }

    /// Red probe: a different name is NOT found. The preview path
    /// reads only the disk, so nil here is a real absence.
    @Test("a different name is not found")
    func aDifferentNameIsNotFound() async {
        let url = coverURL(UUID().uuidString)
        await ImageCache.shared.makePersistent(coverURL: url, data: png(64))
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        let other = coverURL(UUID().uuidString)
        #expect(await ImageCache.shared.thumbnail(for: other) == nil)
    }

    /// After the download is removed the image stays readable: the copy
    /// moves into the cache instead of disappearing.
    @Test("after removal the image stays readable from the cache")
    func unpersistedCoverStaysReadableFromTheCache() async {
        let url = coverURL(UUID().uuidString)
        await ImageCache.shared.makePersistent(coverURL: url, data: png(64))
        ImageCache.shared.removePersistent(coverURL: url)
        #expect(await ImageCache.shared.thumbnail(for: url) != nil)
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
        await ImageCache.shared.makePersistent(coverURL: old, data: png(64))
        defer { ImageCache.shared.removePersistent(coverURL: new) }
        #expect(ImageCache.shared.testIsPersistent(old), "the precondition: kept under the old address")
        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testIsPersistent(new), "the cover stands under the new address")
        #expect(!ImageCache.shared.testIsPersistent(old))
        #expect(await ImageCache.shared.thumbnail(for: new) != nil, "the read paths find it under the new address")
    }

    /// A server picture of a download, kept, after the server moved to
    /// another host and base path: its name is the same, so the read finds
    /// it without the network (the new host does not answer).
    @Test("after a move of the server a download finds its cover without network")
    func aMovedServerKeepsTheCover() async {
        let tag = UUID().uuidString.prefix(8)
        let before = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T1&s=S1")!
        let after = URL(string: "https://moved.invalid/navidrome/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T2&s=S2")!
        await ImageCache.shared.makePersistent(coverURL: before, data: png(64))
        defer { ImageCache.shared.removePersistent(coverURL: after) }
        #expect(ImageCache.shared.testIsPersistent(after), "the moved address names another file")
        #expect(await ImageCache.shared.thumbnail(for: after) != nil, "the read did not find the kept cover")
    }

    /// A kept cover from before server pictures were named by their id
    /// stands under its name by address: it is read, and the sweep moves it
    /// to the name by id, without the network.
    @Test("a protected cover under the name by address is read and moves under the name by image in the sweep run")
    func aKeptCoverByAddressMovesToItsNameById() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=al-\(tag)&size=600&t=T1&s=S1")!
        let byAddress = "music.example.lan__rest_getCoverArt.view_id=al-\(tag)_size=600"
        #expect(ImageCache.shared.testPlacePersistent(png(64), named: byAddress), "the precondition: kept by address")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        #expect(!ImageCache.shared.testIsPersistent(url), "the precondition: not yet under the name by id")
        #expect(await ImageCache.shared.thumbnail(for: url) != nil, "the kept cover was not read under its former name")
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [url])
        #expect(ImageCache.shared.testIsPersistent(url), "the sweep left it under the name by address")
        #expect(!ImageCache.shared.testIsPersistent(named: byAddress))
    }

    /// The id move of a music server right after the update: the kept cover
    /// still stands under its name by address and takes the new name by id.
    @Test("a rekey also renames a cover that is still under the name by address")
    func anIdMoveRenamesACoverStillByAddress() async {
        let tag = UUID().uuidString.prefix(8)
        let old = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=old-\(tag)&size=600&t=T1")!
        let new = URL(string: "https://music.example.lan/rest/getCoverArt.view?id=new-\(tag)&size=600&t=T2")!
        let byAddress = "music.example.lan__rest_getCoverArt.view_id=old-\(tag)_size=600"
        #expect(ImageCache.shared.testPlacePersistent(png(64), named: byAddress), "the precondition: kept by address")
        defer { ImageCache.shared.removePersistent(coverURL: new) }
        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testIsPersistent(new), "the cover did not take the new name")
        #expect(!ImageCache.shared.testIsPersistent(named: byAddress))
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

    @Test("clearing the covers of a kind clears their colors too", .needsTheSources)
    func forgettingTheCoversOfAKindForgetsTheirColors() throws {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.lastPathComponent == "ImageCache.swift" })
        let source = SyncContractFenceTests.stripped(try SourceTree.text(file))
        let start = try #require(source.range(of: "func forgetCovers(of kind: ServerImageKind)"))
        let end = try #require(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex))
        #expect(source[start.upperBound..<end.lowerBound].contains("CoverColorLoader.forgetColors(of: kind)"),
                "the colors of the kind stay when its covers go")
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
        #expect(ImageCache.shared.testPlacePersistent(png(64), named: old), "the precondition: kept under the old name")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        #expect(!ImageCache.shared.testIsPersistent(url), "the precondition: not yet under today's name")
        // An incomplete answer, so the pass demotes nothing of its neighbours.
        await ImageCache.shared.performMaintenance(activeCoverURLs: [], knowsAll: false).value
        #expect(ImageCache.shared.testIsPersistent(named: ImageCache.addressName(for: url)),
                "the cover stands kept under the name without the key")
        #expect(!ImageCache.shared.testIsPersistent(named: old), "no name carries the key any more")
        #expect(await ImageCache.shared.thumbnail(for: url) != nil, "the read does not find it under its former name")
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
        #expect(old != ImageCache.shared.testKey(for: url), "the precondition: the earlier rule gave another name")
        #expect(ImageCache.shared.testPlacePersistent(png(64), named: old), "the precondition: kept under the old name")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        let today = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/other.jpg?t=1700000002")!
        #expect(ImageCache.shared.testPlacePersistent(png(64), for: today), "the precondition: a foreign name of today with t")
        defer { ImageCache.shared.removePersistent(coverURL: today) }
        // An incomplete answer moves nothing and demotes nothing of the
        // neighbours; the first step still runs and must leave `today` alone.
        await ImageCache.shared.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
        #expect(ImageCache.shared.testIsPersistent(named: old), "an incomplete pass moved a name")
        #expect(ImageCache.shared.testIsPersistent(today), "a foreign name of today lost its t")
        // The move of a complete pass. `today` is not active: the move would
        // otherwise hand a name that the first step wrongly shortened back
        // to it, and hide that step.
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [url])
        #expect(ImageCache.shared.testIsPersistent(url), "the kept foreign cover is not under today's name")
        #expect(!ImageCache.shared.testIsPersistent(named: old), "the old name stayed")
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
        #expect(ImageCache.legacyName(for: episodeA) == ImageCache.shared.testKey(for: episodeB),
                "the precondition: A's old name is B's name of today")
        let bytesB = png(48)
        #expect(ImageCache.shared.testPlacePersistent(bytesB, for: episodeB), "the precondition: B's cover is kept")
        defer {
            ImageCache.shared.removePersistent(coverURL: episodeA)
            ImageCache.shared.removePersistent(coverURL: episodeB)
        }
        // The move of a complete pass.
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [episodeA, episodeB])
        #expect(ImageCache.shared.testPersistentBytes(episodeB) == bytesB, "B lost its kept cover")
        #expect(ImageCache.shared.testPersistentBytes(episodeA) == nil, "A carries B's picture")
        // A already kept: the move would have deleted B's file.
        let bytesA = png(64)
        #expect(ImageCache.shared.testPlacePersistent(bytesA, for: episodeA))
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [episodeA, episodeB])
        #expect(ImageCache.shared.testPersistentBytes(episodeB) == bytesB, "B's cover was deleted")
        #expect(ImageCache.shared.testPersistentBytes(episodeA) == bytesA)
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
        #expect(ImageCache.shared.testKey(for: small) != ImageCache.shared.testKey(for: large),
                "the precondition: two names of today")
        let moves = ImageCache.legacyMoves(for: [small, large], knowsAll: true) { ImageCache.shared.testKey(for: $0) }
        #expect(moves[old] == nil, "an ambiguous old name moves: \(moves)")
        #expect(ImageCache.shared.testPlacePersistent(png(48), named: old), "the precondition: kept under the old name")
        defer {
            ImageCache.shared.removePersistent(coverURL: small)
            ImageCache.shared.removePersistent(coverURL: large)
            ImageCache.shared.testRemovePersistent(named: old)
        }
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [small, large])
        #expect(ImageCache.shared.testPersistentBytes(small) == nil, "the small size inherited")
        #expect(ImageCache.shared.testPersistentBytes(large) == nil, "the large size inherited")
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
        #expect(ImageCache.legacyName(for: neighbour) == ImageCache.shared.testKey(for: unresolved),
                "the precondition: the neighbour's old name is the unresolved cover's name")
        #expect(!ImageCache.legacyMoves(for: [neighbour], knowsAll: true) { ImageCache.shared.testKey(for: $0) }.isEmpty,
                "the precondition: a complete pass with this list would move it")
        let bytes = png(48)
        #expect(ImageCache.shared.testPlacePersistent(bytes, for: unresolved), "the precondition: the cover is kept")
        defer {
            ImageCache.shared.removePersistent(coverURL: unresolved)
            ImageCache.shared.removePersistent(coverURL: neighbour)
        }
        await ImageCache.shared.performMaintenance(activeCoverURLs: [neighbour], knowsAll: false).value
        #expect(ImageCache.shared.testPersistentBytes(unresolved) == bytes, "the unresolved cover was moved away")
        #expect(ImageCache.shared.testPersistentBytes(neighbour) == nil, "the neighbour carries the unresolved cover")
        #expect(ImageCache.legacyMoves(for: [neighbour], knowsAll: false) { ImageCache.shared.testKey(for: $0) }.isEmpty)
    }

    /// A cover an earlier sweep already demoted stands in the cache under the
    /// old name. The move finds it there and puts it up under the new one.
    @Test("an already demoted cover of a moved download is found in the cache and afterwards stands protected under the new address")
    func aDemotedCoverOfAMovedDownloadIsRenamedToo() async {
        let tag = UUID().uuidString
        let old = navidromeCover("demoted-old-\(tag)")
        let new = navidromeCover("demoted-new-\(tag)")
        #expect(ImageCache.shared.testPlaceInCache(png(64), for: old), "the precondition: the cover stands in the cache")
        defer { ImageCache.shared.removePersistent(coverURL: new) }
        #expect(!ImageCache.shared.testIsPersistent(old))
        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testIsPersistent(new), "the demoted cover went up under the new address")
    }

    /// A cover that was demoted once (the sweep ran before the download
    /// moved) is protected again by the next sweep, because it is active.
    @Test("an active cover that stands only in the cache is protected again by the next sweep run")
    func theSweepPromotesAnActiveCover() async throws {
        let url = navidromeCover("active-\(UUID().uuidString)")
        #expect(ImageCache.shared.testPlaceInCache(png(64), for: url), "the precondition: the cover stands in the cache")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        #expect(!ImageCache.shared.testIsPersistent(url))
        // An incomplete answer, so the pass lifts and leaves every
        // neighbour's persistent cover where it is.
        await ImageCache.shared.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
        #expect(ImageCache.shared.testIsPersistent(url), "the active cover went up into the persistent tier")
    }

    /// A cover demoted by an earlier sweep keeps its old moment; the TTL
    /// step of the same pass would delete it. It goes up first.
    @Test("a demoted cover at 31 days comes up before the deadline deletes it")
    func anOldDemotedCoverGoesUpBeforeTheTTL() async {
        let url = navidromeCover("old-active-\(UUID().uuidString)")
        let monthAgo = Date().addingTimeInterval(-31 * 86_400)
        #expect(ImageCache.shared.testPlaceInCache(png(64), for: url, modified: monthAgo),
                "the precondition: a cover older than the TTL stands in the cache")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        await ImageCache.shared.performMaintenance(activeCoverURLs: [url], knowsAll: false).value
        #expect(ImageCache.shared.testIsPersistent(url), "the active cover went up instead of being deleted")
    }

    /// A pass that cannot name every download's cover (the scan is not done,
    /// or a music title without its client) demotes nothing.
    @Test("a sweep run without a complete answer leaves a protected cover in place")
    func anIncompleteAnswerDemotesNothing() async {
        let url = navidromeCover("unnamed-\(UUID().uuidString)")
        #expect(ImageCache.shared.testPlacePersistent(png(64), for: url), "the precondition: a persistent cover")
        defer { ImageCache.shared.removePersistent(coverURL: url) }
        await ImageCache.shared.performMaintenance(activeCoverURLs: [], knowsAll: false).value
        #expect(ImageCache.shared.testIsPersistent(url), "the cover nobody could name stays protected")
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

    /// The sweeps of these witnesses run over the one shared cache, beside
    /// the fixed covers of their neighbours. None of them may demote or drop:
    /// every sweep of the shared cache in the tests runs with an incomplete
    /// answer (the form chosen instead of a folder of its own, which the
    /// singleton has no seam for). A complete one would move the
    /// neighbours' covers in a serialized suite's order.
    /// A sweep is incomplete when it says `knowsAll: false`, or when it
    /// passes an answer's `knowsAll` that the lines just above assert false.
    nonisolated static func sweepIsIncomplete(_ sweep: String, before: ArraySlice<String>) -> Bool {
        if sweep.contains("knowsAll: false") { return true }
        guard let range = sweep.range(of: #"knowsAll: (\w+)\.knowsAll"#, options: .regularExpression) else { return false }
        let name = sweep[range].dropFirst("knowsAll: ".count).dropLast(".knowsAll".count)
        return before.contains { $0.contains("#expect(!\(name).knowsAll") }
    }

    @Test("no witness sweeps the shared cache with a complete answer", .needsTheSources)
    func noWitnessSweepsTheSharedCacheWithACompleteAnswer() throws {
        let tests = SourceTree.root.appendingPathComponent("MaerTests")
        var sweeps = 0
        var complete: [String] = []
        // Every call, with or without `await`: the sweep returns a task and
        // discards it quietly, so `_ = …` or a bare call sweeps just the same.
        // The name is joined here so this line does not count itself.
        let call = "ImageCache.shared." + "performMaintenance("
        for url in SourceTree.files(under: tests) where url.pathExtension == "swift" {
            let lines = SyncContractFenceTests.stripped(try SourceTree.text(url))
                .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for (index, line) in lines.enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard code.contains(call) else { continue }
                sweeps += 1
                if Self.sweepIsIncomplete(code, before: lines[max(0, index - 6)..<index]) { continue }
                complete.append("\(url.lastPathComponent): \(code)")
            }
        }
        // Exact, not a floor: a new sweep names itself here, and a lost one
        // is a witness that stopped sweeping.
        #expect(sweeps == 9, "the fence counts \(sweeps) sweeps of the shared cache, the stock is 9")
        #expect(complete.isEmpty, "a sweep of the shared cache that may demote the neighbours: \(complete)")
        // Calibration: the asserted form passes, an unasserted one does not.
        #expect(Self.sweepIsIncomplete("x(knowsAll: w.knowsAll)", before: ["#expect(!w.knowsAll)"]))
        #expect(!Self.sweepIsIncomplete("x(knowsAll: w.knowsAll)", before: ["let w = y"]))
        #expect(!Self.sweepIsIncomplete("x(knowsAll: true)", before: []))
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
        #expect(ImageCache.shared.testPlacePersistent(png(64), for: old), "the precondition: kept under the old form")
        defer { ImageCache.shared.removePersistent(coverURL: new); ImageCache.shared.removePersistent(coverURL: old) }

        let window = DownloadManager.ActiveCovers(urls: [new], unresolved: 0, movePending: true)
        #expect(!window.knowsAll)
        // The rule over names: kept under the old form, active by the new.
        #expect(ImageCache.tierMoves(persistent: ["old"], cache: [], active: ["new"], knowsAll: true) == [.demote("old")],
                "the danger: a complete answer by the new form would demote the kept cover")
        await ImageCache.shared.performMaintenance(activeCoverURLs: window.urls, knowsAll: window.knowsAll).value
        #expect(ImageCache.shared.testIsPersistent(old), "the sweep in the window demoted nothing")

        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testIsPersistent(new), "after the move the cover stands under the new form")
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
        await ImageCache.shared.thumbnail(for: url, maxPixelSize: 64, allowKept: false)
    }

    /// A kept cover, then an invalidation: the address waits, and its gate
    /// finds nothing, so it asks the server.
    private func keptAndWaiting(_ url: URL) async {
        await ImageCache.shared.makePersistent(coverURL: url, data: png(64))
        ImageCache.shared.invalidate(url: url)
        await ImageCache.shared.testDiskSettled(url)
    }

    @Test("removing a download does not put the protected cover of a waiting address where the network gate reads")
    func removingADownloadKeepsAWaitingCopyFromTheGate() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        defer { ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: url)) }
        #expect(ImageCache.shared.testIsRefreshing(url), "the precondition: the address waits")
        #expect(await gate(url) == nil, "the precondition: the gate finds nothing and asks the server")
        ImageCache.shared.removePersistent(coverURL: url)
        #expect(await gate(url) == nil, "the gate answers with the picture from before the invalidation")
        #expect(ImageCache.shared.testCacheBytes(url) == nil)
        #expect(await ImageCache.shared.thumbnail(for: url, maxPixelSize: 64) != nil, "every other reader still finds the kept copy")
    }

    @Test("the protected cover of a waiting address moves along, and the new address waits: the network gate finds nothing")
    func renamingAWaitingCopyKeepsTheNewAddressWaiting() async {
        let tag = UUID().uuidString
        let old = navidromeCover("old-\(tag)")
        let new = navidromeCover("new-\(tag)")
        await keptAndWaiting(old)
        defer { ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: new)) }
        #expect(await gate(new) == nil, "the precondition: nothing stands under the new address")
        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testIsPersistent(new), "the kept copy follows the download")
        #expect(ImageCache.shared.testIsRefreshing(new), "the new address waits like the old one")
        #expect(await gate(new) == nil, "the gate of the new address answers with the picture from before the invalidation")
        #expect(await ImageCache.shared.thumbnail(for: new, maxPixelSize: 64) != nil, "every other reader finds the kept copy")
    }

    @Test("the sweep run does not demote the protected cover of a waiting address; one that does not wait, it does")
    func theSweepKeepsAWaitingCopyUp() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        defer { ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: url)) }
        await ImageCache.shared.testApplyTierMoves([.demote(ImageCache.shared.testKey(for: url))])
        #expect(ImageCache.shared.testIsPersistent(url), "the kept copy of a waiting address went down")
        #expect(await gate(url) == nil, "the gate answers with the picture from before the invalidation")

        let other = coverURL(UUID().uuidString)
        await ImageCache.shared.makePersistent(coverURL: other, data: png(64))
        await ImageCache.shared.testApplyTierMoves([.demote(ImageCache.shared.testKey(for: other))])
        #expect(!ImageCache.shared.testIsPersistent(other) && ImageCache.shared.testCacheBytes(other) != nil,
                "the control: a copy that does not wait goes down")
    }

    @Test("an old name in the cache folder does not move under the name of a waiting address; without waiting it moves")
    func aLegacyNameDoesNotMoveOntoAWaitingName() async {
        let tag = UUID().uuidString.prefix(8)
        let url = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/image.jpg?t=1700000001&size=3000")!
        let free = URL(string: "https://www.omnycontent.com/d/programs/\(tag)/free.jpg?t=1700000003&size=3000")!
        for each in [url, free] {
            #expect(ImageCache.legacyName(for: each) != ImageCache.shared.testKey(for: each), "the precondition: an earlier name")
            #expect(ImageCache.shared.testPlaceInCache(png(64), named: ImageCache.legacyName(for: each)))
        }
        ImageCache.shared.invalidate(url: url)
        await ImageCache.shared.testDiskSettled(url)
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [url, free])
        // At the place, not at the gate: the clearing after the step would
        // make the gate empty too, so the gate alone could not tell which
        // rule held.
        #expect(ImageCache.shared.testIsInCache(named: ImageCache.legacyName(for: url)), "the old name moved")
        #expect(!ImageCache.shared.testIsInCache(named: ImageCache.shared.testKey(for: url)),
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
        #expect(ImageCache.shared.testPlaceInCache(fresh, for: new), "the precondition: fresh bytes under the new name")
        defer {
            ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: new))
            ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: old))
        }
        ImageCache.shared.renamePersistent(from: old, to: new)
        await ImageCache.shared.testDiskSettled(new)
        #expect(ImageCache.shared.testPersistentBytes(new) == fresh,
                "the fresh bytes did not go up, or the copy from before the invalidation took the new name")
        #expect(ImageCache.shared.testCacheBytes(new) == nil, "the fresh bytes stand twice")
        #expect(!ImageCache.shared.testIsRefreshing(new), "the new address waits although fresh bytes stand")
        #expect(await gate(new) != nil, "the network gate of the new address finds no picture")
        #expect(!ImageCache.shared.testIsPersistent(old), "the carried copy stayed under the old name")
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
        #expect(old != ImageCache.shared.testKey(for: url), "the precondition: an earlier name")
        #expect(ImageCache.shared.testPlaceInCache(png(64), named: old), "the precondition: the old name in the cache")
        ImageCache.shared.invalidate(url: url)
        await ImageCache.shared.testDiskSettled(url)
        // As the step began, the address did not wait yet.
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [url], waitingAtStart: [])
        await ImageCache.shared.testDiskSettled(url)
        #expect(!ImageCache.shared.testIsInCache(named: old), "the precondition: the step moved the old name")
        #expect(ImageCache.shared.testCacheBytes(url) == nil, "the file the step put under the waiting name stayed")
        #expect(await gate(url) == nil, "the gate answers instead of the network")
    }

    /// The clearing after step 0 asks only the names the renames placed: a
    /// file under a waiting name that came another way (fresh bytes of a
    /// load whose replacing of the kept copy failed) is not its matter.
    @Test("a file under a waiting name that step 0 did not put there is left in place by the sweep run")
    func theSweepLeavesAFileItDidNotPlace() async {
        let url = coverURL(UUID().uuidString)
        ImageCache.shared.invalidate(url: url)
        await ImageCache.shared.testDiskSettled(url)
        #expect(ImageCache.shared.testIsRefreshing(url), "the precondition: the address waits")
        let fresh = png(48)
        #expect(ImageCache.shared.testPlaceInCache(fresh, for: url), "the precondition: bytes under the waiting name")
        await ImageCache.shared.testMoveLegacyNames(activeCoverURLs: [url], waitingAtStart: [])
        await ImageCache.shared.testDiskSettled(url)
        #expect(ImageCache.shared.testCacheBytes(url) == fresh, "step 0 cleared a file it did not place")
    }

    @Test("the sweep run leaves the protected version of a waiting address in place, even if the cache holds the same name")
    func theSweepDropsNoWaitingCopy() async {
        let url = coverURL(UUID().uuidString)
        await keptAndWaiting(url)
        defer { ImageCache.shared.testRemovePersistent(named: ImageCache.shared.testKey(for: url)) }
        #expect(ImageCache.shared.testPlaceInCache(png(64), for: url), "the precondition: the cache holds the same name")
        await ImageCache.shared.testApplyTierMoves([.drop(ImageCache.shared.testKey(for: url))])
        #expect(ImageCache.shared.testIsPersistent(url), "the kept copy of a waiting address was dropped")
    }

    /// The `.moveItem(` sites in the cover cache, counted: a new one has to
    /// answer whether it puts bytes of a waiting address under a name the
    /// network gate answers (makePersistent, removePersistent,
    /// renamePersistent twice: the kept copy and the fresh file of a new
    /// address that does not wait, the renames of step 0, up and down in
    /// the sweep).
    /// What the count does not see: the writers of fresh bytes (`write(to:)`,
    /// `copyItem` with `replaceItemAt`), which lay down a loaded picture.
    @Test("every moveItem site in the cover cache is in the stock", .needsTheSources)
    func everyMoveInTheCoverCacheIsCounted() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"), encoding: .utf8))
        // With the dot: `removeItem(` holds `moveItem(` as well.
        #expect(ConcurrencyFenceTests.sites(of: ".moveItem(", in: code) == 7,
                "a move came or went; ask it the question of the gate of a waiting address, then set the count")
    }

    /// Rule 5 in the sweep, which came back twice: on the main actor the
    /// clearing after step 0 asks the set of waiting names only, and no hop
    /// of `renameStep` onto the main actor asks a file; files are asked in
    /// the disk chain (`onDisk`) and in the step itself, off the main actor.
    @Test("Rule 5 in the sweep run: the clearing after step 0 asks no file on the main thread", .needsTheSources)
    func theSweepAsksNoFileOnTheMainActor() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"), encoding: .utf8))
        let clearing = try #require(functionBody(of: "private func clearWaitingFromCache(names: [String])", in: code))
        #expect(!Self.withoutDiskChain(clearing).contains("FileManager"),
                "the clearing asks a file on the main actor; ask it in onDisk")
        let step = try #require(functionBody(of: "nonisolated func renameStep(", in: code))
        let hops = Self.blocks(after: "MainActor.run", in: step)
        #expect(hops.count == 2, "the hops of the step onto the main actor came or went: \(hops.count)")
        #expect(!hops.contains { $0.contains("FileManager") }, "a hop of the step asks a file on the main actor")
        // Calibration, both ways: a file asked on the main actor is seen, one
        // asked in the disk chain is not, and a hop's block is read whole.
        #expect(Self.withoutDiskChain("for n in names { FileManager.default.fileExists(atPath: n) }").contains("FileManager"))
        #expect(!Self.withoutDiskChain("for n in names { onDisk(n) { if a { FileManager.default.removeItem(at: n) } } }")
            .contains("FileManager"))
        #expect(Self.blocks(after: "MainActor.run", in: "await MainActor.run { if a { b() }; FileManager.default }")
            .first?.contains("FileManager") == true)
    }

    /// Rule 5 at the rename of a moved download: a server move renames every
    /// moved download in one go, so the files are asked in the disk chain
    /// of both addresses, never on the main actor.
    @Test("Rule 5 when renaming a download: no file on the main thread", .needsTheSources)
    func theRenameAsksNoFileOnTheMainActor() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/ImageCache.swift"), encoding: .utf8))
        let rename = try #require(functionBody(of: "func renamePersistent(from old: URL?, to new: URL?)", in: code))
        #expect(rename.contains("onDisk("), "the rename left the disk chain")
        #expect(!Self.withoutDiskChain(rename).contains("FileManager"),
                "the rename asks a file on the main actor; ask it in onDisk")
    }

    /// The block in braces that follows `head`, brace-exact, with its braces.
    private static func braceRange(after head: Range<String.Index>, in text: String) -> Range<String.Index>? {
        var depth = 0
        var open: String.Index?
        var index = head.upperBound
        while index < text.endIndex {
            let character = text[index]
            if character == "{" {
                if depth == 0 { open = index }
                depth += 1
            }
            if character == "}", let open {
                depth -= 1
                if depth == 0 { return open..<text.index(after: index) }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// `text` without the closures handed to the disk chain (`onDisk(…) { … }`).
    private static func withoutDiskChain(_ text: String) -> String {
        var out = text
        while let head = out.range(of: "onDisk("), let block = braceRange(after: head, in: out) {
            out.removeSubrange(head.lowerBound..<block.upperBound)
        }
        return out
    }

    /// Every block in braces that follows an occurrence of `head`.
    private static func blocks(after head: String, in text: String) -> [String] {
        var found: [String] = []
        var from = text.startIndex
        while let hit = text.range(of: head, range: from..<text.endIndex),
              let block = braceRange(after: hit, in: text) {
            found.append(String(text[block]))
            from = hit.upperBound
        }
        return found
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

    /// The one place that knows which covers are active is the downloads'
    /// own answer; nowhere else builds one. Every witness above injects the
    /// pending move, so the production wiring is held here: the default asks
    /// the pass itself, and the one production caller keeps that default.
    @Test("the answer about active covers arises only in the DownloadManager", .needsTheSources)
    func activeCoversAreBuiltInOnePlace() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        #expect(files.count > 100, "the fence read the sources")
        var builders: [String] = []
        var moveNamers: [String] = []
        var askers: [String] = []
        for file in files {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            if code.contains("ActiveCovers(urls:") { builders.append(file.lastPathComponent) }
            if code.contains("idMovePending:") { moveNamers.append(file.lastPathComponent) }
            if code.contains(".activeCovers(") { askers.append(file.lastPathComponent) }
            #expect(!code.contains("downloadedCoverURLs"), "\(file.lastPathComponent) asks for covers without the scan")
            if file.lastPathComponent == "DownloadManager.swift" {
                #expect(code.contains("idMovePending: () -> Bool = { NavidromeRekeyRun.isPending() }"),
                        "the answer does not ask the pass whether the ids still move")
            }
            if file.lastPathComponent == "Artwork.swift" {
                #expect(code.contains("await downloads.activeCovers()"), "the sweep does not keep the default")
                #expect(code.contains("performMaintenance(activeCoverURLs: covers.urls, knowsAll: covers.knowsAll"),
                        "the sweep does not hand on whether the answer is complete")
            }
            if file.lastPathComponent == "ImageCache.swift" {
                // The move of old names: every witness of it goes through a
                // seam with `knowsAll` fixed, so the sweep's own wiring is
                // held here. It computes the moves with the answer it was
                // given and runs them in its first step.
                let sweep = try #require(functionBody(of: "func performMaintenance(", in: code), "the sweep moved")
                #expect(sweep.contains("Self.legacyMoves(for: activeCoverURLs, knowsAll: knowsAll)"),
                        "the sweep moves old names without asking whether the answer is complete")
                #expect(sweep.contains("self.renameStep(persistent: persistent, cache: cache, moves: moves)"),
                        "the sweep no longer moves old names")
                let step = try #require(functionBody(of: "func renameStep(", in: code), "the rename step moved")
                #expect(step.contains("Self.moveLegacyNames("), "the rename step no longer moves old names")
            }
        }
        #expect(builders == ["DownloadManager.swift"], "active covers built elsewhere: \(builders)")
        #expect(moveNamers == ["DownloadManager.swift"], "the pending move is set outside its default: \(moveNamers)")
        #expect(askers == ["Artwork.swift"], "the active covers are asked elsewhere: \(askers)")
    }
}
#endif
