// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// How a fetched cover becomes a picture and what is kept of it.
    @Suite struct CoverFenceTests {
        /// The callers of the cache's `set` that hand on something other than
        /// the pair `displaySized` gave, with a fallback (`= reduced ?? (`)
        /// or without one (`guard let … = reduced`).
        static func unreduced(_ code: String) throws -> [String] {
            var out: [String] = []
            for match in code.matches(of: call) {
                let image = String(match.1), data = String(match.2)
                let pair = try Regex(#"let \(\#(image), \#(data)\) = (\w+) \?\? \("#)
                let guarded = try Regex(#"guard let \(\#(image), \#(data)\) = (\w+)\b"#)
                let from = (code.firstMatch(of: pair) ?? code.firstMatch(of: guarded))
                    .flatMap { $0.output[1].substring }.map(String.init) ?? "-"
                let sized = try Regex(#"\b\#(from) = try await (Self|ImageCache)\.displaySized\("#)
                if !code.contains(sized) { out.append("set(\(image), data: \(data)) stores the original") }
            }
            return out
        }

        /// Not `\b`: by Unicode's word rules `tiers.set` is one word.
        static var call: Regex<(Substring, Substring, Substring)> { #/(?:^|\W)set\((\w+), data: (\w+), for:/# }

        @Test("no path in the network folder stores a freshly loaded cover unreduced")
        func noPathStoresTheOriginal() throws {
            let files = try Tree.shared.files(in: ["Sources/Networking"]).filter { $0.code.contains(Self.call) }
            #expect(files.reduce(0) { $0 + $1.code.matches(of: Self.call).count } >= 3, "the fence reads fewer callers than there are ways a cover arrives")
            let raw = "let image = UIImage(data: data)\ntiers.set(image, data: data, for: url)"
            let foreign = "let reduced = shrink(data)\nlet (a, b) = reduced ?? (image, data)\ntiers.set(a, data: b, for: url)"
            try Fence.eachFile(files, offenders: [raw, foreign].map { TreeFile(path: "Sources/Networking/X.swift", text: $0) }) { file in
                try Self.unreduced(file.code)
            }
        }

        /// The functions that make a picture from bytes. Each runs off the
        /// main thread: `downsampled` under `displaySized` and in a detached
        /// task, `diskImage` in a detached task, `pictureOffMain` as
        /// `@concurrent`.
        static let makers = ["ImageCache.swift downsampled": 2, "ImageCache.swift diskImage": 1, "Artwork.swift pictureOffMain": 1]

        /// The lines that make a picture from bytes, by the function around them.
        static func made(in file: TreeFile) -> [String] {
            guard file.code.contains("UIImage(data:") else { return [] }
            var current = "no function"
            var out: [String] = []
            for line in file.codeLines {
                if line.contains("func "), let match = line.firstMatch(of: #/func (\w+)/#) { current = String(match.1) }
                if line.contains("UIImage(data:") { out.append("\(file.name) \(current)") }
            }
            return out
        }

        @Test("a picture is made from bytes only in the functions that run off the main thread")
        func picturesAreMadeOffMain() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: "func show() {\n    view.image = UIImage(data: bytes)\n}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                StockDrift.findings(counts: Dictionary(files.flatMap(Self.made).map { ($0, 1) }, uniquingKeysWith: +), stock: Self.makers)
            }
        }

        /// The places that put an access into an address, by file: the query
        /// item of Jellyfin's stream alone. No address of a picture holds one.
        static func accessesInAddresses(_ files: [TreeFile]) -> [String] {
            let forms = ["mediaAuthQueryItem(token: accessToken)", "name: Self.mediaTokenName", "name: APIClient.mediaTokenName",
                         "name: JellyfinClient.mediaAuthQueryName"]
            var counts: [String: Int] = [:]
            var found: [String] = []
            for file in files {
                let count = forms.reduce(0) { $0 + file.squeezed.components(separatedBy: $1).count - 1 }
                if count > 0 { counts[file.name] = count }
                if file.declaration("func imageURL(")?.contains("mediaAuthQueryItem") == true { found.append("\(file.name): a picture's address holds the access") }
            }
            return found + StockDrift.findings(counts: counts, stock: ["JellyfinClient.swift": 1])
        }

        @Test("no address of a picture is built with an access; only the stream of Jellyfin names it")
        func noPictureAddressHoldsAnAccess() throws {
            let offenders = [
                #"func coverURL() -> URL? { query.append(URLQueryItem(name: Self.mediaTokenName, value: token)) }"#,
                #"func imageURL(itemId: String) -> URL? { set([Self.mediaAuthQueryItem(token: accessToken)]) }"#,
            ].map { TreeFile(path: "Sources/Networking/X.swift", text: $0) }
            try Fence.wholeSet(Tree.shared.sources(), offenders: offenders) { Self.accessesInAddresses($0) }
        }

        /// The access of a refused picture comes from the two signed-in servers.
        static let accessDoors = [
            ("Sources/Networking/Artwork.swift", "return AppSession.shared.pictureAuthorization(for: url)"),
            ("Sources/AppSession.swift", "apiClient.imageAuthorization(for: url) ?? jellyfinProvider.imageAuthorization(for: url)"),
        ]

        @Test("a refused picture asks the signed-in Audiobookshelf and Jellyfin servers for their access")
        func theDoorAsksTheSignedInServers() throws {
            let files = try Tree.shared.files(Self.accessDoors.map(\.0))
            Fence.eachFile(files, offenders: Self.accessDoors.map { TreeFile(path: $0.0, text: "nil") }) { file in
                Self.accessDoors.filter { $0.0 == file.path && !file.squeezed.contains($0.1) }.map { "does not name \($0.1)" }
            }
        }
    }
}
