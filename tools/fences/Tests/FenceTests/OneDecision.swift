// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// A decision that falls in one function: the function that makes it, the
/// files that ask it, and the forms in which a file would make it by itself.
///
///     static let runningTime = OneDecision(
///         "PlaylistPresentation.knownSeconds(", in: "Sources/Models/PlaylistPresentation.swift",
///         askedIn: ["Sources/Views/Music/PlaylistCard.swift": ["PlaylistPresentation.knownSeconds(tracks)"]],
///         beside: [(#"durationSeconds: (?!PlaylistPresentation\.knownSeconds\(|nil\b)"#, "durationSeconds: 0")])
///
///     @Test("a running time is decided in one function")
///     func theRunningTime() throws { try Fence.decision(Self.runningTime, in: Tree.shared.sources()) }
///
/// The table holds each call whole, so a caller that hands over a fixed value,
/// throws the answer away or no longer asks is red. A receiver that is always
/// the same belongs into `call` (`store.edit(`), or another one passes.
///
/// Three things stay unseen, and only a model or an evaluated view shows
/// them: a local constant that carries the right name (`let feed = ""` before
/// the call), an answer bound to a name and not used, and what stands in a
/// closure behind the parenthesis.
struct OneDecision: Sendable {
    /// The call as the callers write it, up to its parenthesis, or on into
    /// its first label.
    let call: String
    /// The path of the file that holds the function.
    let home: String
    /// The calls of each other file, by path, whole as they stand, with every
    /// run of whitespace as one space; two that read the same stand twice.
    let askedIn: [String: [String]]
    /// The forms of the decision made elsewhere, read in the code with every
    /// run of whitespace as one space, each with a sample that has the form.
    let beside: [(form: Pattern, sample: String)]

    init(_ call: String, in home: String, askedIn: [String: [String]], beside: [(String, String)] = []) {
        self.call = call
        self.home = home
        self.askedIn = askedIn
        self.beside = beside.map { (Pattern($0.0), $0.1) }
    }

    /// How its home declares it: `func knownSeconds`, also when generic; an
    /// initializer (`Result(curated:`) as `init(curated`.
    var declaration: String {
        let last = call.split(separator: ".").last.map(String.init) ?? call
        let parts = last.split(separator: "(", omittingEmptySubsequences: false)
        guard let name = parts.first else { return last }
        guard name.first?.isUppercase == true else { return "func \(name)" }
        return "init(" + (parts.dropFirst().first ?? "").prefix { $0 != ":" }
    }

    /// The calls of a file, each whole up to the parenthesis that closes it;
    /// one whose answer is thrown away is marked.
    func calls(in file: TreeFile) -> [String] {
        let parts = file.squeezed.components(separatedBy: call)
        guard parts.count > 1, let paren = call.firstIndex(of: "(") else { return [] }
        let head = String(call[..<paren])
        let inside = String(call[paren...])
        return parts.indices.dropFirst().map { index in
            let rest = Array((inside + parts[index...].joined(separator: call)).utf8)
            let whole = SwiftBrackets.closing(rest, from: 0).map { head + String(decoding: rest[...$0], as: UTF8.self) }
                ?? call + " does not close"
            return throwsAway(parts[index - 1]) ? "_ = " + whole : whole
        }
    }

    /// Whether the code before a call ends in `_ = `, also with `try`,
    /// `await` or a receiver between them.
    private func throwsAway(_ before: String) -> Bool {
        var words = before.suffix(160).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let receiver = words.popLast() ?? ""
        guard receiver.isEmpty || receiver.hasSuffix(".") || call.hasPrefix(".") else { return false }
        while let last = words.last, ["try", "try?", "try!", "await"].contains(last) { words.removeLast() }
        return words.popLast() == "=" && words.last?.hasSuffix("_") == true
    }

    /// What one file has to do with the decision.
    struct Reading {
        /// Each call with its path, counted.
        var calls: [String: Int] = [:]
        var beside: [String] = []
    }

    func reading(of file: TreeFile) -> Reading {
        var reading = Reading()
        for one in calls(in: file) { reading.calls["\(file.path): \(one)", default: 0] += 1 }
        for (form, _) in beside {
            reading.beside += form.matches(in: file.squeezed).map { "\(file.path) decides by itself: \($0[0].prefix(80))" }
        }
        return reading
    }

    func findings(in files: [TreeFile]) throws -> [String] {
        try findings(in: files) { reading(of: $0) }
    }

    /// The same with a reader of its own, so a holder may keep what it read.
    func findings(in files: [TreeFile], reading: (TreeFile) -> Reading) throws -> [String] {
        var found: [String] = []
        let declared = try files.at(home).squeezed
        // A longer name that begins the same is another function.
        let forms = declaration.hasPrefix("init(") ? [declaration] : [declaration + "(", declaration + "<"]
        if !forms.contains(where: { declared.contains($0) }) { found.append("\(home) does not hold \(declaration)") }
        var counts: [String: Int] = [:]
        for file in files where file.path != home {
            let one = reading(file)
            counts.merge(one.calls, uniquingKeysWith: +)
            found += one.beside
        }
        var stock: [String: Int] = [:]
        for (path, calls) in askedIn { for one in calls { stock["\(path): \(one)", default: 0] += 1 } }
        return found + StockDrift.findings(counts: counts, stock: stock)
    }

    /// The faults the fence must see: the function gone from its home, each
    /// call with a fixed argument, with its answer thrown away and with a
    /// fixed value in its place, and each other form.
    func offenders(among files: [TreeFile]) throws -> [TreeFile] {
        var out = [try files.at(home).replacing(declaration, with: "gone")]
        let head = call.prefix { $0 != "(" }
        for (path, calls) in askedIn.sorted(by: { $0.key < $1.key }) {
            let file = try files.at(path)
            for one in Set(calls).sorted() {
                let marked = one.hasPrefix("_ = ")
                let plain = marked ? String(one.dropFirst(4)) : one
                for fault in ["\(head)(fixed)", "fixedValue"] + (marked ? [] : ["_ = \(plain)"]) {
                    out.append(TreeFile(path: path, text: file.squeezed.replacingOccurrences(of: plain, with: fault)))
                }
            }
        }
        for (index, form) in beside.enumerated() {
            out.append(TreeFile(path: "Sources/Views/Planted\(index).swift", text: form.sample))
        }
        return out
    }
}

extension Fence {
    /// Holds a decision in its one function. The offenders are made from the
    /// table, so a caller or a form that would not tear is red by itself.
    static func decision(_ decision: OneDecision, in files: [TreeFile],
                         sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(!decision.askedIn.isEmpty, "a decision nobody asks", sourceLocation: sourceLocation)
        // Each file is read once, however many offenders there are.
        var known: [ObjectIdentifier: OneDecision.Reading] = [:]
        try wholeSet(files, offenders: decision.offenders(among: files), sourceLocation: sourceLocation) { files in
            try decision.findings(in: files) { file in
                if let read = known[ObjectIdentifier(file)] { return read }
                let read = decision.reading(of: file)
                known[ObjectIdentifier(file)] = read
                return read
            }
        }
    }
}
