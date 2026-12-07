// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// The German of a catalog sentence, as the owner chose its wording: a
/// witness asks the catalog itself, not a copy of it. Nil when the key or
/// its German is missing.
enum AnswerSentences {
    private static func entry(_ key: String) throws -> [String: Any]? {
        let url = SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = catalog?["strings"] as? [String: Any]
        let localizations = (strings?[key] as? [String: Any])?["localizations"] as? [String: Any]
        return localizations?["de"] as? [String: Any]
    }

    /// The German of a plain sentence.
    static func german(_ key: String) throws -> String? {
        ((try entry(key))?["stringUnit"] as? [String: Any])?["value"] as? String
    }

    /// The German of one plural form (`one`, `other`) of a counted sentence.
    static func german(_ key: String, plural form: String) throws -> String? {
        let plural = ((try entry(key))?["variations"] as? [String: Any])?["plural"] as? [String: Any]
        return ((plural?[form] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
    }
}
#endif
