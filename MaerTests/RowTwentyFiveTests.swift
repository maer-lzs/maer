// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every start of the UI harness comes up on Start, so no journey inherits
/// the tab the one before it left; only the journey that measures the
/// restore asks for it.
struct HarnessStartTabTests {
    @Test("a harness start begins on Start, seeded or bare; only -uitest-keeptab and a start outside the harness restore the tab")
    func everyHarnessStartBeginsOnStart() {
        #expect(!UITestSeed.restoresLastTab(arguments: ["-uitest-harness", "-uitest"]), "a seeded start")
        #expect(!UITestSeed.restoresLastTab(arguments: ["-uitest-harness", "-AppleLanguages", "(de)"]),
                "a bare harness start inherits the tab of the journey before it")
        #expect(UITestSeed.restoresLastTab(arguments: ["-uitest-harness", "-uitest", "-uitest-keeptab"]))
        #expect(UITestSeed.restoresLastTab(arguments: ["Maer"]), "a start outside the harness")
    }

    @Test("Fence: the tab bar asks the rule for its first tab", .needsTheSources)
    func theTabBarAsksTheRule() throws {
        let view = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Views/LibraryView.swift")))
        #expect(view.contains("UITestSeed.restoresLastTab(arguments:") && !view.contains("args.contains(\"-uitest\")"),
                "the view reads the start's arguments itself")
    }
}

/// No journey depends on what the journeys before it left on Start: the map
/// of sources stands on Start only while nothing is set up, and the seeded
/// journeys leave their content behind. A journey reaches the map through
/// the settings, where it always stands, or starts with `-uitest-setup`.
struct JourneyMapFenceTests {
    @Test("Fence: every journey that looks for the map of sources opens the settings first or starts the setup", .needsTheSources)
    func theMapIsReachedThroughTheSettings() throws {
        let journeys = SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerUITests"))
            .filter { $0.pathExtension == "swift" }
        var offenders: [String] = []
        for file in journeys {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for body in text.components(separatedBy: "func test").dropFirst() {
                guard let map = body.range(of: "\"source-map-") else { continue }
                let before = body[..<map.lowerBound]
                // The gear by its name, or the one helper of the server
                // journeys that taps it (`ServerJourneys.openSettings`).
                if before.contains("\"open-settings\"") || before.contains("openSettings(app)")
                    || body.contains("-uitest-setup") { continue }
                offenders.append("\(SourceTree.relativePath(of: file)): test\(body.prefix(while: { $0 != "(" }))")
            }
        }
        #expect(offenders.isEmpty, "a journey looks for the map on Start, where it stands only while nothing is set up: \(offenders)")
    }
}

/// A list of texts in the settings that holds something else is set aside
/// at its read, so the write after it cannot replace it in silence
/// (the rule of `CorruptStore.setAsideUnlessTexts`, at the one door).
struct TextListDoorTests {
    private static func defaults() -> UserDefaults {
        let name = "TextListDoorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("a value of another kind under a key of texts reads as not set and lies aside; a write after it leaves the aside copy")
    func anotherKindIsSetAside() {
        let defaults = Self.defaults()
        defaults.set(["a": 1], forKey: "texts")
        #expect(AppStorageKeys.stringArray("texts", defaults: defaults) == nil)
        #expect(defaults.object(forKey: CorruptStore.asideKey("texts")) as? [String: Int] == ["a": 1],
                "the value is not set aside at its read")
        defaults.set(["new"], forKey: "texts")
        #expect(defaults.object(forKey: CorruptStore.asideKey("texts")) as? [String: Int] == ["a": 1],
                "the write replaced the value in silence")
    }

    @Test("a readable list reads as before, a missing key as not set and without an aside copy")
    func aReadableListReadsAsBefore() {
        let defaults = Self.defaults()
        defaults.set(["a", "b"], forKey: "texts")
        #expect(AppStorageKeys.stringArray("texts", defaults: defaults) == ["a", "b"])
        #expect(AppStorageKeys.stringArray("missing", defaults: defaults) == nil
                && defaults.object(forKey: CorruptStore.asideKey("missing")) == nil)
    }

    @Test("Fence: every list of texts in the settings is read through the door, and the door sets aside", .needsTheSources)
    func everyReadGoesThroughTheDoor() throws {
        let door = "Sources/Models/AppStorageKeys+Door.swift"
        let outside = try SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"))
            .filter { $0.pathExtension == "swift" }
            .filter { SourceTree.relativePath(of: $0) != door }
            .filter { try SyncContractFenceTests.stripped(SourceTree.text($0)).contains("stringArray(forKey:") }
            .map(SourceTree.relativePath(of:))
        #expect(outside.isEmpty, "a list of texts read past the door: \(outside)")
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(door)))
        #expect(text.contains("CorruptStore.setAsideUnlessTexts("), "the door does not set aside")
    }
}
#endif
