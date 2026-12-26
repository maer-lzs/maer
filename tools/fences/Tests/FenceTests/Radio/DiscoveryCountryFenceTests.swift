// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The radio tab shows and reads its popular stations only through the
    /// question which country they were fetched for.
    @Suite struct DiscoveryCountryFenceTests {
        private static let tab = "Sources/Views/Radio/RadioView.swift"
        private static let rules = "Sources/Models/RadioModels.swift"

        static let decisions: [OneDecision] = [
            OneDecision("popularRows.under(", in: rules, askedIn: [tab: ["popularRows.under(nationalEffectiveCode)"]],
                        beside: [(#"\bpopularRows\.stations"#, "browseCardScroller(stations: popularRows.stations)")]),
            OneDecision(".rows(for:", in: rules, askedIn: [tab: [".rows(for: ask)"]],
                        beside: [(#"RadioStore\.cachedDiscovery\(\)(?!\?\.rows\(for:)"#, "let cached = RadioStore.cachedDiscovery()?.popular")]),
            OneDecision("RadioCatalog.owesPopular(", in: rules, askedIn: [tab: [
                "RadioCatalog.owesPopular(isConnected: catalogAnswers, rows: popularRows, country: nationalEffectiveCode, lastRunFailed: popularFailed)",
            ]]),
            OneDecision("RadioCatalog.passIsDue(", in: rules, askedIn: [tab: [
                "RadioCatalog.passIsDue(loaded: discoveryLoaded, rows: popularRows, country: ask.country)",
            ]], beside: [(#"if !force, discoveryLoaded \{"#, "if !force, discoveryLoaded { return }")]),
        ]

        @Test("the popular stations pass the question for their country, on the page and from the cache", arguments: decisions.indices)
        func theDecisions(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }

        @Test("what a run brought carries the country it asked for, into the page and into the cache")
        func theAnswerCarriesItsQuestion() throws {
            let tab = try Tree.shared.file(Self.tab)
            let says = ["popularRows = RadioCountryRows(stations: topResult, country: ask.country)",
                        "RadioStore.saveDiscovery(popular: topResult, regional: regionResult, asked: ask,"]
            Fence.eachFile([tab], offenders: [
                tab.replacing("stations: topResult, country: ask.country", with: "stations: topResult, country: nationalEffectiveCode"),
                tab.replacing("regional: regionResult, asked: ask,", with: "regional: regionResult, asked: discoveryAsk,"),
            ]) { file in
                says.filter { !file.squeezed.contains($0) }.map { "does not say \($0)" }
            }
        }
    }
}
