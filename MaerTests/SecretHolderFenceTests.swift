// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A ratchet on the plain strings that hold a secret. A property of type
/// `String` or `String?` whose name says password, token, secret, apiKey,
/// salt, credential or proof is counted per file; the stock names each file
/// with its reason and only falls: each slice that moves a holder to
/// `Secret` lowers it. A name that says such a word but holds no secret
/// stands in `notSecret` with its reason.
///
/// The limit: the fence reads one declaration per line, by its name. A
/// secret held under another name, or in a dictionary, passes it.
struct SecretHolderFenceTests {
    /// The names of the plain secret holders a text declares, outside comments.
    nonisolated static func holders(in text: String) -> [String] {
        let pattern = #/\b(?:let|var)\s+([A-Za-z_]*(?i:password|token|secret|apikey|salt|credential|proof)[A-Za-z_]*)\s*:\s*String\??(?:\s|=|\{|$)/#
        return text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), let match = trimmed.firstMatch(of: pattern) else { return nil }
            return String(match.1)
        }
    }

    /// Names that say a secret word and hold none, per file, with the reason.
    nonisolated static let notSecret: [String: (names: Set<String>, reason: String)] = [
        "HomeView.swift": (["discoverToken", "recomputeToken"], "a key that says when the page computes again"),
        "PodcastsView.swift": (["token"], "the key of the recompute scope of the tab"),
        "MusopenCatalog.swift": (["token", "continueToken"], "the cursor of the next page of a category"),
        "CarrierRows.swift": (["legacyToken"], "the name of an old defaults key, not its value"),
    ]

    /// The files that still hold a secret as a plain string, with the count
    /// and the reason. Each slice per service lowers it.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "APIClient.swift": (1, "the Audiobookshelf token the client sends"),
        "AppStorageKeys.swift": (6, "the getters of the passwords and tokens of gpodder, Subsonic, Jellyfin and PodcastIndex"),
        "AudiobookshelfModels.swift": (2, "the tokens of the sign-in answer of Audiobookshelf, decoded"),
        "AuthViewModel.swift": (4, "the password and token fields of the sign-in, and the token of two sign-in ways"),
        "FeedAuthBlock.swift": (1, "the password of a private feed in the block Mär Sync carries"),
        "GPodderClient.swift": (1, "the gpodder password of the client"),
        "JellyfinClient.swift": (2, "the Jellyfin password and access token of the client"),
        "JellyfinModels.swift": (2, "the access token and the Quick Connect secret of Jellyfin's answers, decoded"),
        "MaerSyncClient.swift": (2, "the Mär Sync token of an access and the proof of a new password"),
        "PodcastDirectory.swift": (1, "the PodcastIndex secret that signs a request"),
        "SubsonicClient.swift": (1, "the Subsonic password the client salts"),
    ]

    @Test("Ratchet: a secret is held as a plain string only where the stock names it", .needsTheSources)
    func plainHoldersStayInTheStock() throws {
        var counts: [String: Int] = [:]
        var found: [String: [String]] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let name = file.lastPathComponent
            let exempt = Self.notSecret[name]?.names ?? []
            let names = Self.holders(in: try SourceTree.text(file)).filter { !exempt.contains($0) }
            counts[name, default: 0] += names.count
            if !names.isEmpty { found[name, default: []] += names }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a plain secret holder beside the stock, or a stock above the count: \(drift) \(found)")
    }

    @Test("the fence finds a plain holder by its name and lets a secret, a count and a comment pass")
    func theFenceIsCalibrated() {
        #expect(Self.holders(in: "    private let password: String") == ["password"])
        #expect(Self.holders(in: "    var accessToken: String?") == ["accessToken"])
        #expect(Self.holders(in: "    static var gpodderPasswordValue: String {") == ["gpodderPasswordValue"])
        #expect(Self.holders(in: "    @Published var apiToken: String = \"\"") == ["apiToken"])
        #expect(Self.holders(in: "    let password: Secret").isEmpty)
        #expect(Self.holders(in: "    let tokenCount: Int").isEmpty)
        #expect(Self.holders(in: "    let title: String").isEmpty)
        #expect(Self.holders(in: "    // let password: String").isEmpty)
    }
}
#endif
