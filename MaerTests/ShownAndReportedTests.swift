// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the networking layer showed wrong or did not report: adopted own
/// stations, a tile that left, a page in Latin-1, a broken file in the
/// picture folder, a page across several folders, an unreadable keychain
/// item, the cadence stamp of a send that did not happen, a cancelled
/// gpodder request, the plan of the next background refresh, and an older
/// network path after a newer one.
@MainActor
struct ShownAndReportedTests {
    @Test("point 35: a round that adopted only own stations reports them under their key")
    func adoptedOwnStationsReport() {
        let keys = UserChoiceCloudSync.adoptedKeys(scalar: [], favorites: false, searches: false, manualStations: true,
                                                   recents: false, plays: false, hidden: false, premium: false)
        #expect(keys == [RadioStore.manualKey], "own stations adopted without a word: \(keys)")
        #expect(UserChoiceCloudSync.adoptedKeys(scalar: [], favorites: false, searches: false, manualStations: false,
                                                recents: false, plays: false, hidden: false, premium: false).isEmpty)
    }

    @Test("point 36: a tile that left or a cancelled load does not count against the logo's address; a real miss does, only online")
    func aCancelledTileIsNoFailure() {
        #expect(!RadioArtwork.countsAsDisplayFailure(cancelled: true, connected: true), "a tile that left counted")
        #expect(RadioArtwork.countsAsDisplayFailure(cancelled: false, connected: true))
        #expect(!RadioArtwork.countsAsDisplayFailure(cancelled: false, connected: false))
    }

    @Test("point 37: a home page in Latin-1 with an umlaut gives its touch icon; UTF-8 as before")
    func aLatin1PageGivesItsIcon() throws {
        let html = #"<html><head><title>Sender München</title><link rel="apple-touch-icon" href="/icon.png"></head></html>"#
        let latin1 = try #require(html.data(using: .isoLatin1))
        #expect(String(data: latin1, encoding: .utf8) == nil, "the precondition: the bytes are no UTF-8")
        let base = try #require(URL(string: "https://sender.example/"))
        let text = RadioLogoLookup.pageText(latin1)
        #expect(text.flatMap { RadioLogoLookup.extractTouchIcon(html: $0, baseURL: base) }?.absoluteString
                == "https://sender.example/icon.png", "the Latin-1 page gave no icon")
        #expect(RadioLogoLookup.pageText(Data(html.utf8)) == html)
    }

    @Test("point 38: a file that does not decode ends no search, the next one is tried")
    func aBrokenFileEndsNoSearch() throws {
        let junk = try #require(URL(string: "file:///junk"))
        let good = try #require(URL(string: "file:///good"))
        let files: [URL: Data] = [junk: Data("junk".utf8), good: Data("ok".utf8)]
        let found = ImageCache.firstDecoded([junk, good], read: { files[$0] },
                                            decode: { String(data: $0, encoding: .utf8) == "ok" ? 1 : nil })
        #expect(found?.1 == good, "the search ended at the broken file")
        #expect(ImageCache.firstDecoded([junk], read: { files[$0] },
                                        decode: { String(data: $0, encoding: .utf8) == "ok" ? 1 : nil }) == nil)
    }

    @Test("point 39: one page across two folders is the page of their union in order, the offset counts in the union")
    func aPageAcrossFolders() {
        let pages = [["a", "c", "e"], ["b", "d", "f"]]
        #expect(SubsonicClient.pageAcross(pages, size: 2, offset: 0, ordered: <) == ["a", "b"])
        #expect(SubsonicClient.pageAcross(pages, size: 2, offset: 2, ordered: <) == ["c", "d"])
        #expect(SubsonicClient.pageAcross(pages, size: 2, offset: 6, ordered: <).isEmpty)
    }

    @Test("point 40: the listing names an item that does not decode as undecodable, as read does, not as missing")
    func theListingNamesTheUndecodable() {
        let items: [(account: String, data: Data?)] = [("feed.a", Data([0xFF, 0xFE, 0xFD])),
                                                       ("feed.b", Data("secret".utf8)),
                                                       ("other.c", Data("x".utf8))]
        let listed = KeychainStore.listed(items, prefix: "feed.")
        #expect(listed.keys.sorted() == ["feed.a", "feed.b"], "an item went missing or another prefix came: \(listed.keys.sorted())")
        if case .undecodable = listed["feed.a"] {} else { Issue.record("the undecodable item reads as \(String(describing: listed["feed.a"]))") }
        #expect(listed["feed.b"]?.secret != nil)
    }

    @Test("point 42: a claim held for a missing device id stamps no cadence; a second later with the id it is written")
    func aHeldClaimStampsNothing() {
        let restoreSwitch = SyncSwitchProbe.armOn()
        defer { restoreSwitch() }
        let carrier = ClaimCarrierTests.RecordingCarrier()
        var id: String?
        var clock: Double = 1_000_000
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { id }, deviceName: { "iPhone" }, now: { clock })
        sync.claimIfDue(itemId: "rss:cadence:ep", forced: false)
        #expect(carrier.written.isEmpty, "the precondition: held without an id")
        id = "dev-a"
        clock += 1_000
        sync.claimIfDue(itemId: "rss:cadence:ep", forced: false)
        #expect(carrier.written.count == 1, "the held claim stamped the cadence, the next waited a whole beat")
    }

    @Test("point 42: a send the switch held stamps no cadence; a second later with the switch on it sends")
    func aHeldSendStampsNothing() {
        let key = AppStorageKeys.podcastICloudSync
        let was = UserDefaults.standard.object(forKey: key)
        defer { if let was { UserDefaults.standard.set(was, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        let carrier = StandCarrierTests.RecordingCarrier()
        let sync = PodcastCloudSync(carrier: carrier)
        let id = "rss:cadence:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let future = Date().timeIntervalSince1970 * 1000 + 60_000
        ListeningStore.store(id, entry: [100, future, 3_600])
        UserDefaults.standard.set(false, forKey: key)
        sync.sendState(changedId: id, deliberate: false, nowMs: 1_000_000)
        #expect(carrier.writes.isEmpty, "the precondition: held by the switch")
        UserDefaults.standard.set(true, forKey: key)
        sync.sendState(changedId: id, deliberate: false, nowMs: 1_001_000)
        #expect(carrier.writes.count == 1, "the held send stamped the cadence, the next waited a whole minute")
    }

    @Test("point 43: a cancellation, a host's rest and TLS stay what they are in gpodder; only the rest becomes network")
    func gpodderKeepsWhatAFailureIs() {
        #expect(GPodderClient.doorFailure(CancellationError()) is CancellationError)
        #expect((GPodderClient.doorFailure(URLError(.cancelled)) as? URLError)?.code == .cancelled)
        #expect((GPodderClient.doorFailure(URLError(.secureConnectionFailed)) as? URLError)?.code == .secureConnectionFailed)
        #expect(GPodderClient.doorFailure(HostCourtesy.Resting(host: "gpodder.example", remaining: .seconds(60)))
                is HostCourtesy.Resting)
        if case .network? = GPodderClient.doorFailure(URLError(.notConnectedToInternet)) as? GPodderError {} else {
            Issue.record("an offline failure is no longer network")
        }
    }

    @Test("point 44: the next background refresh is planned before the run, so a run that never returns still plans it")
    func theNextRefreshIsPlannedFirst() async {
        var planned = 0
        let work = PodcastRefreshService.handlerWork(
            run: {
                // bearable, because the witness cancels the sleep itself
                try? await Task.sleep(for: .seconds(3600))
            },
            schedule: { planned += 1 })
        let task = Task { @MainActor in await work() }
        for _ in 0..<20 { await Task.yield() }
        #expect(planned == 1, "a run that does not return planned nothing")
        task.cancel()
        await task.value
        #expect(planned == 1, "planned twice")
    }

    @Test("point 45: an older path message after a newer one is dropped")
    func anOlderPathIsDropped() {
        #expect(!NetworkMonitor.takes(1, after: 2), "the older path was taken")
        #expect(NetworkMonitor.takes(3, after: 2))
        #expect(NetworkMonitor.takes(1, after: 0))
    }

    /// S3: a sender that forgets the epoch must not turn its check off in
    /// silence, so none of the six carries a default for it.
    @Test("S3: the six signatures that take the owner epoch carry no default for it", .needsTheSources)
    func noEpochHasADefault() throws {
        let sites: [(String, String)] = [
            ("Sources/Networking/PodcastCloudSync.swift", "func sendState("),
            ("Sources/Models/ListeningStore.swift", "static func store("),
            ("Sources/Models/ListeningStore.swift", "static func noteFlushed("),
            ("Sources/Models/ListeningStore.swift", "static func clearBackup("),
            ("Sources/Networking/PlaybackClaimSync.swift", "func claimIfDue("),
            ("Sources/Networking/PlaybackClaimSync.swift", "func release("),
        ]
        for (file, head) in sites {
            let text = try FetchAnswerTests.squeezedSource(file)
            let start = try #require(text.range(of: head), "\(head) is not in \(file)")
            let signature = text[start.lowerBound...].prefix { $0 != "{" }
            #expect(signature.contains("epoch: Int?"), "\(head) takes no epoch")
            #expect(!signature.contains("epoch: Int? = nil"), "\(head) defaults the epoch to nil")
        }
    }
}
#endif
