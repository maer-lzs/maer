// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// What readmes and changelog say about versions, held against the
    /// project file.
    @Suite struct VersionFenceTests {
        static let project = "Maer.xcodeproj/project.pbxproj"

        /// Every value one build setting has in the project file.
        static func setting(_ name: String, in project: String) -> Set<String> {
            Set(project.split(separator: "\n").compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix(name + " = "), trimmed.hasSuffix(";") else { return nil }
                return trimmed.dropFirst(name.count + 3).dropLast().trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            })
        }

        /// The minimum system of a readme: the bold `iOS/iPadOS <version>`.
        static func minimumVersions(in text: String) -> [String] {
            text.matches(of: #/\*\*iOS/iPadOS (\d+(?:\.\d+)*)\*\*/#).map { String($0.output.1) }
        }

        /// Every app version named with its build: `v3.4 (Build 51)`.
        static func stamps(in text: String) -> [String] {
            text.matches(of: #/v?(\d+\.\d+(?:\.\d+)?) \(Build (\d+)\)/#).map { "\($0.output.1) (Build \($0.output.2))" }
        }

        /// The stamp of the first version heading of the changelog. Entries
        /// above it belong to the next build. A first heading without its
        /// build is none, it does not hand the question to an older one.
        static func newestStamp(in changelog: String) -> String? {
            changelog.split(separator: "\n").first { $0.hasPrefix("## v") }.flatMap { stamps(in: String($0)).first }
        }

        @Test("the minimum system of both readmes is the deployment target of the project")
        func theDeploymentTarget() throws {
            let files = try Tree.shared.files([Self.project] + PublicTexts.readmes)
            try Fence.wholeSet(files, offenders: [
                files[0].replacing("IPHONEOS_DEPLOYMENT_TARGET = ", with: "IPHONEOS_DEPLOYMENT_TARGET = 9"),
                files[2].replacing("**iOS/iPadOS ", with: "**iPadOS "),
            ]) { files in
                let targets = Self.setting("IPHONEOS_DEPLOYMENT_TARGET", in: try files.at(Self.project).text)
                guard targets.count == 1 else { return ["not one deployment target: \(targets.sorted())"] }
                return try PublicTexts.readmes.flatMap { path -> [String] in
                    let named = Self.minimumVersions(in: try files.at(path).text)
                    return Set(named) == targets ? [] : ["\(path) names \(named), the project \(targets.sorted())"]
                }
            }
        }

        /// The short form of the screenshots, `3.5 (56)`, names the build of
        /// the pictures and is left alone.
        @Test("every version named with its build is the stamp of the project, the newest of the changelog too")
        func theStamp() throws {
            let files = try Tree.shared.files([Self.project, "CHANGELOG.md"] + PublicTexts.surface)
            try Fence.wholeSet(files, offenders: [
                files[0].replacing("CURRENT_PROJECT_VERSION = ", with: "CURRENT_PROJECT_VERSION = 9"),
                TreeFile(path: "CHANGELOG.md", text: "## v99.0\n\n" + files[1].text),
                files[2].appending("since v0.1 (Build 1)"),
            ]) { files in
                let project = try files.at(Self.project).text
                let versions = Self.setting("MARKETING_VERSION", in: project)
                let builds = Self.setting("CURRENT_PROJECT_VERSION", in: project)
                guard versions.count == 1, builds.count == 1, let version = versions.first, let build = builds.first else {
                    return ["not one stamp in the project: \(versions.sorted()) \(builds.sorted())"]
                }
                let stamp = "\(version) (Build \(build))"
                let newest = Self.newestStamp(in: try files.at("CHANGELOG.md").text)
                var out: [String] = []
                if newest != stamp { out.append("the changelog's newest is \(newest ?? "without a build"), the project says \(stamp)") }
                for path in PublicTexts.surface {
                    let others = Self.stamps(in: try files.at(path).text).filter { $0 != stamp }
                    out += others.map { "\(path) names \($0), the project says \(stamp)" }
                }
                return out
            }
        }

        @Test("the readers find versions in the forms the texts write, and nothing beside them")
        func theReaders() {
            #expect(Self.minimumVersions(in: "- Deployment target **iOS/iPadOS 26.5** (minimum)") == ["26.5"])
            #expect(Self.minimumVersions(in: "uses Liquid Glass on iOS 26 and later").isEmpty)
            #expect(Self.setting("MARKETING_VERSION", in: "\t\tMARKETING_VERSION = 3.4;\n\t\tMARKETING_VERSION = \"3.3\";") == ["3.4", "3.3"])
            #expect(Self.stamps(in: "Mär v3.3 (Build 50) and 3.4.1 (Build 51); Version 2.0, pictures 3.5 (56)")
                    == ["3.3 (Build 50)", "3.4.1 (Build 51)"])
            #expect(Self.newestStamp(in: "# Changelog\n\n## Next build\n\n## v3.4 (Build 51)\n\n## v3.3 (Build 50)\n") == "3.4 (Build 51)")
            #expect(Self.newestStamp(in: "# Changelog\n\n## v3.5\n\n## v3.4 (Build 51)\n") == nil)
        }
    }
}
