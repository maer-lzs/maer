// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The start of the app and every scene change belong to
    /// `AppHousekeeping`, not to the view that hosts the tabs.
    @Suite struct AppHousekeepingFenceTests {
        static let housekeeping = "Sources/ViewModels/AppHousekeeping.swift"

        /// The services of the app, each with what the housekeeping does with it.
        static let services: [String: String] = [
            "SyncQueue": "the queue of positions, flushed at the start and when the network returns",
            "BookmarkQueue": "the queue of bookmarks, the same door",
            "CloudQuotaWatch": "stands before the services and hangs on none of them",
            "PodcastCloudSync": "started, and reconciled at both scene changes",
            "ListeningStatsStore": "started with the services",
            "MaerPlaylistCloudSync": "the playlists travel with the podcast progress",
            "UserChoiceCloudSync": "the travelling choices of the person",
            "PlaybackClaimSync": "the takeover channel",
        ]

        @Test("the host of the tabs names no service of the app, and the housekeeping names each")
        func theTabHostCallsNoService() throws {
            let files = try Tree.shared.sources()
            let host = files.filter { $0.code.contains("struct LibraryView:") || $0.code.contains("extension LibraryView ") }
            let offender = TreeFile(path: "Sources/Views/Planted.swift",
                                    text: "extension LibraryView {\n func start() { SyncQueue.shared.flush() }\n}")
            let emptied = TreeFile(path: Self.housekeeping, text: "enum AppHousekeeping {}")
            #expect(host.contains { $0.code.contains("struct LibraryView:") }, "the host of the tabs was not found")
            try Fence.wholeSet(host + [files.at(Self.housekeeping)], offenders: [offender, emptied]) { files in
                Self.services.keys.sorted().flatMap { name in
                    files.compactMap { file in
                        let named = file.code.contains(name)
                        if file.path == Self.housekeeping { return named ? nil : "\(name) is named nowhere: \(Self.services[name] ?? "")" }
                        return named ? "\(file.path) calls \(name) itself" : nil
                    }
                }
            }
        }

        /// The calls of `call` that do not stand in the closure of a calm gate.
        static func outsideTheCalm(_ call: String, in file: TreeFile) -> Int {
            var calm = file.squeezed
            while let gate = calm.range(of: "ScrollCalm.run {") {
                var depth = 1
                var index = gate.upperBound
                while index < calm.endIndex, depth > 0 {
                    if calm[index] == "{" { depth += 1 }
                    if calm[index] == "}" { depth -= 1 }
                    index = calm.index(after: index)
                }
                calm.removeSubrange(gate.lowerBound..<index)
            }
            return calm.components(separatedBy: call).count - 1
        }

        @Test("a view caps the covers only at the calm gate and never sweeps all of them; the maintenance sweeps them, without a gate")
        func theSweepOfAViewWaitsForTheCalm() throws {
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") || $0.path == Self.housekeeping }
            let offenders = [
                TreeFile(path: "Sources/Views/Planted.swift", text: "ScrollCalm.run { apply() }\nArtwork.sweepIfOverCap()"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "Artwork.sweep()"),
                TreeFile(path: Self.housekeeping, text: "ScrollCalm.run { Artwork.sweep() }"),
                TreeFile(path: Self.housekeeping, text: "static func maintenance() { }\nstatic func other() { Artwork.sweep() }"),
                // The cap on coming back is gone altogether.
                TreeFile(path: "Sources/Views/LibraryView.swift", text: "struct LibraryView: View {}"),
            ]
            Fence.wholeSet(files, offenders: offenders) { files in
                var found: [String] = []
                for file in files {
                    if file.path == Self.housekeeping {
                        if file.code.contains("ScrollCalm") { found.append("the housekeeping schedules work of the surface") }
                        if !file.squeezed.contains("static func maintenance() { Artwork.sweep()") { found.append("the maintenance leaves the covers as they are") }
                        continue
                    }
                    if file.code.contains("Artwork.sweepIfOverCap"), Self.outsideTheCalm("Artwork.sweepIfOverCap", in: file) > 0 {
                        found.append("\(file.path) caps the covers while the page may scroll")
                    }
                    if file.code.contains("Artwork.sweep()") { found.append("\(file.path) sweeps without a condition") }
                }
                if !files.contains(where: { $0.code.contains("Artwork.sweepIfOverCap") }) { found.append("no view caps the covers on coming back") }
                return found
            }
        }
    }
}
