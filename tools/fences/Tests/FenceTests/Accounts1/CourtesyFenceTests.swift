// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every request passes the one gate of the host courtesy, and the gate
    /// keeps the one ledger of a host's rest.
    @Suite struct CourtesyFenceTests {
        /// The asks that pass the gate by: the socket talks to the person's
        /// own sync service over one standing connection, and the background
        /// session is scheduled by the system.
        /// STOCK WITHOUT SINGLE REASONS: the sentence above covers both
        /// files; each number is the count of the call in its file.
        static let pastTheGate: [String: Int] = [
            "HTTP.swift webSocketTask(with:": 1,
            "FileDownloader.swift downloadTask(with:": 1,
            "FileDownloader.swift downloadTask(withResumeData:": 1,
        ]
        static let taskCalls = ["webSocketTask(with:", "downloadTask(with:", "downloadTask(withResumeData:",
                                "dataTask(with:", "uploadTask(with:"]

        static func findings(in file: TreeFile) -> [String] {
            let code = file.squeezed
            // Simple boundaries: the default ones see none behind the dot of `self.`.
            let asks = code.matches(of: #/(?:\bsession(?:\([^)]*\))?|\bURLSession\.\w+)\.(?:data|bytes|download|upload)\((?:for|from):/#.wordBoundaryKind(.simple)).count
            let gated = code.matches(of: #/courteously\(\w+(?:, still: still)?\) \{ try await session(?:\([^)]*\))?\.(?:data|bytes|download|upload)\(for:/#).count
            return asks == gated ? [] : ["\(asks - gated) of \(asks) asks pass the gate by"]
        }

        /// The task calls of the files, by file and call.
        static func tasks(in files: [TreeFile]) -> [String: Int] {
            var counts: [String: Int] = [:]
            for file in files {
                for call in taskCalls { counts["\(file.name) \(call)", default: 0] += file.squeezed.components(separatedBy: call).count - 1 }
            }
            return counts
        }

        @Test("every ask of a session stands inside the gate, the exceptions are named")
        func everyWayPassesTheGate() throws {
            let files = try Tree.shared.sources()
            let gate = try files.at("Sources/Networking/Retry.swift")
            Fence.eachFile(files, offenders: [
                gate.replacing("try await courteously(request, still: still) {", with: "try await plainly {"),
                TreeFile(path: "Sources/X.swift", text: "let answer = try await URLSession.shared.data(from: url)"),
                TreeFile(path: "Sources/X.swift", text: "let answer = try await self.session.data(for: request)"),
            ], rule: Self.findings)
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "session(.api).dataTask(with: request).resume()"),
                try files.at("Sources/Networking/FileDownloader.swift").replacing("downloadTask(with:", with: "plainTask(with:"),
            ]) { StockDrift.findings(counts: Self.tasks(in: $0), stock: Self.pastTheGate) }
        }

        @Test("a refused connection is booked in one ledger, and an unasked end is not known by name")
        func oneLedgerOneQuestion() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/X.swift", text: "if error is FetchHeldBack { return }"),
                TreeFile(path: "Sources/X.swift", text: "if HostCourtesyRule.isRefusal(error) { rest() }"),
                TreeFile(path: "Sources/X.swift", text: "func isRefusal(_ error: Error) -> Bool { true }"),
            ]) { files in
                func holding(_ passage: String) -> [String] { files.filter { $0.code.contains(passage) }.map(\.path) }
                var findings = (holding("is FetchHeldBack") + holding("as? FetchHeldBack")).map { "\($0) asks by name" }
                let made = holding("func isRefusal("), asked = holding(".isRefusal(")
                if made != ["Sources/Models/HostCourtesyRule.swift"] { findings.append("the rule stands in \(made)") }
                if asked != ["Sources/Networking/Retry.swift"] { findings.append("a refusal is booked in \(asked)") }
                return findings
            }
        }

        @Test("no service of a third party keeps a pace of its own beside the gate")
        func noOwnPace() throws {
            let services = ["CoverArtArchive", "RadioArtworkService", "ArtistPortraitService", "RadioLogoService"]
            Fence.eachFile(try Tree.shared.files(services.map { "Sources/Networking/\($0).swift" }), offenders: [
                TreeFile(path: "Sources/X.swift", text: "try await Task.sleep(for: .seconds(1))"),
                TreeFile(path: "Sources/X.swift", text: "private var lastRequest: Date?"),
            ]) { file in
                ["Task.sleep", "lastRequest"].filter(file.code.contains)
            }
        }
    }
}
