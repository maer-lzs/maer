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

/// The side column is built once: one capsule, one round button. No other
/// place builds a part of it, and its measure, spacing and material stand in
/// `SideColumnStyle`.
struct SideColumnPartsTests {
    @Test("the column takes the brightness the page asks for, otherwise the app's")
    @MainActor
    func theColumnTakesThePagesBrightness() {
        #expect(SideColumnStyle.scheme(page: .dark, system: .light) == .dark)
        #expect(SideColumnStyle.scheme(page: nil, system: .light) == .light)
        #expect(SideColumnStyle.scheme(page: nil, system: .dark) == .dark)
    }

    @Test("only the visible tab's page is heard, and a page that says nothing leaves the answer of another")
    @MainActor
    func onlyTheVisiblePageIsHeard() {
        #expect(SideColumnStyle.asked(.dark, visible: true) == .dark)
        #expect(SideColumnStyle.asked(.dark, visible: false) == nil, "a hidden tab's page colours the column")
        var heard: ColorScheme? = .dark
        SideColumnSchemeKey.reduce(value: &heard) { nil }
        #expect(heard == .dark)
        SideColumnSchemeKey.reduce(value: &heard) { .light }
        #expect(heard == .light)
    }

    private final class Heard {
        var scheme: ColorScheme?
    }

    private struct Listener<Page: View>: View {
        let heard: Heard
        let page: Page
        @State private var scheme: ColorScheme?

        var body: some View {
            page
                .onPreferenceChange(SideColumnSchemeKey.self) { scheme = $0 }
                .onChange(of: scheme) { _, scheme in heard.scheme = scheme }
        }
    }

    /// The book page and the episode page wear this one modifier. That a page
    /// pushed over them takes the word back needs a drawn stack.
    @Test("a dark page that stands on the screen tells the column so")
    @MainActor
    func theDarkPageReachesTheColumn() async {
        let heard = Heard()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        window.rootViewController = UIHostingController(
            rootView: Listener(heard: heard, page: Color.black.darkPageBesideSideColumn()))
        window.isHidden = false
        defer { window.isHidden = true }
        await eventually("the dark page is heard") {
            window.layoutIfNeeded()
            return heard.scheme == .dark
        }
    }

    @Test("the collapsed capsule shows the active tab alone; a tap on it opens the column and keeps the page")
    @MainActor
    func theCapsuleCollapsesWithTheBar() {
        let cells = [MediaType.home, .audiobooks, .podcasts].map(TabBarCell.init(mediaType:))
        #expect(TabBarCell.shown(cells, selected: cells[1].id, collapsed: true) == [cells[1]])
        #expect(TabBarCell.shown(cells, selected: cells[1].id, collapsed: false) == cells)
        #expect(TabBarCell.tapOnlyOpens(collapsed: true, tapped: .audiobooks, selected: .audiobooks))
        #expect(!TabBarCell.tapOnlyOpens(collapsed: false, tapped: .audiobooks, selected: .audiobooks), "a tap on the open column no longer returns to the root")
        #expect(!TabBarCell.tapOnlyOpens(collapsed: true, tapped: .podcasts, selected: .audiobooks))
    }
}
#endif
