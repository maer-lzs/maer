// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// CarPlay waited for the covers of a grid, a list's mosaic and the shows
/// one after another before it laid the template; they load side by side
/// now and keep their order.
struct InOrderLoadsTests {
    actor InFlight {
        private var now = 0
        private(set) var most = 0
        func enter() { now += 1; most = max(most, now) }
        func leave() { now -= 1 }
    }

    @Test("the loads run side by side and answer in the order of the keys")
    func theLoadsRunSideBySide() async {
        let flight = InFlight()
        let answers = await InOrderLoads.all([3, 1, 2]) { key -> Int in
            await flight.enter()
            try? await Task.sleep(nanoseconds: UInt64(key) * 50_000_000)
            await flight.leave()
            return key * 10
        }
        #expect(answers == [30, 10, 20], "the order of the keys")
        #expect(await flight.most > 1, "the loads ran one after another")
    }

    @Test("CarPlay's grid, mosaic and shows load their pictures through the one helper", .needsTheSources)
    func carPlayLoadsSideBySide() throws {
        let car = try FetchAnswerTests.squeezedSource("Sources/CarPlay/CarPlaySceneDelegate.swift")
        #expect(car.contains("let images = await InOrderLoads.all(shown.map(\\.id)) { [weak self] id in await self?.cover(forItemId: id) }"))
        #expect(car.contains("let loaded = await InOrderLoads.all(Array(addresses.prefix(4))) { [weak self] address in await self?.thumbnail(address) }"))
        #expect(car.contains("let images = await InOrderLoads.all(shows.map(\\.artworkURL)) { [weak self] address in await self?.artwork(address) }"))
    }
}
#endif
