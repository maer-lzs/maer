// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// How often a passage stands in the code of each file, files without it
/// left out.
func passages(_ passage: String, in files: [TreeFile]) -> [String: Int] {
    var counts: [String: Int] = [:]
    for file in files {
        let count = file.squeezed.components(separatedBy: passage).count - 1
        if count > 0 { counts[file.path] = count }
    }
    return counts
}

extension SourceFences {
    /// The full player has one door in and one door out to a source page,
    /// and it divides at the fold the library measured.
    @Suite struct PlayerDoorFenceTests {
        private static let library = "Sources/Views/LibraryView.swift"

        @Test("only the library registers the receiver of a source tap; every tap goes through `open(_:)`, which logs")
        func theRegistration() throws {
            let own = "Sources/Views/PlayerSourceNavigation.swift"
            let files = try Tree.shared.sources().filter { $0.path != own }
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "PlayerSourceRouter.shared.handler?(.podcastLatest)"),
                TreeFile(path: Self.library, text: ""),
            ]) { files in
                StockDrift.findings(counts: passages("PlayerSourceRouter.shared.handler", in: files), stock: [Self.library: 1])
            }
        }

        @Test("the full player opens in one function, and nothing binds or toggles it")
        func theOpening() throws {
            let library = try Tree.shared.file(Self.library)
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "isShowingFullPlayer = true"),
                library.appending("\nisShowingFullPlayer.toggle()"),
                library.appending("\n.sheet(isPresented: $isShowingFullPlayer)"),
                library.replacing("isShowingFullPlayer = true", with: ""),
            ]) { files in
                StockDrift.findings(counts: passages("isShowingFullPlayer = true", in: files), stock: [Self.library: 1])
                    + ["$isShowingFullPlayer", "isShowingFullPlayer.toggle"].flatMap { form in
                        passages(form, in: files).keys.map { "\($0): \(form)" }
                    }
            }
        }

        @Test("one fold line is made, by the library, and handed to its pages, the player, the playback bar and the settings")
        func theFold() throws {
            let library = try Tree.shared.file(Self.library)
            let handed = ".environment(\\.foldLine, foldLine)"
            Fence.wholeSet(try Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: "let fold = FoldLine(fold: nil)"),
                TreeFile(path: Self.library, text: library.text.replacingOccurrences(of: handed, with: "")),
            ]) { files in
                StockDrift.findings(counts: passages("FoldLine(fold:", in: files), stock: [Self.library: 1])
                    + StockDrift.findings(counts: passages(handed, in: files), stock: [Self.library: 4])
            }
        }
    }

    /// Drive mode's gate is closed: nothing offers a way in that does not
    /// ask it.
    @Suite struct DriveModeGateFenceTests {
        /// Who asks the gate: the controller's one entry, the player's
        /// tools, the shortcut's own answer and the settings section.
        /// STOCK WITHOUT SINGLE REASONS: each is one of the four ways in.
        static let asking = [
            "Sources/AppShortcuts.swift": 1,
            "Sources/Models/PlayerToolRule.swift": 1,
            "Sources/Views/DriveMode.swift": 1,
            "Sources/Views/SettingsView.swift": 1,
        ]

        @Test("every way into drive mode asks the gate, and no phrase of Siri starts it")
        func theGate() throws {
            let settings = try Tree.shared.file("Sources/Views/SettingsView.swift")
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "AppShortcut(intent: DriveModeIntent(), phrases: [])"),
                settings.replacing("if DriveModeGate.isOpen { driveModeSection }", with: "driveModeSection"),
            ]) { files in
                StockDrift.findings(counts: passages("DriveModeGate.isOpen", in: files), stock: Self.asking)
                    + passages("DriveModeIntent()", in: files).keys.map { "\($0): a phrase starts drive mode" }
            }
        }
    }
}
