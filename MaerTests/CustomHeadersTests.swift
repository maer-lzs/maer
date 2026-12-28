// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
import os
@testable import Maer

/// The headers a person enters in a server sheet: what the rule keeps, how
/// they move with the address, and the sentence of a guard in front.
@Suite(.serialized)
struct CustomHeadersTests {
    typealias Keys = ServerHeadersWayTests.MemoryKeys
    typealias Host = HeaderRedirectMeasureTests.RecordingHost

    @Test("Input: reserved names, names that are not a token and values with control characters are rejected, spaces at the edge are trimmed")
    func theEntryRule() {
        func refusal(_ name: String, _ value: String) -> ServerHeaderRule.Refusal? {
            ServerHeaderRule.refusal(of: ServerHeaderRule.cleaned(name: name, value: value))
        }
        #expect(refusal("CF-Access-Client-Id", "abc.access") == nil)
        #expect(refusal("Authorization", "Bearer x") == .reservedName)
        #expect(refusal("user-agent", "x") == .reservedName)
        #expect(refusal("X Gate", "x") == .notAToken, "a name with a space")
        #expect(refusal("X-Gate:", "x") == .notAToken, "a name with a colon")
        #expect(refusal("X-Gate", "a\r\nX-Other: b") == .unsafeValue, "a value with CR LF")
        #expect(refusal("X-Gate", "a\nb") == .unsafeValue, "a value with LF")
        #expect(refusal("X-Gate", "a\u{0}b") == .unsafeValue, "a value with another control character")
        let pasted = ServerHeaderRule.cleaned(name: " X-Gate ", value: "secret-value  ")
        #expect(pasted == .init(name: "X-Gate", value: "secret-value"), "the spaces of a pasted value stayed")
    }

    @Test("Input: the address of the field becomes the address of the table, https without a scheme")
    func theTypedAddress() {
        #expect(ServerHeaderRule.base(typed: "music.example.com")?.absoluteString == "https://music.example.com")
        #expect(ServerHeaderRule.base(typed: " http://10.0.0.2:4533/navidrome ")?.absoluteString == "http://10.0.0.2:4533/navidrome")
        #expect(ServerHeaderRule.base(typed: "") == nil)
        #expect(ServerHeaderRule.base(typed: "ftp://files.example.com") == nil)
    }

    @Test("Input: the sentence under a rejected row, none under a half-filled one")
    @MainActor
    func theSentenceUnderARow() {
        var row = CustomHeadersSection.Row()
        row.name = "X-Gate"
        #expect(CustomHeadersSection.sentence(for: row) == nil, "a row without its value spoke already")
        row.value = "a\nb"
        #expect(CustomHeadersSection.sentence(for: row) == String(localized: "A header value cannot contain a line break."))
        row.name = "Cookie"
        row.value = "x"
        #expect(CustomHeadersSection.sentence(for: row) == String(localized: "The app sets this header itself."))
    }

    @Test("Move: when the address changes, the headers move along, nothing is left under the old one, and a request to the old one carries nothing")
    func theHeadersMoveWithTheAddress() throws {
        let keys = Keys()
        let old = try #require(URL(string: "https://old-\(UUID().uuidString.prefix(6)).example/abs"))
        let new = try #require(URL(string: "https://new-\(UUID().uuidString.prefix(6)).example/abs"))
        let header = ServerHeaderRule.Header(name: ServerHeadersWayTests.name, value: ServerHeadersWayTests.value)
        try ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([header], for: old)
            try #require(ServerHeaders.stored(for: old) == [header], "the precondition: the old address has the header")
            #expect(ServerHeaders.move(from: old, to: new) == .moved)
            #expect(ServerHeaders.stored(for: new) == [header], "the header did not move to the new address")
            #expect(ServerHeaders.stored(for: old) == [], "the header stayed under the old address")
            let entries = try #require(ServerHeaders.entries())
            let request = ServerHeaderRule.applied(URLRequest(url: old.appendingPathComponent("api/me")), entries: entries)
            #expect(request.value(forHTTPHeaderField: ServerHeadersWayTests.name) == nil, "a request to the old address carries the header")
        }
        #expect(keys.state.withLock { $0.bases } == [ServerHeaders.address(new)])
    }

    @Test("Move: onto a server with its own headers nothing moves, both keep theirs, and a request to the target carries its own")
    func noMoveOntoAServerWithItsOwnHeaders() throws {
        let keys = Keys()
        let old = try #require(URL(string: "https://old-\(UUID().uuidString.prefix(6)).example"))
        let new = try #require(URL(string: "https://new-\(UUID().uuidString.prefix(6)).example"))
        let theirs = ServerHeaderRule.Header(name: "X-Old-Gate", value: "old-\(UUID().uuidString.prefix(6))")
        let own = ServerHeaderRule.Header(name: "X-New-Gate", value: "new-\(UUID().uuidString.prefix(6))")
        try ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([theirs], for: old)
            ServerHeaders.set([own], for: new)
            #expect(ServerHeaders.move(from: old, to: new) == .targetHasOwn)
            #expect(ServerHeaders.stored(for: new) == [own], "the target lost its own headers")
            #expect(ServerHeaders.stored(for: old) == [theirs], "the old address lost its headers")
            let entries = try #require(ServerHeaders.entries())
            let request = ServerHeaderRule.applied(URLRequest(url: new.appendingPathComponent("api/me")), entries: entries)
            #expect(request.value(forHTTPHeaderField: own.name) == own.value, "a request to the target lost its own header")
            #expect(request.value(forHTTPHeaderField: theirs.name) == nil, "a request to the target carries the other server's secret")
        }
    }

    private static let gate = ServerHeaderRule.Header(name: "X-Gate", value: "secret-of-the-first")

    /// A sheet as the person uses it: every state of the field, then closed.
    @MainActor
    private static func sheet(opened: String, saved: String, types: [String], savedAtTheEnd: String? = nil,
                              entering rows: [CustomHeadersSection.Row] = []) -> CustomHeadersDraft {
        var draft = CustomHeadersDraft()
        draft.open(typed: opened, saved: saved)
        for state in types { draft.addressTyped(state) }
        draft.rows += rows
        if let savedAtTheEnd, !savedAtTheEnd.isEmpty { signIn(&draft, at: savedAtTheEnd) }
        draft.keep(typed: types.last ?? opened, saved: savedAtTheEnd ?? saved)
        return draft
    }

    /// A tap arrives outside every task. A task-local value bound there ends
    /// the app on iOS 18 as soon as an object of the main actor is freed
    /// inside, as the sign-in frees the state of the account before: this
    /// case then ends with the whole run.
    @Test("The button of a sheet pressed outside a task runs inside one, with the headers on the screen, and may free an account's state")
    @MainActor
    func aPressOutsideATaskRunsInOne() async {
        let keys = Keys()
        let sheet = ServerHeaders.$witness.withValue(keys.keys()) {
            Self.sheet(opened: "", saved: "", types: ["https://first.example"], entering: [Self.row("X-Gate", "mine")])
        }
        let seen: (pressedInATask: Bool, runsInATask: Bool, headers: [ServerHeaderRule.Header]?) = await withCheckedContinuation { done in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let pressed = withUnsafeCurrentTask { $0 != nil }
                    var draft = sheet
                    var before: SubsonicAccountState? = SubsonicAccountState(account: "one")
                    draft.trying(at: "https://first.example") {
                        #expect(before != nil)
                        before = nil
                        done.resume(returning: (pressed, withUnsafeCurrentTask { $0 != nil }, ServerHeaders.attempt?.headers))
                    }
                }
            }
        }
        #expect(!seen.pressedInATask, "the press must come from outside, as a tap does")
        #expect(seen.runsInATask, "the button ran outside a task")
        #expect(seen.headers == [.init(name: "X-Gate", value: "mine")], "the attempt carries other headers than the screen shows")
    }

    /// The sheet's button at `address`, and the server took the sign-in.
    @MainActor
    private static func signIn(_ draft: inout CustomHeadersDraft, at address: String) {
        draft.trying(at: address) { ServerHeaders.finishAttempt(signedIn: true) }
    }

    @MainActor
    private static func row(_ name: String, _ value: String) -> CustomHeadersSection.Row {
        var row = CustomHeadersSection.Row()
        row.name = name
        row.value = value
        return row
    }

    @Test("Typing: an address on the way that is another server's takes nothing from it, signed in at the end or not",
          arguments: [["https://home.example", "https://home.example/jel", "https://home.example/jellyfin"],
                      ["https://home.example", "https://home.example:80", "https://home.example:8096"],
                      ["https://home.example", "https://home.example.org"]], [false, true])
    @MainActor
    func anAddressOnTheWayKeepsItsHeaders(states: [String], signsIn: Bool) throws {
        let keys = Keys()
        let first = try #require(URL(string: "https://home.example"))
        let end = try #require(states.last)
        let typed = try #require(URL(string: end))
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: first)
            let draft = Self.sheet(opened: "", saved: "", types: states, savedAtTheEnd: signsIn ? end : "")
            #expect(ServerHeaders.stored(for: first) == [Self.gate], "the server on the way lost its headers")
            #expect(ServerHeaders.stored(for: typed) == [], "the typed address got another server's headers")
            #expect(draft.rows.isEmpty, "the sheet shows another server's headers")
        }
    }

    @Test("Appearing again: rows not kept yet stay, a new empty one too, and nothing is written; rows nobody changed show what the server has by now")
    @MainActor
    func appearingAgainKeepsTheRows() throws {
        let keys = Keys()
        let address = "https://again.example"
        let base = try #require(URL(string: address))
        let other = ServerHeaderRule.Header(name: "X-Gate", value: "secret-of-later")
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: base)
            var draft = CustomHeadersDraft()
            draft.open(typed: address, saved: address)
            ServerHeaders.set([other], for: base)
            draft.open(typed: address, saved: address)
            #expect(draft.rows.map(\.value) == [other.value], "the sheet shows headers its server no longer has")
            draft.rows += [Self.row("X-New", "typed"), CustomHeadersSection.Row()]
            let entered = draft.rows
            draft.open(typed: address, saved: address)
            #expect(draft.rows == entered, "rows the person was entering are gone")
            #expect(ServerHeaders.stored(for: base) == [other], "appearing wrote to the keychain")
        }
    }

    @Test("Appearing again after the server was saved under another address: its headers still move there")
    @MainActor
    func appearingAgainKeepsTheMove() throws {
        let keys = Keys()
        let old = "https://before.example", new = "https://after.example"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: oldURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.addressTyped(new)
            Self.signIn(&draft, at: new)
            draft.open(typed: new, saved: new)
            draft.keep(typed: new, saved: new)
            draft.keep(typed: new, saved: new)
            #expect(ServerHeaders.stored(for: newURL) == [Self.gate], "the headers did not follow their server")
            #expect(ServerHeaders.stored(for: oldURL) == [], "the headers stayed under the address before")
        }
    }

    @Test("Typing: a changed address the person does not sign in to leaves the server's headers where they are; saved, they move")
    @MainActor
    func theHeadersMoveOnlyWithASavedAddress() throws {
        let old = "https://old.example/abs", new = "https://new.example/abs"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        let left = Keys()
        ServerHeaders.$witness.withValue(left.keys()) {
            ServerHeaders.set([Self.gate], for: oldURL)
            _ = Self.sheet(opened: old, saved: old, types: [new])
            #expect(ServerHeaders.stored(for: oldURL) == [Self.gate], "closing without a sign-in moved the headers")
            #expect(ServerHeaders.stored(for: newURL) == [])
        }
        let moved = Keys()
        ServerHeaders.$witness.withValue(moved.keys()) {
            ServerHeaders.set([Self.gate], for: oldURL)
            let draft = Self.sheet(opened: old, saved: old, types: [new], savedAtTheEnd: new)
            #expect(ServerHeaders.stored(for: newURL) == [Self.gate], "the headers did not follow the saved address")
            #expect(ServerHeaders.stored(for: oldURL) == [])
            #expect(draft.rows.map(\.name) == ["X-Gate"])
        }
    }

    @Test("Moving: one of two rows changed at a new address, nothing is laid down before the sign-in, and then both move")
    @MainActor
    func aChangedRowMovesWithTheOther() throws {
        let old = "https://old.example", new = "https://new.example"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        let second = ServerHeaderRule.Header(name: "X-Second", value: "b"), changed = ServerHeaderRule.Header(name: "X-Gate", value: "of-the-new-guard")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate, second], for: oldURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.addressTyped(new)
            draft.rows[0].value = changed.value
            draft.keep(typed: new, saved: old)
            #expect(ServerHeaders.stored(for: newURL) == [], "a host nobody signed in to got a secret")
            #expect(ServerHeaders.stored(for: oldURL) == [Self.gate, second])
            #expect(draft.rows.map(\.name) == ["X-Gate", "X-Second"], "a row left the screen")
            Self.signIn(&draft, at: new)
            draft.keep(typed: new, saved: new)
            #expect(ServerHeaders.stored(for: newURL) == [changed, second], "the new address got one of the two rows")
            #expect(ServerHeaders.stored(for: oldURL) == [])
        }
    }

    @Test("Signing in: the attempt carries exactly the rows on the screen, to the typed address only; they are laid down once it worked",
          arguments: [true, false])
    @MainActor
    func theAttemptCarriesTheRows(signsIn: Bool) throws {
        let old = "https://old.example", new = "https://new.example"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        let second = ServerHeaderRule.Header(name: "X-Second", value: "b")
        func sent(to url: URL) -> [String?] {
            var request = URLRequest(url: url.appendingPathComponent("login"))
            ServerHeaders.apply(to: &request)
            return ["X-Gate", "X-Second"].map { request.value(forHTTPHeaderField: $0) }
        }
        let keys = Keys()
        try ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate, second], for: oldURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.addressTyped(new)
            draft.rows[0].value = "of-the-new-guard"
            #expect(sent(to: newURL) == [nil, nil], "typing alone sent a secret")
            let attempt = try #require(draft.attempt(typed: new), "the sign-in goes out without the rows")
            ServerHeaders.$attempt.withValue(attempt) {
                #expect(sent(to: newURL) == ["of-the-new-guard", "b"])
                #expect(sent(to: oldURL) == [Self.gate.value, "b"], "the attempt changed another server's headers")
                #expect(sent(to: URL(filePath: "/dev/null")) == [nil, nil])
                #expect(ServerHeaders.stored(for: newURL) == [], "laid down before the sign-in worked")
                ServerHeaders.finishAttempt(signedIn: signsIn)
                #expect(sent(to: newURL) == (signsIn ? ["of-the-new-guard", "b"] : [nil, nil]), "the attempt outlives the sign-in")
            }
            #expect(ServerHeaders.stored(for: newURL)?.map(\.value) == (signsIn ? ["of-the-new-guard", "b"] : []))
            #expect(ServerHeaders.stored(for: oldURL) == (signsIn ? [] : [Self.gate, second]))
            draft.keep(typed: new, saved: signsIn ? new : old)
            #expect(draft.rows.map(\.value) == ["of-the-new-guard", "b"], "the sheet shows other rows than it signed in with")
        }
    }

    /// The sheets themselves are found by `SignInFenceTests`.
    @Test("Fence: the sign-ins shared by the sheets end the attempt", .needsTheSources)
    func theSharedSignInsEndTheAttempt() throws {
        for file in ["ViewModels/SourceConnectionTest", "ViewModels/AuthViewModel"] {
            #expect(try FetchAnswerTests.squeezedSource("Sources/\(file).swift").contains("ServerHeaders.finishAttempt(signedIn: "), "\(file)")
        }
    }

    @Test("Entering: rows for a server not set up are laid down before the sign-in, follow a corrected address, and never replace a server's own")
    @MainActor
    func enteredRowsBelongToTheTypedServer() throws {
        let typo = "https://musik.example", right = "https://music.example"
        let typoURL = try #require(URL(string: typo)), rightURL = try #require(URL(string: right))
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            var draft = Self.sheet(opened: "", saved: "", types: [typo], entering: [Self.row("X-Gate", "mine")])
            #expect(ServerHeaders.stored(for: typoURL) == [.init(name: "X-Gate", value: "mine")], "the sign-in would go out without the row")
            draft.addressTyped(right)
            draft.keep(typed: right, saved: "")
            #expect(ServerHeaders.stored(for: rightURL) == [.init(name: "X-Gate", value: "mine")], "the row did not follow the corrected address")
            #expect(ServerHeaders.stored(for: typoURL) == [])
        }
        let held = Keys()
        ServerHeaders.$witness.withValue(held.keys()) {
            ServerHeaders.set([Self.gate], for: rightURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: "", saved: "")
            draft.rows = [Self.row("X-Gate", "mine")]
            draft.addressTyped(right)
            draft.keep(typed: right, saved: "")
            #expect(ServerHeaders.stored(for: rightURL) == [Self.gate], "a server's own headers were replaced")
        }
    }

    @Test("Signing in at an address with headers of its own: they stay and are the ones sent, also after a row was changed; the sheet shows them")
    @MainActor
    func aServerKeepsItsOwnHeadersAtTheSignIn() throws {
        let old = "https://old.example", new = "https://new.example"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        let own = ServerHeaderRule.Header(name: "X-Gate", value: "of-the-new-guard")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: oldURL)
            ServerHeaders.set([own], for: newURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.rows[0].value = "changed"
            draft.addressTyped(new)
            draft.trying(at: new) { ServerHeaders.finishAttempt(signedIn: true) }
            #expect(ServerHeaders.stored(for: newURL) == [own], "the server's own headers were written over")
            #expect(ServerHeaders.stored(for: oldURL) == [Self.gate], "the other server lost its headers")
            #expect(draft.rows.map(\.value) == [own.value], "the sheet shows other rows than it signs in with")
        }
    }

    @Test("Setting up: a refused sign-in leaves none of the typed rows with the host; they stay on the screen and go with the next try, which keeps them")
    @MainActor
    func aRefusedFirstSignInKeepsNoSecret() throws {
        let address = "https://first.example"
        let url = try #require(URL(string: address))
        let mine = ServerHeaderRule.Header(name: "X-Gate", value: "mine")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            var draft = Self.sheet(opened: "", saved: "", types: [address], entering: [Self.row("X-Gate", "mine")])
            draft.trying(at: address) { ServerHeaders.finishAttempt(signedIn: false) }
            #expect(ServerHeaders.stored(for: url) == [], "a host that refused the sign-in keeps a secret")
            draft.open(typed: address, saved: "")
            draft.keep(typed: address, saved: "")
            #expect(draft.rows.map(\.value) == ["mine"], "the typed rows left the screen")
            #expect(ServerHeaders.stored(for: url) == [])
            draft.trying(at: address) { ServerHeaders.finishAttempt(signedIn: true) }
            #expect(ServerHeaders.stored(for: url) == [mine], "the sign-in that worked keeps no headers")
            // Set up now, also while the sheet has kept nothing since.
            draft.trying(at: address) { ServerHeaders.finishAttempt(signedIn: false) }
            #expect(ServerHeaders.stored(for: url) == [mine], "a later refusal took the headers of a server that is set up")
        }
    }

    /// The sheets of Subsonic, Jellyfin and gpodder save the address before
    /// they ask the server.
    @Test("Setting up: a check that fails takes no headers from a server whose address is saved by then", .ownStores,
          arguments: [AppStorageKeys.subsonicServerURL, AppStorageKeys.jellyfinServerURL, AppStorageKeys.gpodderServerURL])
    @MainActor
    func aFailedCheckAtASavedAddressKeepsTheHeaders(key: String) throws {
        let address = "https://first.example"
        let url = try #require(URL(string: address))
        let mine = ServerHeaderRule.Header(name: "X-Gate", value: "mine")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            var draft = Self.sheet(opened: "", saved: "", types: [address], entering: [Self.row("X-Gate", "mine")])
            draft.trying(at: address) {
                AppStorageKeys.set(address + "/", for: key)
                ServerHeaders.finishAttempt(signedIn: false)
            }
            draft.keep(typed: address, saved: address + "/")
            #expect(ServerHeaders.stored(for: url) == [mine], "a server that is set up lost its headers")
        }
    }

    @Test("Moving: a sign-in that fails leaves the headers with the server before, though the address is saved by then; one that works later moves them", .ownStores,
          arguments: [AppStorageKeys.subsonicServerURL, AppStorageKeys.jellyfinServerURL, AppStorageKeys.gpodderServerURL])
    @MainActor
    func aFailedSignInMovesNothing(key: String) throws {
        let old = "https://old.example", new = "https://new.example"
        let oldURL = try #require(URL(string: old)), newURL = try #require(URL(string: new))
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: oldURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: old, saved: old)
            draft.addressTyped(new)
            draft.trying(at: new) {
                AppStorageKeys.set(new, for: key)
                ServerHeaders.finishAttempt(signedIn: false)
            }
            draft.keep(typed: new, saved: new)
            #expect(ServerHeaders.stored(for: newURL) == [], "a server nobody signed in to got the headers of another")
            #expect(ServerHeaders.stored(for: oldURL) == [Self.gate], "the server before lost its headers")
            #expect(draft.rows.map(\.value) == [Self.gate.value], "the rows left the screen")
            Self.signIn(&draft, at: new)
            draft.keep(typed: new, saved: new)
            #expect(ServerHeaders.stored(for: newURL) == [Self.gate] && ServerHeaders.stored(for: oldURL) == [])
        }
    }

    @Test("Signed out: the headers of the server before stay with it, the typed one neither shows, gets nor is sent them", arguments: [false, true])
    @MainActor
    func theHeadersStayAfterASignOut(setUpInThisSheet: Bool) throws {
        let before = "https://before.example", next = "https://next.example"
        let beforeURL = try #require(URL(string: before)), nextURL = try #require(URL(string: next))
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            var draft: CustomHeadersDraft
            if setUpInThisSheet {
                draft = Self.sheet(opened: "", saved: "", types: [before], entering: [Self.row(Self.gate.name, Self.gate.value)])
                draft.trying(at: before) { ServerHeaders.finishAttempt(signedIn: true) }
            } else {
                ServerHeaders.set([Self.gate], for: beforeURL)
                draft = Self.sheet(opened: before, saved: before, types: [])
            }
            draft.open(typed: before, saved: "")
            draft.addressTyped(next)
            #expect(draft.rows.isEmpty, "the typed server shows the headers of the one before")
            draft.trying(at: next) {
                #expect(ServerHeaders.attempt?.headers == [], "the typed server is sent the headers of the one before")
                ServerHeaders.finishAttempt(signedIn: true)
            }
            draft.keep(typed: next, saved: next)
            #expect(ServerHeaders.stored(for: beforeURL) == [Self.gate], "the server before lost its headers")
            #expect(ServerHeaders.stored(for: nextURL) == [], "the typed server got the headers of the one before")
        }
    }

    @Test("Signed out: a row entered beside those of the server before goes alone to the typed one")
    @MainActor
    func onlyTheEnteredRowGoesToTheTypedServer() throws {
        let before = "https://before.example", next = "https://next.example"
        let beforeURL = try #require(URL(string: before)), nextURL = try #require(URL(string: next))
        let mine = ServerHeaderRule.Header(name: "X-Next", value: "mine")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: beforeURL)
            var draft = CustomHeadersDraft()
            draft.open(typed: before, saved: "")
            draft.rows.append(Self.row(mine.name, mine.value))
            draft.addressTyped(next)
            draft.trying(at: next) {
                #expect(ServerHeaders.attempt?.headers == [mine], "the typed server is sent the headers of the one before")
                ServerHeaders.finishAttempt(signedIn: true)
            }
            draft.keep(typed: next, saved: next)
            #expect(ServerHeaders.stored(for: beforeURL) == [Self.gate])
            #expect(ServerHeaders.stored(for: nextURL) == [mine])
            #expect(draft.rows.map(\.name) == [mine.name])
        }
    }

    @Test("Signed out: Audiobookshelf has no server set up, though its address stays in the form; an access that cannot be read is no sign-out", .ownStores)
    @MainActor
    func aSignedOutAudiobookshelfIsNotSetUp() {
        func saved(_ token: KeychainRead) -> String {
            AuthViewModel(read: { key in
                key == KeychainKey.serverURL ? .value(Secret("https://books.example")) : key == KeychainKey.apiToken ? token : .missing
            }).savedAddress
        }
        #expect(saved(.missing) == "")
        #expect(saved(.value(Secret("access"))) == "https://books.example")
        #expect(saved(.unreadable) == "https://books.example")
    }

    @Test("Fence: every page with headers and a sign-out tells the rows of it", .needsTheSources)
    func everySignOutReachesTheRows() throws {
        for (page, end) in [("MaerSyncSettingsView", "MaerSyncSignIn.signOut()"), ("GPodderSettingsView", "GPodderSync.shared.disconnect()"),
                            ("PodcastSourceView", "PinchflatClient.disconnect()")] {
            let code = try FetchAnswerTests.squeezedSource("Sources/Views/\(page).swift")
            #expect(code.components(separatedBy: end).count == 2, "\(page) signs out at another number of places")
            let after = code.components(separatedBy: end).last ?? ""
            #expect(after.prefix(600).contains("headers.signedOut(typed: "), "\(page) keeps the rows bound to the server before")
        }
        let sync = try FetchAnswerTests.squeezedSource("Sources/Views/MaerSyncSettingsView.swift")
        #expect(sync.contains(#"saved: { signedIn ? AppStorageKeys.maerSyncURLValue : "" }"#), "the address that stays after a sign-out counts as set up")
    }

    @Test("Changing: a row added or taken away at the server's own address is kept there")
    @MainActor
    func rowsAtTheOwnAddress() throws {
        let own = "https://own.example"
        let url = try #require(URL(string: own))
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate], for: url)
            var draft = Self.sheet(opened: own, saved: own, types: [], entering: [Self.row("X-Second", "b")])
            #expect(ServerHeaders.stored(for: url) == [Self.gate, .init(name: "X-Second", value: "b")])
            draft.rows.removeAll()
            draft.keep(typed: own, saved: own)
            #expect(ServerHeaders.stored(for: url) == [], "a deleted row stayed")
        }
    }

    @Test("Changing: a row with an empty field or a refused value keeps the header it had; only taking the row away deletes it",
          arguments: [("X-Gate", ""), ("", "secret-of-the-first"), ("", ""), ("X-Gate", "two\nlines")])
    @MainActor
    func anUnfinishedRowDeletesNothing(name: String, value: String) throws {
        let own = "https://own.example"
        let url = try #require(URL(string: own))
        let second = ServerHeaderRule.Header(name: "X-Second", value: "b")
        let keys = Keys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([Self.gate, second], for: url)
            var draft = CustomHeadersDraft()
            draft.open(typed: own, saved: own)
            draft.rows[0].name = name
            draft.rows[0].value = value
            draft.rows[1].value = "c"
            draft.keep(typed: own, saved: own)
            let changed = ServerHeaderRule.Header(name: "X-Second", value: "c")
            #expect(ServerHeaders.stored(for: url) == [Self.gate, changed], "an unfinished row deleted its header")
            draft.rows.remove(at: 0)
            draft.keep(typed: own, saved: own)
            #expect(ServerHeaders.stored(for: url) == [changed], "a row taken away stayed")
        }
    }

    @Test("One key: two spellings of a server are one entry, and both read the same rows")
    func twoSpellingsAreOneEntry() throws {
        let keys = Keys()
        let host = "music-\(UUID().uuidString.prefix(6).lowercased()).example.com"
        let upper = try #require(URL(string: "https://\(host.uppercased())"))
        let spelled = try #require(URL(string: "https://\(host):443/"))
        let first = ServerHeaderRule.Header(name: ServerHeadersWayTests.name, value: "a")
        let second = ServerHeaderRule.Header(name: ServerHeadersWayTests.name, value: "b")
        #expect(ServerHeaderRule.key(upper) == "https://\(host)")
        #expect(ServerHeaderRule.key(spelled) == "https://\(host)")
        #expect(ServerHeaderRule.key(try #require(URL(string: "http://\(host):8080/abs/"))) == "http://\(host):8080/abs")
        #expect(ServerHeaderRule.key(try #require(URL(string: "https://name:secret@\(host)"))) == "https://\(host)")
        ServerHeaders.$witness.withValue(keys.keys()) {
            ServerHeaders.set([first], for: upper)
            #expect(ServerHeaders.stored(for: spelled) == [first], "the other spelling reads empty over a header in force")
            ServerHeaders.set([second], for: spelled)
            #expect(ServerHeaders.stored(for: upper) == [second])
        }
        // The items of headers; the moment item beside them is no header.
        #expect(keys.state.withLock { $0.items.keys.filter { $0.hasPrefix(ServerHeaders.accountPrefix) }.count } == 1,
                "two spellings made two entries")
        #expect(keys.state.withLock { $0.bases } == ["https://\(host)"])
    }

    @Test("One key: an entry under an old spelling is lifted once on the first read, of two the one under the key stays")
    func oldSpellingsAreLiftedOnce() throws {
        let host = "abs-\(UUID().uuidString.prefix(6).lowercased()).example"
        let prefix = ServerHeaders.accountPrefix
        func json(_ value: String) -> String { #"[{"name":"X-Gate","value":"\#(value)"}]"# }
        // One old spelling alone: lifted onto the key, nothing left behind.
        let alone = Keys(.init(items: [prefix + "https://\(host.uppercased()):443": json("old")]))
        try ServerHeaders.$witness.withValue(alone.keys()) {
            let entries = try #require(ServerHeaders.entries())
            #expect(entries.count == 1)
            #expect(ServerHeaders.stored(for: try #require(URL(string: "https://\(host)"))) == [.init(name: "X-Gate", value: "old")])
        }
        #expect(alone.state.withLock { $0.items } == [prefix + "https://\(host)": json("old")])
        // A second read writes nothing more.
        #expect(ServerHeaders.lifted(alone.state.withLock { $0.items }).writes.isEmpty)
        // Two spellings of one server: the one under the key stays in the
        // table, the other stays in the keychain under its own account.
        let both = Keys(.init(items: [prefix + "https://\(host)": json("kept"),
                                      prefix + "https://\(host)/": json("left")]))
        let table = ServerHeaders.$witness.withValue(both.keys()) { ServerHeaders.entries() }
        #expect(table?.map(\.headers) == [[.init(name: "X-Gate", value: "kept")]])
        #expect(both.state.withLock { $0.items } == [prefix + "https://\(host)": json("kept"),
                                                     prefix + "https://\(host)/": json("left")],
                "a spelling left out of the table was removed from the keychain")
    }

    @Test("One key: of two old spellings with no entry under the key, the one the register names is lifted, not the first")
    func theRegisteredSpellingIsLifted() throws {
        let host = "gate-\(UUID().uuidString.prefix(6).lowercased()).example"
        let prefix = ServerHeaders.accountPrefix
        func json(_ value: String) -> String { #"[{"name":"X-Gate","value":"\#(value)"}]"# }
        let first = "https://\(host.uppercased())"
        let named = "https://\(host)/"
        let keys = Keys(.init(items: [prefix + first: json("older"), prefix + named: json("in force")],
                              bases: [named]))
        let base = try #require(URL(string: "https://\(host)"))
        let stored = ServerHeaders.$witness.withValue(keys.keys()) { ServerHeaders.stored(for: base) }
        #expect(stored == [.init(name: "X-Gate", value: "in force")],
                "the first spelling in order was lifted over the one the register names")
        #expect(keys.state.withLock { $0.items } == [prefix + "https://\(host)": json("in force"), prefix + first: json("older")])
        // Without a register the first in order is lifted.
        let plain = ServerHeaders.lifted([prefix + first: json("older"), prefix + named: json("in force")])
        #expect(plain.items == [prefix + "https://\(host)": json("older")])
        #expect(plain.dropped == 1)
    }

    @Test("One key: an IPv6 server and an encoded path read back as the same key")
    func theKeyReadsBack() throws {
        for raw in ["https://[fd00::1]:8443/abs/", "https://[::1]/my%20abs", "HTTPS://Demo.Example:443/", "http://x.example:80/a/b//"] {
            let address = try #require(URL(string: raw))
            let key = try #require(ServerHeaderRule.key(address), "\(raw) has no key")
            let back = try #require(URL(string: key), "the key \(key) does not read as an address")
            #expect(ServerHeaderRule.key(back) == key, "\(raw) does not read back")
        }
        #expect(ServerHeaderRule.key(try #require(URL(string: "https://[FD00::1]:8443/abs"))) == "https://[fd00::1]:8443/abs")
        // A server under IPv6 keeps its headers through a read.
        let keys = Keys()
        let base = try #require(URL(string: "https://[fd00::1]:8443/abs"))
        let header = ServerHeaderRule.Header(name: "X-Gate", value: "v6")
        ServerHeaders.$witness.withValue(keys.keys()) {
            #expect(ServerHeaders.set([header], for: base))
            #expect(ServerHeaders.stored(for: base) == [header], "the headers of an IPv6 server read empty")
        }
    }

    @Test("Saving: when the keychain takes nothing, set says no and the register stays; a move over an unreadable one is not taken")
    func aWriteNotTakenSaysSo() throws {
        let keys = Keys(.init(takes: false))
        let base = try #require(URL(string: "https://refused-\(UUID().uuidString.prefix(6).lowercased()).example"))
        let other = try #require(URL(string: "https://other-\(UUID().uuidString.prefix(6).lowercased()).example"))
        let since = Date()
        ServerHeaders.$witness.withValue(keys.keys()) {
            #expect(!ServerHeaders.set([.init(name: "X-Gate", value: "a")], for: base), "a write the keychain did not take said yes")
        }
        #expect(keys.state.withLock { $0.bases }.isEmpty, "the register names a server whose headers were not kept")
        let locked = Keys(.init(readable: false))
        ServerHeaders.$witness.withValue(locked.keys()) {
            #expect(ServerHeaders.move(from: base, to: other) == .notTaken)
        }
        let refused = "SERVERHEADERS headers not kept host=\(base.host() ?? ""):", unread = "SERVERHEADERS not moved host=\(other.host() ?? ""):"
        #expect(try !AppLogLines.library(since: since, prefix: refused).isEmpty, "a set not taken leaves no line")
        #expect(try !AppLogLines.library(since: since, prefix: unread).isEmpty, "a move over an unreadable keychain leaves no line")
    }

    @Test("Saving: the sheet says when the headers are not saved, and keeps the address before them", .needsTheSources)
    func theSectionSaysWhenNotKept() throws {
        let section = try FetchAnswerTests.squeezedSource("Sources/Views/CustomHeadersSection.swift")
        #expect(section.contains("case .notTaken: notKept = true return"), "a move not taken passes in silence")
        #expect(section.contains("guard ServerHeaders.set(headers, for: base) else { notKept = true"), "a set not taken passes in silence")
        #expect(section.contains("if draft.notKept { Text(\"The headers could not be saved."), "the sheet does not say it")
        let store = try FetchAnswerTests.squeezedSource("Sources/Networking/ServerHeaders.swift")
        #expect(store.contains("SERVERHEADERS headers not kept"), "set does not write a line when it is not taken")
        #expect(store.contains("SERVERHEADERS not moved host=\\(new.host ?? \"-\", privacy: .public): the keychain cannot be read"))
    }

    @Test("Reading: unreadable is not empty")
    func unreadableIsNotEmpty() throws {
        let keys = Keys(.init(readable: false))
        let base = try #require(URL(string: "https://locked.example"))
        ServerHeaders.$witness.withValue(keys.keys()) {
            #expect(ServerHeaders.stored(for: base) == nil)
        }
    }

    @Test("Guard: an answer from another host or 401/403 as a web page is a guard, the answer of the server is not")
    func theGuardRule() throws {
        let server = try #require(URL(string: "https://music.example.com/rest/ping"))
        let login = try #require(URL(string: "https://team.cloudflareaccess.com/cdn-cgi/access/login"))
        #expect(AccessGuard.standsAhead(requested: server, final: login, status: 200, contentType: "text/html"))
        #expect(AccessGuard.standsAhead(requested: server, final: server, status: 403, contentType: "text/html; charset=utf-8"))
        #expect(AccessGuard.standsAhead(requested: server, final: server, status: 401, contentType: "text/html"))
        #expect(!AccessGuard.standsAhead(requested: server, final: server, status: 401, contentType: "application/json"),
                "the server's own refusal is no guard")
        #expect(!AccessGuard.standsAhead(requested: server, final: server, status: 200, contentType: "text/html"))
        #expect(!AccessGuard.standsAhead(requested: server, final: nil, status: nil, contentType: nil))
    }

    @Test("Guard: a server whose address redirects to another host gets the sentence; one that answers itself keeps its own")
    func theGuardSentenceAtTheLoopback() async throws {
        let body = try HeaderRedirectMeasureTests.tone()
        let guarded = try Host(body: body, contentType: "text/html")
        let login = try Host(body: body, contentType: "text/html")
        try await guarded.start()
        try await login.start()
        defer { guarded.stop(); login.stop() }
        guarded.redirect(to: try #require(URL(string: "http://localhost:\(login.port)/login")))
        guarded.redirecting.withLock { $0 = "/start" }
        let own = "Server not reachable."
        let guardedAnswer = await ServerHeaders.$witness.withValue(Keys().keys()) {
            await AccessGuard.sentence(after: own, address: "http://127.0.0.1:\(guarded.port)/start")
        }
        #expect(guardedAnswer == String(localized: "A sign-in stands in front of the server (Cloudflare Access, for example). Enter what it asks for under Custom Headers."))
        let plainAnswer = await ServerHeaders.$witness.withValue(Keys().keys()) {
            await AccessGuard.sentence(after: own, address: "http://127.0.0.1:\(login.port)/rest")
        }
        #expect(plainAnswer == own, "a server answering itself got the guard's sentence")
    }
}

#endif
