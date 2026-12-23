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

/// In the settings every row with a symbol stands on one text edge: no row
/// indents itself by a number of its own, and no symbol is wider than the
/// column the list gives it (seen on the device at 375 pt).
struct SettingsEdgeTests {
    /// Lines that move something off the text edge but are no row indent,
    /// each with its reason. An entry whose line is gone turns the fence
    /// red, so the list only holds what still stands.
    static let notRowIndents: [String: String] = [
        "SettingsView.swift: .padding(.horizontal, 12)":
            "the inner padding of a tab choice capsule, measured to fit five text pills at 430 pt; no row",
        "SettingsView.swift: .padding(.horizontal)":
            "the strip of tab choices above the list keeps the system margin; no row",
        "PremiumFeedsSection.swift: .padding(.horizontal, 6).padding(.vertical, 2)":
            "the inner padding of the capsule that names a feed's class beside its title; no row",
        "SetupView.swift: .padding(.horizontal)":
            "the button pinned below the setup form keeps the system margin; no row",
        "RowsSettingsView.swift: .padding(.leading, row.group == nil ? 0 : groupIndent)":
            "the switches of a group of shares stand in under the group's title, decided, by a scaled value",
        "CardPillControls.swift: .padding(.horizontal, 14)":
            "the inner padding of the glyph-and-word capsule (PillLabel), reached through the Retry of a failed load; no row",
        "CardPillControls.swift: .padding(.horizontal, 9)":
            "the inner padding of the card corner capsule in the same file; no row",
        "MediaTabBar.swift: .padding(.horizontal, TabBarMetrics.Capsule.horizontalPadding)":
            "the inner padding of a tab cell in the upright section bar beside the side column; no row",
        "MediaTabBar.swift: .padding(.horizontal, Self.pillGap)":
            "the end padding of the section bar's capsule, equal to the pill's inset along it; no row",
    ]

    /// Every source of the app, comments cut, by its path below the root.
    static func sources() throws -> [String: String] {
        let folder = SourceTree.root.appendingPathComponent("Sources")
        var code: [String: String] = [:]
        for url in SourceTree.files(under: folder) where url.pathExtension == "swift" {
            code[SourceTree.relativePath(of: url)] = SyncContractFenceTests.stripped(try SourceTree.text(url))
        }
        return code
    }

    /// The settings files: the file of the settings sheet and every file
    /// whose view it builds, embedded or as a page, followed through all
    /// views they build in turn. Found from the calls, not from file names,
    /// so a section the settings embed counts whatever it is called.
    nonisolated static func reached(from root: String, in code: [String: String]) throws -> Set<String> {
        var declared: [String: Set<String>] = [:]
        let declaration = #/(?:struct|class|enum)\s+([A-Z][A-Za-z0-9_]*)[^{\n]*:[^{\n]*\bView\b/#
        for (path, text) in code {
            for match in text.matches(of: declaration) { declared[String(match.output.1), default: []].insert(path) }
        }
        let builds = try declared.map { name, paths in
            (try Regex("(?:^|[^A-Za-z0-9_.])\(name)\\s*\\(").anchorsMatchLineEndings(), paths)
        }
        var seen: Set<String> = [root]
        var todo = [root]
        while let path = todo.popLast() {
            let text = code[path] ?? ""
            for (build, paths) in builds where paths.contains(where: { !seen.contains($0) }) && text.contains(build) {
                for next in paths where seen.insert(next).inserted { todo.append(next) }
            }
        }
        return seen
    }

    /// At an accessibility size the system lets a wrapped title flow under
    /// the symbol; `RowLabelStyle` keeps the title's edge, so a wrapped title
    /// is narrower and stands taller than one that flows. A switch and a hint
    /// line set the style themselves: laid out alone they are as tall as with
    /// the style from outside. The settings sheet's own setting is held by
    /// `SettingsRowsFenceTests` in `tools/fences`.
    /// Asked at the first of them: at the third no wording changed its height
    /// with the style, so the case would hold nothing there.
    @Test("at an accessibility size the switch and the hint line keep their title's edge by themselves")
    @MainActor
    func titlesKeepTheirEdgeAtAccessibilitySizes() throws {
        let size = DynamicTypeSize.accessibility1
        func height(_ row: some View) -> CGFloat {
            UIHostingController(rootView: row.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
        }
        // Not every length shows the style: the room under the symbol has to
        // save the system a line at this size.
        let words = try #require((8...40).lazy.map { Array(repeating: "word", count: $0).joined(separator: " ") }.first { words in
            let title = Label { Text(verbatim: words) } icon: { Image(systemName: "gear") }
            return height(title) != height(title.labelStyle(RowLabelStyle()))
        }, "the precondition: the style shows in the height")
        let hint = HintLine(systemImage: "exclamationmark.triangle") { Text(verbatim: words) }
        let row = AppSwitch(isOn: .constant(true)) { Label { Text(verbatim: words) } icon: { Image(systemName: "gear") } }
        // The same content with the system's label, and with the style.
        let sentence = Label { Text(verbatim: words).font(.footnote) } icon: { Image(systemName: "exclamationmark.triangle") }
        let title = Label { Text(verbatim: words) } icon: { Image(systemName: "gear") }
        let toggle = Toggle(isOn: .constant(true)) { title.labelStyle(RowLabelStyle()) }
        #expect(abs(height(hint) - height(sentence.labelStyle(RowLabelStyle()))) < 1, "the hint line leaves its label to the system")
        #expect(abs(height(row) - height(toggle)) < 1, "the switch leaves its label to the system")
    }

}
#endif
