// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// Putting back the stored choices on a change of account writes the lists
/// of stations without `RadioStore.save`; the car hears of it all the same.
struct RadioRestoreSignalTests {
    @Test("a list of stations among the adopted keys changes the stations; other keys do not")
    func theStationKeysAreKnown() {
        #expect(UserChoiceCatalog.touchesStations([RadioStore.favoritesKey]))
        #expect(UserChoiceCatalog.touchesStations([RadioStore.recentsKey, "playbackRate.b"]))
        #expect(UserChoiceCatalog.touchesStations([RadioStore.manualKey]))
        #expect(UserChoiceCatalog.touchesStations(["\(UserChoiceCatalog.manualStationPrefix)s1"]))
        #expect(!UserChoiceCatalog.touchesStations(["playbackRate.b", "radioTabEnabled"]))
        #expect(!UserChoiceCatalog.touchesStations([]))
    }

    /// The stations of account A leave with the switch to B without
    /// `RadioStore.save`; the announcement goes out all the same.
    @Test("a change of the account that takes the stations with it announces their change")
    @MainActor
    func thePuttingBackAnnounces() throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        var scope: String? = "account-a"
        var clock = 1_000.0
        let cloud = UserChoiceFakeCloud()
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: RestingShelf(directory: folder.url),
                                       idFormSettled: { true })
        sync.sourcesAdopted = {}
        RadioStore.replaceFavorites([RadioStation(id: "radio:rb:a", name: "A", streamURL: "https://stream.example/a")],
                                    defaults: own.defaults)
        sync.reconcile()
        // The round runs on the main thread without a pause, so a post on
        // the main thread between here and its end is its own.
        let heard = Mutex(0)
        let token = NotificationCenter.default.addObserver(forName: .radioStationsChanged, object: nil, queue: nil) { _ in
            if Thread.isMainThread { heard.withLock { $0 += 1 } }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        // B's document is empty: nothing is adopted from it, so the only
        // write of the stations is the putting back.
        cloud.storage = [:]
        scope = "account-b"
        sync.reconcile()
        #expect(RadioStore.favorites(defaults: own.defaults).isEmpty, "the precondition: the stations of A left")
        #expect(heard.withLock { $0 } > 0, "the car keeps the stations of the account before")
    }
}
#endif
