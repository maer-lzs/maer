// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// An empty state wraps in a narrow column instead of ending in an
/// ellipsis, at the column widths of the fold (closed about 380, one column
/// of the open fold between 330 and 450), with the German heading of a
/// playlist that could not load. Two ways cut the bare
/// `ContentUnavailableView`, and the witness measures both: in a list row
/// on iOS 27 it draws its heading in one line's height whatever the line
/// limit (measured as the ink of the drawn row), and on iOS 18 a line limit
/// of the container reaches its heading (measured as rendered height). The
/// counter probe shows the measure of the running system sees its cut.
@MainActor
struct EmptyStateViewTests {
    private static let widths: [CGFloat] = [330, 380, 450]

    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        let renderer = ImageRenderer(content: view
            .environment(\.locale, Locale(identifier: "de"))
            .frame(width: width))
        renderer.scale = 2
        return renderer.uiImage?.size.height ?? 0
    }

    /// The view as the one row of a plain list in a window of `width`,
    /// drawn, and the number of pixel rows that hold black: the heading's
    /// ink, as the other texts are grey.
    private func headingInk(_ row: some View, width: CGFloat) async throws -> Int {
        let list = List { row }
            .listStyle(.plain)
            .environment(\.locale, Locale(identifier: "de"))
        // The ink is black only in the light appearance; the simulator's
        // own setting must not decide the measure.
        return await DrawnSurface.inWindow(list, size: CGSize(width: width, height: 600)) { window in
            @MainActor func ink() throws -> Int {
                window.layoutIfNeeded()
                let drawn = try DrawnSurface.pixels(window)
                return (0..<drawn.height).filter { y in (0..<drawn.width).contains { drawn[$0, y].brightest < 30 } }.count
            }
            // SwiftUI names no moment when the first row is drawn: the
            // measure is the picture that stands unchanged three times.
            var last = 0, same = 0
            await eventually("the row stands still") {
                let now = (try? ink()) ?? 0
                same = now > 0 && now == last ? same + 1 : 0
                last = now
                return same >= 3
            }
            return last
        }
    }

    private var failedPlaylist: some View {
        EmptyStateView("Couldn't load tracks", systemImage: "music.note",
                       description: Text("The source did not answer."))
    }

    private var shortHeading: some View {
        EmptyStateView("No tracks", systemImage: "music.note",
                       description: Text("The source did not answer."))
    }

    private var bare: some View {
        ContentUnavailableView {
            Label("Couldn't load tracks", systemImage: "music.note")
        } description: {
            Text("The source did not answer.")
        }
    }

    @Test("In a list row the heading stands in two lines at 330 and 380 pt, in one at 450")
    func theHeadingWrapsInAListRow() async throws {
        for width in Self.widths {
            let long = try await headingInk(failedPlaylist, width: width)
            let short = try await headingInk(shortHeading, width: width)
            #expect(short > 0, "nothing drawn at \(width)")
            if width < 450 {
                #expect(Double(long) > 1.5 * Double(short), "the heading stands on one line at \(width) pt")
            } else {
                #expect(long >= short)
            }
        }
    }

    @Test("Under a line limit of the container the heading stays as tall as without one")
    func aContainerLineLimitDoesNotReachTheHeading() {
        for width in Self.widths {
            let free = height(failedPlaylist, width: width)
            #expect(free > 0, "nothing rendered at \(width)")
            #expect(height(failedPlaylist.lineLimit(1), width: width) == free,
                    "the heading is cut at \(width) pt under a container line limit")
        }
    }

    @Test("Counter probe: the bare ContentUnavailableView truncates on the running system")
    func theBareSystemViewIsCut() async throws {
        if #available(iOS 27, *) {
            #expect(try await headingInk(bare, width: 330) < headingInk(failedPlaylist, width: 330),
                    "the bare view wraps its heading in a list row")
        } else {
            #expect(height(bare.lineLimit(1), width: 330) < height(failedPlaylist, width: 330),
                    "the bare view keeps two lines under a container line limit")
        }
    }
}
#endif
