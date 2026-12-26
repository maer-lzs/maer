// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What a log holds while its hand-over waits goes to
/// the disk, one file per family, written whole or not at all; the held
/// entries lived in memory only and went with the process.
@MainActor
@Suite(.serialized)
struct HeldNotesTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private struct Crash: Error {}

    @Test("what is kept reads back in another instance, in order, with its account")
    func whatIsKeptReadsBack() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var held = HeldNotes<String>.Snapshot(target: "B", previous: "A")
        held.waiting = [.init(scope: "B", note: "one"), .init(scope: "C", note: "two")]
        try HeldNotes<String>(directory: folder, family: "listen-history").save(held)
        #expect(HeldNotes<String>(directory: folder, family: "listen-history").load() == held, "the hold did not read back")
        #expect(HeldNotes<String>(directory: folder, family: "listen-log").load() == .init(), "one family read another's hold")
    }

    @Test("a kept hold of another form reads: a missing key is none, a waiting entry of another form is left out")
    func aHoldOfAnotherFormReads() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldNotes<String>(directory: folder, family: "listen-history")
        try FileManager.default.createDirectory(at: held.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"target":"B"}"#.utf8).write(to: held.file)
        #expect(held.load() == .init(target: "B", previous: nil), "a hold without its waiting list read as empty")
        try Data(#"{"target":"B","previous":"A","waiting":[{"scope":"B","note":"one"},{"scope":"C","note":7},{"scope":"C","note":"two"}]}"#.utf8)
            .write(to: held.file)
        let read = held.load()
        #expect(read.waiting.map(\.note) == ["one", "two"], "one entry of another form failed the whole hold: \(read)")
        #expect(read.target == "B" && read.previous == "A")
    }

    /// What a hold on the disk held and this build could not read.
    private func set(aside held: HeldNotes<String>) -> String? {
        FileManager.default.contents(atPath: held.file.appendingPathExtension("corrupt").path)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    @Test("a hold that was not read whole is set aside before the next one is written, never replaced", arguments: [
        "no hold at all",
        #"{"target":"B","waiting":[{"scope":"B","note":"one"},{"scope":"C","note":7}]}"#,
    ])
    func whatWasNotReadIsSetAside(written: String) throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var held = HeldNotes<String>(directory: folder, family: "listen-history")
        try FileManager.default.createDirectory(at: held.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(written.utf8).write(to: held.file)
        var next = held.restore()
        next.target = "D"
        next.waiting.append(.init(scope: "D", note: "new"))
        held.keep(next, label: "WITNESS")
        #expect(set(aside: held) == written, "what nobody read was replaced")
        #expect(held.load() == next, "the new hold is not on the disk")
        next.waiting.append(.init(scope: "D", note: "later"))
        held.keep(next, label: "WITNESS")
        #expect(set(aside: held) == written && held.load() == next, "a hold this build wrote went aside too")
    }

    @Test("a hold that was read whole is replaced and leaves nothing aside")
    func aReadHoldIsReplaced() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try HeldNotes<String>(directory: folder, family: "listen-history").save(.init(target: "B", waiting: [.init(scope: "B", note: "one")]))
        var held = HeldNotes<String>(directory: folder, family: "listen-history")
        #expect(held.restore().waiting.map(\.note) == ["one"])
        held.keep(.init(target: "C"), label: "WITNESS")
        #expect(held.load() == .init(target: "C") && set(aside: held) == nil)
    }

    /// The hold of the notice log keeps the same lines across a change of
    /// account; a kind a later build wrote drops alone there too.
    @Test("a held notice line of an unknown kind drops alone, the others wait on")
    func aHeldNoticeOfAnUnknownKindDropsAlone() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldNotes<NoticeLogEntry>(directory: folder, family: PlaybackNotices.shelfFamily)
        try FileManager.default.createDirectory(at: held.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        func line(_ kind: String, _ title: String) -> String {
            #"{"scope":"B","note":{"id":"\#(UUID().uuidString)","at":1,"kind":"\#(kind)","label":"L","icon":"i","title":"\#(title)"}}"#
        }
        let lines = [line("conflict", "A"), line("fromALaterBuild", "B"), line("bookmarkRefused", "C")]
        try Data(#"{"target":"B","previous":"A","waiting":[\#(lines.joined(separator: ","))]}"#.utf8).write(to: held.file)
        let read = held.load()
        #expect(read.waiting.map(\.note.kind) == [.conflict, .bookmarkRefused], "waiting: \(read.waiting.map(\.note.kind))")
        #expect(read.target == "B")
    }

    @Test("a crash in the middle of a write leaves the last whole hold")
    func aCrashLeavesTheLastWholeHold() throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HeldNotes<String>(directory: folder, family: "listen-history")
        var first = HeldNotes<String>.Snapshot(target: "B", previous: nil)
        first.waiting = [.init(scope: "B", note: "one")]
        try store.save(first)
        var second = first
        second.waiting.append(.init(scope: "B", note: "two"))
        #expect(throws: Crash.self) {
            try store.save(second, writing: { url, data in
                try data.prefix(data.count / 2).write(to: url)
                throw Crash()
            })
        }
        #expect(HeldNotes<String>(directory: folder, family: "listen-history").load() == first,
                "a write broken off in the middle left no whole hold")
    }

    @Test("an entry the history holds for a waiting hand-over survives the process and lands after the hand-over")
    func aHeldEntrySurvivesTheProcess() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let shelf = try #require(database.restingShelf)
        // A rest of B that does not decode holds the hand-over to B.
        let rest = shelf.directory.appendingPathComponent(ListenHistory.shelfFamily, isDirectory: true)
        try FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
        try Data("no rest".utf8).write(to: rest.appendingPathComponent("B.json"))
        let first = ListenHistory(database: database, identity: { "B" })
        #expect(first.follow(owner: "A"), "the precondition: A holds the history")
        #expect(!first.follow(owner: "B", previous: "A"), "the precondition: the hand-over from A to B holds")
        first.noteHeard(id: "sub:song:held", family: .music, title: "Held", subtitle: "X", at: 1_700_000_000_000)
        await first.awaitPendingWrites()
        // The process ends; the rest is readable again at the next start.
        try FileManager.default.removeItem(at: rest.appendingPathComponent("B.json"))
        let later = ListenHistory(database: database, identity: { "B" })
        #expect(later.follow(owner: "B", previous: "A"), "the hand-over did not happen with a readable rest")
        #expect(later.history(.music).map(\.id) == ["sub:song:held"], "the held entry went with the process")
    }
}
#endif
