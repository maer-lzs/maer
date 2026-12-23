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
    /// The first source answers only after the second was asked and has
    /// answered: asked one after the other, the round never ends.
    @Test("a slow source holds no other up, and the entries keep the order of the sources", .timeLimit(.minutes(1)))
    @MainActor
    func slowSourcesAtOnce() async {
        let second = AsyncStream.makeStream(of: Void.self)
        let books = (ABSServerSwitchTests.Server.book("a-1"), ABSServerSwitchTests.Server.book("b-1"))
        let slow = SecondaryShelf.Source(key: "a", items: {
            for await _ in second.stream { break }
            return [books.0]
        }, progress: { [:] })
        let quick = SecondaryShelf.Source(key: "b", items: { [books.1] }, progress: {
            second.continuation.finish()
            return [:]
        })
        let entries = await SecondaryShelf.entries(of: [slow, quick], previous: [], owners: [:])
        #expect(entries.map(\.id) == ["a-1", "b-1"])
    }
}
#endif
