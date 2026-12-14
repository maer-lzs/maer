// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// `APIClient.authorization` hands out the finished `Bearer` header, the
/// value itself. It is read only where the requests and the stream are
/// built: in `APIClient.swift` and in its extension `ABSProvider.swift`.
/// Counted are a member read `.authorization` that is no call and not the
/// header of Mär Sync (`MaerSyncHeaders.authorization(…)`), and an unwrap
/// `if let authorization` or `guard let authorization` without `=` (the
/// shorthand that reads the property of `self`).
///
/// The limit: the fence reads the name, not the type. A read under
/// another name, or a local constant of the same name with `=`, passes it.
struct ABSAuthorizationFenceTests {
    /// The reads of the client's `authorization` in a text, outside comments.
    nonisolated static func reads(in text: String) -> Int {
        let member = #/(\w+)\.authorization\b(?!\s*\()/#
        let unwrap = #/\b(if|guard)\s+let\s+authorization\b(?!\s*=)/#
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { return sum }
            let members = trimmed.matches(of: member).filter { $0.1 != "MaerSyncHeaders" }.count
            return sum + members + trimmed.matches(of: unwrap).count
        }
    }

    /// The two files that build a request or the stream with the header.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "APIClient.swift": (6, "the five requests of the client set the header, and a renewal hands the renewed header to the request it asks again"),
        "ABSProvider.swift": (1, "the stream's header in `streamAuthHeaders`"),
    ]

    @Test("the Bearer header of Audiobookshelf is read only where requests and the stream are built", .needsTheSources)
    func theHeaderStaysWithTheClient() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let found = Self.reads(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "the Bearer header is read beside the client: \(drift)")
    }

    @Test("the fence finds a read from outside and lets a call, the Mär Sync header and a local constant pass")
    func theFenceIsCalibrated() {
        #expect(Self.reads(in: "let header = session.apiClient.authorization") == 1)
        #expect(Self.reads(in: "        if let authorization {") == 1)
        #expect(Self.reads(in: "        guard let authorization else { return [:] }") == 1)
        #expect(Self.reads(in: "headers: MaerSyncHeaders.authorization(access)") == 0)
        #expect(Self.reads(in: "guard let authorization = Self.basicAuthorization(user: u, password: p)") == 0)
        #expect(Self.reads(in: "    // client.authorization goes into the header") == 0)
    }
}
#endif
