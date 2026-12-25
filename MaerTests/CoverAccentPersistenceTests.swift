// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The bottom bar's cover accent survives restarts. RGBA components
/// round-trip through UserDefaults, and a restored loader reports `hasAccent`.
@MainActor
struct CoverAccentPersistenceTests {
    @Test("RGBA components round-trip losslessly enough for a tint")
    func componentsRoundTrip() {
        let original = Color(red: 0.42, green: 0.13, blue: 0.77, opacity: 1)
        let comps = CoverColorLoader.components(of: original)
        #expect(comps.count == 4)
        let restored = CoverColorLoader.color(fromComponents: comps)
        #expect(restored != nil)
        #expect(CoverColorLoader.components(of: restored!)
                    .elementsEqual(comps, by: { abs($0 - $1) < 0.001 }))
        // Malformed input never crashes, just yields nil.
        #expect(CoverColorLoader.color(fromComponents: []) == nil)
        #expect(CoverColorLoader.color(fromComponents: [0.1, 0.2]) == nil)
    }

    @Test("a loader keeps the accent of its cover, and the next one restores it and reports hasAccent")
    func restoresPersistedAccent() async {
        let key = "bottomBarAccent"
        let own = OwnDefaults()
        defer { own.remove() }
        // The first run: nothing kept, the neutral state.
        let first = CoverColorLoader(persistenceKey: key, defaults: own.defaults)
        #expect(first.hasAccent == false)
        // A cover whose colors are known already, so nothing is fetched.
        let cover = URL(string: "https://covers.example.invalid/accent-\(UUID().uuidString).jpg")!
        let name = ImageCache.fileKey(for: cover)
        CoverColorLoader.colorCache[name] = (Color(red: 0.9, green: 0.5, blue: 0.1), .black, .white)
        defer { CoverColorLoader.colorCache[name] = nil }
        await first.load(from: cover)
        #expect(first.hasAccent)
        let relaunched = CoverColorLoader(persistenceKey: key, defaults: own.reopened)
        #expect(relaunched.hasAccent)
        #expect(CoverColorLoader.components(of: relaunched.accent)
                    .elementsEqual([0.9, 0.5, 0.1, 1.0], by: { abs($0 - $1) < 0.01 }))
    }

    @Test("a load whose surface shows another cover by now leaves the color as it is")
    func anEndedLoadSetsNoColor() async {
        let cover = URL(string: "https://covers.example.invalid/ended-\(UUID().uuidString).jpg")!
        let name = ImageCache.fileKey(for: cover)
        CoverColorLoader.colorCache[name] = (.red, .green, .blue)
        defer { CoverColorLoader.colorCache[name] = nil }
        let loader = CoverColorLoader()
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await loader.load(from: cover)
        }.value
        #expect(!loader.hasAccent, "the cover before colors the surface of the next one")
    }
}
#endif
