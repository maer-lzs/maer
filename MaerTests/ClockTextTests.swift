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

    @Test("a position: m:ss below an hour, h:mm:ss from an hour, cut; anything else is the start")
    func aPosition() {
        #expect(ClockText.position(303) == "5:03")
        #expect(ClockText.position(3723) == "1:02:03")
        #expect(ClockText.position(59.9) == "0:59")
        #expect(ClockText.position(-5) == "0:00")
        #expect(ClockText.position(.nan) == "0:00")
        #expect(ClockText.position(1e30) == "0:00")
        #expect(ClockText.position(303, alwaysHours: true) == "0:05:03")
    }

    @Test("a length is rounded, an unknown one is empty")
    func aLength() {
        #expect(ClockText.length(224.6) == "3:45")
        #expect(ClockText.length(4500) == "1:15:00")
        #expect(ClockText.length(0) == "")
        #expect(ClockText.length(.nan) == "")
    }
}
#endif
