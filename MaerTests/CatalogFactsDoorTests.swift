// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A view asks the catalogue's register only through `\.catalogFacts`, and
/// the one route decision five tiles made by hand stands once.
struct CatalogFactsDoorTests {
    @Test("a parts list opens the list, everything else the page of its own")
    func theRouteFollowsThePartsList() {
        #expect(CatalogFacts.route(itemId: "lva:a", hasParts: true) == .series(itemId: "lva:a"))
        #expect(CatalogFacts.route(itemId: "lva:a", hasParts: false) == .catalogBook(itemId: "lva:a"))
    }

    @MainActor
    @Test("the living door answers from the register, the empty one answers nothing")
    func theLiveDoorReadsTheRegisterTheEmptyOneNothing() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        let bundle = try #require(provider.remember(popular: ArchivePopularDoc(
            identifier: "facts-otr-\(UUID().uuidString)", title: ArchiveStringList(["T"]),
            creator: nil, downloads: 1, runtime: nil, licenseurl: nil, year: nil, subject: nil,
            collection: ArchiveStringList(["oldtimeradio", "radioprograms"]))))
        // An album (live recordings) is no work, so it has no parts list.
        let album = try #require(provider.remember(popular: ArchivePopularDoc(
            identifier: "facts-album-\(UUID().uuidString)", title: ArchiveStringList(["T"]),
            creator: nil, downloads: 1, runtime: nil, licenseurl: nil, year: nil, subject: nil,
            collection: ArchiveStringList(["etree"]))))
        FreeCatalogProvider.$testShared.withValue(provider) {
            #expect(CatalogFacts.live.route(bundle.id) == .series(itemId: bundle.id))
            #expect(CatalogFacts.live.route(album.id) == .catalogBook(itemId: album.id))
        }

        #expect(CatalogFacts.empty.route(bundle.id) == .catalogBook(itemId: bundle.id),
                "die leere Tuer kennt keine Teileliste")
        #expect(CatalogFacts.empty.licence(bundle.id) == nil && CatalogFacts.empty.archiveForm(bundle.id) == nil)
    }

}
#endif
