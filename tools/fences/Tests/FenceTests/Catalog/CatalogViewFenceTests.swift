// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// What the views of a file hold of a call, counted per ENCLOSING TYPE and
/// never per folder: a loader that only lives in the views folder is none.
enum ViewScan {
    /// The text without comments, with every whitespace around a dot closed
    /// ACROSS lines, so a break inside a call hides nothing.
    static func joined(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(TreeFile.withoutComment($0)) }
            .joined(separator: "\n")
            .replacing(#/\s*\.\s*/#, with: ".")
    }

    /// Every hit is booked to the VIEW its line sits in. A brace stack keeps
    /// track of the type: one declared and CLOSED before a call does not own
    /// it, and a helper type nested in a view is the view's.
    static func hits(in text: String, count: (String) -> Int) -> [String: Int] {
        var stack: [(name: String, isView: Bool, depth: Int)] = []
        var depth = 0
        var found: [String: Int] = [:]
        let declaration = #/^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|public|internal|nonisolated|final)\s+)*(?:struct|enum|class|actor|extension)\s+(\w+)([^{]*)/#
        let literal = #/"(?:[^"\\]|\\.)*"/#
        for raw in joined(text).split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.contains("\"") ? String(raw).replacing(literal, with: "\"\"") : String(raw)
            if let match = line.firstMatch(of: declaration) {
                let header = String(match.output.2)
                let isView = header.contains(": View") || header.contains(", View")
                stack.append((String(match.output.1), isView, depth + 1))
            }
            let hits = count(line)
            if hits > 0, let owner = stack.last(where: \.isView) { found[owner.name, default: 0] += hits }
            depth += line.count(where: { $0 == "{" }) - line.count(where: { $0 == "}" })
            while let top = stack.last, depth < top.depth { stack.removeLast() }
        }
        return found
    }

    static func findings(in text: String, count: (String) -> Int) -> [String] {
        hits(in: text, count: count).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
    }
}

extension SourceFences {
    /// A view asks no catalogue over the network and reads the register of
    /// the catalogue only through its door; a loader below it does the rest.
    @Suite struct CatalogViewFenceTests {
        private static func view(_ body: String) -> TreeFile {
            TreeFile(path: "Sources/Views/X.swift", text: "struct T: View {\n\(body)\n}")
        }

        @Test("the counter books a call to the view it stands in, over breaks, comments and nested types")
        func theCounterIsCalibrated() {
            let count = { (text: String) in ViewScan.hits(in: text) { $0.contains("Client.ask(") ? 1 : 0 } }
            #expect(count("struct P: View {\n enum A { case a }\n func f() { Client.ask(1) }\n}") == ["P": 1],
                    "a type closed before the call owns it")
            #expect(count("struct P: View {\n enum H {\n  static func f() { Client.ask(1) }\n }\n}") == ["P": 1],
                    "a helper inside a view is no code of the view")
            #expect(count("enum L {\n static func f() { Client.ask(1) }\n}\nstruct P: View { var x = 1 }").isEmpty,
                    "a loader counts as a view")
            #expect(count("struct P: View {\n // Client.ask(1)\n let s = \"Client.ask(\"\n}").isEmpty)
            #expect(count("struct P: View {\n func f() { Client // why\n   .ask(1) }\n}") == ["P": 1],
                    "a break with a comment hides the call")
        }

        private static func clientCalls(_ file: TreeFile) -> [String] {
            let clients = ["LibriVoxClient", "ArchiveOrgClient", "GutenbergClient", "JamendoClient", "MusopenClient"]
            guard clients.contains(where: file.text.contains) else { return [] }
            // These two answer without the network.
            let offline = ["archiveBaseQuery", "clientId"]
            let call = #/\b(?:LibriVoxClient|ArchiveOrgClient|GutenbergClient|JamendoClient|MusopenClient)\.(\w+)\s*\(/#.wordBoundaryKind(.simple)
            return ViewScan.findings(in: file.text) { line in
                line.matches(of: call).filter { !offline.contains(String($0.output.1)) }.count
            }
        }

        @Test("no view calls a catalogue client")
        func viewsDoNotCallCatalogClients() throws {
            let offenders = ["func f() async { _ = try? await JamendoClient.popularTracks(limit: 3) }",
                             "func f() async { _ = try? await MusopenClient // why\n  .next(from: c) }"].map(Self.view)
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders, rule: Self.clientCalls)
        }

        @Test("a query and a key read from a client are no call over the network")
        func whatAnswersWithoutTheNetwork() {
            #expect(Self.clientCalls(Self.view("let q = ArchiveOrgClient.archiveBaseQuery(for: s)")).isEmpty)
            #expect(Self.clientCalls(Self.view("let k = JamendoClient.clientId()")).isEmpty)
        }

        /// Counted at the SIGNATURE, whoever the receiver is: the provider by
        /// name, a name bound to it, or anything else. The door asks without
        /// argument labels and does not count.
        private static func registerReads(_ file: TreeFile) -> [String] {
            let signatures = ["hasPartsList(", "licence(", "readingVersion(", "archiveForm(", "librivoxBook(", "jamendoTrack(", "sourceURL("]
            guard signatures.contains(where: file.text.contains) else { return [] }
            let read = #/\.(?:hasPartsList\(\s*itemId:|licence\(\s*forItemId:|readingVersion\(\s*forItemId:|archiveForm\(\s*itemId:|librivoxBook\(\s*forId:|jamendoTrack\(\s*forId:|sourceURL\(\s*forItemId:)/#
            return ViewScan.findings(in: file.text) { $0.matches(of: read).count }
        }

        @Test("a view reads the register of the catalogue only through its door")
        func viewsReadTheRegisterOnlyThroughTheDoor() throws {
            let offenders = ["var x: Bool { FreeCatalogProvider.shared\n  .hasPartsList(itemId: i) }",
                             "func f() { let provider = FreeCatalogProvider.shared\n  _ = provider.licence(forItemId: i) }"].map(Self.view)
            let files = try Tree.shared.sources().filter { $0.name != "CatalogFactsEnvironment.swift" }
            Fence.eachFile(files, offenders: offenders, rule: Self.registerReads)
            #expect(Self.registerReads(Self.view("var l: String? { catalogFacts.licence(item.id) }")).isEmpty, "a question at the door counts")
        }

        /// The radio's and the known servers' `remember` carry none of these
        /// labels and do not count.
        private static func registerWrites(_ file: TreeFile) -> [String] {
            guard file.text.contains("remember(") else { return [] }
            let write = #/\.remember\(\s*(?:popular|gutenberg|book|track)\s*:/#
            return ViewScan.findings(in: file.text) { $0.matches(of: write).count }
        }

        @Test("the register of the catalogue is filled only below the views")
        func onlyLoadersFillTheRegister() throws {
            let offender = Self.view("func f() { let p = FreeCatalogProvider.shared\n  let k = docs.compactMap { p\n   .remember(popular: $0) } }")
            Fence.eachFile(try Tree.shared.sources(), offenders: [offender], rule: Self.registerWrites)
            #expect(Self.registerWrites(Self.view("func f() { RadioProvider.shared.remember(result) }")).isEmpty, "the radio enters something else")
        }

        /// Through the provider by name or a name bound to it anywhere in
        /// the file. A break after `await` is closed first.
        private static func providerAwaits(_ file: TreeFile) throws -> [String] {
            guard file.text.contains("FreeCatalogProvider"), file.text.contains("await") else { return [] }
            let binding = #/\b(?:let|var)\s+(\w+)\s*(?::\s*\w+\s*)?=\s*FreeCatalogProvider\s*\.\s*shared\b(?!\.)/#.wordBoundaryKind(.simple)
            let names = ["FreeCatalogProvider.shared"] + file.text.matches(of: binding).map { String($0.output.1) }
            let receiver = names.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            let wait = try Regex("\\bawait\\s+(?:try\\s+)?(?:\(receiver))\\.\\w+\\s*\\(").wordBoundaryKind(.simple)
            return ViewScan.findings(in: file.text.replacing(#/\bawait\s+/#.wordBoundaryKind(.simple), with: "await ")) { $0.matches(of: wait).count }
        }

        @Test("no view waits for the provider of the catalogue")
        func noViewAwaitsTheProvider() throws {
            let offenders = ["func f() async { _ = await FreeCatalogProvider.shared\n  .item(id: i) }",
                             "func f() async { _ = await\n  FreeCatalogProvider.shared.item(id: i) }",
                             "func f() async { let p = FreeCatalogProvider.shared\n  _ = try await p.item(id: i) }"].map(Self.view)
            try Fence.eachFile(try Tree.shared.sources(), offenders: offenders, rule: Self.providerAwaits)
            let loader = Self.view("func f() async { _ = await LibriVoxCoverLoader.hiresCover(forItemId: i) }")
            #expect(try Self.providerAwaits(loader).isEmpty, "waiting for a loader counts")
        }

        /// The detail is asked of the source its id names, through the
        /// router, so a witness can answer for it.
        private static func namedFetches(_ file: TreeFile) -> [String] {
            guard file.text.contains("fetchItemDetail") else { return [] }
            let code = ViewScan.joined(file.text)
            let aliases = code.matches(of: #/\b(?:let|var)\s+(\w+)\s*=\s*FreeCatalogProvider\.shared\b(?!\.)/#.wordBoundaryKind(.simple)).map { String($0.output.1) }
            return (["FreeCatalogProvider.shared"] + aliases).filter { code.contains("\($0).fetchItemDetail(") }
                .map { "a detail is fetched at \($0)" }
        }

        @Test("nobody fetches a detail of the catalogue by the catalogue's name")
        func nobodyFetchesACatalogDetailByName() throws {
            let offenders = ["try await FreeCatalogProvider.shared.fetchItemDetail(itemId: i)",
                             "let provider = FreeCatalogProvider.shared\n_ = try? await provider.fetchItemDetail(itemId: i)",
                             "FreeCatalogProvider.shared // why\n    .fetchItemDetail(itemId: i)"]
                .map { TreeFile(path: "Sources/X.swift", text: $0) }
            let files = try Tree.shared.sources().filter { $0.name != "FreeCatalogProvider.swift" }
            Fence.eachFile(files, offenders: offenders, rule: Self.namedFetches)
            let routed = TreeFile(path: "Sources/X.swift", text: "try await router.provider(i).fetchItemDetail(itemId: i)")
            #expect(Self.namedFetches(routed).isEmpty)
        }
    }
}
