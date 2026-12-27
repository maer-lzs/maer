// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// A paged list that calls a load failed only while it shows nothing
    /// ends without a word when a later page fails.
    @Suite struct CatalogPagingFenceTests {
        @Test("a paged list books a failed load as failed, whatever it already shows")
        func aFailedPageIsBookedAsFailed() throws {
            let paged = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") && $0.code.contains("reachedEnd") }
            Fence.eachFile(paged, offenders: [TreeFile.planted("reachedEnd = true\nloadFailed = items.isEmpty")]) { file in
                file.squeezed.matches(of: #/[fF]ailed = \w+\.isEmpty/#).map { "judges a failure by what stands: \($0.output)" }
            }
        }
    }
}
