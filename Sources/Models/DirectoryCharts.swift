// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The charts of the podcast directory over several storefronts. Pure.
nonisolated enum DirectoryCharts {
    /// Whether the charts failed as a whole: `asked` storefronts were asked,
    /// `answered` of them answered.
    /// Before, every storefront failing gave an empty list, which a caller
    /// could not tell from charts with nothing in them.
    static func failed(answered: Int, asked: Int) -> Bool {
        asked > 0 && answered == 0
    }

    /// Every storefront of the charts failed.
    struct AllFailed: Error {}
}
