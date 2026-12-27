// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

// The forms of a task the optimizer of Swift 6.4 breaks, each as short as it
// still broke. Built and run by `optimizer-probe.py`, no part of the app.
//
//   optimizer-probe <form> <rounds>
//
// Exit 0: every value was right. 3: a wrong value. 4: a signal ended it.

import Foundation

struct Detail: Codable, Sendable { let id: String; var names: [String]; var title: String? }
struct Book: Sendable { let id: Int; let title: String; let more: [String: String] }

/// An answer a moment later, from another queue, as from a network.
func ask(_ id: String) async throws -> Detail {
    let data: Data = await withCheckedContinuation { waiting in
        DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(Int.random(in: 0...80))) {
            waiting.resume(returning: Data(#"{"id":"\#(id)","names":["a","b"],"title":null}"#.utf8))
        }
    }
    return try JSONDecoder().decode(Detail.self, from: data)
}
func list(_ count: Int) async throws -> [Book] {
    let answer = try await ask("\(count)")
    return (0..<count).map { Book(id: $0, title: answer.id + "-\($0)", more: [:]) }
}
@MainActor final class Client {
    var asked = 0
    func detail(_ id: String) async throws -> Detail { asked += 1; return try await ask(id) }
}
/// The answer to a signal, on whatever thread it comes.
func ended(_ signal: Int32) { _exit(4) }
func check(_ isRight: Bool) { if !isRight { exit(3) } }

/// The first kind: a tuple returned in `do` and `catch` with the await in it.
func tupleInDoCatch(_ detail: @escaping @Sendable (String) async throws -> Detail) async {
    let count = await withTaskGroup(of: (String, Result<Detail, Error>).self) { group in
        for id in ["1", "2", "3", "4"] {
            group.addTask { do { return (id, .success(try await detail(id))) } catch { return (id, .failure(error)) } }
        }
        var count = 0
        for await _ in group { count += 1 }
        return count
    }
    check(count == 4)
}

// The second kind: a returned var that an await sets under a condition.
func varSetAgain(_ c: Bool) async {
    let r = await Task { () async -> [Book] in var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return x }.value
    check(r.count == (c ? 5 : 3))
}
func varEmptyFirst(_ c: Bool) async {
    let r = await Task { () async -> [Book] in var x: [Book] = []; if c { x = (try? await list(5)) ?? [] }; return x }.value
    check(r.count == (c ? 5 : 0))
}
func varInTuple(_ c: Bool) async {
    let r = await Task { () async -> ([Book], Int) in var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return (x, 1) }.value
    check(r.0.count == (c ? 5 : 3))
}
func varStruct(_ c: Bool) async {
    let r = await Task { () async -> Book in var x = Book(id: 0, title: "none of them", more: [:]); if c, let b = try? await list(1).first { x = b }; return x }.value
    check(r.title == (c ? "1-0" : "none of them"))
}
func varInGroupBody(_ c: Bool) async {
    let r = await withTaskGroup(of: Int.self) { g -> [Book] in g.addTask { 1 }; for await _ in g {}; var x = (try? await list(3)) ?? []; if c { x = (try? await list(5)) ?? [] }; return x }
    check(r.count == (c ? 5 : 3))
}

@main struct Main {
    static func main() async {
        // A signal ends the program here, so the system writes no crash report.
        for number in [SIGSEGV, SIGBUS, SIGABRT, SIGTRAP, SIGILL] { signal(number, ended) }
        guard CommandLine.arguments.count == 3, let rounds = Int(CommandLine.arguments[2]) else { exit(2) }
        let client = Client()
        // The other work the first kind needs to show itself.
        let others = (0..<3).map { _ in Task.detached { while !Task.isCancelled { _ = try? await ask("x"); await Task.yield() } } }
        for round in 0..<rounds {
            let c = round % 2 == 0
            switch CommandLine.arguments[1] {
            case "tupleInDoCatch": await tupleInDoCatch { try await client.detail($0) }
            case "varSetAgain": await varSetAgain(c)
            case "varEmptyFirst": await varEmptyFirst(c)
            case "varInTuple": await varInTuple(c)
            case "varStruct": await varStruct(c)
            case "varInGroupBody": await varInGroupBody(c)
            default: exit(2)
            }
        }
        others.forEach { $0.cancel() }
    }
}
