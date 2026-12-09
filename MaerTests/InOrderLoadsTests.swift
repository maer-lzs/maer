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

    @Test("with a cap of eight, twenty loads run at most eight at once, all load, in the order of the keys")
    func atMostEightAtOnce() async {
        let flight = InFlight()
        let keys = Array(0..<20)
        let answers = await InOrderLoads.all(keys, atMost: 8) { key -> Int in
            await flight.enter()
            try? await Task.sleep(nanoseconds: 50_000_000)
            await flight.leave()
            return key
        }
        let most = await flight.most
        #expect(answers == keys, "not every key loaded in its order: \(answers)")
        #expect(most <= 8, "\(most) loads ran at once")
        #expect(most > 1, "the loads ran one after another")
    }

    @Test("with a cap the twenty loads take a few waits, not twenty")
    func theCapIsNoQueue() async {
        let started = Date()
        _ = await InOrderLoads.all(Array(0..<20), atMost: 8) { key -> Int in
            try? await Task.sleep(nanoseconds: 50_000_000)
            return key
        }
        #expect(Date().timeIntervalSince(started) < 0.6, "the loads waited one after another")
    }

    @Test("a load that gives nothing leaves the others in their places")
    func aMissingLoadKeepsTheOrder() async {
        let answers = await InOrderLoads.all(Array(0..<10), atMost: 8) { key -> Int? in key == 4 ? nil : key }
        #expect(answers.count == 10, "a load fell out of the row")
        #expect(answers.compactMap { $0 } == [0, 1, 2, 3, 5, 6, 7, 8, 9])
    }

    @Test("Fence: no page of CarPlay waits for a picture inside a loop over its rows; the seven pages pass a cap", .needsTheSources)
    func noPictureAwaitedInALoop() throws {
        let car = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/CarPlay/CarPlaySceneDelegate.swift"),
                             encoding: .utf8)
        let lines = car.split(separator: "\n").map(String.init)
        let pictures = ["cover(forItemId:", "stationImage(", "listTile(", "mosaic(", "playableItem("]
        var offenders: [String] = []
        for (index, line) in lines.enumerated() where line.trimmingCharacters(in: .whitespaces).hasPrefix("for ") {
            // The body of the loop: up to the line that closes it.
            var depth = 0
            for body in lines[index...] {
                depth += body.filter { $0 == "{" }.count - body.filter { $0 == "}" }.count
                if body.contains("await"), pictures.contains(where: { body.contains($0) }) { offenders.append(body) }
                if depth <= 0, body != lines[index] { break }
            }
        }
        #expect(offenders.isEmpty, "a picture is awaited in a loop: \(offenders)")
        #expect(car.components(separatedBy: "atMost: 8").count - 1 >= 7, "a page loads its pictures without a cap")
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
