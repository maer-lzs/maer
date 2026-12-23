// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Bookmarks made on the device are neither lost by a write nor asked of
    /// a server that never held them.
    @Suite struct BookmarkFenceTests {
        @Test("a view that deletes a bookmark on the server asks the refused ones on the device first")
        func aDeleteAsksTheRefusedFirst() throws {
            let files = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.code.contains(".deleteBookmark(") }
            let late = "provider.deleteBookmark(itemId: a, time: b)\nqueue.forgetRefused(itemId: a, time: b)"
            let never = "provider.deleteBookmark(itemId: a, time: b)"
            Fence.eachFile(files, offenders: [late, never].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }) { file in
                let code = file.code
                guard let sent = code.range(of: ".deleteBookmark(") else { return [] }
                return code[..<sent.lowerBound].contains(".forgetRefused(") ? [] : ["deletes without asking the refused bookmarks"]
            }
        }

        @Test("no setting is written from an encode that may have failed")
        func noFailedEncodeIsWritten() throws {
            let files = try Tree.shared.sources()
            let offender = "AppStorageKeys.set(try? JSONEncoder().encode(ops), for: key)"
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/X.swift", text: offender)]) { file in
                file.squeezed.contains("AppStorageKeys.set(try?") ? ["a failed encode writes nil and removes the stored value"] : []
            }
        }

        /// How often each source asks the rule of the local stand
        /// (`progress(fromStand:)`), which judges finished by the length the
        /// stand was written with. A stand judged by a copy of the rule is
        /// how a grown playlist lost its finished.
        static let standAsks = ["JellyfinProvider.swift": 2, "SubsonicProvider.swift": 2, "RSSProvider.swift": 1, "LocalProvider.swift": 1]
        /// Only a bookmark a server keeps is judged by a position of its own.
        static let positionAsks = ["SubsonicProvider.swift": 1]

        @Test("every source with local continue listening asks the one rule, none keeps a copy")
        func everyLocalContinueAsksTheOneRule() throws {
            func asks(_ label: String, in files: [TreeFile]) -> [String: Int] {
                Dictionary(uniqueKeysWithValues: files.map { file in
                    let code = file.squeezed.replacingOccurrences(of: "( ", with: "(")
                    return (file.name, code.components(separatedBy: "BookmarkProgressMath.progress(\(label):").count - 1)
                })
            }
            let files = try Tree.shared.files(in: ["Sources/Providers"])
            let copy = TreeFile(path: "Sources/Providers/XProvider.swift", text: "BookmarkProgressMath.progress(\n    currentTime: stand[0], duration: d, lastUpdate: 0)")
            let silent = try files.at("Sources/Providers/RSSProvider.swift").replacing("progress(fromStand:", with: "own(")
            Fence.wholeSet(files, offenders: [copy, silent]) { files in
                StockDrift.findings(counts: asks("fromStand", in: files), stock: Self.standAsks)
                    + StockDrift.findings(counts: asks("currentTime", in: files), stock: Self.positionAsks)
            }
        }
    }
}
