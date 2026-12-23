// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The finished `Bearer` header of Audiobookshelf is read only where the
    /// requests and the stream are built. Counted are a member read
    /// `.authorization` that is no call and not the header of Mär Sync, and an
    /// unwrap `if let authorization` or `guard let authorization` without `=`.
    ///
    /// The limit: the fence reads the name, not the type. A read under another
    /// name, or a local constant of the same name with `=`, passes it.
    @Suite struct ABSAuthorizationFenceTests {
        static let stock: [String: (count: Int, reason: String)] = [
            "APIClient.swift": (5, "the four requests of the client set the header, and a renewal hands the renewed header to the request it asks again"),
            "ABSProvider.swift": (1, "the stream's header in `streamAuthHeaders`"),
        ]

        static let read = Pattern(#"(?<=\w)(?<!\bMaerSyncHeaders)\.authorization\b(?!\s*\()|\b(?:if|guard)\s+let\s+authorization\b(?!\s*=)"#)

        @Test("the Bearer header of Audiobookshelf is read only where requests and the stream are built")
        func theHeaderStaysWithTheClient() throws {
            let offenders = ["let header = session.apiClient.authorization", "        if let authorization {",
                             "        guard let authorization else { return [:] }"].map { TreeFile.planted($0) }
            try Fence.stock(Tree.shared.sources(), Self.stock.mapValues(\.count), offenders: offenders) { Self.read.count(in: $0.code) }
        }

        @Test("a call, the header of Mär Sync, a local constant and a comment are no read")
        func whatIsNoRead() {
            for text in ["headers: MaerSyncHeaders.authorization(access)", "x = MaerSyncHeaders.authorization",
                         "guard let authorization = Self.basicAuthorization(user: u, password: p)",
                         "    // client.authorization goes into the header"] {
                #expect(Self.read.count(in: TreeFile.planted(text).code) == 0, "\(text)")
            }
        }
    }
}
