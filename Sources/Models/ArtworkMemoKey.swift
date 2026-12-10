// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The key of the one directory of looked-up artwork and numbers
/// (`Artwork.Memo`). It lives in Models so the lever of derived stores can
/// name it without reaching up into Networking; the door reads it from here.
nonisolated enum ArtworkMemoKey {
    static let name = "artworkMemo"
}
