// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// The list of all documents, which a release asks for one by one
    /// (`scripts/lauf.sh dokumente`): complete, and without an entry too many.
    @Suite struct DocumentListFenceTests {
        static let list = "docs/documents.txt"
        static let kinds: Set<String> = ["nutzer", "technik", "recht", "haus"]
        static let textForms: Set<String> = ["md", "markdown", "rst", "txt", "rtf", "pdf", "doc", "docx", "odt", "htm", "html"]
        static let legalNames = ["LICENSE", "LICENCE", "COPYING", "NOTICE", "COPYRIGHT"]

        /// A document is a file made to be read as a page: a text form, a
        /// licence by its name, and the script of the site, which carries the
        /// words of its page. No document is what a test or a script reads (below
        /// a folder of tests or `scripts/`), and what git leaves out by its name
        /// (`.local.`).
        static func isDocument(_ path: String) -> Bool {
            let parts = path.split(separator: "/").map(String.init)
            guard let name = parts.last, !name.contains(".local.") else { return false }
            let folders = parts.dropLast()
            let form = (name as NSString).pathExtension.lowercased()
            if folders.first == "site", form == "js" { return true }
            if form.isEmpty || form == "txt", legalNames.contains(where: { name.uppercased().hasPrefix($0) }) { return true }
            if form == "txt", folders.first == "scripts" { return false }
            return textForms.contains(form) && !folders.contains { $0 == "Tests" || $0 == "MaerTests" || $0 == "MaerUITests" }
        }

        /// What the list says that the files of the tree do not, both ways.
        static func findings(list: String, paths: [String]) -> [String] {
            let documents = Set(paths.filter(isDocument))
            var out: [String] = []
            var named: Set<String> = []
            for line in list.split(separator: "\n") where !line.hasPrefix("#") {
                let halves = line.split(separator: " ", maxSplits: 1).map(String.init)
                guard halves.count == 2 else { out.append("no kind and path: \(line)"); continue }
                let (kind, path) = (halves[0], halves[1])
                if !kinds.contains(kind) { out.append("no kind \(kind): \(path)") }
                if !named.insert(path).inserted { out.append("listed twice: \(path)") }
                if !paths.contains(path) {
                    out.append("listed without a file: \(path)")
                } else if !documents.contains(path) {
                    out.append("listed and no document: \(path)")
                }
            }
            return out + documents.subtracting(named).sorted().map { "not in the list: \($0)" }
        }

        @Test("every document stands in the list with its kind, and every entry is a document of the tree")
        func theListIsWhole() throws {
            let list = try Tree.shared.file(Self.list)
            let files = Tree.shared.paths.filter { $0 != Self.list }.map { TreeFile(path: $0, text: "") } + [list]
            Fence.wholeSet(files, offenders: [
                .planted("", at: "docs/new-page.md"),
                .planted("", at: "NOTICE"),
                list.replacing("nutzer README.md\n", with: ""),
                list.appending("\nhaus docs/gone.md\n"),
                list.appending("\nhaus Maer.xcodeproj/project.pbxproj\n"),
                list.appending("\nhaus README.md\n"),
                list.replacing("recht LICENSE\n", with: "law LICENSE\n"),
            ]) { files in
                guard let text = files.first(where: { $0.path == Self.list })?.text else { return ["no list"] }
                return Self.findings(list: text, paths: files.map(\.path))
            }
        }

        @Test("the rule says what a document is by the path alone")
        func theRule() {
            for path in ["README.md", "docs/a/B.MD", "LICENSE", "LICENSE-ADDITIONAL-TERMS", "tools/x/README.md", "site/l/l.js",
                         "site/l/index.html", "docs/store.txt", "Sources/Help/guide.html", "docs/terms.pdf"] {
                #expect(Self.isDocument(path), "\(path)")
            }
            for path in ["scripts/lauf/karte.txt", "MaerTests/Fixtures/WireCorpus/portal.html", "tools/fences/Tests/a.txt", "CLAUDE.local.md",
                         "docs/l10n/terms.csv", "docs/maer-sync-contract.sha256", "Sources/Localizable.xcstrings", "Sources/Models/LicenseLine.swift",
                         "site/l/l.css", "tools/x/run.js"] {
                #expect(!Self.isDocument(path), "\(path)")
            }
        }
    }
}
