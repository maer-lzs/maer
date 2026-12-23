// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// App Store Connect takes an upload only when a target's privacy manifest
    /// names a reason for every category of required reason API its code calls.
    /// Each target's manifest is held to its sources in both directions. The
    /// lists are Apple's, from the documentation of `NSPrivacyAccessedAPIType`,
    /// written the way Swift code spells them.
    @Suite struct PrivacyManifestFenceTests {
        /// One category. `names` count wherever the word stands on its own (a
        /// key, a property, a type). `functions` count only as a call: the word,
        /// then `(`, and no `.` before it, so a method of that name does not.
        struct Category: Sendable {
            let name: String
            let names: Set<String>
            let functions: Set<String>
        }

        static let categories: [Category] = [
            Category(name: "NSPrivacyAccessedAPICategoryFileTimestamp",
                     names: ["creationDate", "creationDateKey", "modificationDate", "fileModificationDate",
                             "contentModificationDate", "contentModificationDateKey"],
                     functions: ["getattrlist", "getattrlistbulk", "fgetattrlist", "getattrlistat",
                                 "stat", "fstat", "fstatat", "lstat"]),
            Category(name: "NSPrivacyAccessedAPICategorySystemBootTime",
                     names: ["systemUptime"],
                     functions: ["mach_absolute_time"]),
            Category(name: "NSPrivacyAccessedAPICategoryDiskSpace",
                     names: ["volumeAvailableCapacityKey", "volumeAvailableCapacity",
                             "volumeAvailableCapacityForImportantUsageKey", "volumeAvailableCapacityForImportantUsage",
                             "volumeAvailableCapacityForOpportunisticUsageKey", "volumeAvailableCapacityForOpportunisticUsage",
                             "volumeTotalCapacityKey", "volumeTotalCapacity", "systemFreeSize", "systemSize"],
                     functions: ["statfs", "statvfs", "fstatfs", "fstatvfs", "getattrlist", "fgetattrlist", "getattrlistat"]),
            Category(name: "NSPrivacyAccessedAPICategoryActiveKeyboards",
                     names: ["activeInputModes"],
                     functions: []),
            Category(name: "NSPrivacyAccessedAPICategoryUserDefaults",
                     names: ["UserDefaults"],
                     functions: []),
        ]

        /// The reason each declared category must carry, as Apple words it:
        /// `CA92.1` user defaults only this app reads and writes; `E174.1`
        /// checking whether there is space to write files or to delete files
        /// when space is low; `C617.1` timestamps and other metadata of files
        /// inside the app's own container.
        static let reasons: [String: String] = [
            "NSPrivacyAccessedAPICategoryUserDefaults": "CA92.1",
            "NSPrivacyAccessedAPICategoryDiskSpace": "E174.1",
            "NSPrivacyAccessedAPICategoryFileTimestamp": "C617.1",
        ]

        private static let patterns: [(name: String, words: Pattern)] = categories.map { category in
            let names = category.names.sorted().joined(separator: "|")
            let calls = category.functions.isEmpty ? "" : "|(?<![A-Za-z0-9_.])(?:\(category.functions.sorted().joined(separator: "|")))\\("
            return (category.name, Pattern("(?<![A-Za-z0-9_])(?:\(names))(?![A-Za-z0-9_])\(calls)"))
        }

        static func called(in file: TreeFile) -> [String] {
            patterns.filter { $0.words.isFound(in: file.code) }.map(\.name)
        }

        /// The categories a manifest declares, each with its reasons.
        static func declared(in manifest: TreeFile) throws -> [String: [String]] {
            let read = try PropertyListSerialization.propertyList(from: Data(manifest.text.utf8), format: nil)
            guard let types = (read as? [String: Any])?["NSPrivacyAccessedAPITypes"] as? [[String: Any]] else {
                throw TreeError.unreadable(manifest.path, "no NSPrivacyAccessedAPITypes")
            }
            return Dictionary(types.map { entry in
                (entry["NSPrivacyAccessedAPIType"] as? String ?? "an entry without its type", entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
            }, uniquingKeysWith: +)
        }

        /// What the manifests among the files leave open or declare for nothing.
        static func faults(in files: [TreeFile]) throws -> [String] {
            let manifests = files.filter { $0.name == "PrivacyInfo.xcprivacy" }
            guard manifests.count <= 1 else { return ["more than one manifest"] }
            let declared = try manifests.first.map { try Self.declared(in: $0) } ?? [:]
            var called: [String: [String]] = [:]
            for file in files where file.name.hasSuffix(".swift") {
                for category in Self.called(in: file) { called[category, default: []].append(file.name) }
            }
            var found: [String] = []
            for name in Set(called.keys).subtracting(declared.keys).sorted() {
                found.append("\(name) is called in \(called[name] ?? []) and not declared")
            }
            for name in Set(declared.keys).subtracting(called.keys).sorted() { found.append("\(name) is declared and not called") }
            for (name, given) in declared where !given.contains(reasons[name] ?? "none set") {
                found.append("\(name) without the reason of this app")
            }
            return found
        }

        /// Asks for the active keyboards, which neither target does.
        private static let keyboards = TreeFile.planted("let modes = UITextInputMode.activeInputModes")

        @Test("the manifest of the app names exactly the categories its code calls, each with its reason")
        func theAppManifestMatchesItsSources() throws {
            let manifest = try Tree.shared.file("Sources/PrivacyInfo.xcprivacy")
            try Fence.wholeSet(Tree.shared.sources() + [manifest], offenders: [
                Self.keyboards, manifest.replacing("CA92.1", with: "1C8F.1"),
                manifest.replacing("NSPrivacyAccessedAPICategoryDiskSpace", with: "NSPrivacyAccessedAPICategoryActiveKeyboards"),
            ], rule: Self.faults)
        }

        /// The files of `Sources` the widget target takes in beside its folder,
        /// as the project file names them.
        static func widgetMembers(project: String) -> [String] {
            project.components(separatedBy: "/* Exceptions for \"Sources\" folder in \"MaerWidgetsExtension\" target */ = {").dropFirst().first?
                .components(separatedBy: "membershipExceptions = (").dropFirst().first?
                .components(separatedBy: ");").first?
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t,\"")) }
                .filter { $0.hasSuffix(".swift") } ?? []
        }

        @Test("the widget calls no category its own manifest does not name")
        func theWidgetManifestMatchesItsSources() throws {
            let shared = try Self.widgetMembers(project: Tree.shared.file("Maer.xcodeproj/project.pbxproj").text)
            #expect(shared.contains("Models/WidgetShared.swift"), "the widget's shared file was not found: \(shared)")
            let files = try Tree.shared.files(in: ["LiveActivityWidget", "MaerWidgets"], extensions: ["swift", "xcprivacy"])
                + Tree.shared.files(shared.map { "Sources/" + $0 })
            #expect(files.contains { $0.name == "MaerWidgetBundle.swift" }, "the widget folder was not read")
            try Fence.wholeSet(files, offenders: [Self.keyboards, .planted("let d = UserDefaults.standard", at: "LiveActivityWidget/Planted.swift")],
                               rule: Self.faults)
        }

        @Test("the reader separates a call from a method of the same name, a longer word and a comment")
        func theReader() throws {
            let samples: [(String, String)] = [
                ("let v = try url.resourceValues(forKeys: [.contentModificationDateKey])", "FileTimestamp"),
                ("try fm.setAttributes([.modificationDate: date], ofItemAtPath: p)", "FileTimestamp"),
                ("let up = ProcessInfo.processInfo.systemUptime", "SystemBootTime"),
                ("let free = values?.volumeAvailableCapacityForImportantUsage ?? 0", "DiskSpace"),
                ("guard statfs(path, &buffer) == 0 else { return }", "DiskSpace"),
                ("let defaults = UserDefaults.standard", "UserDefaults"),
            ]
            for (text, category) in samples {
                #expect(Self.called(in: .planted(text)) == ["NSPrivacyAccessedAPICategory" + category], "\(text)")
            }
            #expect(Self.called(in: .planted("let s = status(of: x); let t = item.stat(x); let restat = 1\n    // UserDefaults in a comment")).isEmpty)
            let project = "/* Exceptions for \"Sources\" folder in \"MaerWidgetsExtension\" target */ = {\n membershipExceptions = (\n  Localizable.xcstrings,\n  Models/WidgetShared.swift,\n  \"Views/A+B.swift\",\n );"
            #expect(Self.widgetMembers(project: project) == ["Models/WidgetShared.swift", "Views/A+B.swift"])
            #expect(Self.widgetMembers(project: "nothing").isEmpty)
        }
    }
}
