// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// May a download be OFFERED for this item at all?
///
/// Not every source can hand out a file. Imported local files are already on
/// the device and carry no download capability, and radio carries none by its
/// nature. Only `.downloadable` sources can answer a download, and of the free
/// catalogs only the titles their rights allow (`mayKeep`).
///
/// Not the same question as "is it already here?": an imported local
/// audiobook was not downloaded, so it offers no "Delete Download", and it
/// offers no "Save for Offline" either.
nonisolated enum MediaDownloadOffer {
    /// Only a source that can download may be offered a download. The
    /// capability lives on the item's OWN provider, never on the library's:
    /// a caller asks its router for that provider and hands in what it can.
    /// For one title, also whether the source may keep it (the source's
    /// `mayKeep(itemId:)`, the catalog's rights).
    static func isPossible(_ capabilities: ProviderCapabilities, mayKeep: Bool = true) -> Bool {
        capabilities.contains(.downloadable) && mayKeep
    }
}

