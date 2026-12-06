// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The metric log is an actor, but an actor lets a second call in while the
/// first waits: two adds at once both loaded the old file, and the second
/// save dropped the records of the first. Adds now run one after another.
struct MetricLogOrderTests {
    private func log() throws -> (MetricLog, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metric-order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (MetricLog(ablage: Ablage(directory: directory)), directory)
    }

    private func count(_ log: MetricLog) async -> Int {
        guard case .records(let records) = await log.records() else { return -1 }
        return records.count
    }

    @Test("two adds started at once both stand in the file")
    func twoAddsBothStand() async throws {
        let (log, directory) = try log()
        defer { try? FileManager.default.removeItem(at: directory) }
        async let first: Void = log.add([MetricGateTests.record(daysAgo: 1)], now: MetricGateTests.now)
        async let second: Void = log.add([MetricGateTests.record(daysAgo: 2)], now: MetricGateTests.now)
        _ = await (first, second)
        #expect(await count(log) == 2, "an add overwrote the other")
    }

    @Test("ten adds started at once give ten records")
    func tenAddsGiveTen() async throws {
        let (log, directory) = try log()
        defer { try? FileManager.default.removeItem(at: directory) }
        await withTaskGroup(of: Void.self) { group in
            for day in 0..<10 {
                group.addTask { await log.add([MetricGateTests.record(daysAgo: Double(day) + 0.5)], now: MetricGateTests.now) }
            }
        }
        #expect(await count(log) == 10)
    }

    @Test("a single add stands as before")
    func oneAddAsBefore() async throws {
        let (log, directory) = try log()
        defer { try? FileManager.default.removeItem(at: directory) }
        await log.add([MetricGateTests.record(daysAgo: 1)], now: MetricGateTests.now)
        #expect(await count(log) == 1)
    }
}
#endif
