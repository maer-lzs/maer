// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The colours of a cover on a page: neutral until a cover gave its own.
@MainActor
struct CoverAccentTests {
    @Test("a loader starts neutral and wears the colours of its cover after the load")
    func theCoverGivesItsColours() async throws {
        let loader = CoverColorLoader()
        #expect(!loader.hasAccent)
        await loader.load(from: nil)
        #expect(!loader.hasAccent, "no cover gave a colour")
        // A cover whose colours are known already, so nothing is fetched.
        let cover = try #require(URL(string: "https://covers.example.invalid/accent-\(UUID().uuidString).jpg"))
        let name = ImageCache.fileKey(for: cover)
        let accent = Color(red: 0.9, green: 0.5, blue: 0.1)
        CoverColorLoader.colorCache[name] = (accent, .black, .white)
        defer { CoverColorLoader.colorCache[name] = nil }
        await loader.load(from: cover)
        #expect(loader.hasAccent)
        #expect(loader.accent == accent && loader.topAccent == .black && loader.bottomAccent == .white)
    }

    @Test("a load whose surface shows another cover by now leaves the color as it is")
    func anEndedLoadSetsNoColor() async throws {
        let cover = try #require(URL(string: "https://covers.example.invalid/ended-\(UUID().uuidString).jpg"))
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
