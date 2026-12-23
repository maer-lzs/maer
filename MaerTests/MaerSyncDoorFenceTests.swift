// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Mär sync service is a carrier BEHIND the two seams, not beside
/// them. Three things hold that: the service's paths and its one header
/// are built in one file; the runners and the rules never name the
/// service; and the session is reached only by the two carriers and the
/// two factories, never by name from anywhere else. Comment lines do not
/// count.
struct MaerSyncDoorFenceTests {
    /// The files that carry the rules and the runners of the pot and the
    /// claim. None of them may know the service exists.
    nonisolated static let blind = ["PodcastCloudSync.swift", "PlaybackClaimSync.swift", "PlaybackClaim.swift",
                                    "PlayerViewModel+Sync.swift"]

    /// Non-comment lines that contain the token.
    nonisolated static func lines(naming token: String, in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("//") && trimmed.contains(token)
            }.count
    }

    @Test("no address of the service carries the token, and a token in the address is rejected")
    func noAddressCarriesTheToken() throws {
        let access = MaerSyncAccess(baseURL: try #require(URL(string: "https://sync.example.test")), token: "the-secret-token")
        let addresses = [
            MaerSyncPaths.document(access.baseURL, kind: "stands", scope: ""),
            MaerSyncPaths.document(access.baseURL, kind: "claim", scope: "dev-a"),
            MaerSyncPaths.listing(access.baseURL, kind: "claim"),
            MaerSyncPaths.token(access.baseURL),
            MaerSyncPaths.health(access.baseURL),
            try #require(MaerSyncPaths.changes(access.baseURL)),
        ]
        for address in addresses {
            #expect(!address.absoluteString.contains(access.token.reveal()), "the token rides in this address: \(address.absoluteString)")
            #expect(address.query?.contains("token") != true, "a token in the query: \(address.absoluteString)")
        }
        #expect(MaerSyncHeaders.authorization(access) == ["Authorization": "Bearer the-secret-token"])
        #expect(MaerSyncPaths.normalized("https://owner-a:the-secret-token@sync.example.test") == nil)
    }
}
#endif
