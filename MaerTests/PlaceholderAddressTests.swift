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

    @Test("the sign-in stands on the one placeholder", .needsTheSources)
    func theSignInUsesIt() throws {
        let auth = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/AuthViewModel.swift"))
        #expect(!auth.contains("\"https://example.invalid\""), "a second spelling of the placeholder")
        #expect(auth.contains("ServerAddressSwitch.placeholder"))
    }
}
#endif
