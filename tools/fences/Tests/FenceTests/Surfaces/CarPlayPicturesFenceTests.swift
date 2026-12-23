// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A page of CarPlay waits for its pictures together (`InOrderLoads`),
    /// never for one after another.
    @Suite struct CarPlayPicturesFenceTests {
        static let pictures = ["cover(forItemId:", "stationImage(", "listTile(", "mosaic(", "playableItem(", "thumbnail(", "artwork("]

        /// The lines that await a picture inside the body of a `for`.
        static func awaitedInALoop(_ file: TreeFile) -> [String] {
            let lines = file.codeLines.map(String.init)
            var found: [String] = []
            for (index, line) in lines.enumerated() where line.trimmingCharacters(in: .whitespaces).hasPrefix("for ") {
                var depth = 0
                for (offset, body) in lines[index...].enumerated() {
                    depth += body.filter { $0 == "{" }.count - body.filter { $0 == "}" }.count
                    if body.contains("await"), pictures.contains(where: body.contains) { found.append(body.trimmingCharacters(in: .whitespaces)) }
                    if depth <= 0, offset > 0 || body.contains("}") { break }
                }
            }
            return found
        }

        @Test("no page of CarPlay waits for a picture inside a loop over its rows")
        func noPictureAwaitedInALoop() throws {
            let files = try Tree.shared.files(in: ["Sources/CarPlay"])
            let loop = "for item in items {\n    let picture = await cover(forItemId: item.id)\n}"
            let line = "for item in items { covers.append(await cover(forItemId: item.id)) }"
            Fence.eachFile(files, offenders: [loop, line].map { TreeFile(path: "Sources/CarPlay/X.swift", text: $0) },
                           rule: Self.awaitedInALoop)
        }

        /// The loads without a cap, by the keys they go over, each with why
        /// it may stand. Everything else loads eight at once at most.
        static let uncapped: [String: String] = [
            "shown.map(\\.id)": "the pictures of the tiles of one row, which CarPlay shows a handful of",
            "Array(addresses.prefix(4))": "the four pictures of a mosaic",
            "shows.map(\\.artworkURL)": "the list of the shows, up to the car's limit of rows: the one long list without a cap",
        ]

        /// Every load that names no cap, by its keys.
        static func withoutACap(_ files: [TreeFile]) -> [String] {
            files.flatMap { file in
                file.squeezed.components(separatedBy: "InOrderLoads.all(").dropFirst().compactMap { rest in
                    let call = rest.components(separatedBy: " { ")[0]
                    return call.hasSuffix(", atMost: 8)") ? nil : String(call.dropLast())
                }
            }
        }

        @Test("a page of CarPlay loads at most eight pictures at once; the three loads without a cap are named")
        func everyLoadHasACap() throws {
            let files = try Tree.shared.files(in: ["Sources/CarPlay"])
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/CarPlay/X.swift", text: "let a = await InOrderLoads.all(albums.map(\\.id)) { id in await cover(id) }"),
                TreeFile(path: "Sources/CarPlay/CarPlaySceneDelegate.swift", text: ""),
            ]) { StockDrift.findings(counts: Self.withoutACap($0).reduce(into: [:]) { $0[$1, default: 0] += 1 },
                                     stock: Self.uncapped.mapValues { _ in 1 }) }
        }
    }
}
