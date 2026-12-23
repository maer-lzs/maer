// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every download a page starts by hand asks the one question about the
    /// missing Wi-Fi (`CellularDownload`), and the question is read, worded and
    /// shown in one place each.
    @Suite struct CellularDownloadFenceTests {
        private static let shared = "Sources/Views/CellularDownload.swift"

        private static func views() throws -> [TreeFile] { try Tree.shared.files(in: ["Sources/Views"]) }

        @Test("every download a page starts by hand asks through the shared question")
        func everyStartAsks() throws {
            let starts = ["startDownload(", "downloadByHand(", "startServerImport("]
            try Fence.eachFile(Self.views().filter { $0.path != Self.shared },
                               offenders: starts.map { TreeFile.planted("Button(\"x\") { x.\($0)id) }") }) { file in
                let started = starts.reduce(0) { $0 + file.count(of: $1) } - file.count(of: "func startServerImport(")
                let asked = file.count(of: "CellularDownload.start(")
                return started > asked ? ["\(started) starts, \(asked) questions"] : []
            }
        }

        /// Where each part of the question stands: the setting is read by the
        /// rule and shown by the settings, the words stand beside the rule, and
        /// the window holds the one host that shows a held question.
        static let places: [(spellings: [String], files: [String])] = [
            (["warnCellularDownloadValue"], ["Sources/Views/CellularDownload.swift", "Sources/Views/SettingsView.swift"]),
            (["\"No Wi-Fi Detected\"", "\"Not on Wi-Fi\""], ["Sources/Views/CellularDownload.swift"]),
            ([".cellularDownloadHost()"], ["Sources/MaerApp.swift"]),
        ]

        @Test("the setting is read, the question worded and its host placed in one place each")
        func oneQuestion() throws {
            let files = try Self.views() + [Tree.shared.file("Sources/MaerApp.swift")]
            Fence.wholeSet(files, offenders: Self.places.flatMap(\.spellings).map { TreeFile.planted("x = \($0)") }
                           + [TreeFile.planted("no host", at: "Sources/MaerApp.swift")]) { files in
                Self.places.compactMap { place in
                    let found = files.filter { $0.lineCount(ofAny: place.spellings) > 0 }.map(\.path).sorted()
                    return found == place.files ? nil : "\(place.spellings) stand in \(found)"
                }
            }
        }
    }
}
