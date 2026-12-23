// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

/// The ways a fence holds its rule: file by file, over the whole set, as a
/// stock of counted sites, and (`OneDecision`) as a decision that falls in
/// one function. Each makes the three promises a fence
/// needs: over no file it is red, over the tree it names every finding, and
/// a deliberate offender proves that it can turn red. A rule answers what
/// breaks it; an empty answer is a kept rule.
enum Fence {
    /// A rule that judges each file by itself. Every offender must break it.
    static func eachFile(_ files: [TreeFile], offenders: [TreeFile],
                         sourceLocation: SourceLocation = #_sourceLocation,
                         rule: (TreeFile) throws -> [String]) rethrows {
        #expect(!files.isEmpty, "the fence read no file", sourceLocation: sourceLocation)
        #expect(!offenders.isEmpty, "a fence without an offender proves nothing", sourceLocation: sourceLocation)
        var found: [String] = []
        for file in files { found += try rule(file).map { "\(file.path): \($0)" } }
        #expect(found.isEmpty, "\(found.count) findings: \(found)", sourceLocation: sourceLocation)
        for offender in offenders {
            let torn = try rule(offender)
            #expect(!torn.isEmpty, "the offender in \(offender.path) passes: the fence cannot turn red", sourceLocation: sourceLocation)
        }
    }

    /// A rule that needs its files together (two languages, a stock, a
    /// contract against the code). Each offender takes the place of the file
    /// with its path, or joins the set, and must bring a finding of its own.
    static func wholeSet(_ files: [TreeFile], offenders: [TreeFile],
                         sourceLocation: SourceLocation = #_sourceLocation,
                         rule: ([TreeFile]) throws -> [String]) rethrows {
        #expect(!files.isEmpty, "the fence read no file", sourceLocation: sourceLocation)
        #expect(!offenders.isEmpty, "a fence without an offender proves nothing", sourceLocation: sourceLocation)
        let found = try rule(files)
        #expect(found.isEmpty, "\(found.count) findings: \(found)", sourceLocation: sourceLocation)
        for offender in offenders {
            let torn = try rule(files.filter { $0.path != offender.path } + [offender])
            #expect(!Set(torn).subtracting(found).isEmpty, "the offender in \(offender.path) passes: the fence cannot turn red",
                    sourceLocation: sourceLocation)
        }
    }

    /// A rule that counts its sites per file name against a stock, in both
    /// directions (`StockDrift`): a new site is red, and so is an entry above
    /// the count or of a file that is gone. An offender that shows a new form
    /// is planted at a path of its own or appended to the real file: one that
    /// takes the place of a file with a stock lowers its count, and that alone
    /// is a finding, whether or not the form was seen.
    static func stock(_ files: [TreeFile], _ stock: [String: Int], offenders: [TreeFile],
                      sourceLocation: SourceLocation = #_sourceLocation,
                      sites: (TreeFile) throws -> Int) rethrows {
        try self.stock(files, keyed: stock, offenders: offenders, sourceLocation: sourceLocation) { file in
            [file.name: try sites(file)]
        }
    }

    /// The same for a stock with keys of its own, such as a file and what
    /// was found in it. Each file is counted once, however many offenders
    /// there are.
    static func stock(_ files: [TreeFile], keyed stock: [String: Int], offenders: [TreeFile],
                      sourceLocation: SourceLocation = #_sourceLocation,
                      counts: (TreeFile) throws -> [String: Int]) rethrows {
        var known: [ObjectIdentifier: [String: Int]] = [:]
        try wholeSet(files, offenders: offenders, sourceLocation: sourceLocation) { files in
            var total: [String: Int] = [:]
            for file in files {
                let one: [String: Int]
                if let counted = known[ObjectIdentifier(file)] { one = counted } else { one = try counts(file) }
                known[ObjectIdentifier(file)] = one
                total.merge(one, uniquingKeysWith: +)
            }
            return StockDrift.findings(counts: total, stock: stock)
        }
    }
}

extension TreeFile {
    /// A file made up for a probe, a view when nothing else is said.
    static func planted(_ text: String, at path: String = "Sources/Views/Planted.swift") -> TreeFile {
        TreeFile(path: path, text: text)
    }
}

/// The fences over documents, readmes, changelog and site, also where they
/// compare them with the sources: the gate of a commit that changes a text
/// (`swift test --filter TextGate`).
@Suite enum TextGate {}

/// The fences over the sources alone.
@Suite enum SourceFences {}
