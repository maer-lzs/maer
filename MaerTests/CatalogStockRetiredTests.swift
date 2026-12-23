// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A stock nothing reads any more leaves the device at start: the old
/// shellac stock holds the whole 78 rpm collection past the shelves.
struct CatalogStockRetiredTests {
    @Test("the old shellac stock goes at start, finished and half, others stay")
    func theRetiredStockGoes() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = CatalogStockStore(folder: own.url)
        let partial = "shellac-all" + CatalogStockFetch.partialSuffix
        for name in ["shellac-all.json", partial, partial + ".total", "netlabels.json",
                     ArchiveMusicCatalog.shellacAll.key + ".json"] {
            try own.write(Data("x".utf8), to: name)
        }
        #expect(store.removeRetired() == 3)
        let left = try FileManager.default.contentsOfDirectory(atPath: own.url.path).sorted()
        #expect(left == ["netlabels.json", ArchiveMusicCatalog.shellacAll.key + ".json"].sorted())
        #expect(store.removeRetired() == 0, "a second start finds nothing more")
    }

    @Test("no living area is retired")
    func noLiveSurfaceIsRetired() {
        #expect(!CatalogStockStore.retiredSurfaces.isEmpty)
        #expect(Set(CatalogStockSurfaces.all).isDisjoint(with: CatalogStockStore.retiredSurfaces))
    }
}
#endif
