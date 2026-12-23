// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What stands in the app only for a Debug build: the ways into the
    /// pages of the diagnosis, and the seams a test looks through.
    @Suite struct DebugOnlyFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/X.swift", text: text) }

        // MARK: The diagnosis

        /// The ways into a page of the diagnosis, as their call reads.
        static let entries: [(call: String, reason: String)] = [
            ("DiagnosticsView(", "the page of the diagnosis in the settings, with the progress of the books"),
            ("SyncHistoryView()", "the runs and the counters of the sync"),
            ("diagnosisSection", "the progress of a show, in its settings"),
            ("MetricReceiver.startIfAllowed()", "the measurements of the system, read only by the page of the diagnosis"),
            ("RadioLogoReport.text(", "the report of the station logos of the radio tab"),
            ("BookmarkMeasure.Page()", "the measurement of the bookmarks of linked folders"),
        ]

        /// The page itself lists its sub pages; it is reached only through
        /// its own entry.
        static func openEntries(_ file: TreeFile) -> [String] {
            guard file.name != "DiagnosticsView.swift", entries.contains(where: { file.text.contains($0.call) }) else { return [] }
            return CodeReader.linesWithDebug(file).filter { !$0.inDebug }.flatMap { number, line, _ in
                // The section stands alone on its line where it is placed;
                // anywhere else its name is the declaration.
                entries.filter { $0.call == "diagnosisSection" ? line == $0.call : line.contains($0.call) }.map { "line \(number): \($0.call)" }
            }
        }

        @Test("no Release reaches a page of the diagnosis, and each way into one is still found")
        func noDiagnosticsInARelease() throws {
            let sources = try Tree.shared.sources()
            let book = try #require(sources.first { $0.name == "BookDetailScreen.swift" })
            let page = try #require(sources.first { $0.path == "Sources/Views/DiagnosticsView.swift" })
            let report = "BookProgressReport.text(for: entry)"
            let metrics = try #require(sources.first { $0.text.contains("MetricReceiver.startIfAllowed()") })
            try Fence.wholeSet(sources, offenders: [
                Self.planted("NavigationLink { DiagnosticsView() }"), Self.planted("#if DEBUG\n#else\nSyncHistoryView()\n#endif"),
                Self.planted("        diagnosisSection"), book.appending("\nlet report = BookProgressReport.self\n"),
                metrics.replacing("MetricReceiver.startIfAllowed()", with: "other()"), page.replacing(report, with: "entry.id"),
            ]) { files in
                allOf(
                    files.flatMap { file in Self.openEntries(file).map { "\(file.path): \($0)" } },
                    Self.entries.filter { entry in !files.contains { $0.text.contains(entry.call) } }.map { "\($0.call): named and gone" },
                    ["ProgressDiagnosis", "BookProgressReport"].filter(try files.at(book.path).code.contains).map { "the page of a book carries \($0)" },
                    try files.at(page.path).code.contains(report) ? [] : ["the page of the diagnosis does not write the report of a book"])
            }
            #expect(Self.openEntries(Self.planted("// SyncHistoryView()\nprivate var diagnosisSection: some View {\n#if DEBUG\ndiagnosisSection\n#endif")).isEmpty)
        }

        /// Fetching the catalogs again is a repair for a person, no
        /// diagnosis: it stands with the storage in every build.
        @Test("the settings offer to fetch the catalogs again in their storage section, in every build")
        func theCatalogsAreFetchedAgainFromTheStorage() throws {
            let settings = try Tree.shared.file("Sources/Views/SettingsView.swift")
            let row = "ReloadCatalogDataRow()"
            Fence.eachFile([settings], offenders: [settings.replacing(row, with: "EmptyView()"), settings.replacing(row, with: "\n#if DEBUG\n\(row)\n#endif\n")]) { file in
                let lines = CodeReader.linesWithDebug(file)
                guard let start = lines.firstIndex(where: { $0.line.contains("var storageSection: some View {") }) else { return ["no storage section"] }
                let section = lines[(start + 1)...].prefix { !$0.line.contains(": some View {") }
                return section.contains { $0.line.contains(row) && !$0.inDebug } ? [] : ["the storage section does not offer it"]
            }
        }

        // MARK: Seams for the tests

        /// What the app tells only a test, with its file. A name that starts
        /// with `_test` needs no line here.
        static let seams: [(token: String, path: String)] = [
            ("stoppedTasks", "Sources/ViewModels/StreamPlanner.swift"),
            ("func waiting(for url: URL)", "Sources/Networking/Artwork.swift"),
            ("func waiterCount(for key: String)", "Sources/Networking/CoalescedFlights.swift"),
            ("func isFlying(_ key: String)", "Sources/Networking/CoalescedFlights.swift"),
            ("lastStandsHandOver", "Sources/Networking/MaerSyncCarriers.swift"),
            ("var keepsRevision: Bool", "Sources/ViewModels/LibraryViewModel.swift"),
            ("func isWaiting(_ key: Key)", "Sources/Models/TurnLine.swift"),
            ("recomputes", "Sources/Views/PodcastsView.swift"),
        ]

        @Test("a seam for the tests stands only in a Debug build")
        func theSeamsAreDebugOnly() throws {
            let sources = try Tree.shared.sources()
            let line = try #require(sources.first { $0.name == "TurnLine.swift" })
            try Fence.wholeSet(sources, offenders: [
                Self.planted("func _testSettled() async {}"), Self.planted("#if DEBUG\n#else\nfunc _testSettled() async {}\n#endif"),
                line.replacing("#if DEBUG", with: "#if true"), line.replacing("func isWaiting(_ key: Key)", with: "func other(_ key: Key)"),
            ]) { files in
                files.flatMap { file -> [String] in
                    let tokens = Self.seams.filter { $0.path == file.path }.map(\.token)
                    guard !tokens.isEmpty || file.text.contains("_test") else { return [] }
                    let lines = CodeReader.linesWithDebug(file)
                    let gone = tokens.filter { token in !lines.contains { $0.line.contains(token) } }.map { "\(file.path): no \($0) any more" }
                    return gone + lines.filter { line in
                        !line.inDebug && (tokens.contains(where: line.line.contains) || CodeReader.count(#"\b_test[A-Z]"#, in: line.line) > 0)
                    }.map { "\(file.path) line \($0.number): a Release tells a test's secret" }
                }
            }
        }

        /// The run of the search is readable so that a test can wait for it;
        /// the app lets it run.
        @Test("no code of the app beside its model reads the run of the search")
        func theSearchRunIsReadOnlyForWitnesses() throws {
            let model = "GlobalSearchModel.swift"
            let sources = try Tree.shared.sources()
            let home = try #require(sources.first { $0.name == model })
            try Fence.wholeSet(sources, offenders: [Self.planted("await model.runTask?.value"), home.replacing("private(set) var runTask", with: "var runTask")]) { files in
                files.filter { $0.name != model && $0.code.contains(".runTask") }.map { "\($0.path): reads the run" }
                    + (try files.at(home.path).squeezed.contains("private(set) var runTask: Task<Void, Never>?") ? [] : ["the run can be set from outside"])
            }
        }
    }
}
