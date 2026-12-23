// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The shared key-value store of iCloud has one door, its change
    /// notification one question (why), and its primitives stand only in
    /// the key-value carriers, never in a runner above them.
    @Suite struct CloudStoreFenceTests {
        static let door = "Sources/Networking/CloudKeyValue.swift"
        static let watch = "Sources/Networking/CloudQuotaWatch.swift"

        @Test("only the door names the real store")
        func onlyTheDoorNamesTheRealStore() throws {
            let files = try Tree.shared.shipped()
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "let store = NSUbiquitousKeyValueStore.default"),
                TreeFile(path: Self.door, text: "let store = InMemoryCloudStore()"),
            ]) { files in
                let naming = files.filter { $0.code.contains("NSUbiquitousKeyValueStore.default") }.map(\.path)
                return naming == [Self.door] ? [] : ["the real store is named in \(naming)"]
            }
        }

        @Test("every observer of the store's change notification asks the one watch why it fired")
        func everyObserverAsksWhy() throws {
            let observers = try Tree.shared.shipped().filter { $0.code.contains("didChangeExternallyNotification") }
            Fence.eachFile(observers, offenders: [
                TreeFile(path: "Sources/X.swift", text: "name: NSUbiquitousKeyValueStore.didChangeExternallyNotification\nonChange?()"),
                TreeFile(path: "Sources/X.swift", text: "let reason = CloudQuotaWatch.reason(of: note)\nonChange?()"),
            ]) { file in
                file.code.contains("CloudQuotaWatch.reason(of:") && file.code.contains("note(reason:") ? [] : ["does not ask why"]
            }
        }

        @Test("the comparison with a full store stands once, in the rule the note asks")
        func theQuotaRuleStandsOnce() throws {
            let files = try Tree.shared.shipped()
            let watch = try files.at(Self.watch)
            let constant = "NSUbiquitousKeyValueStoreQuotaViolationChange"
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "if reason == \(constant) {"),
                watch.appending("\nif reason == \(constant) {"),
                watch.replacing("guard isQuotaViolation(reason)", with: "guard true"),
            ]) { files in
                var findings: [String] = []
                for file in files {
                    let count = file.code.components(separatedBy: constant).count - 1
                    if count != (file.path == Self.watch ? 1 : 0) { findings.append("\(file.path) names the constant \(count) times") }
                }
                if !(try files.at(Self.watch).code.contains("guard isQuotaViolation(reason)")) { findings.append("the note does not ask the rule") }
                return findings
            }
        }

        /// What only a key-value carrier may say.
        static let primitives = ["cloud.dictionary(", "cloud.set(", "cloud.array(", "cloud.synchronize(",
                                 "store.synchronize(", "didChangeExternallyNotification"]

        @Test("the primitives of the store stand only in a key-value carrier or the watch, so no runner touches it")
        func noRunnerTouchesTheStore() throws {
            Fence.eachFile(try Tree.shared.shipped(), offenders: Self.primitives.map {
                TreeFile(path: "Sources/Networking/UserChoiceCloudSync.swift", text: "let held = \($0)forKey: k)")
            }) { file in
                guard !file.code.contains("final class KeyValue"), file.path != Self.watch else { return [] }
                return Self.primitives.filter { file.code.contains($0) }.map { "names the store: \($0)" }
            }
        }

        @Test("the key of the choices' blob is bound in the carrier and named else only among the person's own keys")
        func theChoicesKeyHasOneHome() throws {
            Fence.eachFile(try Tree.shared.shipped(), offenders: [
                TreeFile(path: "Sources/Networking/UserChoiceCloudSync.swift", text: "static let blobKey = \"userChoices\""),
            ]) { file in
                file.code.contains("\"userChoices\"") && !["ChoiceCarrier.swift", "DerivedStores.swift"].contains(file.name)
                    ? ["spells the key itself"] : []
            }
        }

        /// The launches of a text without a harness argument between the
        /// app's making and its start: the app of a UI test is another
        /// process, and only the argument tells it so.
        static func bareLaunches(in text: String) -> Int {
            var count = 0
            var search = text.startIndex
            while let start = text.range(of: "XCUIApplication()", range: search..<text.endIndex) {
                guard let launch = text.range(of: ".launch()", range: start.upperBound..<text.endIndex) else { break }
                if !text[start.upperBound..<launch.lowerBound].contains("-uitest") { count += 1 }
                search = launch.upperBound
            }
            return count
        }

        @Test("every launch of a UI test sets a harness argument")
        func everyUILaunchCarriesTheMarker() throws {
            let files = try Tree.shared.files(in: ["MaerUITests"])
            #expect(files.contains { $0.text.contains("XCUIApplication()") }, "no launch was found")
            Fence.eachFile(files, offenders: [
                TreeFile(path: "MaerUITests/X.swift", text: "let app = XCUIApplication()\napp.launch()"),
            ]) { file in
                let bare = Self.bareLaunches(in: file.text)
                return bare > 0 ? ["\(bare) launches without a harness argument"] : []
            }
        }

        @Test("the reader passes a launch with the argument")
        func theLaunchReader() {
            #expect(Self.bareLaunches(in: "let app = XCUIApplication()\napp.launchArguments += [\"-uitest-harness\"]\napp.launch()") == 0)
            #expect(Self.bareLaunches(in: "let app = XCUIApplication()\napp.launchArguments = []\napp.launch()") == 1)
        }
    }
}
