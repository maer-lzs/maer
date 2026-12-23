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

    /// Fields typed and not saved never reach this rule: it reads the stored
    /// values alone.
    @Test("the place is read from what is stored: nowhere before a sign-in, at the bottom after it, in the rest where gpodder rests",
          .ownStores)
    func thePlaceFollowsWhatIsStored() {
        #expect(GPodderSync.storedDisconnectPlace(rest: .runs) == nil)
        AppStorageKeys.gpodderServerURLValue = "https://gpodder.example"
        #expect(GPodderSync.storedDisconnectPlace(rest: .runs) == nil, "an address without a name is no sign-in")
        AppStorageKeys.gpodderUsernameValue = "someone"
        #expect(GPodderSync.storedDisconnectPlace(rest: .runs) == .atBottom)
        #expect(GPodderSync.storedDisconnectPlace(rest: .restsAfterSwitch) == .inRest)
    }

}
#endif
