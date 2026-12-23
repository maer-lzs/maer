// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// The vertical preview grids on the tab roots end with the line that leads
/// to their full page, the same page as the chevron above. The line stands
/// only where the page shows more than the preview.
@MainActor
struct PreviewGridShowAllTests {
    private func height(hasMore: Bool) -> CGFloat {
        UIHostingController(rootView: ShowAllRow(total: 225, hasMore: hasMore, destination: LibraryListRoute.allBooks))
            .sizeThatFits(in: CGSize(width: 340, height: 1_000)).height
    }

    @Test("the line to the full page stands where the page shows more, and takes no room where it does not")
    func everyPreviewGridEndsWithItsLine() {
        #expect(height(hasMore: true) > 10, "no line under a cut grid")
        #expect(height(hasMore: false) < 1, "a line to a page that shows nothing more")
    }
}
#endif
