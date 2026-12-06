// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Gutenberg's popularity is gathered page by page after the dump. It ran
/// only right after a fresh dump finished: a gathering that stopped (no
/// Wi-Fi, an error) was never taken up again while the kept stock was
/// fresh, though its comment said the next run continues.
struct PopularityResumeTests {
    @Test("a kept Gutenberg stock without its whole ranking resumes the gathering; nothing else does")
    func theTable() {
        #expect(CatalogStockService.resumesPopularity(surface: CatalogSource.gutenberg.rawValue, complete: false))
        #expect(!CatalogStockService.resumesPopularity(surface: CatalogSource.gutenberg.rawValue, complete: true))
        #expect(!CatalogStockService.resumesPopularity(surface: CatalogSource.archiveBooks.rawValue, complete: false))
    }
}
#endif
