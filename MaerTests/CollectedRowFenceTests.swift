// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The collected findings of one row: each surface reads its one rule.
struct CollectedRowFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private static func raw(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("a playlist entry with a number JSON cannot write travels as an empty body, which reads as no entry")
    func encodeReasonIsTrue() {
        func entry(_ moment: Double) -> MaerPlaylistMerge.Entry { .init(name: "List", updatedAt: moment, itemIds: ["a"]) }
        #expect(MaerPlaylistEntryWire.decode(MaerPlaylistEntryWire.encode(entry(100)))?.itemIds == ["a"])
        for moment in [Double.nan, .infinity] {
            #expect(MaerPlaylistEntryWire.encode(entry(moment)).isEmpty)
        }
        #expect(MaerPlaylistEntryWire.decode(Data()) == nil)
    }

    /// The lists a button of these pages asks for emptiness: the shows of the
    /// podcast page, the feeds and states an import read.
    nonisolated static let lists: Set = ["shows", "feedURLs", "states"]

    @Test("the sign-in of an audiobook server is offered with a user and a password, or with a token, never for spaces")
    func setupAsksTypedCredentials() {
        func offered(_ mode: AuthViewModel.LoginMode, _ username: String, _ password: String, _ token: String) -> Bool {
            ABSLoginForm.hasCredentials(mode, username: username, password: password, token: token)
        }
        #expect(offered(.password, "anna", "p", ""))
        #expect(offered(.password, "anna", "  ", ""), "a password of spaces is a password")
        #expect(!offered(.password, " \n", "p", ""), "a user of only spaces offers the sign-in")
        #expect(!offered(.password, "anna", "", "t"))
        #expect(offered(.token, "", "", "t"))
        #expect(!offered(.token, "anna", "p", " \n"), "a token of only spaces offers the sign-in")
    }

    @Test("the import of another app's library signs in with the typed address of the account, the password as typed")
    func foreignImportSendsTypedEmail() {
        let account = ForeignImportSheet.typedAccount(email: " anna@example.org\n", password: " p ")
        #expect(account.email == "anna@example.org")
        #expect(account.password == " p ")
    }

    @Test("a pasted line break or space around an own station stays out of its name and stream")
    func ownStationWithoutLineBreak() throws {
        let station = try #require(RadioMapping.manualStation(name: " Radio Eins\n", urlString: " https://stream.example.org/live\n"))
        #expect(station.name == "Radio Eins")
        #expect(station.streamURL == "https://stream.example.org/live")
    }

    @Test("a field holding only a line break is an empty field to the readiness")
    func readinessReadsLineBreakAsEmpty() {
        #expect(SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true,
                                        address: "\n", username: "hoerer") == .address)
        #expect(SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true,
                                        address: "https://music.example.org", username: "\n") == .account)
    }
}
#endif
