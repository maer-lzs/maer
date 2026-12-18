// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The access of the Audiobookshelf account, the renewal token among it,
/// goes to a public plain http address only with the person's consent, on
/// every way out, and the sentence for an access that expires without a
/// renewal token says what the server gave.
@MainActor
struct RenewalCleartextTests {
    private static func publicPlain(_ name: String) throws -> URL {
        try #require(URL(string: "http://\(name)-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
    }

    @Test("an access that expires without a renewal token is said as it is, in every language of the app", .needsTheSources)
    func theSentenceOfAnExpiringAccess() throws {
        let sentence = "This server gave an access that expires without a way to renew it. Please use an API key."
        #expect(AuthViewModel.sentence(for: .needsRenewal) == String(localized: String.LocalizationValue(sentence)))
        let catalog = try StringCatalogOrderTests.entries()
        let languages = (catalog[sentence]?["localizations"] as? [String: Any]).map { Set($0.keys) } ?? []
        #expect(languages == ["de", "es", "fr", "it"], "the sentence lacks a language: \(languages.sorted())")
        #expect(!catalog.keys.contains { $0.hasPrefix("This server signs in only with tokens that expire") },
                "the sentence that Mär cannot renew is still in the catalog")
    }

    @Test("the renewal token is built for a public plain address only with the consent")
    func theRenewalAsksTheConsent() throws {
        let base = try Self.publicPlain("renew")
        let built: URLRequest? = TokenRenewal.request(base: base, renewal: "r1")
        #expect(built == nil, "the renewal token was built for a public plain address without the consent")
    }

    @Test("with the consent, or over https, the renewal goes as before")
    func theRenewalGoesWithTheConsent() throws {
        let base = try Self.publicPlain("renew-given")
        CleartextConsent.give(base.absoluteString)
        defer { CleartextConsent.forget(base.absoluteString) }
        let given: URLRequest? = TokenRenewal.request(base: base, renewal: "r1")
        #expect(given != nil, "the consent gave no renewal")
        let safe = try #require(URL(string: "https://renew-safe-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        let encrypted: URLRequest? = TokenRenewal.request(base: safe, renewal: "r1")
        #expect(encrypted != nil, "https asked for a consent")
    }

    /// The stream and the downloads of a person with an own http server
    /// hang on this header: with the consent, and over https, it goes as
    /// before, for the server's own addresses.
    @Test("with the consent, or over https, the stream carries the access as before")
    func theStreamCarriesTheAccessWithTheConsent() throws {
        let base = try Self.publicPlain("stream-given")
        CleartextConsent.give(base.absoluteString)
        defer { CleartextConsent.forget(base.absoluteString) }
        let plain = APIClient(baseURL: base, token: "token-9")
        let track = base.appendingPathComponent("api/items/b/file/1")
        #expect(plain.streamAuthHeaders == ["Authorization": "Bearer token-9"], "the consent gave no header")
        #expect(plain.streamAuthHeaders(forItemId: "b", to: track) == ["Authorization": "Bearer token-9"])
        let safeBase = try #require(URL(string: "https://stream-safe-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        let safe = APIClient(baseURL: safeBase, token: "token-9")
        #expect(safe.streamAuthHeaders == ["Authorization": "Bearer token-9"], "https asked for a consent")
        #expect(safe.streamAuthHeaders(forItemId: "b", to: safeBase.appendingPathComponent("api/items/b/file/1"))
                == ["Authorization": "Bearer token-9"])
    }

    @Test("an upload sends nothing to a public plain address without the consent")
    func theUploadAsksTheConsent() async throws {
        let client = APIClient(baseURL: try Self.publicPlain("upload"), token: "token-7")
        await #expect(throws: CleartextRefusal.self) {
            try await client.uploadAudiobook(libraryId: "l", folderId: "f", title: "t", author: nil,
                                             description: nil, files: [])
        }
    }

    /// Every declaration of the sources, a function or a computed property,
    /// with its body read to its matching brace.
    static func declarations(in text: String) -> [(name: String, body: String)] {
        var found: [(name: String, body: String)] = []
        for keyword in ["func ", "var "] {
            var search = text.startIndex
            while let head = text.range(of: keyword, range: search..<text.endIndex) {
                search = head.upperBound
                let rest = text[head.upperBound...]
                let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                guard let open = rest.firstIndex(of: "{") else { break }
                // A property without a body of its own ends on its line.
                if keyword == "var ", let newline = rest.firstIndex(of: "\n"), newline < open { continue }
                var depth = 0
                var index = open
                var end: String.Index?
                while index < text.endIndex {
                    if text[index] == "{" { depth += 1 }
                    if text[index] == "}" {
                        depth -= 1
                        if depth == 0 { end = index; break }
                    }
                    index = text.index(after: index)
                }
                guard let end else { break }
                found.append((name, String(text[open...end])))
            }
        }
        return found
    }

    /// Where the access of the account becomes a header. In the client and
    /// its extensions `authorization` and `renewed` are the account's; the
    /// renewal token's header is the account's wherever it stands.
    static let clientSites = ["setValue(authorization,", "setValue(renewed,", "\"Authorization\": authorization"]
    static let anywhereSites = ["\"x-refresh-token\""]

    /// Counts by the source of the value, over every file of the sources:
    /// a declaration that writes the account's access into a header, or
    /// hands it out as one, asks the consent itself or sends through
    /// `perform`, which asks it.
    @Test("Fence: the access of the account becomes a header only where the consent is asked", .needsTheSources)
    func theAccountsHeadersAskTheConsent() throws {
        var silent: [String] = []
        var sites = 0
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources")) where file.pathExtension == "swift" {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let isClient = file.lastPathComponent == "APIClient.swift" || text.contains("extension APIClient")
            let patterns = Self.anywhereSites + (isClient ? Self.clientSites : [])
            for declaration in Self.declarations(in: text) where patterns.contains(where: declaration.body.contains) {
                sites += 1
                if !declaration.body.contains("CleartextConsent.mayReach(") && !declaration.body.contains("perform(") {
                    silent.append("\(file.lastPathComponent) \(declaration.name)")
                }
            }
        }
        #expect(sites >= 8, "the fence read too few places: \(sites)")
        #expect(silent.isEmpty, "the account's access becomes a header without asking: \(silent)")
    }
}
#endif
