// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A Gutenberg title becomes keepable when its detail opens and the record
/// states the public domain; any other rights keep it on the stream only.
@MainActor
struct GutenbergKeepTests {
    typealias W = GutenbergWitness

    /// The record of 5884 with its rights line replaced, for every number.
    private func works(rights: String) throws -> GutenbergWorks {
        let original = try #require(String(data: try W.record(5884), encoding: .utf8))
        let copyrighted = "<dcterms:rights>Copyrighted. Read the copyright notice inside this book for details.</dcterms:rights>"
        #expect(original.contains(copyrighted), "the precondition: the fixture states its rights")
        let record = Data(original.replacingOccurrences(of: copyrighted, with: "<dcterms:rights>\(rights)</dcterms:rights>").utf8)
        let answers = W.wire5884().answers
        let wire = GutenbergWorks.Wire(record: { _ in (record, 200) },
                                       duration: { url in answers[url.lastPathComponent] ?? .unreadable })
        return GutenbergWorks(wire: wire, suiteName: W.defaults())
    }

    /// A provider with documents of its own.
    private func provider(_ own: OwnFolder) -> FreeCatalogProvider {
        FreeCatalogProvider(ablage: Ablage(directory: own.url))
    }

    @Test("a work whose record states the public domain becomes keepable when its detail opens")
    func thePublicDomainIsKeepable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = provider(own)
        let id = "gut:5884"
        #expect(!provider.mayKeep(itemId: id), "the precondition: before the detail nothing is keepable")
        _ = try await provider.gutenbergDetail(itemId: id, works: try works(rights: "Public domain in the USA."))
        #expect(provider.mayKeep(itemId: id), "a work in the public domain stayed unkeepable")
    }

    @Test("a work with other rights stays unkeepable after its detail opened")
    func otherRightsStayUnkeepable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = provider(own)
        let id = "gut:5884"
        _ = try await provider.gutenbergDetail(itemId: id,
                                               works: try works(rights: "Copyrighted. Read the copyright notice inside this book for details."))
        #expect(!provider.mayKeep(itemId: id), "a copyrighted work became keepable")
        #expect(provider.licence(forItemId: id) == String(localized: "Copyrighted, freely distributed by Project Gutenberg"),
                "the precondition: the detail was read")
    }
}
#endif
