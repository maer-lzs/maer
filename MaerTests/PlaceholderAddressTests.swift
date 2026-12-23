// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Before the first sign-in the client stands on a placeholder address.
/// The first sign-in read that as another server, and the change of server
/// emptied every row of the widgets.
struct PlaceholderAddressTests {
    @Test("the placeholder is no server before: the first sign-in is no change of server")
    func thePlaceholderIsNoServer() {
        #expect(!ServerAddressSwitch.isSwitch(from: ServerAddressSwitch.placeholder, to: "https://books.example.org"))
        #expect(ServerAddressSwitch.isSwitch(from: "https://old.example.org", to: "https://books.example.org"))
    }

    @MainActor
    @Test("a device without a sign-in stands on the placeholder, so its first sign-in is no change of server")
    func theSignInUsesIt() {
        let auth = AuthViewModel(read: { _ in .missing })
        let stands = auth.apiClient.baseURL.absoluteString
        #expect(stands == ServerAddressSwitch.placeholder)
        #expect(!ServerAddressSwitch.isSwitch(from: stands, to: "https://books.example.org"))
        #expect(!auth.apiClient.isAvailable, "the placeholder is asked like a server")
    }
}
#endif
