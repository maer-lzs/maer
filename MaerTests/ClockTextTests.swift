// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// One form of a time on every surface: m:ss below an hour, h:mm:ss from
/// an hour.
struct ClockTextTests {
    @Test("a time is written in one place", .needsTheSources)
    func oneFormInOnePlace() throws {
        let excluded: Set<String> = ["ClockText.swift", "PlaylistPresentation.swift", "DriveModeView.swift"]
        var found: [String: Int] = [:]
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() where !excluded.contains(name) {
            let count = ["String(format: \"%d:%02d", "\"%02d:%02d\"", ".hourMinuteSecond"]
                .map { text.components(separatedBy: $0).count - 1 }.reduce(0, +)
            if count > 0 { found[name] = count }
        }
        #expect(found.isEmpty, "a time written beside the one form: \(found)")
    }
}
#endif
