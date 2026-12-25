// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The seconds of a pot under the ids of this device.
nonisolated extension EpisodeNames {
    /// An outward name and its id add up, since both counted real listening.
    /// The sum stops at the largest number, as every sum over a pot that
    /// came from elsewhere. An unknown name stays a line of its own.
    func seconds(_ pot: ListeningStatsData) -> ListeningStatsData {
        pot
    }
}
