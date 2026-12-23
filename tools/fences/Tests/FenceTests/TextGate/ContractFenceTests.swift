// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import Testing
import TreeReader

extension TextGate {
    /// The contract with the sync service, app side. The service's own
    /// repository holds the same bytes against its own code; no fence sees
    /// both, so a change on one side must be loud on that side.
    @Suite struct ContractFenceTests {
        static let contract = "docs/maer-sync-contract.md"
        static let client = "Sources/Networking/MaerSyncClient.swift"
        static let tunnel = "Sources/Networking/MaerSyncTunnel.swift"
        static let carriers = "Sources/Networking/MaerSyncCarriers.swift"
        static let signIn = "Sources/Networking/MaerSyncSignIn.swift"

        /// The machine-readable block of the contract, name to values.
        static func declared(in file: TreeFile) -> [String: [String]] {
            guard let start = file.text.range(of: "<!-- maer-sync-contract"),
                  let end = file.text.range(of: "-->", range: start.upperBound..<file.text.endIndex) else { return [:] }
            var out: [String: [String]] = [:]
            for line in file.text[start.upperBound..<end.lowerBound].split(separator: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                out[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].split(separator: " ").map(String.init)
            }
            return out
        }

        /// The two sets both ways: what the code has and the contract does
        /// not promise, and what the contract promises and the code lacks. A
        /// scan that sees nothing shows as the whole second half.
        static func differences(_ what: String, code: Set<String>, contract: Set<String>) -> [String] {
            code.subtracting(contract).sorted().map { "the app uses the \(what) \($0), the contract does not promise it" }
                + contract.subtracting(code).sorted().map { "the contract promises the \(what) \($0), the app does not use it" }
                + (contract.isEmpty ? ["the contract declares no \(what)"] : [])
        }

        static func matches(_ pattern: String, in text: String) -> Set<String> {
            var found: Set<String> = []
            var start = text.startIndex
            while let range = text.range(of: pattern, options: .regularExpression, range: start..<text.endIndex) {
                found.insert(String(text[range]))
                start = range.upperBound
            }
            return found
        }

#if canImport(CryptoKit)
        /// The files both repositories hold byte for byte, each with the
        /// agreed digest beside it: the contract, and vectors copied word for
        /// word from foreign implementations. A changed file needs that line
        /// changed in the same commit, and the same bytes on the other side.
        @Test("the contract and the published vectors are the agreed bytes", arguments: [
            (contract, "docs/maer-sync-contract.sha256"),
            ("MaerTests/Fixtures/Noise/noise-nk.json", "MaerTests/Fixtures/Noise/noise-nk.json.sha256"),
            ("MaerTests/Fixtures/Noise/noise-nkhfs.json", "MaerTests/Fixtures/Noise/noise-nkhfs.json.sha256"),
        ])
        func theAgreedBytes(path: String, digest: String) throws {
            let files = try Tree.shared.files([path, digest])
            try Fence.wholeSet(files, offenders: [files[0].appending(" ")]) { files in
                let agreed = String(try files.at(digest).text.prefix { !$0.isWhitespace })
                let found = Self.digest(of: try files.at(path))
                return found == agreed ? [] : ["\(path) has the digest \(found), agreed is \(agreed)"]
            }
        }

        static func digest(of file: TreeFile) -> String {
            SHA256.hash(data: Data(file.text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
#endif

        /// The version stands twice in the contract, for the reader and for
        /// this fence, and once in the app.
        @Test("contract and app name the same version")
        func theVersion() throws {
            let files = try Tree.shared.files([Self.contract, Self.signIn])
            try Fence.wholeSet(files, offenders: [files[0].replacing("**Version: ", with: "**Version: 9"),
                                                  files[0].replacing("\nversion: ", with: "\nversion: 9"),
                                                  files[1].replacing("contractVersion = ", with: "contractVersion = 9")]) { files in
                let text = try files.at(Self.contract)
                let block = Self.declared(in: text)["version"]?.first
                let prose = text.text.firstMatch(of: #/\*\*Version: (\d+)\*\*/#).map { String($0.output.1) }
                let app = try files.at(Self.signIn).code.firstMatch(of: #/static let contractVersion = (\d+)/#).map { String($0.output.1) }
                return block != nil && block == prose && block == app ? []
                    : ["block \(block ?? "-"), prose \(prose ?? "-"), app \(app ?? "-")"]
            }
        }

        /// A proxy in front of the service may drop a header with an
        /// underscore without a word (nginx does by default), and a dropped
        /// header looks like one nobody set.
        @Test("no declared header carries an underscore")
        func noUnderscore() throws {
            let file = try Tree.shared.file(Self.contract)
            Fence.eachFile([file], offenders: [file.replacing("\nheaders: ", with: "\nheaders: X_Maer "), file.replacing("\nheaders: ", with: "\nh: ")]) { file in
                guard let headers = Self.declared(in: file)["headers"], !headers.isEmpty else { return ["declares no headers"] }
                return headers.filter { $0.contains("_") }.map { "declares \($0)" }
            }
        }

        @Test("the app calls exactly the paths the contract promises")
        func thePaths() throws {
            let files = try Tree.shared.files([Self.contract, Self.client, Self.tunnel])
            try Fence.wholeSet(files, offenders: [files[0].replacing(" /v1/salt", with: ""), files[0].replacing("/v1/health", with: "/v1/health /v1/other"),
                                                  files[1].appending("\nlet x = \"v3/other\"")]) { files in
                let lines = Self.declared(in: try files.at(Self.contract))
                let code = try files.at(Self.client).code + "\n" + files.at(Self.tunnel).code
                return Self.differences("path", code: Set(Self.matches("v[0-9]+/[a-z]+", in: code).map { "/" + $0 }),
                                        contract: Set((lines["paths"] ?? []) + (lines["additions-paths"] ?? [])))
            }
        }

        /// `Content-Type` is left out: it says what a body is, and the
        /// contract explains meanings, not formats.
        @Test("the app names exactly the headers the contract promises")
        func theHeaders() throws {
            let files = try Tree.shared.files([Self.contract, Self.client, Self.carriers, Self.signIn, Self.tunnel])
            try Fence.wholeSet(files, offenders: [files[0].replacing(" ETag", with: ""), files[0].replacing(" ETag", with: " ETag X-Maer-Other"),
                                                  files[1].appending("\nlet x = \"X-Maer-New\"")]) { files in
                let code = files.filter { $0.path != Self.contract }.map(\.code).joined(separator: "\n")
                let named = Self.matches("\"(X-Maer-[A-Za-z-]+|If-Match|ETag|Authorization|Retry-After)\"", in: code)
                return Self.differences("header", code: Set(named.map { String($0.dropFirst().dropLast()) }),
                                        contract: Set(Self.declared(in: try files.at(Self.contract))["headers"] ?? []))
            }
        }

        /// The service checks only the shape of a kind; the app decides what
        /// belongs to which and must know each by name.
        @Test("the app knows every kind of the contract, and the fields of the socket message")
        func theKinds() throws {
            let files = try [Tree.shared.file(Self.contract)] + Tree.shared.sources()
            let message = "{\"kind\": \"<kind>\", \"scope\": \"<scope>\", \"version\": \"<etag>\"}"
            try Fence.wholeSet(files, offenders: [files[0].replacing("\nkinds: ", with: "\nkinds: nobody-knows-this "),
                                                  files[0].replacing(message, with: "")]) { files in
                let contract = try files.at(Self.contract)
                let kinds = Self.declared(in: contract)["kinds"] ?? []
                var out = kinds.isEmpty ? ["the contract declares no kinds"] : []
                if !contract.text.contains(message) { out.append("the contract does not hold the socket message \(message)") }
                let sources = files.filter { $0.path != Self.contract }
                for name in kinds + ["kind", "scope", "version"] where !sources.contains(where: { $0.text.contains("\"\(name)\"") }) {
                    out.append("no source names \"\(name)\"")
                }
                return out
            }
        }

        /// The answers the app handles by name.
        static let byName: [String: String] = [
            "200": "the one that succeeded",
            "401": "holds the rounds until someone signs in again",
            "403": "comes from something in front of the service, so the contract must not name it",
            "404": "no such document, an ordinary answer",
            "409": "the write shrank without saying so, with a sentence of its own",
            "410": "the session ended: one handshake and one repetition",
            "412": "the version moved: read again and repeat",
            "428": "the operator set the password; the sign-in asks for a new one",
            "429": "too many failed attempts; Retry-After says when, and nothing repeats itself",
            "503": "the service has no key yet, which a person can end",
        ]

        /// The answers that stay general, since the app can do nothing
        /// different about them at runtime.
        static let general: [String: String] = [
            "400": "the request is none; the app builds it itself",
            "405": "the path exists and not for this method",
            "413": "the body is larger than the host takes",
            "426": "the old ways are closed; this app never speaks them",
        ]

        @Test("every answer of the contract is handled by name or general with a reason")
        func theAnswers() throws {
            let files = try Tree.shared.files([Self.contract, Self.client, Self.carriers, Self.signIn])
            try Fence.wholeSet(files, offenders: [files[0].replacing("\nstatus: ", with: "\nstatus: 418 "), files[0].replacing("\nstatus: ", with: "\nstatus: 403 "),
                                                  files[0].replacing(" 412 ", with: " ")]) { files in
                let declared = Set(Self.declared(in: try files.at(Self.contract))["status"] ?? [])
                let code = files.filter { $0.path != Self.contract }.map(\.code).joined(separator: "\n")
                let named = Set(Self.byName.keys)
                var out = declared.subtracting(named).subtracting(Self.general.keys).sorted().map { "\($0) is neither handled by name nor general" }
                if declared.contains("403") { out.append("403 is promised, and the service never sends it") }
                for status in named.sorted() {
                    if status != "403", !declared.contains(status) { out.append("\(status) is handled by name and not promised") }
                    if !code.contains("case \(status)"), !code.contains("statusCode == \(status)") { out.append("\(status) is not handled by name") }
                }
                out += named.intersection(Self.general.keys).sorted().map { "\($0) stands in both lists" }
                return out
            }
        }
    }
}
