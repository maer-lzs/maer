// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A class is an Objective-C class on Apple systems, and listing every
    /// class (XCTest at its start, crash and analytics libraries) realizes it
    /// on every system. A class that holds a type of a newer system than the
    /// floor then has no metadata for it below that system and crashes there.
    /// Such a type lives in a struct; a struct is in no class list.
    @Suite struct NewerSystemFenceTests {
        /// The lowest iOS the app runs on.
        static let floor = 18
        static let project = "Maer.xcodeproj/project.pbxproj"

        /// The lines that declare a class or an actor right under an iOS
        /// availability above the floor.
        static func classesOfANewerSystem(in file: TreeFile) -> [Int] {
            let lines = file.lines
            var found: [Int] = []
            for (index, line) in lines.enumerated() {
                guard let range = line.range(of: "@available(iOS "),
                      let major = Int(line[range.upperBound...].prefix { $0.isNumber }), major > floor else { continue }
                var next = index + 1
                while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).hasPrefix("@") { next += 1 }
                guard next < lines.count else { continue }
                let words = lines[next].split(separator: " ").map(String.init)
                if words.contains("class") || words.contains("actor") { found.append(next + 1) }
            }
            return found
        }

        @Test("no class and no actor that ships holds a type of a newer system")
        func noClassCarriesATypeOfANewerSystem() throws {
            let offenders = ["@available(iOS 26.0, macOS 26.0, *)\nnonisolated final class Planted {\n}\n",
                             "@available(iOS 26.0, *)\n@MainActor\nactor Planted {}\n"]
            Fence.eachFile(try Tree.shared.shipped(), offenders: offenders.map { TreeFile(path: "Sources/X.swift", text: $0) }) { file in
                Self.classesOfANewerSystem(in: file).map { "line \($0): a class of a newer system" }
            }
            for allowed in ["@available(iOS 26.0, *)\nnonisolated struct Planted {}\n", "@available(iOS 18.0, *)\nfinal class Planted {}\n"] {
                #expect(Self.classesOfANewerSystem(in: TreeFile(path: "Sources/X.swift", text: allowed)).isEmpty)
            }
        }

        @Test("the floor is the project's own, the same for every iOS target")
        func theFloor() throws {
            let file = try Tree.shared.file(Self.project)
            let setting = "IPHONEOS_DEPLOYMENT_TARGET = "
            Fence.eachFile([file], offenders: [file.appending("\n\t\(setting)26.0;"), TreeFile(path: Self.project, text: "")]) { file in
                let targets = Set(file.lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix(setting) })
                return targets == ["\(setting)\(Self.floor).0;"] ? [] : ["the targets: \(targets.sorted())"]
            }
        }

        // MARK: The key encapsulation

        /// The trait of a case that runs only where the device has no ML-KEM.
        static let belowTheKEMSystem = ".enabled(if: !MaerSyncHandshakeForm.deviceCanKEM, \"Requires iOS below 26\")"

        /// The `@Test` lines whose case tells the tunnel it can encapsulate
        /// without saying for which system: neither an iOS 26 availability
        /// above it nor the trait `belowTheKEMSystem` on it. Such a case
        /// expects the hybrid path, and below iOS 26 the tunnel never takes
        /// it. Asking the pure rule `MaerSyncHandshakeForm.choose` holds on
        /// every system and is no claim.
        static func casesClaimingKEMWithoutTheirSystem(in file: TreeFile) -> [Int] {
            let lines = file.lines
            var found: [Int] = []
            for (index, line) in lines.enumerated() where line.contains("@Test(") {
                var attributes = line
                var above = index - 1
                while above >= 0, lines[above].trimmingCharacters(in: .whitespaces).hasPrefix("@") {
                    attributes += "\n" + lines[above]
                    above -= 1
                }
                var end = index + 1
                while end < lines.count, !lines[end].contains("@Test(") { end += 1 }
                let claims = lines[(index + 1)..<end].contains { $0.contains("canKEM: true") && !$0.contains("HandshakeForm.choose(") }
                guard claims, !attributes.contains("@available(iOS 26"), !attributes.contains(belowTheKEMSystem) else { continue }
                found.append(index + 1)
            }
            return found
        }

        @Test("every case that tells the tunnel it can encapsulate names its system")
        func everyKEMCaseNamesItsSystem() throws {
            func planted(_ text: String) -> TreeFile { TreeFile(path: "MaerTests/XTests.swift", text: text) }
            let bare = "    @Test(\"x\")\n    func x() {\n        go(canKEM: true)\n    }\n"
            Fence.eachFile(try Tree.shared.files(in: ["MaerTests"]), offenders: [planted(bare)]) { file in
                Self.casesClaimingKEMWithoutTheirSystem(in: file).map { "line \($0): claims the KEM without its system" }
            }
            for allowed in ["    @available(iOS 26.0, macOS 26.0, *)\n" + bare,
                            bare.replacingOccurrences(of: "\"x\"", with: "\"x\", \(Self.belowTheKEMSystem)"),
                            bare.replacingOccurrences(of: "true", with: "false"),
                            bare.replacingOccurrences(of: "go(", with: "MaerSyncHandshakeForm.choose(")] {
                #expect(Self.casesClaimingKEMWithoutTheirSystem(in: planted(allowed)).isEmpty, "\(allowed)")
            }
        }
    }
}
