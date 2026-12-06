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
@Suite(.serialized)
struct RecentSearchCommitTests {
    @Test("a committed search is noted, trimmed, an empty one is not")
    func aCommitIsNoted() {
        let term = "commit-\(UUID().uuidString.prefix(6))"
        defer { RecentSearches.remove(term) }
        let model = GlobalSearchModel(providers: { [] }, catalog: { _, _ in [] })
        model.query = "  \(term) "
        model.commitQuery()
        #expect(RecentSearches.list().contains(term))
        let count = RecentSearches.list().count
        model.query = "   "
        model.commitQuery()
        #expect(RecentSearches.list().count == count)
    }

    @Test("the running search notes nothing; sending and choosing a hit commit", .needsTheSources)
    func onlySendingAndChoosingCommit() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/GlobalSearchModel.swift"))
        let run = model.components(separatedBy: "private func run(query: String, activeTab: MediaType) async {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(!run.contains("RecentSearches.record"), "a search that ran by itself is noted")
        let field = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/LibraryView.swift"))
        #expect(field.contains(".onSubmit { searchModel.commitQuery() }"))
        let screen = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/SearchScreen.swift"))
        let row = screen.components(separatedBy: "private func resultRow(_ result: SearchResult) -> some View {").dropFirst().first ?? ""
        #expect(row.prefix(200).contains("model.commitQuery()"))
    }
}
#endif
