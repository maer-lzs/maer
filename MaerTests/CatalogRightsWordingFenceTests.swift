// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the app says about the rights of the open catalogs: "free" is no
/// claim of ours, LibriVox is public domain in the USA, a missing statement
/// carries no seal, and the Internet Archive's notice has one wording.
struct CatalogRightsWordingFenceTests {
    private func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(
            try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    @Test("LibriVox and the expired US term are called public domain in the USA", .needsTheSources)
    func publicDomainNamesTheUSA() throws {
        let provider = try source("Sources/Providers/FreeCatalogProvider.swift")
        #expect(!provider.contains("String(localized: \"Public domain\")"), "a catalog label claims public domain everywhere")
    }

    @Test("a LibriVox reading and a recording past the US term carry the label public domain in the USA; a younger one states nothing")
    @MainActor func theLabelNamesTheUSA() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        let label = String(localized: "Public domain in the USA")
        let reading = provider.remember(book: CatalogLoaderWitness.book())
        #expect(provider.licence(forItemId: reading.id) == label)
        func recording(_ year: String) throws -> LibraryItem {
            try #require(provider.remember(popular: ArchivePopularDoc(
                identifier: "78-of-\(year)", title: ArchiveStringList(["T"]), creator: nil, downloads: nil, runtime: nil,
                licenseurl: nil, year: ArchiveStringList([year]), subject: nil)))
        }
        let old = try recording("1920"), young = try recording("1990")
        #expect(provider.licence(forItemId: old.id) == label)
        #expect(provider.licence(forItemId: young.id) == FreeCatalog.unstatedRights)
    }

    @Test("no rights statement without a claim carries a seal, the note of the archive has a wording", .needsTheSources)
    func noSealWithoutAStatement() throws {
        let detail = try source("Sources/Views/CatalogDetailExtras.swift")
        #expect(CatalogRightsLine.of(itemId: FreeCatalog.archivePrefix + "x", licence: FreeCatalog.unstatedRights, year: nil,
                                     currentYear: 2026) == .unknown)
        // The page that shows the section reads the licence, so it follows
        // the register once the detail has loaded (book page and player agree).
        let page = try source("Sources/Views/BookDetailScreen.swift")
        #expect(page.contains("CatalogRightsSection(item: entry.item, licence: catalogFacts.licence(entry.id))"))
        #expect(!detail.contains("catalogFacts.licence("), "the section reads the register itself again")
        #expect(ExternalSources.internetArchive.rightsNotice == FreeCatalog.archiveRightsNotice)
        let note = try source("Sources/Views/TabContentLayout.swift")
        #expect(note.contains("Text(verbatim: FreeCatalog.archiveRightsNotice)"))
        let settings = try source("Sources/Views/SourcesSettingsView.swift")
        #expect(settings.contains("if let notice = source.rightsNotice {"))
    }

    @Test("the sentence on responsibility names the app")
    func theSentenceNamesTheApp() {
        #expect(UserResponsibility.sentence.contains("Mär"))
    }
}
#endif
