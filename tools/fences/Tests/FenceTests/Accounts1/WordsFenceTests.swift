// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Words a person reads that name something exact: the address of a
    /// sign-in, the switch they stand beside.
    @Suite struct AccountWordsFenceTests {
        @Test("the sentence for a refused return names the app's own address in every language")
        func theSentenceNamesTheOwnAddress() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("maer://oauth", with: "audiobookshelf://oauth"),
                catalog.replacing("Its administrator can add maer://oauth", with: "Its administrator can add an address"),
            ]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.key.contains("single sign-on. Its administrator can add maer://oauth") }
                let languages = Set(values.map(\.language)).subtracting(["en"])
                return (file.text.contains("audiobookshelf://oauth") ? ["names another app's address"] : [])
                    + (languages == ["de", "es", "fr", "it"] ? [] : ["the sentence stands in \(languages.sorted())"])
                    + values.filter { !$0.text.contains("maer://oauth") }.map { "\($0.language) names no address" }
            }
        }

        /// Each stored setting with the words that stand beside it.
        static let switches = [
            ("$autoPlayNext", "Start Next Book in Series Automatically"), ("$preloadEnabled", "Download While You Listen"),
            ("$preloadBudgetGB", "Space for It"), ("$preloadNextInSeries", "Download Next Book in Series Automatically"),
        ]

        @Test("the settings name the switches of the books and of the download while listening, each beside its own setting")
        func eachSwitchHasItsWords() throws {
            let settings = try Tree.shared.file("Sources/Views/SettingsView.swift")
            Fence.eachFile([settings], offenders: [
                settings.replacing("AppSwitch(isOn: $preloadEnabled)", with: "AppSwitch(isOn: $preloadNextInSeries)"),
                settings.replacing("Label(\"Space for It\"", with: "Label(\"Space\""),
                settings.replacing("Text(\"Download Automatically\")", with: "Text(\"Books\")"),
            ]) { file in
                let code = file.squeezed
                return Self.switches.filter { setting, words in
                    // The label follows its control before the next one begins.
                    guard let control = code.range(of: "(isOn: \(setting))") ?? code.range(of: "(selection: \(setting))"),
                          let label = code.range(of: "Label(\"", range: control.upperBound..<code.endIndex) else { return true }
                    return !code[label.upperBound...].hasPrefix(words + "\"")
                }.map { "\($0.0) does not stand beside \($0.1)" }
                    + (code.contains("header: { Text(\"Download Automatically\")") ? [] : ["the section has no header"])
            }
        }
    }
}
