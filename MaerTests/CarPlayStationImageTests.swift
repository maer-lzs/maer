// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The picture of a station in the car reads the station's icon address once.
struct CarPlayStationImageTests {
    @Test("the station's picture builds its icon address once", .needsTheSources)
    func theIconAddressIsBuiltOnce() throws {
        let text = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/CarPlay/CarPlaySceneDelegate.swift"), encoding: .utf8))
        let body = try #require(CleartextDoorTests.functions(in: text).first { $0.name == "stationImage" }?.body,
                                "the precondition: the car has its station picture")
        let built = body.components(separatedBy: "faviconURL.flatMap").count - 1
        #expect(built == 1, "the icon address is built \(built) times")
    }
}
#endif
