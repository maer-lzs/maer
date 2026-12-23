// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// "Run this once the scrolling rests" is one question with one door.
    @Suite struct ScrollCalmFenceTests {
        @Test("the bar's queue is called by the door alone")
        func onlyTheDoorAsksTheQueue() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "BottomBarState.shared.runWhenCalm { x() }"),
            ]) { files in
                StockDrift.findings(counts: passages("runWhenCalm", in: files),
                                    stock: ["Sources/Views/ScrollCalm.swift": 1, "Sources/Views/BottomBarState.swift": 1])
            }
        }

        /// Types that are no views and still schedule UI work, with their
        /// calls. A store hands its value out and the view decides when to
        /// take it; the stock is the rest that does not yet.
        /// STOCK WITHOUT SINGLE REASONS: each sets its loaded rows itself.
        static let scheduling = ["MusicViewModel": 6, "FreeCatalogStore": 3, "LateMusicValues": 1, "OERRLiveStore": 1, "LibraryViewModel": 1]

        /// The calls per type that is no view: the type is the nearest
        /// declaration at the left edge above the line.
        static func schedulingNonViews(in file: TreeFile) -> [String: Int] {
            var out: [String: Int] = [:]
            var type = ""
            var isView = false
            for line in file.codeLines {
                if let first = line.first, first != " ", first != "\t", let name = declared(in: String(line)) {
                    type = name
                    isView = line.contains(": View") || line.contains(": ViewModifier")
                }
                if line.contains("ScrollCalm.run"), !isView, !type.isEmpty { out[type, default: 0] += 1 }
            }
            return out
        }

        static func declared(in line: String) -> String? {
            for keyword in ["class ", "struct ", "enum ", "actor "] {
                guard let found = line.range(of: keyword) else { continue }
                let name = line[found.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                if !name.isEmpty { return String(name) }
            }
            return nil
        }

        @Test("types that are no views and schedule UI work only get fewer")
        func storesThatScheduleOnlyShrink() throws {
            let mixed = """
                struct X: View {
                    func f() { ScrollCalm.run { a() } }
                }
                final class XStore {
                    func g() { ScrollCalm.run { b() } }
                }
                """
            #expect(Self.schedulingNonViews(in: TreeFile(path: "X.swift", text: mixed)) == ["XStore": 1])
            Fence.wholeSet(try Tree.shared.sources(), offenders: [TreeFile(path: "Sources/Views/X.swift", text: mixed)]) { files in
                let counts = files.reduce(into: [String: Int]()) { $0.merge(Self.schedulingNonViews(in: $1), uniquingKeysWith: +) }
                return StockDrift.findings(counts: counts, stock: Self.scheduling)
            }
        }
    }
}
