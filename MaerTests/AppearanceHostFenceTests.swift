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

/// The chosen appearance holds in every leaf. A sheet and a full-screen
/// cover are presentation hosts of their own: the root's preference never
/// reaches them, so each of them carries the ONE building block. A leaf
/// that keeps its own scheme on purpose stands in the exception list, by
/// name and with a reason.
struct AppearanceHostFenceTests {
    @Test("The choice reads ONE place: system follows the device, light and dark prevail, unknown values follow the system", .needsTheSources)
    func theChoiceIsReadInOnePlace() throws {
        #expect(AppearanceChoice.of("light") == .light)
        #expect(AppearanceChoice.of("dark") == .dark)
        #expect(AppearanceChoice.of("system") == .system)
        #expect(AppearanceChoice.of(nil) == .system)
        #expect(AppearanceChoice.of("sepia") == .system, "an unknown value is no decision")
        // The style the host sets on the windows: light and dark set it,
        // the system choice sets none.
        #expect(AppearanceHost.style(AppearanceChoice.of("light")) == .light)
        #expect(AppearanceHost.style(AppearanceChoice.of("dark")) == .dark)
        #expect(AppearanceHost.style(AppearanceChoice.of("system")) == .unspecified)
        // Nobody else sets a scheme or a style; only drive mode keeps its own.
        var readers: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() where file.path.contains("/Sources/") {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let schemes = code.components(separatedBy: "preferredColorScheme(").count - 1
            let styles = code.components(separatedBy: "overrideUserInterfaceStyle = ").count - 1
            if schemes + styles > 0 { readers.append("\(file.lastPathComponent): \(schemes)/\(styles)") }
        }
        #expect(readers.sorted() == ["AppearanceHost.swift: 0/1", "DriveModeView.swift: 1/0"],
                "a file sets a colour scheme beside the building block: \(readers)")
    }

    /// A preferred scheme of nil would leave an open sheet in the former
    /// one, so the choice goes to the windows of the scene, also to those
    /// that do not carry it themselves.
    @Test("the choice reaches every window of the scene, at once and when it changes; the system choice frees them")
    @MainActor
    func theChoiceReachesEveryWindow() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let before = scene.windows.map { ($0, $0.overrideUserInterfaceStyle) }
        defer { for (window, style) in before { window.overrideUserInterfaceStyle = style } }
        let own = OwnDefaults([AppStorageKeys.appearance: "dark"])
        defer { own.remove() }
        let neighbour = UIWindow(windowScene: scene)
        neighbour.isHidden = false
        defer { neighbour.isHidden = true }
        let page = Text(verbatim: "x").modifier(AppearanceHost()).defaultAppStorage(own.defaults)
        await DrawnSurface.inWindow(page, size: CGSize(width: 100, height: 100)) { window in
            for (choice, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light), ("system", .unspecified)] {
                own.defaults.set(choice, forKey: AppStorageKeys.appearance)
                await eventually("\(choice) reaches both windows") {
                    window.layoutIfNeeded()
                    return window.overrideUserInterfaceStyle == style && neighbour.overrideUserInterfaceStyle == style
                }
            }
        }
    }
}
#endif
