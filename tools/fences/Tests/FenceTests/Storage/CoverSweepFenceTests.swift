// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// Which covers are active is answered in one place, and no witness
    /// sweeps the app's one cache as if it knew them all.
    @Suite struct CoverSweepFenceTests {
        private static let downloads = "Sources/Networking/DownloadManager.swift"
        private static let door = "Sources/Networking/Artwork.swift"

        /// The files that may write each wording; nil files may not write it.
        private static let owners: [(wording: String, path: String?)] = [
            ("ActiveCovers(urls:", downloads),
            ("idMovePending:", downloads),
            (".activeCovers(", door),
            // The answer without the scan: no download is known before it.
            ("downloadedCoverURLs", nil),
        ]

        @Test("the answer about active covers arises only in the download manager and is asked only by the sweep")
        func activeCoversAreBuiltInOnePlace() throws {
            let offenders = ["let a = ActiveCovers(urls: [], unresolved: 0, movePending: false)",
                             "m.x(idMovePending: { false })", "await m.activeCovers()", "let u = m.downloadedCoverURLs"]
            try Fence.wholeSet(try Tree.shared.sources(),
                               offenders: offenders.map { TreeFile(path: "Sources/Planted.swift", text: $0) }
                                   + [try Tree.shared.file(Self.downloads)
                                       .replacing("{ NavidromeRekeyRun.isPending() }", with: "{ false }")]) { files in
                var found: [String] = []
                for (wording, path) in Self.owners {
                    let writers = files.filter { $0.code.contains(wording) }.map(\.path)
                    if writers != [path].compactMap({ $0 }) { found.append("\(wording) in \(writers)") }
                }
                // The default asks the id move itself: a witness always hands its own in.
                if !(try files.at(Self.downloads).code.contains("idMovePending: () -> Bool = { NavidromeRekeyRun.isPending() }")) {
                    found.append("the default does not ask whether the ids still move")
                }
                return found
            }
        }

        /// Each answers whether bytes of a waiting address can land under a
        /// name the network gate reads; a new one gets a case in
        /// `ImageCachePersistentTests` before it joins the number.
        private static let moves = 7

        @Test("a move in the cover cache joins the stock with a case of its own")
        func everyMoveIsCounted() throws {
            let cache = try Tree.shared.file("Sources/Networking/ImageCache.swift")
            Fence.eachFile([cache], offenders: [cache.appending("\ntry fm.moveItem(at: a, to: b)\n")]) { file in
                StockDrift.total(file.count(of: ".moveItem("), stock: Self.moves).map { [$0] } ?? []
            }
        }

        /// The blocks handed to `MainActor.run` in a file.
        static func mainBlocks(in file: TreeFile) -> [String] {
            file.code.components(separatedBy: "MainActor.run").dropFirst().compactMap { rest in
                guard let open = rest.firstIndex(of: "{") else { return nil }
                let bytes = Array(rest[open...].utf8)
                return SwiftBrackets.closing(bytes, from: 0).map { String(decoding: bytes[...$0], as: UTF8.self) }
            }
        }

        @Test("no hop to the main actor asks the file system")
        func noHopAsksAFile() throws {
            Fence.eachFile(try Tree.shared.sources(), offenders: [
                TreeFile.planted("await MainActor.run { if fm.fileExists(atPath: a.path) { gone = false } }"),
                TreeFile.planted("guard await MainActor.run(body: { !FileManager.default.fileExists(atPath: p) }) else { return }"),
            ]) { file in
                Self.mainBlocks(in: file).filter { $0.contains("FileManager") || $0.contains("fm.") }
                    .map { "a file is asked on the main actor: \($0.prefix(120))" }
            }
        }

        /// A sweep of the app's cache that says it knows every download would
        /// demote the covers its neighbours placed. It says `knowsAll: false`,
        /// or passes an answer the lines just above assert incomplete.
        static func completeSweeps(in file: TreeFile) -> [String] {
            let lines = file.code.split(separator: "\n", omittingEmptySubsequences: false)
            return lines.indices.compactMap { index in
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                guard line.contains("ImageCache.shared.performMaintenance("), !line.contains("knowsAll: false") else { return nil }
                if let match = line.firstMatch(of: /knowsAll: (\w+)\.knowsAll/),
                   lines[max(0, index - 6)..<index].contains(where: { $0.contains("#expect(!\(match.1).knowsAll") }) { return nil }
                return line
            }
        }

        @Test("no witness sweeps the shared cache with a complete answer")
        func noWitnessSweepsTheSharedCacheWithACompleteAnswer() throws {
            let call = "await ImageCache.shared.performMaintenance(activeCoverURLs: [], "
            let offenders = ["knowsAll: true)", "knowsAll: w.knowsAll)"].map {
                TreeFile(path: "MaerTests/Planted.swift", text: call + $0)
            }
            Fence.eachFile(try Tree.shared.files(in: ["MaerTests"]), offenders: offenders, rule: Self.completeSweeps)
            let asserted = "#expect(!w.knowsAll)\n" + call + "knowsAll: w.knowsAll)"
            #expect(Self.completeSweeps(in: TreeFile(path: "x.swift", text: asserted)).isEmpty, "an asserted incomplete answer is torn")
        }
    }
}
