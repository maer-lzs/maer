// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The measuring points stand where they were planned, go through the one file
    /// and carry no identifier. What a signpost writes is seen only by the
    /// system's own tools, so its way to the logs of MetricKit is held here.
    @Suite struct PerfSignpostFenceTests {
        private static let home = "Sources/PerfSignpost.swift"

        /// File name to the calls of `PerfSignpost` it must carry.
        static let sites: [String: [String]] = [
            "PlayerViewModel.swift": ["tick(playing:"],
            "PlayerViewModel+NowPlaying.swift": ["nowPlaying(newArtwork:"],
            "ListeningStats.swift": ["statsMerge()"],
            "PlayerViewModel+Sync.swift": ["syncLoop(playing:", "syncRound(.serverProgress, .server)"],
            "PlaybackClaimSync.swift": ["syncRound(.claim, signpostCarrier)",
                                        "syncRound(.claimPoll, signpostCarrier)"],
            "StandCarrier.swift": ["syncRound(.stand, .keyValue)"],
            "CloudKitStandCarrier.swift": ["syncRound(.stand, .cloudKit)"],
            "MaerSyncCarriers.swift": ["syncRound(.service, .maerSync)", "syncRound(.stand, .maerSync)",
                                       "syncRound(.stats, .maerSync)", "syncRound(.playlists, .maerSync)"],
            "StatsCarrier.swift": ["syncRound(.stats, .keyValue)"],
            "CloudKitStatsCarrier.swift": ["syncRound(.stats, .cloudKit)"],
            "PlaylistCarrier.swift": ["syncRound(.playlists, .keyValue)"],
            "CloudKitPlaylistCarrier.swift": ["syncRound(.playlists, .cloudKit)"],
            "CloudKitChoiceCarrier.swift": ["syncRound(.choices, .cloudKit)"],
            "UserChoiceCloudSync.swift": ["syncRound(.userChoices, .local)", "walkRetiredChoices()",
                                          "walkChoices()"],
            "StandMirror.swift": ["walkPositions()"],
            "FeedAuthSync.swift": ["syncRound(.feedAuth, .maerSync)"],
            "GPodderSync.swift": ["syncRound(.gpodder, .server)"],
            "PodcastCloudSync.swift": ["standMerge(entries: local.count)"],
            "PodcastSubscriptions.swift": ["feedParse()"],
            "ImageCache.swift": ["thumbnailHit()", "coverDecode()", "coverOriginalCached("],
            "LibraryViewModel.swift": ["downloadedRecompute()"],
            "MaerSyncStandingReader.swift": ["standingRead()"],
            "MaerSyncClient.swift": ["accessRead()"],
            "BottomBarState.swift": ["barCollapsedFlip("],
            "LibraryView.swift": ["tabSwitch()"],
            "CatalogStockStore.swift": ["startStep(.catalogStockLoad)"],
            "FreeCatalogProvider.swift": ["startStep(.settleBars)", "startStep(.freeCatalogOpen)"],
            "Artwork.swift": ["startStep(.artworkSweep)"],
        ]

        /// The functions that open an interval; each call needs its `end()`.
        static let openers = ["tick(", "statsMerge(", "syncRound(", "standMerge(", "feedParse(",
                              "coverDecode(", "downloadedRecompute(", "accessRead(", "tabSwitch(", "startStep("]

        private static let direct = ["OSSignposter(", "os_signpost(", "mxSignpost(", "makeLogHandle(", ".beginInterval(",
                                     ".endInterval(", ".emitEvent("]

        static func faults(in file: TreeFile) -> [String] {
            var found: [String] = []
            if file.lineCount(ofAny: direct) > 0 { found.append("uses a signposter past PerfSignpost") }
            let opened = file.lineCount(ofAny: openers.map { "PerfSignpost." + $0 })
            let closed = file.lineCount(ofAny: ["signpost.end("])
            if opened != closed { found.append("\(opened) intervals opened, \(closed) closed") }
            return found + (sites[file.name] ?? []).filter { file.count(of: "PerfSignpost." + $0) == 0 }.map { "without \($0)" }
        }

        @Test("no signposter outside PerfSignpost, every measuring point is there, every interval closes")
        func theMeasuringPointsStandAndGoThroughOneFile() throws {
            let files = try Tree.shared.sources().filter { $0.path != Self.home }
            #expect(Self.sites.keys.allSatisfy { name in files.contains { $0.name == name } }, "a file with a measuring point is gone")
            Fence.eachFile(files, offenders: Self.direct.map { TreeFile.planted("x\($0)a)") } + [
                TreeFile.planted("let signpost = PerfSignpost.tick(playing: true)"),
                TreeFile.planted("signpost.end()"),
                TreeFile.planted("PerfSignpost.standingRead(x)", at: "Sources/Models/MaerSyncStandingReader.swift"),
            ], rule: Self.faults)
        }

        // MARK: - The one file

        private static let function = Pattern(#"static func \w+\(([^)]*)\)"#)
        private static let written = Pattern(#"(?:beginInterval|emitEvent)\("([^"]+)"|snapshotInterval\(\.?\w+, "([^"]+)"\)"#)
        private static let snapshots = Pattern(#"snapshotInterval\(\.?\w+, "([^"]+)"\)"#)
        private static let nameList = Pattern(#"static let names = \[([^\]]*)\]"#)
        private static let snapshotList = Pattern(#"static let snapshotNames = \[([^\]]*)\]"#)
        private static let text = Pattern(#""([^"]+)""#)

        private static func list(_ pattern: Pattern, in code: String) -> [String] {
            text.matches(in: pattern.matches(in: code).first?[1] ?? "").map { $0[1] }
        }

        /// The types a measuring point may take: a truth value, a number, or
        /// one of the enums of fixed names.
        static let allowed: Set<String> = ["Bool", "Int", "Family", "Carrier", "StartStep"]

        static func faultsOfTheFile(_ file: TreeFile) -> [String] {
            let code = file.code
            var found: [String] = []
            let types = function.matches(in: code).flatMap { $0[1].split(separator: ",") }
                .compactMap { $0.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) }
            if types.isEmpty { found.append("no parameter was read") }
            found += Set(types).subtracting(allowed).map { "a measuring point takes a \($0)" }

            let names = list(nameList, in: code)
            let writes = Set(written.matches(in: code).map { $0[1].isEmpty ? $0[2] : $0[1] })
            found += writes.symmetricDifference(names).map { "\($0) is not both written and listed" }
            if names.isEmpty || Set(names).count != names.count { found.append("the list of names is empty or names one twice") }

            // The snapshot is dear: only at the named rare intervals.
            let rare = list(snapshotList, in: code)
            if snapshots.matches(in: code).map({ $0[1] }).sorted() != rare.sorted() { found.append("the snapshot stands beside its list") }
            found += ["tick", "statsMerge", "decode"].filter(rare.contains).map { "the frequent \($0) carries the snapshot" }
            // One signposter for the app's own logs and one for MetricKit's,
            // one place that makes MetricKit's logs, one snapshot.
            for (form, wanted) in [("OSSignposter(", 2), ("OSSignposter(subsystem:", 1), ("OSSignposter(logHandle:", 1),
                                   ("MXMetricManager.makeLogHandle(category:", 1), ("mxSignpost(", 2)] where file.lineCount(ofAny: [form]) != wanted {
                found.append("\(form) does not stand \(wanted) times")
            }
            // The gate: closed at first, and asked wherever a log of MetricKit
            // is reached.
            let reaching = code.split(separator: "\n").filter { $0.contains("KeptLogs.") }
            if reaching.count != 2 || !reaching.allSatisfy({ $0.contains("PerfSignpost.isMeasuring") }) {
                found.append("a line reaches MetricKit's logs without the gate")
            }
            if file.count(of: "measuring = OSAllocatedUnfairLock(initialState: false)") != 1 { found.append("the gate does not start closed") }
            // An interval with the snapshot carries no number, so the count of
            // the merge goes ahead in an event.
            if file.declaration("static func standMerge(")?.contains("emitEvent(\"standMergeOf\", \"entries=\\(entries)\")") != true {
                found.append("the merge names no count")
            }
            return found
        }

        @Test("the one file: no identifier, every name listed, the snapshot rare, MetricKit's logs only behind the gate")
        func theOneFile() throws {
            let file = try Tree.shared.file(Self.home)
            Fence.eachFile([file], offenders: [
                file.replacing("nowPlaying(newArtwork: Bool)", with: "nowPlaying(newArtwork: Bool, id: String)"),
                file.replacing("emitEvent(\"thumb-hit\")", with: "emitEvent(\"thumb-new\")"),
                file.replacing("static let names = [\"tick\",", with: "static let names = [\"tick\", \"tick\","),
                file.replacing("snapshotNames = [\"syncRound\", ", with: "snapshotNames = ["),
                file.replacing("(PerfSignpost.isMeasuring ? KeptLogs.signposters : PlainLogs.signposters)", with: "KeptLogs.signposters"),
                file.replacing("guard PerfSignpost.isMeasuring, let log", with: "guard let log"),
                file.replacing("OSAllocatedUnfairLock(initialState: false)", with: "OSAllocatedUnfairLock(initialState: true)"),
                file.replacing("\"entries=\\(entries)\"", with: "\"entries\""),
                file.appending("\nlet x = OSSignposter(subsystem: a, category: b)"),
            ], rule: Self.faultsOfTheFile)
        }

        @Test("each step of a start is opened at exactly one site")
        func everyStartStepHasOneSite() throws {
            let files = try Tree.shared.sources().filter { $0.path != Self.home }
            let cases = try (Tree.shared.file(Self.home).declaration("enum StartStep") ?? "").split(separator: "\n")
                .filter { $0.contains("case ") }.flatMap { $0.replacingOccurrences(of: "case ", with: "").split(separator: ",") }
                .map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(cases.count >= 4, "the steps were not read: \(cases)")
            Fence.stock(files, keyed: Dictionary(uniqueKeysWithValues: cases.map { ($0, 1) }), offenders: [
                .planted("let signpost = PerfSignpost.startStep(.settleBars)"), .planted("let signpost = PerfSignpost.startStep(.newStep)"),
            ]) { file in
                Dictionary(Self.step.matches(in: file.code).map { ($0[1], 1) }, uniquingKeysWith: +)
            }
        }

        private static let step = Pattern(#"PerfSignpost\.startStep\(\.(\w+)\)"#)

        /// The receiver opens the measuring points, once and behind its gate.
        static let opening = OneDecision("PerfSignpost.measure(", in: "Sources/PerfSignpost.swift", askedIn: [
            "Sources/Networking/MetricReceiver.swift": ["PerfSignpost.measure()"],
        ])

        @Test("the measuring points open at one place, behind the gate of the receiver")
        func theGateOpensThem() throws {
            try Fence.decision(Self.opening, in: Tree.shared.sources())
            let receiver = try Tree.shared.file("Sources/Networking/MetricReceiver.swift")
            Fence.eachFile([receiver], offenders: [
                receiver.replacing("guard on else { return }", with: ""),
                receiver.replacing("guard on else { return }", with: "PerfSignpost.measure()\n        guard on else { return }"),
            ]) { file in
                let before = file.code.components(separatedBy: "PerfSignpost.measure()")[0]
                return before.contains("guard on else { return }") ? [] : ["the measuring points open before the gate"]
            }
        }
    }
}
