// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

/// Whether anything of the app may go over iCloud now: the person's switch,
/// and no Mär sync service, which replaces iCloud. A service access that
/// cannot be read counts as set up. The three doors to iCloud (the shared
/// key-value store, the CloudKit zones, the iCloud keychain) ask here, so a
/// caller that forgets the switch still gets nothing through.
nonisolated enum ICloudWay {
    static func isOpen(syncEnabled: Bool = AppStorageKeys.podcastICloudSyncEnabled,
                       serviceAccess: Bool = MaerSyncAccess.read().servesFamilies) -> Bool {
        syncEnabled && !serviceAccess
    }
}
