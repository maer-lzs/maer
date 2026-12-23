// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A test puts its own settings and its own keychain in place of the
    /// app's (`OwnSettings.store`, `KeychainCalls.own`). The app only reads
    /// the two seams: set in the app, they would send a sign-in or a choice
    /// of the person to a store that is gone with the task.
    @Suite struct OwnStoreSeamFenceTests {
        /// The declaration, and the one form that reads the settings' seam.
        static let settingsForms = ["enum OwnSettings {", "if let own = OwnSettings.store {"]

        /// What a file does with the seams beyond declaring and reading them.
        /// The projected value (`$own`, `$store`) is the only way to set a
        /// task-local value; the settings' seam is named in no other form,
        /// so a second name for it is a finding too. `$store` alone is also
        /// the binding of a view, so there the setting call counts.
        static func setters(in file: TreeFile) -> [String] {
            var text = file.squeezed
            guard ["OwnSettings", "$store", "$own"].contains(where: { text.contains($0) }) else { return [] }
            for form in settingsForms { text = text.replacingOccurrences(of: form, with: "") }
            // Simple boundaries: the default ones see none at the dot of
            // `$own.withValue` or before the name in `Maer.OwnSettings`.
            let settings = text.matches(of: #/\S*\bOwnSettings\b\S*/#.wordBoundaryKind(.simple)).map { String($0.output) }
            let withValue = text.matches(of: #/\$store ?\.withValue\b/#.wordBoundaryKind(.simple)).map { String($0.output) }
            let keychain = text.matches(of: #/\S*\$own\b\S*/#.wordBoundaryKind(.simple)).map { String($0.output) }
            return settings + withValue + keychain
        }

        @Test("nothing in the app sets the settings or the keychain of a test")
        func theAppOnlyReadsTheSeams() throws {
            let offenders = [
                "OwnSettings.$store.withValue({ own }) { }",
                "OwnSettings\n    .$store.withValue({ own }) { }",
                "typealias Other = OwnSettings",
                "extension OwnSettings { static func f() { $store.withValue({ own }) { } } }",
                "func f() { $store\n    .withValue({ own }) { } }",
                "KeychainCalls.$own.withValue(calls) { }",
                "extension KeychainCalls { static func f() { $own.withValue(nil) { } } }",
            ]
            try Fence.eachFile(Tree.shared.shipped(), offenders: offenders.map { TreeFile(path: "Sources/X.swift", text: $0) },
                               rule: Self.setters)
        }

        @Test("reading a seam, a binding of a view and a comment are no findings")
        func theReader() {
            let quiet = [
                "if let own = OwnSettings.store { return own() }",
                "TextField(\"\", text: $store.name)",
                "Toggle(isOn: $ownServer) { }",
                "// OwnSettings.$store.withValue({ own }) { }",
                "if let own { return own }",
            ]
            for text in quiet { #expect(Self.setters(in: TreeFile(path: "Sources/X.swift", text: text)).isEmpty, "\(text)") }
        }

        /// Each seam by the file that declares it and its declaration.
        static let declarations = [
            "Sources/Models/AppStorageKeys+Door.swift": "@TaskLocal static var store:",
            "Sources/Networking/KeychainStore.swift": "@TaskLocal static var own:",
        ]

        /// What is wrong with the declaration of the seam in a file: it is
        /// not there once, or a build without `DEBUG` has it too.
        static func declarationFaults(in file: TreeFile) -> [String] {
            guard let declaration = declarations[file.path] else { return ["no seam is known here"] }
            var debugOnly: [Bool] = []
            var places: [Bool] = []
            for line in file.lines.map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if line.hasPrefix("#if ") {
                    debugOnly.append(line == "#if DEBUG")
                } else if line.hasPrefix("#else"), !debugOnly.isEmpty {
                    debugOnly[debugOnly.count - 1] = false
                } else if line.hasPrefix("#endif"), !debugOnly.isEmpty {
                    debugOnly.removeLast()
                } else if line.hasPrefix(declaration) {
                    places.append(debugOnly.contains(true))
                }
            }
            guard places.count == 1 else { return ["\(places.count) declarations of the seam"] }
            return places[0] ? [] : ["the seam stands outside DEBUG"]
        }

        @Test("the two seams stand once each, and only in a debug build")
        func theSeamsAreDebugOnly() throws {
            let files = try Tree.shared.files(Self.declarations.keys.sorted())
            let offenders = files.flatMap { file in
                [file.replacing("#if DEBUG", with: "#if os(iOS)"), file.replacing("@TaskLocal static var", with: "static var")]
            }
            Fence.eachFile(files, offenders: offenders, rule: Self.declarationFaults)
        }
    }
}
