// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// On cellular a stock run asks first and names what it costs. The daily
/// top-up of a kept stock asked with the size of the whole stock, which it
/// does not load: a number shown before spending a data plan may not be a
/// guess. A top-up now waits for Wi-Fi and the kept stock stays in use; a
/// first download still asks with its size.
struct TopUpCellularTests {
    @Test("a first download asks with its size, a top-up of a kept stock does not")
    func theTable() {
        #expect(CatalogStockService.asksAboutCellular(hasKeptStock: false))
        #expect(!CatalogStockService.asksAboutCellular(hasKeptStock: true))
    }
}
#endif
