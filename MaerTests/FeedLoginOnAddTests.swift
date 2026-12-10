// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// "Add Feed" stores a login before it subscribes. With empty fields and no
/// login of the same provider it stored an empty one, which deletes the
/// login kept for that feed. One rule now says what to store, or nothing.
struct FeedLoginOnAddTests {
    struct Login: Equatable {
        let user: String
        let pass: String
    }

    private func login(_ user: String, _ pass: String) -> Login { Login(user: user, pass: pass) }
    private func toStore(_ user: String, _ pass: String, _ provider: Login?) -> Login? {
        FeedLoginOnAdd.toStore(user: user, password: pass, providerLogin: provider, typed: Login.init)
    }

    @Test("the rule: empty and no provider stores nothing, empty with a provider takes its login, typed values as typed")
    func theRule() {
        #expect(toStore("", "", nil) == nil)
        #expect(toStore("", "", login("p", "q")) == login("p", "q"))
        #expect(toStore("me", "", nil) == login("me", ""))
        #expect(toStore("me", "pw", login("p", "q")) == login("me", "pw"), "typed values win over the provider's")
        #expect(toStore("", "pw", nil) == login("", "pw"))
    }

    @Test("the page stores a login only when the rule gives one", .needsTheSources)
    func thePageAsksTheRule() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("if let login = FeedLoginOnAdd.toStore("))
        #expect(page.contains("user: login.user, password: login.password)"))
        #expect(!page.contains("user: user, password: password)"), "an empty login is stored past the rule")
    }

    @Test("a failed add puts the login back that stood before, or removes the one it wrote")
    func aFailedAddPutsTheLoginBack() {
        let before = login("me", "good")
        #expect(FeedLoginOnAdd.undo(before: before, beforeRead: true, wrote: true) == .putBack(before),
                "a mistyped password replaced a working login")
        #expect(FeedLoginOnAdd.undo(before: Login?.none, beforeRead: true, wrote: true) == .remove,
                "a login of a feed that was never subscribed stays")
        #expect(FeedLoginOnAdd.undo(before: Login?.none, beforeRead: false, wrote: true) == .nothing,
                "nothing is removed that nobody could read")
        #expect(FeedLoginOnAdd.undo(before: before, beforeRead: true, wrote: false) == .nothing)
    }

    @Test("Fence: the add button undoes its login after a failed subscription", .needsTheSources)
    func theButtonUndoesAFailedAdd() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("FeedLoginOnAdd.undo("), "a failed add keeps the login it wrote")
    }
}
#endif
