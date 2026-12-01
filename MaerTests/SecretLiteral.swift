// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
@testable import Maer

/// Witnesses write a stored keychain value as a literal (`.value("token")`).
/// Only the test target may: in the app a secret comes from the keychain or
/// a field, never from the source.
extension Secret: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self.init(value) }
}
#endif
