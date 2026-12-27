// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// The closures handed to a `Task`, to `addTask` or to one of the four
/// functions that open a group, read statement by statement: which local
/// `var` an `await` sets under a condition, and which is returned.
private enum TaskClosures {
    enum Block { case loop, other }

    struct Statement {
        /// The statement on one line; a closure inside it stands as `{}`.
        let text: String
        /// The blocks around it inside the closure, the nearest last.
        let blocks: [Block]
    }

    private static let head = #"(?:\bTask(?:\.(?:detached|immediate|immediateDetached))?(?:<[^{}()]*>)?|\.addTask(?:UnlessCancelled)?|\.addImmediateTask(?:UnlessCancelled)?|\bwith(?:Throwing)?(?:Discarding)?TaskGroup)\s*(?:\((?:[^(){}]|\((?:[^(){}]|\([^(){}]*\))*\))*\))?\s*\{"#
    /// What may stand before a statement on its line.
    private static let label = #"^(?:(?:case\b[^{}]*?|default|\w+):\s+)?"#
    private static let control = label + #"(?:if|else|for|while|repeat|do|catch|switch|guard|defer)\b"#
    private static let loop = label + #"(?:for|while|repeat)\b"#
    /// An `if` or a `switch` as a value: its branches belong to the statement.
    private static let value = #"(?:=|\breturn)\s*(?:if|switch)\b"#

    private static func has(_ pattern: String, _ text: String) -> Bool { CodeReader.count(pattern, in: text) > 0 }

    /// The findings of a text without comments, each with its line.
    static func findings(in code: String) -> [String] {
        guard code.contains("await") else { return [] }
        let expression = CodeReader.expression(head)
        return expression.matches(in: code, range: NSRange(code.startIndex..., in: code)).flatMap { match -> [String] in
            guard let range = Range(match.range, in: code) else { return [] }
            let line = CodeReader.lineNumber(of: range.lowerBound, in: code)
            let open = code.utf8.distance(from: code.startIndex, to: range.upperBound) - 1
            return returned(in: statements(Array(code.utf8), from: open)).map { "line \(line): the task returns \($0), a var an await sets under a condition" }
        }
    }

    /// The names a pattern binds: `x`, or each of `(x, y)`.
    private static func names(_ pattern: String, in text: String) -> [String] {
        CodeReader.groups(pattern, in: text).flatMap { groups in
            (groups[1].isEmpty ? groups[2] : groups[1]).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    /// The vars of the closure that an await sets under a condition and that
    /// are returned, alone or inside a tuple. The value may come from the
    /// await in the line or from a name an await gave before it; the answer
    /// of a group (`next()`) held. A var set in a loop, one set without a
    /// condition and one declared as an optional held too.
    private static func returned(in statements: [Statement]) -> [String] {
        let vars = statements.flatMap { names(#"^(?:@\w+\s+)*var\s+(?:\(([^)]*)\)|(\w+)(?!\s*:[^=]*\?\s*(?:=|$))\b)"#, in: $0.text) }
        let answers = statements.flatMap { names(#"\b(?:let|var)\s+(?:\(([^)]*)\)|(\w+))[^=,]*=(?!=)(?![^,]*\.next\()[^,]*\bawait\b"#, in: $0.text) }
        let source = "(?:" + (["await"] + Set(answers).subtracting(vars).sorted()).joined(separator: "|") + ")"
        return Set(vars).sorted().filter { name in
            let member = #"(?:[?!]?\.\w+|\[[^\]]*\]|[?!])*"#
            let sets = [label + #"\#(name)\b\#(member)\s*(?:\?\?|[-+*/%&|])?=(?!=).*(?<!\.)\b\#(source)\b"#,
                        label + #"\([^()]*\b\#(name)\b[^()]*\)\s*=(?!=).*(?<!\.)\b\#(source)\b"#]
            return statements.contains { returns(name, in: $0.text) } && statements.contains { statement in
                let conditional = !statement.blocks.isEmpty || has(value, statement.text)
                return conditional && !statement.blocks.contains(.loop) && sets.contains { has($0, statement.text) }
            }
        }
    }

    /// Whether the statement returns the var itself or a tuple that holds
    /// it, with or without a label. A case, a member and an operator held.
    private static func returns(_ name: String, in text: String) -> Bool {
        guard let value = CodeReader.groups(label + #"return\s+(.+)$"#, in: text).first?[1] else { return false }
        if value == name { return true }
        guard value.hasPrefix("("), value.hasSuffix(")") else { return false }
        var parts = [""]
        var depth = 0
        for char in value.dropFirst().dropLast() {
            if "([{".contains(char) { depth += 1 }
            if ")]}".contains(char) { depth -= 1 }
            if depth < 0 { return false }
            if depth == 0, char == "," { parts.append("") } else { parts[parts.count - 1].append(char) }
        }
        return parts.count > 1 && parts.contains { has(#"^\s*(?:\w+\s*:\s*)?\#(name)\s*$"#, $0) }
    }

    /// The statements of the closure whose brace stands at `open`. A closure
    /// inside it has a body of its own and is left out.
    static func statements(_ bytes: [UInt8], from open: Int) -> [Statement] {
        var out: [Statement] = []
        var blocks: [Block] = []
        var text: [UInt8] = []
        var brackets = 0
        var index = open + 1
        /// The statement so far, without the signature of the closure.
        func soFar() -> String {
            let line = String(decoding: text, as: UTF8.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard out.isEmpty, blocks.isEmpty, !has(control, line), let signature = line.range(of: #"^.*?\bin\b\s*"#, options: .regularExpression) else { return line }
            return String(line[signature.upperBound...])
        }
        func end() {
            let line = soFar()
            if !line.isEmpty { out.append(Statement(text: line, blocks: blocks)) }
            (text, brackets) = ([], 0)
        }
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "\""):
                // A text says nothing here, and a brace in it opens nothing.
                index += 1
                while index < bytes.count, bytes[index] != byte { index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1 }
                text += Array("\"\"".utf8)
            case UInt8(ascii: "("), UInt8(ascii: "["):
                brackets += 1
                text.append(byte)
            case UInt8(ascii: ")"), UInt8(ascii: "]"):
                brackets -= 1
                text.append(byte)
            case UInt8(ascii: "{"):
                let line = soFar()
                guard let close = SwiftBrackets.closing(bytes, from: index) else { return out }
                if brackets == 0, has(control, line) {
                    let block: Block = has(loop, line) ? .loop : .other
                    end()
                    blocks.append(block)
                } else {
                    text += has(value, line) ? Array(bytes[index...close]) : Array("{}".utf8)
                    index = close
                }
            case UInt8(ascii: "}"):
                end()
                if blocks.isEmpty { return out }
                blocks.removeLast()
            case UInt8(ascii: ";"):
                end()
            case UInt8(ascii: "\n"):
                if brackets <= 0, !goesOn(text, then: bytes[(index + 1)...]) { end() } else { text.append(byte) }
            default:
                text.append(byte)
            }
            index += 1
        }
        return out
    }

    /// Whether a statement goes on behind a line break: the line ends in an
    /// operator, or the next one begins with one or with `else`.
    private static func goesOn(_ text: [UInt8], then rest: ArraySlice<UInt8>) -> Bool {
        let space = Set(" \t\n\r".utf8)
        if let last = text.last(where: { !space.contains($0) }), "=,+-*/&|?:".utf8.contains(last) { return true }
        let next = rest.drop { space.contains($0) }.prefix(5)
        return next.first.map { ".?:&|+=".utf8.contains($0) } ?? false || next.starts(with: "else ".utf8)
    }
}

extension SourceFences {
    /// The optimizer of Swift 6.4 breaks a closure of a `Task`, of
    /// `addTask` or of `withTaskGroup` itself that returns a local `var` an
    /// `await` sets under a condition (Swift issues 92698, 93209, 95520):
    /// the app ends, every time, and a debug build may never show it.
    /// Measured with `-O`, the first forms on iOS 18.6 and 27, twenty runs
    /// each, the later ones on the Mac, five each. It breaks whether the
    /// var first holds the answer of an await or is empty, for a list, a
    /// word and a struct, returned alone or inside a tuple.
    ///
    /// Whole stay, and are free here: the same body in a function the task
    /// calls, `let` values, two returns, a var that is not returned, one
    /// returned inside a case or by a member, an optional, a var set
    /// without a condition or in a loop, the answers of a group gathered in
    /// its body, and the closure handed to a function of our own inside the
    /// task.
    ///
    /// The rule is wider than the fault where the source does not tell them
    /// apart: an optional whose type is not written counts, and so does a
    /// condition of any kind (`do`, `switch`), of which `if` was measured.
    ///
    /// The app and the widgets are built with `-Xllvm
    /// -dse-memoryssa-scanlimit=0`, which cured every broken form measured
    /// (`ProjectFenceTests`, `scripts/optimizer-probe.py`). This fence and
    /// the one for tuples stay all the same: the setting is an inner switch
    /// of the compiler that a new Xcode may drop or no longer heed, and the
    /// tests are built without it.
    @Suite struct TaskClosureFormFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/X.swift", text: text) }

        private static func findings(_ file: TreeFile) -> [String] { TaskClosures.findings(in: file.uncommented) }

        /// The forms that ended the program.
        static let breaking = [
            // The var holds an answer, a condition sets it again.
            "let r = await Task { () async -> [Book] in var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return x }.value",
            "group.addTask {\n    var x = (try? await list(3)) ?? []\n    if c { x = (try? await list(5)) ?? [] }\n    return x\n}",
            // The var is empty first.
            "Task { () async -> [Book] in\n    var x: [Book] = []\n    if c {\n        x = (try? await list(5)) ?? []\n    }\n    return x\n}",
            // Inside a returned tuple.
            "Task { () async -> ([Book], Int) in var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return (x, 1) }",
            // A word and a struct, the struct from a name the condition binds.
            "group.addTask { var x = \"\"; if c { x = await word(2) }; return x }",
            "Task { () async -> Book in var x = Book(id: 0, title: \"none\"); if c, let b = try? await list(1).first { x = b }; return x }",
            // The body of the group itself.
            "await withTaskGroup(of: Int.self) { g -> [Book] in g.addTask { 1 }; for await _ in g {}; var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return x }",
        ]

        /// The same forms as the app might write them.
        static let written = [
            "Task.detached(priority: .utility) { [weak self] in\n    var x: [Book] = []\n    if let self, c {\n        x = await self.list(5)\n    }\n    return x\n}",
            "group.addTask(priority: .background) { @MainActor in\n    var x = [Book]()\n    do { x = try await list(5) } catch { log(error) }\n    return x\n}",
            "Task<[Book], Never> {\n    var x: [Book] = []\n    if a,\n       let b = c {\n        x +=\n            await list(b)\n    }\n    return x\n}",
            "Task {\n    var (x, y) = ([Book](), 0)\n    if c { (x, y) = await pair(5) }\n    return x\n}",
            "Task {\n    var x: [Book] = []\n    switch kind {\n    case .long: x = await list(5)\n    default: break\n    }\n    return x\n}",
            "try await withThrowingTaskGroup(of: (Int, [Book]?).self, returning: [Book].self) { group in\n    var x: [Book] = []\n    if c { x = try await list(5) }\n    return x\n}",
            "await withDiscardingTaskGroup { group in\n    var x: [Book] = []\n    if c { x = await list(5) }\n    return x\n}",
            "try await withThrowingDiscardingTaskGroup(returning: [Book].self) { group in\n    var x: [Book] = []\n    if c { x = await list(5) }\n    return x\n}",
            "group.addTask {\n    var x: [Book] = []\n    if c { x = await list(5) }\n    return (\n        books: x,\n        total: names[0, default: 1])\n}",
            "Task {\n    let found = await list(5)\n    var x: [Book] = []\n    if c { x = found }\n    return x\n}",
            "Task {\n    var x: [Book] = []\n    x = if c { await list(5) } else { [] }\n    return x\n}",
            "Task {\n    let text = \"}\"\n    var x = Page(text)\n    if c { x.books = await list(5) }\n    return x\n}",
            "group.addTask {\n    await gate.wait()\n    let names = books.map { $0.title }\n    var x = names\n    if c { x = await titles() }\n    return x\n}",
        ]

        /// The neighbours that held in every run.
        static let whole = [
            "func word(_ c: Bool) async -> [Book] { var x = await list(3); if c { x = await list(5) }; return x }\nTask { await word(c) }",
            "group.addTask { await word(c) }",
            "async let a = word(c)",
            "Task { () async -> [Book] in let a = await list(3); let b = c ? await list(5) : a; return b }",
            "Task { () async -> [Book] in let x = await list(3); if c { return await list(5) }; return x }",
            "Task { () async -> [Book] in var x: [Book] = []; for i in 1...3 { let h = await list(i); x += h; if c { break } }; return x }",
            "Task { () async -> [Book] in var x: [Book] = []; for i in 1...3 where x.isEmpty || c { x = await list(i) }; return x }",
            "Task { var x: [Book]?; for i in 1...2 where x == nil || c { x = try? await list(i) }; await box.put(x?.count ?? -1) }",
            "Task { var x: [Book] = []; if c { x = await list(5) }; await box.put(x.count) }",
            "group.addTask {\n    let (books, reason) = await attempt { () -> [Book] in\n        var x: [Book] = []\n        if let all = try await every(x) { x = all }\n        return x\n    }\n    return .books(books, reason)\n}",
            "group.addTask {\n    let (books, reason) = await attempt {\n        var x = try await list(3)\n        if c { x = try await list(5) }\n        return x\n    }\n    return .books(books, reason)\n}",
            "Task { () async -> [Book] in var x: [Book] = []; for i in 1...2 { if c { x = await list(i) } }; return x }",
            // Inside a case, by a member, an optional, without a condition.
            "Task { var x = await list(3); if c { x = await list(5) }; return .hits(x) }",
            "group.addTask { var x: [Book] = []; var n: Int?; if c { x = await list(5); n = x.count }; return .two(x, n) }",
            "Task { var x = await list(3); if c { x = await list(5) }; return x.count }",
            "Task { () async -> [Book]? in var x: [Book]?; if c { x = try? await list(5) }; return x }",
            "Task { () async -> [Book] in var x: [Book] = []; x = await list(5); return x }",
            // The answers of a group, gathered in its body.
            "await withTaskGroup(of: [Book].self) { g -> [Book] in for i in 1...3 { g.addTask { await list(i) } }; var x: [Book] = []; for await b in g { x.append(contentsOf: b) }; return x }",
            "await withTaskGroup(of: [Book].self) { g -> [Book] in var x: [Book] = []; for await b in g where c { x = b }; return x }",
            "await withTaskGroup(of: [Book].self) { g -> [Book] in g.addTask { await list(2) }; var x: [Book] = []; if let b = await g.next() { x = b }; return x }",
            // No await sets the var.
            "Task {\n    let found = await list(5)\n    var x: [Book] = []\n    if c { x = y.found }\n    return x\n}",
            "Task {\n    var x: [Book] = []\n    if x == (await list(5)) { x = [] }\n    return x\n}",
            "// Task { var x = await list(3); if c { x = await list(5) }; return x }",
        ]

        @Test("no task and no group of the sources returns a local var that an await sets under a condition")
        func noTaskReturnsAVarAnAwaitSets() throws {
            let files = try Tree.shared.shipped()
            #expect(files.contains { $0.code.contains("Task {") }, "no task was read")
            Fence.eachFile(files, offenders: (Self.breaking + Self.written).map(Self.planted), rule: Self.findings)
        }

        @Test("the reader finds each breaking form", arguments: breaking + written)
        func theBreakingFormsAreFound(_ text: String) {
            #expect(Self.findings(Self.planted(text)).count == 1, "\(text)")
        }

        @Test("the forms that hold are free", arguments: whole)
        func theWholeFormsAreFree(_ text: String) {
            #expect(Self.findings(Self.planted(text)).isEmpty, "\(text)")
        }
    }
}
