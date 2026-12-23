// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A stream is its address. The catalog can give one id two addresses,
    /// so a list of a station's streams drawn by id would hold the same id
    /// twice.
    @Suite struct VariantListFenceTests {
        /// Lists of variants drawn by another key than the address.
        private static let byOtherKey: [String: (count: Int, reason: String)] = [
            "Sources/Views/Radio/RadioGenreView.swift": (1, "the members of a genre family are separate stations"),
        ]

        @Test("every list of a station's streams is drawn by the stream address")
        func variantsAreKeyedByAddress() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "ForEach(station.variantList) { variant in"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "let streams = station.streamVariants\nForEach(\n    streams\n) { stream in"),
                TreeFile(path: "Sources/Views/Radio/RadioStationDetailView.swift", text: "struct Emptied {}"),
            ]) { files in
                var counts: [String: Int] = [:]
                var drawing: Set<String> = []
                for file in files {
                    let lists = Self.variantLists(in: file.code)
                    if !lists.isEmpty { drawing.insert(file.path) }
                    let other = lists.filter { !$0.contains("streamURL") }.count
                    if other > 0 { counts[file.path] = other }
                }
                let unseen = ["Sources/Views/PlayerView.swift", "Sources/Views/Radio/RadioStationDetailView.swift"]
                    .filter { !drawing.contains($0) }.map { "\($0): its list of streams was not found" }
                return unseen + StockDrift.findings(counts: counts, stock: Self.byOtherKey.mapValues(\.count))
            }
        }

        @Test("the reader sees a list by id and by address, over several lines, under another name and as the second binding of a line")
        func theReaderSeesBothKeys() {
            let planted = """
            ForEach(station.variantList) { variant in
            ForEach(station.variantList, id: \\.streamURL) { variant in
            ForEach(rows) { variant in
            let streams = station.variantList
            ForEach(
                streams
            ) { stream in
            """
            #expect(Self.variantLists(in: planted) == ["ForEach(station.variantList)", "ForEach(station.variantList, id: \\.streamURL)",
                                                       "ForEach( streams )"])
            let packed = "var page: some View { let feeds = station.variantList; return ForEach(feeds) { s in Text(s.name) } }"
            #expect(Self.variantLists(in: packed) == ["ForEach(feeds)"])
        }

        /// The statements that draw a list of variants: a `ForEach` whose
        /// first argument names variants, or a value this file bound to them,
        /// read up to the parenthesis that closes its arguments.
        static func variantLists(in code: String) -> [String] {
            let bound = variantNames(in: code)
            var found: [String] = []
            var search = code.startIndex
            while let hit = code.range(of: "ForEach(", range: search..<code.endIndex) {
                search = hit.upperBound
                var depth = 1
                var index = hit.upperBound
                var firstEnd: String.Index?
                while index < code.endIndex, depth > 0 {
                    switch code[index] {
                    case "(", "[": depth += 1
                    case ")", "]": depth -= 1
                    case "," where depth == 1 && firstEnd == nil: firstEnd = index
                    default: break
                    }
                    if depth > 0 { index = code.index(after: index) }
                }
                guard depth == 0 else { break }
                let first = code[hit.upperBound..<(firstEnd ?? index)]
                let names = Set(first.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
                guard first.lowercased().contains("variant") || !names.isDisjoint(with: bound) else { continue }
                found.append(("ForEach(" + code[hit.upperBound...index]).split(whereSeparator: \.isWhitespace).joined(separator: " "))
            }
            return found
        }

        /// The names a file binds to variants, every binding of a line read
        /// up to the next one.
        private static func variantNames(in code: String) -> Set<String> {
            var names: Set<String> = []
            for line in code.split(separator: "\n") where line.lowercased().contains("variant") {
                let bindings = line.matches(of: #/(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)/#)
                for (offset, binding) in bindings.enumerated() {
                    let end = offset + 1 < bindings.count ? bindings[offset + 1].range.lowerBound : line.endIndex
                    let value = line[binding.range.upperBound..<end]
                    guard value.contains("=") || value.contains("{"), value.lowercased().contains("variant") else { continue }
                    names.insert(String(binding.output.1))
                }
            }
            return names
        }
    }
}
