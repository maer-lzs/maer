// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The listening history in the move to Navidrome's new ids. A song heard
/// before the update stood under its old id for good: it lost its server
/// and came a second time with its next hearing.
@MainActor
struct ListenHistoryMoveTests {
    static let old = "sub:song:3f2a9c1e5b7d4860a1c3e5f7092b4d6e"
    static let map: (String) -> String = { SubsonicProvider.canonicalItemId($0, canonical: true) }
    static var new: String { map(old) }
    private static let start = 1_700_000_000_000.0

    private func with(_ body: (_ file: String) async throws -> Void) async throws {
        try #require(Self.new != Self.old && Self.map(Self.new) == Self.new, "the precondition: the id moves, once")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-move-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) } // bearable, because the system clears its temporary folder
        try await body(folder.appendingPathComponent("maer.sqlite").path)
    }

    /// A history that knows of no move yet.
    private func history(_ file: String, identity: @escaping () -> String? = { nil }) -> ListenHistory {
        let history = ListenHistory(database: MaerDatabase(path: file), identity: identity)
        history.titleNow = { $0 }
        return history
    }

    private func heard(_ id: String, title: String = "Song", at minutes: Double, in history: ListenHistory) {
        history.noteHeard(id: id, family: .music, title: title, subtitle: "Artist", at: Self.start + minutes * 60_000)
    }

    @Test("a song heard before the update stands once under its new id, with its later hearing, also after a restart")
    func theRowsMove() async throws {
        try await with { file in
            let history = history(file)
            heard(Self.old, at: 0, in: history)
            heard(Self.new, title: "", at: 10, in: history)
            heard("jam:7", at: 5, in: history)
            history.noteHeard(id: "book", family: .book, title: "Book", subtitle: "", at: Self.start)
            await history.awaitPendingWrites()
            let moved = try #require(await history.rekey(Self.map))
            #expect(moved == (1, 4))
            let songs = history.history(.music)
            #expect(songs.map(\.id) == [Self.new, "jam:7"], "the song stands \(songs.count) times: \(songs.map(\.id))")
            #expect(songs.first?.heardAt == Self.start + 600_000 && songs.first?.title == "Song", "the later hearing or the title is lost")
            #expect(history.history(.book).map(\.id) == ["book"])
            let again = try #require(await history.rekey(Self.map))
            #expect(again.changed == 0, "a second pass changes something")
            // The marker of the pass stands after this: the rows have landed.
            #expect(self.history(file).history(.music).map(\.id) == [Self.new, "jam:7"], "after a restart the old rows are back")
        }
    }

    @Test("a taken back mark of the old id moves too: only a newer hearing brings the song back")
    func theTombstoneMoves() async throws {
        try await with { file in
            let history = history(file)
            heard(Self.old, at: 0, in: history)
            history.markUnheard(id: Self.old, at: Self.start + 60_000)
            _ = await history.rekey(Self.map)
            #expect(history.entries[Self.new]?.isHeard == false)
            heard(Self.new, at: 2, in: history)
            #expect(history.history(.music).map(\.id) == [Self.new])
        }
    }

    @Test("a title still open under its old id after the move enters under the new one")
    func aLateHearingTakesTheNewId() async throws {
        try await with { file in
            let history = history(file)
            heard(Self.old, at: 0, in: history)
            _ = await history.rekey(Self.map)
            history.titleNow = Self.map
            heard(Self.old, at: 3, in: history)
            #expect(history.history(.music).map(\.id) == [Self.new], "the song stands twice")
            history.markUnheard(id: Self.old, at: Self.start + 600_000)
            #expect(history.history(.music).isEmpty, "the mark did not reach the moved row")
        }
    }

    @Test("rows that rested for another account during the move come back under the new ids; before the move they come as they were",
          arguments: [true, false])
    func theRestingRowsMove(hasMoved: Bool) async throws {
        try await with { file in
            var signedIn: String? = "account-b"
            let history = history(file, identity: { signedIn })
            #expect(history.follow(owner: "account-b", previous: nil))
            heard(Self.old, at: 0, in: history)
            await history.awaitPendingWrites()
            signedIn = "account-a"
            #expect(history.follow(owner: "account-a", previous: "account-b"))
            await history.awaitPendingWrites()
            #expect(history.history(.music).isEmpty, "the precondition: the rows of the other account rest")
            if hasMoved {
                _ = await history.rekey(Self.map)
                history.titleNow = Self.map
            }
            signedIn = "account-b"
            #expect(history.follow(owner: "account-b", previous: "account-a"))
            await history.awaitPendingWrites()
            let expected = [hasMoved ? Self.new : Self.old]
            #expect(history.history(.music).map(\.id) == expected)
            let later = self.history(file, identity: { signedIn })
            #expect(later.follow(owner: "account-b", previous: "account-b"))
            #expect(later.history(.music).map(\.id) == expected, "after a restart the ids are others")
        }
    }

    @Test("rows the start could not read hold the pass open")
    func unreadRowsWait() async throws {
        try await with { file in
            let before = history(file)
            heard(Self.old, at: 0, in: before)
            await before.awaitPendingWrites()
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) } // bearable, because the folder goes anyway
            let history = history(file)
            let moved = await history.rekey(Self.map)
            #expect(moved == nil, "the pass ends over rows it never read")
        }
    }

    // MARK: The run

    @Test("a device that did the pass before does the later step once, and nothing else; without the new Navidrome nothing runs")
    func theLaterStepIsCaughtUp() async throws {
        let suite = "history-move-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = "music.example/rest"
        defaults.set(true, forKey: NavidromeRekey.markerKey(server: server))
        var ran: [String] = [], can = false
        var later = NavidromeRekeyRun.Step(name: "history") { _ in ran.append("history"); return can ? (1, 1) : nil }
        later.joinedLater = true
        let steps = [NavidromeRekeyRun.Step(name: "queue") { _ in ran.append("queue"); return (1, 1) }, later]
        func run(applies: Bool = true) async -> Bool {
            await NavidromeRekeyRun.runIfDue(by: "witness", server: server, applies: applies, defaults: defaults, steps: steps)
        }
        #expect(!(await run(applies: false)))
        #expect(ran.isEmpty)
        #expect(await run())
        #expect(ran == ["history"], "the later step did not run, or another ran again: \(ran)")
        #expect(!NavidromeRekeyRun.isPending(server: server, applies: true, defaults: defaults), "the cover sweep holds for the later step")
        can = true
        #expect(await run())
        #expect(ran == ["history", "history"], "a step that could not is not asked again")
        #expect(!(await run()))
        #expect(ran == ["history", "history"], "the later step runs at every start")
    }

    @Test("a device before its pass does the later step in the pass, and not again")
    func theWholePassHoldsTheLaterStep() async throws {
        let suite = "history-move-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = "music.example/rest"
        var ran: [String] = []
        var later = NavidromeRekeyRun.Step(name: "history") { _ in ran.append("history"); return (1, 1) }
        later.joinedLater = true
        let steps = [later, NavidromeRekeyRun.Step(name: "stamps") { _ in ran.append("stamps"); return (1, 1) }]
        for _ in 1...2 {
            _ = await NavidromeRekeyRun.runIfDue(by: "witness", server: server, applies: true, defaults: defaults, steps: steps)
        }
        #expect(ran == ["history", "stamps"])
    }

    @Test("the history is a step of the pass, right before the stamps, and one that joined later")
    func theSeam() {
        let steps = NavidromeRekeyRun.appSteps
        let at = steps.firstIndex { $0.name == "history" }
        #expect(at.map { steps[$0].joinedLater } == true)
        #expect(at.map { steps[$0 + 1].name } == "stamps")
        #expect(steps.filter(\.joinedLater).count == 1)
    }
}
#endif
