// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// When an own list was last heard travels like the last-heard stations:
/// one statement per list, `playlistPlay.<id>`, its time the moment. Both
/// devices keep the newest fifty of both; a statement this build cannot
/// read is passed over. Start reads its rows again when a moment changes
/// here or arrives from the other device.
@MainActor
@Suite(.serialized)
struct PlaylistPlaysTravelTests {
    private func device(_ cloud: UserChoiceFakeCloud, now: Double)
        -> (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String) {
        let suite = "plays-travel-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = now
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        return (sync, defaults, suite)
    }

    private func cleanup(_ suite: String) {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func blob(_ cloud: UserChoiceFakeCloud) -> [String: Any] {
        cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
    }

    private func statement(_ cloud: UserChoiceFakeCloud, _ id: String) -> UserChoiceEntry? {
        UserChoiceEntry.from(plist: blob(cloud)[UserChoiceCatalog.playlistPlayPrefix + id])
    }

    /// What another device left in the document.
    private func put(_ cloud: UserChoiceFakeCloud, _ key: String, _ entry: UserChoiceEntry) {
        var document = blob(cloud)
        document[key] = entry.plist
        cloud.storage[UserChoiceCloudSync.blobKey] = document
    }

    private func setMoments(_ moments: [String: Double], in defaults: UserDefaults) {
        defaults.set(moments, forKey: AppStorageKeys.playlistPlays)
    }

    @Test("a moment of this device is a statement: its value and its time are the moment")
    func aMomentIsAStatement() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        setMoments(["L": 5000], in: a.defaults)
        a.sync.reconcile()
        let entry = statement(cloud, "L")
        #expect(entry?.value == .double(5000), "the document carries no moment of the list")
        #expect(entry?.t == 5000)
    }

    @Test("a moment from the other device is adopted, and the adoption names the moments")
    func aMomentFromTheOtherDeviceIsAdopted() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud, now: 2000)
        defer { cleanup(b.suite) }
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .double(7000), t: 7000))
        var named = false
        let token = NotificationCenter.default.addObserver(forName: .userChoicesAdopted, object: nil, queue: nil) { note in
            if (note.userInfo?["keys"] as? [String])?.contains("playlistPlays") == true { named = true }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        b.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: b.defaults)["L"] == 7000)
        #expect(named, "the adoption does not name playlistPlays")
    }

    @Test("the newer moment wins, either way")
    func theNewerMomentWins() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        setMoments(["L": 5000, "M": 9000], in: a.defaults)
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .double(7000), t: 7000))
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "M", UserChoiceEntry(value: .double(7000), t: 7000))
        a.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["L"] == 7000, "the newer moment of the document lost")
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["M"] == 9000, "the newer moment of this device lost")
        #expect(statement(cloud, "M")?.value == .double(9000), "the newer moment of this device did not go out")
    }

    @Test("both devices keep the newest fifty of both")
    func bothDevicesKeepTheNewestFifty() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        var local: [String: Double] = [:]
        for i in 0..<30 { local["a\(i)"] = Double(10_000 + 2 * i) }
        setMoments(local, in: a.defaults)
        var other: [String: Double] = [:]
        for i in 0..<30 {
            other["b\(i)"] = Double(10_001 + 2 * i)
            put(cloud, UserChoiceCatalog.playlistPlayPrefix + "b\(i)",
                UserChoiceEntry(value: .double(10_001 + 2 * Double(i)), t: 10_001 + 2 * Double(i)))
        }
        a.sync.reconcile()
        let all = local.merging(other) { first, _ in first }
        let newest = Set(all.sorted { $0.value > $1.value }.prefix(PlaylistPlays.keep).map(\.key))
        #expect(Set(PlaylistPlaysStore.moments(defaults: a.defaults).keys) == newest)
    }

    /// Falling out of the fifty is no tombstone, as for the stations: its
    /// stamp would equal the statement's, and every device keeps only the
    /// newest fifty of both anyway. The old statement stays in the document
    /// and never brings the list back; a later listen wins on both.
    @Test("a list past the fifty does not come back, and a later listen on the other device wins on both")
    func aMomentPastTheCapDoesNotComeBack() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 40_000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        setMoments(["L": 1001], in: a.defaults)
        a.sync.notePlaylistPlay(id: "L")
        a.sync.reconcile()
        var moments = PlaylistPlaysStore.moments(defaults: a.defaults)
        for i in 0..<PlaylistPlays.keep { moments = PlaylistPlays.noting("n\(i)", atMs: Double(2000 + i), in: moments) }
        #expect(moments["L"] == nil, "the list did not fall out of the fifty")
        setMoments(moments, in: a.defaults)
        a.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["L"] == nil, "the list that fell out came back")
        // An adoption builds the moments again from the document.
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "o", UserChoiceEntry(value: .double(3000), t: 3000))
        a.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["o"] == 3000)
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["L"] == nil, "the old statement brought the list back")
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults).count == PlaylistPlays.keep)

        setMoments(["L": 30_000], in: b.defaults)
        b.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: b.defaults)["L"] == 30_000, "the old statement took a newer moment")
        #expect(statement(cloud, "L")?.value == .double(30_000))
        a.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["L"] == 30_000, "the later listen did not reach this device")
    }

    @Test("a statement that is no moment is passed over, the others stand")
    func aStatementThatIsNoNumberIsSkipped() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud, now: 2000)
        defer { cleanup(b.suite) }
        setMoments(["K": 4000], in: b.defaults)
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .string("later"), t: 5000))
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "M", UserChoiceEntry(value: .double(6000), t: 6000))
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "N", UserChoiceEntry(value: .data(Data([1, 2])), t: 6500))
        b.sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: b.defaults) == ["K": 4000, "M": 6000])
    }

    @Test("moments a later build stored in another form stay when a moment of another device arrives")
    func aLaterFormStays() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud, now: 2000)
        defer { cleanup(b.suite) }
        let later: [String: Any] = ["K": ["at": 4000.0, "count": 2]]
        b.defaults.set(later, forKey: AppStorageKeys.playlistPlays)
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .double(7000), t: 7000))
        b.sync.reconcile()
        let kept = b.defaults.dictionary(forKey: AppStorageKeys.playlistPlays)
        #expect((kept?["K"] as? [String: Any])?["at"] as? Double == 4000, "the moments of the later build are gone: \(String(describing: kept))")
        #expect(kept?["L"] == nil)
    }

    @Test("noting a moment tells the rows, once")
    func notingAMomentTellsTheRows() {
        let suite = "plays-note-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { cleanup(suite) }
        var told = 0
        let token = NotificationCenter.default.addObserver(forName: .continueHiddenChanged, object: defaults, queue: nil) { _ in
            told += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        PlaylistPlaysStore.note("L", atMs: 5000, defaults: defaults)
        #expect(told == 1)
    }

    @Test("a moment noted in the store goes out with the sync that hears the store; a sync of a test never takes the hook by starting")
    func aNotedMomentReachesTheSync() {
        let before = PlaylistPlaysStore.onNoted
        defer { PlaylistPlaysStore.onNoted = before }
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        PlaylistPlaysStore.onNoted = nil
        a.sync.start()
        #expect(PlaylistPlaysStore.onNoted == nil, "a sync of a test took the hook of the store")
        a.sync.hearPlaylistPlays()
        PlaylistPlaysStore.note("L", atMs: 5000, defaults: a.defaults)
        #expect(statement(cloud, "L")?.value == .double(5000), "the noted moment waits for the next round")
    }

    @Test("an adopted moment tells the rows")
    func anAdoptedMomentTellsTheRows() {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud, now: 2000)
        defer { cleanup(b.suite) }
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .double(7000), t: 7000))
        var told = 0
        let token = NotificationCenter.default.addObserver(forName: .continueHiddenChanged, object: b.sync, queue: nil) { _ in
            told += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        b.sync.reconcile()
        #expect(told == 1)
    }

    @Test("Listen Again reads the moments at each build: a list stands in it once heard, and moves up when heard again")
    func startReadsTheMomentsAgain() throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let lists = ["L", "M"].map { MaerPlaylists.Playlist(id: "\($0)-\(UUID().uuidString)", name: $0, updatedAt: 1, itemIds: ["sub:song:1"]) }
        func heard() -> [String] {
            SharedRows.listenAgain(albums: [], continued: [], limit: .max, defaults: own.defaults, ownLists: lists).entries.compactMap {
                if case .ownList(let id) = $0 { id } else { nil }
            }
        }
        #expect(heard().isEmpty, "a list nobody heard stands in Listen Again")
        PlaylistPlaysStore.note(lists[0].id, atMs: 1_700_000_000_000, defaults: own.defaults)
        #expect(heard() == [lists[0].id])
        PlaylistPlaysStore.note(lists[1].id, atMs: 1_700_000_001_000, defaults: own.defaults)
        #expect(heard() == [lists[1].id, lists[0].id])
        PlaylistPlaysStore.note(lists[0].id, atMs: 1_700_000_002_000, defaults: own.defaults)
        #expect(heard() == [lists[0].id, lists[1].id], "a later listen moves nothing")
    }

    /// A client up to 3.10 knows no `playlistPlay.` prefix. A build that does
    /// not know a family passes its statements over: not into its settings,
    /// never stated back, the newer moment of the other device stays in the
    /// document. Measured with a prefix this build does not know.
    @Test("a statement of a family this build does not know is passed over and never sent back")
    func anUnknownFamilyIsNeverSentBack() {
        let cloud = UserChoiceFakeCloud()
        let old = device(cloud, now: 2000)
        defer { cleanup(old.suite) }
        let key = "laterFamily.L"
        put(cloud, key, UserChoiceEntry(value: .double(7000), t: 7000))
        old.sync.reconcile()
        old.defaults.set(30.0, forKey: "playedTailSeconds")
        old.sync.noteScalar(key: "playedTailSeconds", value: 30.0)
        // The other device: a newer moment, and an older value of a choice
        // the old client holds newer, so its round writes the document.
        put(cloud, key, UserChoiceEntry(value: .double(9000), t: 9000))
        put(cloud, "playedTailSeconds", UserChoiceEntry(value: .double(20), t: 1))
        old.sync.reconcile()
        #expect(UserChoiceEntry.from(plist: blob(cloud)[key]) == UserChoiceEntry(value: .double(9000), t: 9000),
                "the old client sent its old value back: \(String(describing: blob(cloud)[key]))")
        #expect(UserChoiceEntry.from(plist: blob(cloud)["playedTailSeconds"])?.value == .double(30),
                "the round did not write the document")
        #expect(old.defaults.object(forKey: key) == nil, "a family this build does not know reached its settings: \(String(describing: old.defaults.object(forKey: key)))")
    }

    /// A note writes the whole document from the view of the last round. A
    /// device whose view is older (any build, an old client too) can so
    /// leave an older moment in the document. The device that heard the
    /// list later still holds its moment and its stamp: its next round
    /// states it again, and the newer moment wins.
    @Test("an older moment left by a stale view loses to the device that heard the list later")
    func anOlderMomentLeftByAStaleViewLoses() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 9000)
        defer { cleanup(a.suite) }
        setMoments(["L": 9001], in: a.defaults)
        a.sync.notePlaylistPlay(id: "L")
        a.sync.reconcile()
        #expect(statement(cloud, "L")?.value == .double(9001))
        // What a stale whole document of another device leaves behind.
        put(cloud, UserChoiceCatalog.playlistPlayPrefix + "L", UserChoiceEntry(value: .double(7000), t: 7000))
        a.sync.reconcile()
        #expect(statement(cloud, "L")?.value == .double(9001), "the older moment stayed in the document")
        #expect(PlaylistPlaysStore.moments(defaults: a.defaults)["L"] == 9001, "the older moment took this device's")
    }

    /// More lists and stations in the document than a device keeps: the
    /// first round takes the newest fifty lists and the newest eight
    /// stations and says so once. From the second round on, a statement the
    /// device stamped and does not hold reads as a tombstone with the same
    /// stamp, and an equal stamp decides nothing: the round is still.
    @Test("sixty lists and twelve stations past what a device keeps: the first round adopts once, the second and third are still")
    func roundsPastTheKeepAreStill() throws {
        let cloud = UserChoiceFakeCloud()
        let b = device(cloud, now: 100_000)
        defer { cleanup(b.suite) }
        for i in 0..<60 {
            put(cloud, UserChoiceCatalog.playlistPlayPrefix + "l\(i)",
                UserChoiceEntry(value: .double(10_000 + Double(i)), t: 10_000 + Double(i)))
        }
        for i in 0..<12 {
            let station = RadioStation(id: "radio:rb:s\(i)", name: "S\(i)", streamURL: "http://s\(i)")
            put(cloud, UserChoiceCatalog.recentStationPrefix + station.id,
                UserChoiceEntry(value: .data(try JSONEncoder().encode(station)), t: 20_000 + Double(i)))
        }
        // Told by this sync only, so another suite's sync cannot count.
        var told = 0
        let token = NotificationCenter.default.addObserver(forName: .continueHiddenChanged, object: b.sync, queue: nil) { _ in
            told += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        b.sync.reconcile()
        #expect(told == 1, "the first round told the rows \(told) times")
        #expect(PlaylistPlaysStore.moments(defaults: b.defaults).count == PlaylistPlays.keep)
        #expect(PlaylistPlaysStore.moments(defaults: b.defaults)["l59"] != nil && PlaylistPlaysStore.moments(defaults: b.defaults)["l9"] == nil,
                "not the newest fifty lists")
        #expect(RadioStore.recents(defaults: b.defaults).map(\.id).sorted()
                == (4..<12).map { "radio:rb:s\($0)" }.sorted(), "not the newest eight stations")
        let document = NSDictionary(dictionary: blob(cloud))
        let moments = PlaylistPlaysStore.moments(defaults: b.defaults)
        let recents = RadioStore.recents(defaults: b.defaults).map(\.id)

        for round in 2...3 {
            told = 0
            b.sync.reconcile()
            #expect(told == 0, "round \(round) told the rows \(told) times")
            #expect(NSDictionary(dictionary: blob(cloud)) == document, "round \(round) wrote the document")
            #expect(PlaylistPlaysStore.moments(defaults: b.defaults) == moments, "round \(round) moved the lists")
            #expect(RadioStore.recents(defaults: b.defaults).map(\.id) == recents, "round \(round) moved the stations")
        }
    }
}
#endif
