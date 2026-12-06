// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library's further sources were asked one after the other, and the
/// shown library waited for all of them: an unreachable one held the rest
/// up to its time limit. They are asked at once now, in their order.
struct SecondarySourcesParallelTests {
    @MainActor
    private func source(_ key: String, delay: Double) -> SecondaryShelf.Source {
        let item = ABSServerSwitchTests.Server.book("\(key)-1")
        return SecondaryShelf.Source(key: key, items: {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            return [item]
        }, progress: { [:] })
    }

    @Test("two slow sources take as long as one, and keep their order")
    @MainActor
    func slowSourcesAtOnce() async {
        let started = Date()
        let entries = await SecondaryShelf.entries(of: [source("a", delay: 0.4), source("b", delay: 0.4)],
                                                   previous: [], owners: [:])
        let took = Date().timeIntervalSince(started)
        #expect(entries.map(\.id) == ["a-1", "b-1"])
        #expect(took < 0.7, "the sources were asked one after the other: \(took) s")
    }
}
#endif
