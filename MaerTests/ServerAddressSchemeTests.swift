// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The scheme of a typed server address was checked case by case: an
/// address typed as „HTTPS://host“ became „https://HTTPS://host“.
@MainActor
struct ServerAddressSchemeTests {
    @Test("the scheme is read in any case; an address without one gets https")
    func theSchemeInAnyCase() {
        #expect(AuthViewModel.normalizedURL(from: "HTTPS://books.example.org")?.absoluteString.lowercased() == "https://books.example.org")
        #expect(AuthViewModel.normalizedURL(from: "Http://books.example.org/")?.absoluteString.lowercased() == "http://books.example.org")
        #expect(AuthViewModel.normalizedURL(from: "books.example.org")?.absoluteString == "https://books.example.org")
        #expect(AuthViewModel.normalizedURL(from: "https://books.example.org")?.absoluteString == "https://books.example.org")
    }
}
#endif
