// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The string catalog lies in the order Xcode writes. Xcode sorts the keys
/// with the localized standard comparison whenever it syncs the catalog, so
/// a key added by hand at any other place is moved by the next build in the
/// IDE, and the tree is dirty again: the release fence then stops the
/// archive ("dirty tree"). Measured on the Xcode 27 rewrite of 25.09.2026:
/// no key and no translation changed, 23 hand-placed keys were moved and
/// three unused ones marked stale. The writer that reproduces Xcode's output
/// byte for byte sorts exactly like this.
///
/// **How to add a key by hand:** at its place in this order, or let Xcode
/// place it. `InfoPlist.xcstrings` is not held here: Xcode 27 left it
/// untouched in both measured rewrites.
struct StringCatalogOrderTests {
    /// The catalog as a dictionary: key to its entry.
    static func entries() throws -> [String: [String: Any]] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["strings"] as? [String: [String: Any]])
    }

    /// The keys the views look up at runtime through `LocalizedStringKey(String)`:
    /// the guide steps, notes and one-liners. Neither Xcode nor the compiler
    /// sees them, so Xcode marks them stale on every sync and a cleanup would
    /// drop their German. They are held as `manual`, which Xcode leaves alone.
    static var dynamicKeys: [String] {
        ImportGuide.allCases.flatMap { $0.steps + $0.notes }
            + [ImportGuide.pocketCastsPrivacyLine]
            + ServerGuides.localizedKeys
    }

    @Test("Every dynamic guide key stands in the catalog as manual, otherwise its German drops out at the next cleanup", .needsTheSources)
    func everyDynamicGuideKeyIsHeldManual() throws {
        let entries = try Self.entries()
        let keys = Set(Self.dynamicKeys)
        #expect(keys.count == 40, "the dynamic keys were read: \(keys.count)")
        let missing = keys.filter { entries[$0] == nil }.sorted()
        #expect(missing.isEmpty, "dynamic keys without a catalog entry: \(missing)")
        let unheld = keys.filter { entries[$0] != nil && (entries[$0]?["extractionState"] as? String) != "manual" }.sorted()
        #expect(unheld.isEmpty, "dynamic keys not marked manual: \(unheld)")
    }
}
#endif
