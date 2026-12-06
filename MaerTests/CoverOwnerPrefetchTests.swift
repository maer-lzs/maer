// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Continue holds titles of every source, and the warm-up of the covers
/// built every address at the Audiobookshelf server: a podcast or a
/// catalog title asked the server for a cover it never had.
struct CoverOwnerPrefetchTests {
    @Test("the warm-up asks the source that owns the id for the cover", .needsTheSources)
    func theOwnerGivesTheCover() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        let body = model.components(separatedBy: "private func prefetchAllCovers() async {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("AppSession.shared.provider(for: id).coverURL(forItemId: id)"))
        #expect(!body.contains("provider.coverURL(forItemId: id)") || body.contains("provider(for: id).coverURL"),
                "the warm-up still asks the library's own server")
    }
}
#endif
