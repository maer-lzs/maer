// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Whether the device is online is a value in the environment, set at one
    /// place. A view that asks the monitor itself stands in the stock.
    @Suite struct OnlineValueFenceTests {
        static let stock: [String: (count: Int, reason: String)] = [
            "RootView.swift": (1, "the one place that observes the monitor and hands the value down"),
            "PodcastHelpers.swift": (2, "helpers in an extension of View without a self that holds an environment"),
            "Lyrics.swift": (1, "a service that lives below Sources/Views, no view"),
            "PodcastAutoContinue.swift": (1, "a rule that lives below Sources/Views, no view"),
            "RadioArtwork.swift": (2, "asks in two side effects whether the network stood when a picture did not come; a value of the environment would be the one from the start of the task"),
        ]

        @Test("the views ask the monitor only where the stock says so")
        func viewsAskTheMonitorOnlyWhereTheStockSaysSo() throws {
            try Fence.stock(Tree.shared.files(in: ["Sources/Views"]), Self.stock.mapValues(\.count),
                            offenders: [.planted("guard NetworkMonitor.shared.isConnected else { return }")]) {
                $0.lineCount(ofAny: ["NetworkMonitor.shared"])
            }
        }

        /// A second place that sets it would show nothing: the default says
        /// online.
        @Test("the value is handed down at exactly one place")
        func exactlyOnePlaceHandsTheValueDown() throws {
            try Fence.stock(Tree.shared.sources(), ["RootView.swift": 1],
                            offenders: [.planted("content.environment(\\.isOnline, true)"), .planted("x", at: "Sources/Views/RootView.swift")]) {
                $0.dense.components(separatedBy: ".environment(\\.isOnline").count - 1
            }
        }
    }
}
