// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the player has once: one menu for the speed, one for the sleep
    /// timer, one list of speeds, one file that knows the log of notices.
    @Suite struct PlayerSingleSourceFenceTests {
        struct Single: Sendable, CustomTestStringConvertible {
            let what: String
            let form: String
            let home: String
            var testDescription: String { what }
        }

        static let singles: [Single] = [
            Single(what: "the speed menu", form: "Picker(\"Speed\", selection: Binding(", home: "PlaybackMenus.swift"),
            Single(what: "the sleep timer to the chapter's end", form: "viewModel.startSleepTimerUntilChapterEnd()", home: "PlaybackMenus.swift"),
            // The log stays on the device: no carrier knows its name.
            Single(what: "the log of the notices", form: "\"playback-notices\"", home: "PlaybackNotices.swift"),
        ]

        @Test("what the player has once stands in its one file", arguments: singles)
        func onceInItsFile(single: Single) throws {
            let files = try Tree.shared.shipped()
            let home = try #require(files.first { $0.name == single.home }, "\(single.home) is gone")
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: home.path, text: home.squeezed.replacingOccurrences(of: single.form, with: "")),
                TreeFile(path: "Sources/Views/Second.swift", text: "x = \(single.form)"),
            ]) { files in
                let holding = files.filter { $0.squeezed.contains(single.form) }.map(\.name).sorted()
                return holding == [single.home] ? [] : ["\(single.what) stands in \(holding)"]
            }
        }

        /// The three lists of speeds: the player's menu, the default in the
        /// settings, and the one of a show.
        static let speedLists = [("Sources/Views/PlaybackMenus.swift", "static let rates"),
                                 ("Sources/Views/SettingsView.swift", "private static let speedSteps"),
                                 ("Sources/Views/Podcasts/PodcastShowSettingsSheet.swift", "private let rates")]

        @Test("the three lists of speeds offer the same steps")
        func theSpeedsAreOneList() throws {
            let files = try Tree.shared.files(Self.speedLists.map(\.0))
            let offenders = files.map { $0.replacing("1.75, 2.0]", with: "1.75, 2.5]") }
            try Fence.wholeSet(files, offenders: offenders) { files in
                var lists: [String: [Double]] = [:]
                for (path, name) in Self.speedLists {
                    let line = files.first { $0.path == path }?.lines.first { $0.contains(name) && $0.contains("[") }
                    let inside = line?.split(separator: "[").last?.split(separator: "]").first ?? ""
                    lists[path] = inside.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                }
                if lists.values.contains(where: \.isEmpty) { return ["a list was not read: \(lists)"] }
                return Set(lists.values).count == 1 ? [] : ["the lists differ: \(lists.sorted { $0.key < $1.key })"]
            }
        }
    }
}
