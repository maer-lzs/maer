// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
@testable import Maer

/// Each kind of the device's search keeps its prints for itself: what goes
/// out of one kind leaves the other as it is, and known.
struct SpotlightKindTests {
    @Test("the prints belong to their kind: the books going out ask no new pass of the shows, and the other way round")
    @available(iOS 27, *)
    @MainActor
    func thePrintsBelongToTheKind() async {
        let books = SpotlightRecorder()
        let shows = SpotlightRecorder()
        let alpha = BookEntity(id: "r1", itemId: "a", title: "Alpha", author: nil, narrator: nil, series: nil, genres: [])
        let eins = PodcastShowEntity(id: "s1", title: "Eins")
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: books.index(), shows: shows.index(naming: \.id))) {
            await SpotlightIndex.reconcile(books: { [alpha] }, signedIn: { true })
            await SpotlightIndex.reconcileShows(shows: { [eins] }, showsRead: { true })
            #expect(books.calls == ["remove", "add a"] && shows.calls == ["remove", "add s1"], "the precondition: both kinds are set")
            // The shows change: the books stay known and are not set again.
            await SpotlightIndex.reconcileShows(shows: { [] }, showsRead: { true })
            await SpotlightIndex.reconcile(books: { [alpha] }, signedIn: { true })
            #expect(books.calls == ["remove", "add a"], "a change of the shows sets the books again: \(books.calls)")
            // The books go: the shows stay known.
            await SpotlightIndex.forget()
            await SpotlightIndex.reconcileShows(shows: { [] }, showsRead: { true })
            #expect(shows.calls == ["remove", "add s1", "remove"], "the books going out set the shows again: \(shows.calls)")
        }
    }
}
#endif
