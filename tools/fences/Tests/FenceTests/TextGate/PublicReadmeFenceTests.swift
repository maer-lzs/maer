// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// The names that stand nowhere in the repository except where the law wants
/// them, and the search for them. This file carries the list and the planted
/// lines, so it is the one file of this package the fences leave out; the
/// commit hook reads `roleNames` from here as text.
enum RoleNames {
    /// Each is searched as written and in capitals. Not blind to case: some
    /// are ordinary words in lower case.
    static let roleNames = ["Laurenz", "Momo", "Pie", "Takt", "Wache", "fable", "Fable"]

    /// The names without the owner's, for the places where only the owner
    /// may stand: a copyright line and the licence text.
    static let agentNames = ["Momo", "Pie", "Takt", "Wache", "fable", "Fable"]

    /// The inflections that occur: plain, genitive, a bare apostrophe and the
    /// English possessive, with the typewriter and the typographic apostrophe.
    static let endings = ["", "s", "'", "\u{2019}", "'s", "\u{2019}s"]

    /// A name in lower case followed by one of these names a branch or an
    /// account.
    static let channelSuffixes = ["-bot", "-auftraege", "-berichte"]

    /// The disclosure of the AI models names a product that shares a name. It
    /// is exempt from its marker to the closing bracket and no further.
    static let exemptSpans = [(start: "Anthropic Claude", end: ")")]

    /// Two of the names are ordinary words of the project: a cadence and a
    /// guard. The word is the thing as the tail of a compound or behind a
    /// determiner, and the name everywhere else. The list of the thing's
    /// shapes is closed; one of the name's places would never be.
    static let determiners: Set<String> = [
        "der", "die", "das", "dem", "den", "des", "ein", "eine", "einen", "einem", "eines",
        "kein", "keine", "keinen", "keinem", "sein", "seine", "seinen", "seinem",
        "ihr", "ihre", "ihren", "ihrem", "jeden", "jedem", "im", "vom", "zum", "beim",
    ]
    static let guardDeterminers = determiners.union(["diese", "dieser", "diesem", "dieses", "dieselbe", "derselben", "denselben"])

    static func isThing(before: Substring, determiners: Set<String>) -> Bool {
        if before.last == "-", before.dropLast().last?.isLetter == true { return true }
        return before.lowercased().split(whereSeparator: { !$0.isLetter }).suffix(2).contains { determiners.contains(String($0)) }
    }

    /// A copyright line is known by its shape, the word and a year, never by
    /// one year or one spelling.
    static func isCopyrightNotice(_ line: String) -> Bool {
        line.lowercased().contains("copyright") && line.contains(#/[0-9]{4}/#)
    }

    /// Every name that stands on this line, in the form it was found.
    static func hits(in line: String, names: [String] = roleNames) -> [String] {
        // Every form contains its name in some case, and almost no line does.
        let lowered = line.lowercased()
        guard names.contains(where: { lowered.contains($0.lowercased()) }) else { return [] }
        var text = line
        var hits: [String] = []
        if isCopyrightNotice(line), let word = text.range(of: "copyright", options: .caseInsensitive) {
            // The formula names the owner to the end of the line; nobody else.
            hits += Self.hits(in: String(text[word.upperBound...]), names: names.filter { agentNames.contains($0) })
            text = String(text[..<word.lowerBound])
        }
        for span in exemptSpans { text = blanked(from: span.start, to: span.end, in: text) }
        for name in names {
            for suffix in channelSuffixes {
                let account = name.lowercased() + suffix
                if !hits.contains(account), !standingAlone(account, in: text).isEmpty { hits.append(account) }
            }
        }
        // Two names share their capitals, so each form is measured once.
        var measured = Set<String>()
        for name in names {
            for ending in endings {
                for form in [name + ending, (name + ending).uppercased()] where measured.insert(form).inserted {
                    let found = standingAlone(form, in: text).contains { place in
                        let before = text[..<place]
                        if name == "Takt", ["", "s"].contains(ending) { return !isThing(before: before, determiners: determiners) }
                        if name == "Wache", ending.isEmpty { return !isThing(before: before, determiners: guardDeterminers) }
                        return true
                    }
                    if found { hits.append(form) }
                }
            }
        }
        return hits
    }

    /// Every span from `start` to the first `end` behind it as spaces; an
    /// unclosed one runs to the end of the line.
    static func blanked(from start: String, to end: String, in text: String) -> String {
        var result = text
        while let opening = result.range(of: start) {
            let closing = result[opening.upperBound...].range(of: end)?.upperBound ?? result.endIndex
            let width = result.distance(from: opening.lowerBound, to: closing)
            result.replaceSubrange(opening.lowerBound..<closing, with: String(repeating: " ", count: width))
        }
        return result
    }

    /// Every place where the form stands alone: no letter touches it, or the
    /// case changes from lower to upper there, as inside an identifier.
    static func standingAlone(_ form: String, in text: String) -> [String.Index] {
        var found: [String.Index] = []
        var search = text[...]
        while let range = search.range(of: form) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let opens = before.map { !$0.isLetter || ($0.isLowercase && form.first?.isUppercase == true) } ?? true
            let closes = after.map { !$0.isLetter || (form.last?.isLowercase == true && $0.isUppercase) } ?? true
            if opens && closes { found.append(range.lowerBound) }
            search = text[range.upperBound...]
        }
        return found
    }

    /// The findings of a file, each with its line.
    static func findings(in file: TreeFile, names: [String] = roleNames) -> [String] {
        // One search over the file finds the few lines worth a closer look.
        let lowered = file.text.lowercased()
        let places = names.flatMap { lowered.ranges(of: $0.lowercased()).map(\.lowerBound) }.sorted()
        var suspects: [Int] = []
        var (line, read) = (0, lowered.startIndex)
        for place in places {
            line += lowered.utf8[read..<place].count { $0 == 10 }
            read = place
            if suspects.last != line { suspects.append(line) }
        }
        return suspects.flatMap { number in hits(in: file.lines[number], names: names).map { "line \(number + 1) \($0)" } }
    }

    /// Files that carry the names as data of a fence, by their last component.
    static let carriers: Set<String> = ["ProjectFileIntegrityTests.swift", "PublicReadmeFenceTests.swift",
                                        "CommentReader.swift", "CommentFenceTests.swift"]

    /// The files beside the app that carry prose of ours. Foreign test data
    /// (`opml`, `xml`, `db`) stays out by its extension.
    static func workshop() throws -> [TreeFile] {
        try Tree.shared.files(in: ["docs", "tools", "scripts", "MaerTests"],
                              extensions: ["swift", "py", "sh", "md", "json", "txt", "plist", "html"])
            .filter { !carriers.contains($0.name) }
    }

    /// The licence text must name its licensor; the other names stay out there too.
    static let licenceDocuments: Set<String> = ["docs/EULA.md"]
}

extension TextGate {
    @Suite struct RoleNameFenceTests {
        private static let planted = "\nmeasured by Momo\n"

        @Test("the readmes and their detail pages name no role")
        func thePublicTextsNameNoRole() throws {
            let files = try Tree.shared.files(PublicTexts.surface)
            Fence.eachFile(files, offenders: [files[0].appending(Self.planted)]) { RoleNames.findings(in: $0) }
        }

        @Test("documents, tools, scripts and tests name no role, the licence text only the licensor")
        func theWorkshopNamesNoRole() throws {
            let licence = try Tree.shared.file("docs/EULA.md")
            let inventory = try Tree.shared.file("docs/components.md")
            Fence.eachFile(try RoleNames.workshop(),
                           offenders: [licence.appending(Self.planted), inventory.appending("\nas Laurenz said\n")]) { file in
                RoleNames.findings(in: file, names: RoleNames.licenceDocuments.contains(file.path) ? RoleNames.agentNames : RoleNames.roleNames)
            }
        }

        @Test("the sources name nobody outside the copyright line")
        func theSourcesNameNobody() throws {
            let files = try Tree.shared.shipped()
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/X.swift", text: "// Copyright (C) 2026 Laurenz\n// as Laurenz said")]) {
                RoleNames.findings(in: $0)
            }
        }

        /// Words an open count finds that are no name: an English noun, two
        /// forms of the cadence, two given names in test data. Each must
        /// still stand in the tree.
        static let ordinaryWords: Set<String> = ["piece", "pieces", "Piece", "Takte", "Taktung", "Pietro", "Pierpont"]

        /// Words that are data of one file, with their count there.
        static let fileExceptions: [String: (count: Int, reason: String)] = [
            "MaerTests/Fixtures/Shared/navidrome/kennungen.json PIeBG4shkcM": (2, "a random identifier measured at a server"),
        ]

        /// Every word that begins with a name in any case, at a word's start
        /// or where the case changes inside an identifier.
        static func openCount(in text: String) throws -> [String] {
            let pattern = "(?:(?<![A-Za-z0-9])|(?-i:(?<=[a-z])(?=[A-Z])))(?:" + RoleNames.roleNames.joined(separator: "|") + ")\\w*"
            let regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                Range(match.range, in: text).map { String(text[$0]) }
            }
        }

        /// The search above and a count blind to case must not disagree
        /// without a word: what only the count finds is an ordinary word or
        /// a named datum, or a spelling the search does not know.
        @Test("an open count finds nothing that the search does not know")
        func theOpenCountAgrees() throws {
            #expect(try Self.openCount(in: "MOMOS INVARIANTE, one piece, die Taktung") == ["MOMOS", "piece", "Taktung"])
            #expect(try Self.openCount(in: "APP_FABLE appFable") == ["FABLE", "Fable"])
            #expect(try Self.openCount(in: "LAURENZ_FIXTURES") == ["LAURENZ_FIXTURES"])
            let files = try Tree.shared.files(PublicTexts.readmes) + RoleNames.workshop() + Tree.shared.shipped()
            try Fence.wholeSet(files, offenders: [TreeFile(path: "docs/x.md", text: "a Momology")]) { files in
                var unknown: [String] = []
                var ordinary = Set<String>()
                var exceptions: [String: Int] = [:]
                for file in files {
                    for word in try Self.openCount(in: file.text) where RoleNames.hits(in: word).isEmpty {
                        if Self.ordinaryWords.contains(word) {
                            ordinary.insert(word)
                        } else if Self.fileExceptions["\(file.path) \(word)"] != nil {
                            exceptions["\(file.path) \(word)", default: 0] += 1
                        } else {
                            unknown.append("\(file.path) \(word)")
                        }
                    }
                }
                return unknown + StockDrift.findings(counts: exceptions, stock: Self.fileExceptions.mapValues(\.count))
                    + Self.ordinaryWords.subtracting(ordinary).sorted().map { "the ordinary word \($0) stands nowhere" }
            }
        }

        @Test("every inflection, spelling and account of a name is found", arguments: [
            "- 9/9 endpoints clean (Takt's matrix)", "- 9/9 Endpunkte sauber (Takts Matrix)",
            "auf Laurenz' Wort", "ENTSCHEID Laurenz, und er bindet", "ein Laurenz-Entscheid", "Laurenz\u{2019} Wort",
            "Momos Messung", "das Momo-GO liegt vor", "Momo's own probe", "**MOMOS INVARIANTE ERFUELLT**",
            "Pies Regelkarte, Zeile 1", "fables Zaun misst die Gestalt", "Takt\u{2019}s matrix",
            "die Berichte liegen auf fable-berichte", "der Zugang heisst momo-bot",
            "// Copyright (C) 2026 Laurenz Schröder, gemessen von Momo", "die Modelle (Opus, Sonnet and Fable)",
            "Anthropic Claude (Opus, Sonnet and Fable), plus local models, gemeldet an Momo",
            "Takt-Tore aktiv vorgefuehrt", "# Takt gate: nothing measured", "sind Linter-Luecken, an Takt gemeldet",
            "(Wache-Paket W1: die angefangene Musik)", "**Wache-Fixtures** liegen bei den Zeugen", "Wache hat gemeldet",
        ])
        func aNameIsFound(line: String) {
            #expect(!RoleNames.hits(in: line).isEmpty)
        }

        @Test("an ordinary word, the cadence, the guard and the licence formula are no name", arguments: [
            "ein Beispiel, das nichts beweist", "der Spiegel der Ablage", "die Datei wird kopiert", "eine Kopie neben dem Original",
            "one Piece of the answer", "SPIELT die naechste Folge ab", "weiterhin ueber die KOPIE.", "git.example.test/laurenz/maer-sync",
            "ein Kontakt hier", "ein KONTAKT hier", "ein SPIELPLAN hier", "ein Pier hier", "ein PIER hier",
            "// Copyright (C) 2026 Laurenz Schröder", "Copyright (c) 2031 Laurenz",
            "support from AI: Anthropic Claude (Opus, Sonnet and Fable), plus local models", "Anthropic Claude (Opus, Sonnet und Fable)",
            "Der Nachlade-Takt haengt am selben Tageswechsel", "Tick im 60-s-Takt; Phasenwechsel im 5-s-Tick",
            "der Takt kommt vom Traeger", "kein eigener Takt, gemessen wird am Wirt", "Und der taegliche Takt bleibt",
            "waere still auf ihren eigenen Takt gefallen", "im Takt von 1 bis 3 s", "die Taktung der Anfragen", "Queue-Takt beziffert",
            "/// Die Wache kostete mehr", "kein Griff an eine Wache", "an dieser Wache", "die grobe Wache", "dieselbe Wache wie im Traeger",
            "die Echo-Wache haelt die Stempel", "Die WACHE gegen Fremdbilder.",
        ])
        func aWordIsNoName(line: String) {
            #expect(RoleNames.hits(in: line) == [])
        }

        @Test("a line with several names gives each in the form it stands")
        func theFormsAreNamed() {
            #expect(RoleNames.hits(in: "/// the account momo-bot and pie-berichte") == ["momo-bot", "pie-berichte"])
            #expect(RoleNames.hits(in: "// Copyright (C) 2026 Laurenz Schröder, gemessen von Momo") == ["Momo"])
            #expect(Set(RoleNames.hits(in: "// Pies Messung und MOMO und Takts Fund")) == ["Pies", "MOMO", "Takts"])
        }

        @Test("a name is found inside an identifier: camel case on either side, capitals, underscore", arguments: RoleNames.roleNames)
        func aNameInAnIdentifierIsFound(name: String) {
            let capital = name.prefix(1).uppercased() + name.dropFirst()
            for form in ["app" + capital, name + "Tests", name.uppercased() + "_FIXTURES", "APP_" + name.uppercased(),
                         "app" + name.uppercased(), name + "_x", "x_" + name] {
                #expect(!RoleNames.hits(in: "let value = \(form)").isEmpty, "\(form)")
            }
        }

        @Test("a copyright line is known by its shape in every year, a sentence about copyright is none")
        func theCopyrightShape() {
            #expect(RoleNames.isCopyrightNotice("Copyright (c) 2007 Free Software Foundation"))
            #expect(RoleNames.isCopyrightNotice("# copyright 2031 someone else"))
            #expect(!RoleNames.isCopyrightNotice("der Abschnitt ueber Copyright und Lizenz"))
        }
    }
}
