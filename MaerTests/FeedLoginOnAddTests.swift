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
    typealias Login = FeedLoginOnAdd.Login

    @Test("the rule: empty and no provider stores nothing, empty with a provider takes its login, typed values as typed")
    func theRule() {
        #expect(FeedLoginOnAdd.toStore(user: "", password: "", providerLogin: nil) == nil)
        #expect(FeedLoginOnAdd.toStore(user: "", password: "", providerLogin: Login(user: "p", password: "q"))
                == Login(user: "p", password: "q"))
        #expect(FeedLoginOnAdd.toStore(user: "me", password: "", providerLogin: nil) == Login(user: "me", password: ""))
        #expect(FeedLoginOnAdd.toStore(user: "me", password: "pw", providerLogin: Login(user: "p", password: "q"))
                == Login(user: "me", password: "pw"), "typed values win over the provider's")
        #expect(FeedLoginOnAdd.toStore(user: "", password: "pw", providerLogin: nil) == Login(user: "", password: "pw"))
    }

    @Test("the page stores a login only when the rule gives one", .needsTheSources)
    func thePageAsksTheRule() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("if let login = FeedLoginOnAdd.toStore("))
        #expect(page.contains("user: login.user, password: login.password)"))
        #expect(!page.contains("user: user, password: password)"), "an empty login is stored past the rule")
    }
}
#endif
