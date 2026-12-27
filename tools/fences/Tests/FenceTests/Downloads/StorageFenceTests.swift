// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Where the app keeps what it can fetch again, and who may write it.
    @Suite struct StorageFenceTests {
        @Test("only the one function sets the backup mark")
        func onlyTheSeamSetsTheMark() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: "values.isExcludedFromBackup = true")
            try Fence.eachFile(Tree.shared.shipped(), offenders: [offender]) { file in
                file.name != "BackupExclusion.swift" && file.code.contains("isExcludedFromBackup") ? ["a directory is marked past the seam"] : []
            }
        }

        @Test("the four directories of fetchable data and the sign of this device are marked, and nothing else")
        func theFourDirectoriesAreMarked() throws {
            let expected: Set<String> = ["CatalogRowStore.swift", "CatalogStockStore.swift", "DownloadManager.swift", "ImageCache.swift",
                                         // The sign that never travels tells rows out of a backup.
                                         "RestingShelf.swift"]
            let files = try Tree.shared.shipped()
            let covers = try files.at("Sources/Networking/ImageCache.swift")
            let offenders = [TreeFile(path: "Sources/X.swift", text: "BackupExclusion.mark(folder, label: \"x\")"),
                             covers.replacing("BackupExclusion.mark(", with: "leave(")]
            Fence.wholeSet(files, offenders: offenders) { files in
                let callers = Set(files.filter { $0.code.contains("BackupExclusion.mark(") }.map(\.name))
                return callers.subtracting(expected).sorted().map { "\($0) marks a directory" }
                    + expected.subtracting(callers).sorted().map { "\($0) marks no directory" }
            }
        }

        @Test("outside the door nobody names the directory of looked-up artwork")
        func theArtworkMemoKeyStaysInTheDoor() throws {
            let homes: Set<String> = ["Artwork+Memo.swift", "ArtworkMemoKey.swift"]
            let files = try Tree.shared.sources()
            #expect(files.contains { homes.contains($0.name) && $0.text.contains("\"artworkMemo\"") }, "the key is no longer spelled so")
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/X.swift", text: "let key = \"artworkMemo\"")]) { file in
                !homes.contains(file.name) && file.text.contains("\"artworkMemo\"") ? ["names the directory key"] : []
            }
        }

        /// A table that sums adds this run's counting to its rows: written
        /// before the rows were read it would replace the stock with one
        /// run's numbers. Which tables sum stands in `CounterTablesFenceTests`.
        @Test("every summing table is written only behind the read lock")
        func summingTablesHoldTheLock() throws {
            let kinds = try Tree.shared.file("MaerTests/CounterTablesFenceTests.swift")
            let tables = try Tree.shared.file("Sources/Storage/KeyedRowStore.swift")
            let summed = kinds.code.matches(of: #/"(\w+)": \(\.summed/#).map { String($0.1) }
            let cases = summed.compactMap { raw in
                tables.code.matches(of: #/case (\w+) = "(\w+)"/#).first { $0.2 == raw }.map { String($0.1) }
            }
            #expect(!cases.isEmpty && cases.count == summed.count, "summing tables \(summed) are the cases \(cases)")
            for table in cases {
                let opens = "table: .\(table)"
                let openers = try Tree.shared.shipped().filter { $0.code.contains(opens) }
                // The declaration carries the same words and asks nothing.
                let offender = TreeFile(path: "Sources/X.swift", text: "Rows(\(opens))\nfunc rowsReadForWrite() async {}")
                Fence.eachFile(openers, offenders: [offender]) { file in
                    file.code.contains("await rowsReadForWrite()") || file.code.contains("await self.rowsReadForWrite()")
                        ? [] : ["opens the summing table \(table) without asking the write lock"]
                }
            }
        }
    }
}
