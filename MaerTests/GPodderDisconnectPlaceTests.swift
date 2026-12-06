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
        #expect(page.components(separatedBy: "Button(\"Disconnect gpodder\", role: .destructive) { confirmsDisconnect = true }").count - 1 == 1,
                "one button, in the helper both places call")
        #expect(page.contains(".accessibilityIdentifier(\"gpodder-disconnect\")"))
    }

    /// The question hung on the form, and iOS showed it at the top of the
    /// page with its arrow on the sign-in fields; it hangs on the button
    /// that opens it, in both places.
    @Test("the question of disconnecting hangs on the button that opens it, in both places", .needsTheSources)
    func theQuestionHangsOnItsButton() throws {
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/GPodderSettingsView.swift"))
        #expect(page.components(separatedBy: "disconnectButton()").count - 1 == 3, "declared once, called in both places")
        let parts = page.components(separatedBy: "private func disconnectButton() -> some View {")
        #expect(parts.count == 2)
        let helper = parts.count == 2 ? (parts[1].components(separatedBy: "\n    }\n").first ?? "") : ""
        #expect(helper.contains("Button(\"Disconnect gpodder\", role: .destructive) { confirmsDisconnect = true }"))
        #expect(helper.contains(".confirmationDialog(\"Disconnect gpodder\""), "the question does not hang on its button")
    }

    /// The same rule for the other question of the rest: continuing with
    /// this account asked from the form as well.
    @Test("the question of continuing with this account hangs on its button", .needsTheSources)
    func theContinueQuestionHangsOnItsButton() throws {
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/GPodderSettingsView.swift"))
        #expect(page.components(separatedBy: "continueButton()").count - 1 == 2, "declared once, called in the rest")
        let parts = page.components(separatedBy: "private func continueButton() -> some View {")
        #expect(parts.count == 2)
        let helper = parts.count == 2 ? (parts[1].components(separatedBy: "\n    }\n").first ?? "") : ""
        #expect(helper.contains("Button(\"Continue with this account…\") { confirmsContinue = true }"))
        #expect(helper.contains(".confirmationDialog(\"Continue with this account…\""), "the question does not hang on its button")
        #expect(page.components(separatedBy: ".confirmationDialog(").count - 1 == 2, "a question still hangs on the form")
    }
}
#endif
