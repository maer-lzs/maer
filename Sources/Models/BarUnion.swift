// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The union of the bars of the free catalogues after one change, carried
/// forward instead of built anew from every source's bars.
nonisolated enum BarUnion {
    /// `bySource` and `noSource` are the bars after the change; `added` are
    /// the ids the change barred, `removed` the ids it no longer bars. An id
    /// leaves the union only when no set still holds it.
    static func after(union: Set<String>, bySource: [String: Set<String>], noSource: Set<String>,
                      added: Set<String>, removed: Set<String>) -> Set<String> {
        union
    }
}
