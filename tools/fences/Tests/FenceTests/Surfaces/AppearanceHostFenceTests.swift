// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The chosen appearance holds in every leaf. A sheet and a full-screen
    /// cover are presentation hosts of their own, so each carries the one
    /// building block; a leaf that keeps its own scheme stands in the
    /// exceptions, by name and with its reason.
    @Suite struct AppearanceHostFenceTests {
        /// Driving mode is always dark: it is read at a glance in a car.
        /// STOCK WITHOUT SINGLE REASONS: the sentence above is the reason of its one entry.
        static let exceptions: [String: Int] = ["Sources/Views/LibraryView.swift": 1]

        /// What each file holds, without the files that hold nothing.
        static func counts(_ files: [TreeFile], _ count: (TreeFile) -> Int) -> [String: Int] {
            files.reduce(into: [:]) { found, file in
                let number = count(file)
                if number > 0 { found[file.path] = number }
            }
        }

        static func count(_ needle: String, in code: String) -> Int { code.components(separatedBy: needle).count - 1 }

        /// Per file the presentations that do not carry the choice.
        static func uncarried(_ file: TreeFile) -> Int {
            let presented = count(".sheet(", in: file.code) + count(".fullScreenCover(", in: file.code)
            return max(0, presented - count("followsAppearanceChoice()", in: file.code))
        }

        @Test("every sheet and every cover carries the choice, except the named ones")
        func everyPresentedLeafCarriesTheChoice() throws {
            let offenders = [
                TreeFile(path: "Sources/Views/X.swift", text: ".sheet(isPresented: $x) { Panel() }"),
                TreeFile(path: "Sources/Views/X.swift", text: """
                // .sheet(isPresented: $x) { Panel().followsAppearanceChoice() }
                .fullScreenCover(isPresented: $y) { Panel() }
                """),
                // An exception whose cover is gone.
                TreeFile(path: "Sources/Views/LibraryView.swift", text: ""),
            ]
            try Fence.wholeSet(Tree.shared.sources(), offenders: offenders) { files in
                StockDrift.findings(counts: Self.counts(files, Self.uncarried), stock: Self.exceptions).map { "presentations without the choice: \($0)" }
            }
            #expect(Self.uncarried(TreeFile(path: "", text: ".sheet(isPresented: $x) { Panel().followsAppearanceChoice() }")) == 0)
        }

        /// Who sets a scheme or a style: the building block the windows',
        /// driving mode its own.
        /// STOCK WITHOUT SINGLE REASONS: the sentence above names the reason of each entry.
        static let schemes: [String: Int] = ["Sources/Views/DriveModeView.swift": 1]
        /// STOCK WITHOUT SINGLE REASONS: the same sentence, for the style.
        static let styles: [String: Int] = ["Sources/Views/AppearanceHost.swift": 1]

        @Test("no surface sets a colour scheme beside the building block")
        func theChoiceIsSetInOnePlace() throws {
            let offenders = [
                TreeFile(path: "Sources/Views/X.swift", text: "Panel().preferredColorScheme(.dark)"),
                TreeFile(path: "Sources/Views/X.swift", text: "window.overrideUserInterfaceStyle = .dark"),
                // Neither sets one any more.
                TreeFile(path: "Sources/Views/DriveModeView.swift", text: ""), TreeFile(path: "Sources/Views/AppearanceHost.swift", text: ""),
            ]
            try Fence.wholeSet(Tree.shared.sources(), offenders: offenders) { files in
                let schemes = Self.counts(files) { Self.count("preferredColorScheme(", in: $0.code) }
                let styles = Self.counts(files) { Self.count("overrideUserInterfaceStyle = ", in: $0.code) }
                return StockDrift.findings(counts: schemes, stock: Self.schemes).map { "sets a scheme: \($0)" }
                    + StockDrift.findings(counts: styles, stock: Self.styles).map { "sets a style: \($0)" }
            }
        }
    }
}
