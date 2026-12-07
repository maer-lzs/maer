// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A name from outside (an id, an address) as one component of a path on
/// this device. Pure.
nonisolated enum PathComponent {
    /// `name` when it is one name: not empty, not `.` or `..`, no separator
    /// and no control character. Nil otherwise; the caller then names the
    /// place itself, never with the name it was given.
    static func safe(_ name: String) -> String? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
        guard !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return name
    }

    /// Whether `url` lies below `base`, both resolved (dot names and
    /// links); `base` itself is not below itself. Asked before a removal.
    static func isInside(_ url: URL, _ base: URL) -> Bool {
        let inner = url.standardizedFileURL.resolvingSymlinksInPath().path
        let outer = base.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = outer.hasSuffix("/") ? outer : outer + "/"
        return inner.hasPrefix(prefix) && inner.count > prefix.count
    }
}
