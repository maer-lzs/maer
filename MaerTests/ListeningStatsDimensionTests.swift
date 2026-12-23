// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The item dimension of the listening statistics. The point of the whole
/// design is that there is only ONE count: the day pot is the truth for
/// "listened time", the item pot is the same seconds seen from a different
/// side. Two pots that can drift apart would be the class this project keeps
/// closing. So the invariant gets a test, not a comment.
struct ListeningStatsDimensionTests {

    /// The pure part of the invariant, independent of the store: whatever a
    /// sequence of ticks did, the item sums can never exceed the day sums.
    private func check(_ data: ListeningStatsData) -> Bool {
        data.secondsPerItem.values.reduce(0, +) <= data.secondsPerDay.values.reduce(0, +)
    }

    @MainActor
    @Test("a tick counts in both pots, one without an id in the day pot only, so the sum per item never exceeds the day sum")
    func itemSumNeverExceedsDaySum() {
        let stats = OwnStats.make()
        let ticks: [(seconds: Int, id: String?)] = [(1, "radio:rb:a"), (1, "radio:rb:a"), (30, "rss:x:1"), (5, nil), (7, "")]
        for tick in ticks { stats.addSeconds(tick.seconds, itemId: tick.id) }
        // By sum: a run over midnight has two days.
        #expect(stats.data.secondsPerDay.values.reduce(0, +) == 44, "the listened time is not the sum of the ticks")
        #expect(stats.data.secondsPerItem == ["radio:rb:a": 2, "rss:x:1": 30], "a tick counted twice or under no title")
        #expect(check(stats.data))
    }

    @Test("Stock without an item pot still reads, no migration jump")
    func legacyDataStillDecodes() throws {
        // Exactly the form that is on disk today.
        let legacy = #"{"secondsPerDay":{"2026-08-18":3600,"2026-08-19":120}}"#
        let decoded = try JSONDecoder().decode(ListeningStatsData.self,
                                               from: Data(legacy.utf8))
        #expect(decoded.secondsPerDay["2026-08-18"] == 3600)
        #expect(decoded.secondsPerItem.isEmpty, "die neue Dimension startet leer, nicht fehlend")
        #expect(check(decoded))
    }

    /// The FUNCTION the stats page calls, not a rebuild of its sort: the
    /// cap, the predicate and the stable tie all live in `topItems`, and a
    /// copy of the sort in the test held while the function drifted.
    @Test("Ranking by TIME, ties stable, cap and predicate on the function")
    @MainActor func rankingIsByTime() throws {
        // A database of its own: the default is the app's shared one, where
        // other suites leave items (measured: "loadfail-…" from FailedLoadTests).
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stats = ListeningStatsStore(carrier: KeyValueStatsCarrier(store: InMemoryCloudStore()),
                                        database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path),
                                        history: ListeningStatsSyncTests.RecordingHistory())
        for (id, seconds) in [("radio:rb:a", 3600), ("radio:rb:b", 7200), ("rss:x:1", 1800), ("radio:rb:c", 3600)] {
            stats.addSeconds(seconds, itemId: id)
        }
        let radio = stats.topItems(limit: 10, matching: { $0.hasPrefix("radio:") })
        #expect(radio.map(\.id) == ["radio:rb:b", "radio:rb:a", "radio:rb:c"],
                "zwei Stunden schlagen eine, und der Gleichstand bleibt stabil sortiert")
        #expect(radio.map(\.seconds) == [7200, 3600, 3600])
        #expect(stats.topItems(limit: 2, matching: { $0.hasPrefix("radio:") }).map(\.id) == ["radio:rb:b", "radio:rb:a"],
                "die Kappung nimmt die obersten")
        #expect(stats.topItems(limit: 10).map(\.id) == ["radio:rb:b", "radio:rb:a", "radio:rb:c", "rss:x:1"],
                "ohne Praedikat zaehlt alles")
        #expect(check(stats.data))
    }
}
#endif
