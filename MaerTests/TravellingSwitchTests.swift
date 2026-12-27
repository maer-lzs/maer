// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
@testable import Maer

/// A switch whose choice travels says the change with its key, so the change
/// carries its moment to the other devices.
@MainActor
struct TravellingSwitchTests {
    @MainActor
    private final class Box {
        var on = false
        var rung = "system"
        var noted: [String] = []
    }

    @Test("a change by the person is stored and noted under its key, a reading notes nothing")
    func aChangeIsNoted() {
        let box = Box()
        let plain = Binding(get: { box.on }, set: { box.on = $0 })
        let travelling = plain.travelling(as: "choice") { value, key in
            box.noted.append("\(key)=\(value as? Bool == true) stored=\(box.on)")
        }
        #expect(!travelling.wrappedValue && box.noted.isEmpty)
        travelling.wrappedValue = true
        travelling.wrappedValue = false
        #expect(!box.on)
        #expect(box.noted == ["choice=true stored=true", "choice=false stored=false"], "the other devices hear: \(box.noted)")
    }

    @Test("a chosen rung of a picker is noted with its value")
    func aChosenRungIsNoted() {
        let box = Box()
        let rung = Binding(get: { box.rung }, set: { box.rung = $0 }).travelling(as: "rung") { value, key in
            box.noted.append("\(key)=\(value as? String ?? "none")")
        }
        rung.wrappedValue = "dark"
        #expect(box.rung == "dark" && box.noted == ["rung=dark"], "the other devices hear: \(box.noted)")
    }
}
#endif
