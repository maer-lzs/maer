// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A person signed in to gpodder had no way to disconnect it: the button
/// stood only in the rest after an account switch. One rule says where it
/// stands, and both places open the one question with the one action.
struct GPodderDisconnectPlaceTests {
    @Test("the rule: in the rest where gpodder rests, at the bottom when signed in without a rest, else nowhere")
    func theRule() {
        #expect(GPodderSync.disconnectPlace(signedIn: true, rest: .runs) == .atBottom)
        #expect(GPodderSync.disconnectPlace(signedIn: true, rest: .restsAfterSwitch) == .inRest, "not twice")
        #expect(GPodderSync.disconnectPlace(signedIn: false, rest: .runs) == nil)
        #expect(GPodderSync.disconnectPlace(signedIn: false, rest: .restsAfterSwitch) == .inRest, "as before")
        #expect(GPodderSync.disconnectPlace(signedIn: true, rest: .ownerUnreadable) == .atBottom)
    }

    @Test("signed in means address and name are stored; one of them missing is not")
    func signedInIsStored() {
        #expect(GPodderSync.isSignedIn(address: "https://gpodder.example", name: "someone"))
        #expect(!GPodderSync.isSignedIn(address: "", name: "someone"))
        #expect(!GPodderSync.isSignedIn(address: "https://gpodder.example", name: ""))
        #expect(!GPodderSync.isSignedIn(address: "", name: ""))
    }

    @Test("the page asks the rule with what is stored, and both buttons open the one question with the one action", .needsTheSources)
    func thePageAsksTheRule() throws {
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/GPodderSettingsView.swift"))
        #expect(page.contains("GPodderSync.disconnectPlace("))
        #expect(page.contains("GPodderSync.isSignedIn(address: AppStorageKeys.gpodderServerURLValue, name: AppStorageKeys.gpodderUsernameValue)"),
                "a typed field counts as signed in")
        #expect(page.components(separatedBy: ".confirmationDialog(\"Disconnect gpodder\"").count - 1 == 1)
        #expect(page.components(separatedBy: "GPodderSync.shared.disconnect()").count - 1 == 1)
        #expect(page.components(separatedBy: "Button(\"Disconnect gpodder\", role: .destructive) { confirmsDisconnect = true }").count - 1 == 2)
        #expect(page.contains(".accessibilityIdentifier(\"gpodder-disconnect\")"))
    }
}
#endif
