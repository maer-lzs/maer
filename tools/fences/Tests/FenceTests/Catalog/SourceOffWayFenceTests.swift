// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The sentence that a source is off names the switch. Where a tap can
    /// lead there, the way stands beside it, everywhere the same part.
    @Suite struct SourceOffWayFenceTests {
        private static let shared = "Sources/Views/LoadFailedView.swift"
        private static let sentence = "SourceSwitchedOff().errorDescription"

        /// What brings the sentence onto a surface: itself, that of a shared
        /// station, the texts a failed open arrives in, and the line of a row in
        /// the settings.
        private static func says(_ file: TreeFile) -> Bool {
            file.code.contains(#/SourceSwitchedOff\(\)|\bstationSourceOff\b|\bloadError\b|\bnotices\.shown\b|\bentry\.label\b|See External Sources & Privacy/#.wordBoundaryKind(.simple))
        }

        /// The surfaces from which no tap leads to the settings, or none is
        /// owed, each with its reason.
        private static let withoutAWay: [String: String] = [
            "Sources/CarPlay/CarPlaySceneDelegate.swift": "the car shows no page of the settings",
            "Sources/Views/NoticeLogView.swift": "the log keeps what was said; the source may long be on again",
            "Sources/Views/MiniPlayerBar.swift": "the bar says held errors only, and a failed open is none",
        ]

        @Test("a surface that can say that a source is off leads to its switch, or stands in the table with its reason")
        func theWayStandsBesideTheSentence() throws {
            let files = try Tree.shared.files(in: ["Sources/Views", "Sources/CarPlay", "LiveActivityWidget"])
            let speakers = files.filter(Self.says)
            #expect(speakers.count > Self.withoutAWay.count, "the surfaces were not found")
            Fence.eachFile(files, offenders: [
                TreeFile.planted("EmptyStateView(title: title, description: Text(SharedLinkOpener.stationSourceOff))"),
                TreeFile.planted("Text(String(localized: \"Currently without a source. See External Sources & Privacy.\"))"),
                TreeFile.planted("case .error(let error): Text(coordinator.loadError ?? error)"),
            ]) { file in
                guard Self.says(file), Self.withoutAWay[file.path] == nil else { return [] }
                return file.code.contains("SourcesLink") ? [] : ["it says that a source is off and does not lead to its switch"]
            }
            let stale = Set(Self.withoutAWay.keys).subtracting(speakers.filter { !$0.code.contains("SourcesLink") }.map(\.path))
            #expect(stale.isEmpty, "the table names surfaces that need no reason: \(stale.sorted())")
        }

        @Test("the views say the sentence in the shared parts alone, each time with the way beside it")
        func theSharedPartsHoldBoth() throws {
            let shared = try Tree.shared.file(Self.shared)
            Fence.wholeSet(try Tree.shared.files(in: ["Sources/Views"]), offenders: [
                TreeFile.planted("Text(FreeCatalog.SourceSwitchedOff().errorDescription ?? \"\")"),
                shared.appending("\nText(FreeCatalog.SourceSwitchedOff().errorDescription ?? \"\")"),
            ]) { files in
                let said = passages(Self.sentence, in: files), ways = passages("SourcesLink()", in: files)[Self.shared] ?? 0
                return said.keys.filter { $0 != Self.shared }.map { "\($0) says the sentence by itself" }
                    + (said[Self.shared] == 2 && ways == 2 ? [] : ["the shared parts say it \(said[Self.shared] ?? 0) times and lead \(ways) times"])
            }
        }

        /// The settings lie over the page: without this it goes on saying
        /// that the source is off after the person has turned it on.
        @Test("a page of a title that asks whether its source is off asks again once it is on")
        func thePageAsksAgain() throws {
            let asking = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.code.contains("error is FreeCatalog.SourceSwitchedOff") }
            Fence.eachFile(asking, offenders: [TreeFile.planted("sourceIsOff = error is FreeCatalog.SourceSwitchedOff")]) { file in
                file.code.contains(".asksAgain(whenOn:") || file.code.contains("TitleProblem(itemId:") ? [] : ["it stays off for good"]
            }
            let shared = try Tree.shared.file(Self.shared)
            #expect(shared.squeezed.contains("Self.sourceOffLine .asksAgain(whenOn: ExternalSources.catalog(ofItemId: itemId), failure.retry)"))
        }
    }
}
