// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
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

    @Test("the putting back says the stations changed when it touched them", .needsTheSources)
    func thePuttingBackAnnounces() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(text.contains("if UserChoiceCatalog.touchesStations(keys) { NotificationCenter.default.post(name: .radioStationsChanged, object: nil) }"),
                "the car keeps the stations of the account before")
    }
}
#endif
