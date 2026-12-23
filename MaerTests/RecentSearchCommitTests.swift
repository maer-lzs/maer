// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every search that ran after the debounce went into the recent searches,
/// so a pause while typing left „Hörb“ and „Hörbu“ there. Only a search
/// the person sends or whose hit they choose is a recent one.
@MainActor
struct RecentSearchCommitTests {
    private final class Noted { var terms: [String] = [] }

    private func model(_ noted: Noted) -> GlobalSearchModel {
        let model = GlobalSearchModel(providers: { [] }, catalog: { query, _ in
            [SearchResult(id: "https://example.org/feed", kind: .catalogShow, title: query)]
        }, note: { noted.terms.append($0) })
        model.debounceOverride = .zero
        return model
    }

    @Test("a committed search is noted, trimmed, an empty one is not")
    func aCommitIsNoted() {
        let noted = Noted()
        let model = model(noted)
        model.query = "  Hörbuch "
        model.commitQuery()
        #expect(noted.terms == ["Hörbuch"])
        model.query = "   "
        model.commitQuery()
        #expect(noted.terms == ["Hörbuch"], "an empty search is a recent one")
    }

    @Test("a search that runs by itself while the person types notes nothing; sending it does")
    func onlySendingAndChoosingCommit() async {
        let noted = Noted()
        let model = model(noted)
        for typed in ["Hörb", "Hörbu"] {
            model.query = typed
            model.queryChanged(activeTab: .home)
            // may be nil: a search that never ran, and the check of its hits follows
            await model.runTask?.value
            #expect(model.sections.first?.results.map(\.title) == [typed], "the precondition: the search ran")
        }
        #expect(noted.terms.isEmpty, "a pause while typing left \(noted.terms)")
        model.commitQuery()
        #expect(noted.terms == ["Hörbu"])
    }
}
#endif
