// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The rating prompt has one place that marks it due and one that asks
    /// the system.
    @Suite struct ReviewPromptFenceTests {
        @Test("only the player's natural end of an item marks the prompt as due, once")
        func theMark() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "ReviewPromptBook.noteNaturalEnd(itemId: id, markedForm: nil, endedAsEntry: false)"),
            ]) { files in
                StockDrift.findings(counts: passages("ReviewPromptBook.noteNaturalEnd(", in: files),
                                    stock: ["Sources/ViewModels/PlayerViewModel.swift": 1])
            }
        }

        @Test("the system sheet is asked in one file, which asks the rule, and never in CarPlay")
        func theQuestion() throws {
            let moment = "Sources/Views/ReviewPromptMoment.swift"
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "@Environment(\\.requestReview) private var ask"),
                TreeFile(path: "Sources/CarPlay/X.swift", text: "view.reviewPromptMoment(place: .start)"),
                TreeFile(path: moment, text: "requestReview()"),
            ]) { files in
                var found = passages("requestReview", in: files).keys.filter { $0 != moment }.map { "\($0): asks the system itself" }
                found += passages("reviewPromptMoment", in: files).keys.filter { $0.hasPrefix("Sources/CarPlay/") }.map { "\($0): asks in the car" }
                if passages("ReviewPromptBook.asksNow(", in: files) != [moment: 1] { found.append("\(moment): does not ask the rule") }
                if !files.contains(where: { $0.path.hasPrefix("Sources/CarPlay/") }) { found.append("no source of CarPlay was read") }
                return found
            }
        }
    }
}
