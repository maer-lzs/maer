// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

nonisolated extension HeldStands {
    /// The server answered for the titles `owns` names.
    func judgeOld(where owns: (String) -> Bool, server: (String) -> Double?) {}

    func judgeOld(answer: [String: BookProgress]) {}

    /// Places from before the update of a book known at another server.
    func layOldOfOtherServers(than server: String, owner: (String) -> String?) {}
}
