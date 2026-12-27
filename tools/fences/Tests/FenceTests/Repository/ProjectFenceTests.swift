// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the project file and the scripts beside it promise: which files
    /// the app takes in, what runs in a release, and which target is none of
    /// the app's.
    @Suite struct ProjectFenceTests {
        static let projectPath = "Maer.xcodeproj/project.pbxproj"
        static let probePath = "tools/watch-probe/WatchProbe.xcodeproj/project.pbxproj"
        static let runPath = "scripts/lauf.sh"

        private static func file(_ path: String, _ text: String) -> TreeFile { TreeFile(path: path, text: text) }

        /// The needles a text must hold and does not, or holds although it must not.
        private static func broken(_ text: String, holds: [String] = [], never: [String] = []) -> [String] {
            holds.filter { !text.contains($0) }.map { "gone: \($0)" } + never.filter(text.contains).map { "stands there: \($0)" }
        }

        /// With the project open, Xcode writes a reference to the project
        /// into itself when the tree underneath changes. The build survives
        /// it, so nothing else notices. Heal with
        /// `git checkout -- Maer.xcodeproj/project.pbxproj`.
        @Test("the project never references itself")
        func noSelfReference() throws {
            let project = try Tree.shared.file(Self.projectPath)
            Fence.eachFile([project], offenders: [project.appending("lastKnownFileType = \"wrapper.pb-project\";")]) {
                Self.broken($0.text, never: ["wrapper.pb-project"])
            }
        }

        /// The permission for the app store holds only while no foreign code
        /// lies in the binary, and its terms travel with it.
        @Test("no third-party package is linked, and both licence texts ship with the app")
        func noExternalDependencies() throws {
            let project = try Tree.shared.file(Self.projectPath)
            Fence.eachFile([project], offenders: [
                project.appending("XCRemoteSwiftPackageReference"),
                project.appending("XCLocalSwiftPackageReference"),
                project.appending("packageProductDependencies = (\n\t\t\t\tXC"),
                project.replacing("LICENSE-ADDITIONAL-TERMS in Resources", with: ""),
            ]) {
                Self.broken($0.text, holds: ["LICENSE-ADDITIONAL-TERMS in Resources"],
                            never: ["XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference",
                                    "packageProductDependencies = (\n\t\t\t\tXC"])
            }
        }

        /// The synchronized group of the app is the folder `Sources`. With
        /// the root in its place, documents, fixtures and the local key file
        /// would be swept into the app.
        @Test("the app takes in the folder Sources, not the root, and names what it needs from there")
        func appTargetSyncsSourcesOnly() throws {
            let project = try Tree.shared.file(Self.projectPath)
            let needed = ["path = Sources;", "Config/App.xcconfig", "Assets.xcassets in Resources", "LICENSE in Resources"]
            Fence.eachFile([project], offenders: needed.map { project.replacing($0, with: "") }) { Self.broken($0.text, holds: needed) }
        }

        /// An embedded watch target travels with every submission of the app,
        /// so the measuring app is a project of its own under `tools/`.
        @Test("the project holds no watch target and embeds no watch app")
        func maerHoldsNoWatchTarget() throws {
            let project = try Tree.shared.file(Self.projectPath)
            let foreign = ["SDKROOT = watchos", "WatchProbe", "Embed Watch Content"]
            Fence.eachFile([project], offenders: foreign.map(project.appending)) { Self.broken($0.text, never: foreign) }
        }

        /// The iOS container carries the watch app, so its archive can go to
        /// App Store Connect.
        @Test("the measuring app is a watch-only app of its own with its own bundle id")
        func theProbeStandsApart() throws {
            let probe = try Tree.shared.file(Self.probePath)
            let needed = [
                "SDKROOT = watchos", "INFOPLIST_KEY_WKWatchOnly = YES", "PRODUCT_BUNDLE_IDENTIFIER = fm.maer.probe;",
                "com.apple.product-type.application.watchapp2-container",
                "PRODUCT_BUNDLE_IDENTIFIER = fm.maer.probe.watchkitapp;", "Embed Watch Content",
            ]
            let foreign = "PRODUCT_BUNDLE_IDENTIFIER = fm.maer.app"
            Fence.eachFile([probe], offenders: needed.map { probe.replacing($0, with: "") } + [probe.appending(foreign)]) {
                Self.broken($0.text, holds: needed, never: [foreign])
            }
        }

        /// Each build configuration of a target: its bundle id with its name,
        /// and its settings.
        static func configurations(_ project: String) -> [(name: String, body: String)] {
            project.components(separatedBy: "isa = XCBuildConfiguration;").dropFirst().compactMap { block in
                let body = block.components(separatedBy: "\n\t\t};")[0]
                guard let id = body.range(of: "PRODUCT_BUNDLE_IDENTIFIER = "), let name = body.range(of: "name = ") else { return nil }
                return (name: "\(body[id.upperBound...].prefix { $0 != ";" }) \(body[name.upperBound...].prefix { $0 != ";" })", body: body)
            }
        }

        @Test("every configuration of the measuring app answers the question about encryption")
        func theProbeAnswersTheEncryptionQuestion() throws {
            let probe = try Tree.shared.file(Self.probePath)
            let answer = "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;"
            let expected = ["fm.maer.probe", "fm.maer.probe.tests", "fm.maer.probe.watchkitapp"].flatMap { ["\($0) Debug", "\($0) Release"] }
            Fence.eachFile([probe], offenders: [probe.replacing(answer, with: ""), probe.replacing("fm.maer.probe.tests", with: "fm.maer.other")]) { file in
                let read = Self.configurations(file.text)
                let names = read.map(\.name).sorted()
                return (names == expected.sorted() ? [] : ["the targets read as \(names)"])
                    + read.filter { !$0.body.contains(answer) }.map { "no answer in \($0.name)" }
            }
        }

        /// The flags for the compiler in one configuration, as they are
        /// written there; a second line would win over the first unseen.
        private static func compilerFlags(_ body: String) -> [String] {
            CodeReader.groups(#"\bOTHER_SWIFT_FLAGS = "([^"]*)";"#, in: body).map { $0[1] }
        }

        /// The setting takes the step of the optimizer away that breaks a
        /// task (`TaskClosureFormFenceTests`). It stands in each
        /// configuration of each target that is shipped, never in the
        /// project alone, whose value a target's own replaces, and it is the
        /// one `scripts/optimizer-probe.py` measures. The tests are not
        /// shipped and do without.
        @Test("every configuration of the app and the widgets carries the setting against the optimizer fault")
        func theOptimizerSettingIsIn() throws {
            let project = try Tree.shared.file(Self.projectPath)
            let probe = try Tree.shared.file("scripts/optimizer-probe.py")
            let setting = "-Xllvm -dse-memoryssa-scanlimit=0"
            let expected = ["fm.maer.app", "fm.maer.app.widgets"].flatMap { ["\($0) Debug", "\($0) Release"] }
            let bodies = Self.configurations(project.text).filter { expected.contains($0.name) }.map(\.body)
            try Fence.wholeSet([project, probe], offenders: [
                probe.replacing(setting, with: "-Xllvm -dse-memoryssa-scanlimit=1"),
                project.replacing(" " + setting, with: "").appending("OTHER_SWIFT_FLAGS = \"\(setting)\";"),
                project.replacing("fm.maer.app.widgets", with: "fm.maer.app.other"),
            ] + bodies.flatMap { body in
                [body.replacingOccurrences(of: " " + setting, with: ""),
                 body.replacingOccurrences(of: setting, with: setting + "00"),
                 body.replacingOccurrences(of: "$(inherited) ", with: ""),
                 body + "\n\t\t\t\tOTHER_SWIFT_FLAGS = \"$(inherited)\";"].map { project.replacing(body, with: $0) }
            }) { files in
                let shipped = Self.configurations(try files.at(project.path).text).filter { !$0.name.contains("tests ") }
                let names = shipped.map(\.name).sorted()
                return allOf(
                    (names == expected.sorted() ? [] : ["the shipped targets read as \(names)"]),
                    shipped.filter { target in
                        let flags = Self.compilerFlags(target.body)
                        return flags.count != 1 || !flags[0].hasPrefix("$(inherited) ") || !(flags[0] + " ").contains(" \(setting) ")
                    }.map { "not with the setting: \($0.name)" },
                    Self.broken(try files.at(probe.path).text, holds: ["SETTING = \"\(setting)\"\n"]))
            }
        }

        // MARK: The measuring app itself

        static let probeFolder = "tools/watch-probe/WatchProbe"

        /// No run builds the measuring app, so its promises to a tester are
        /// held here: each result begins with the path monitor's line, and
        /// the server is asked without an audio session before it is asked
        /// with one, which would change what the first question measures.
        @Test("a check of the measuring app begins with the monitor's line, and the server is asked without sound first")
        func theProbeMeasuresInOrder() throws {
            let app = try Tree.shared.file(Self.probeFolder + "/WatchProbeApp.swift")
            let probes = try Tree.shared.file(Self.probeFolder + "/Probes.swift")
            let without = "reachServer(address, withAudio: false)", with = "reachServer(address, withAudio: true)"
            try Fence.wholeSet([app, probes], offenders: [
                app.replacing("await Probes.network()", with: "\"\""),
                app.replacing("= network + ", with: "= "),
                app.replacing("results[key] = network + \" · \" + line", with: "results.updateValue(line, forKey: key)"),
                probes.replacing(without, with: "ping(address)"),
                probes.replacing(without, with: "first").replacing(with, with: without).replacing("first", with: with),
            ]) { files in
                let shown = try files.at(app.path).squeezed, asked = try files.at(probes.path).squeezed
                var found: [String] = []
                let begun = CodeReader.count(#"results\[\w+\] = network \+"#, in: shown)
                if begun == 0 || begun != CodeReader.count(#"results\[\w+\] ="#, in: shown) || shown.contains("results.updateValue(")
                    || !shown.contains("let network = await Probes.network()") { found.append("a result without the monitor's line") }
                if let first = asked.range(of: without), let second = asked.range(of: with) {
                    if first.lowerBound > second.lowerBound { found.append("the check with sound runs first") }
                } else {
                    found.append("the server is not asked both ways")
                }
                return found
            }
        }

        @Test("the measuring app logs no address, only a hash or a kind")
        func theProbeLogsNoAddress() throws {
            let log = "        log.notice(\"PROBE "
            try Fence.wholeSet(Tree.shared.files(in: [Self.probeFolder]), offenders: [
                "\\(url, privacy: .public)\")", "\\(address, privacy: .public)\")", "at \\(last.localAddress ?? \"\")\")",
            ].map { Self.file("tools/watch-probe/WatchProbe/X.swift", log + $0) }) { files in
                let lines = files.flatMap { file in CodeReader.codeLines(file).map(\.line).filter { $0.contains("log.notice(") } }
                return (lines.isEmpty ? ["the measuring app logs nothing, so this reads nothing"] : [])
                    + lines.filter { line in ["\\(url", "\\(address", "localAddress"].contains(where: line.contains) }
            }
        }

        // MARK: What a release checks

        /// The body of a shell function, up to its closing brace.
        static func shellFunction(_ name: String, in script: String) -> String {
            script.components(separatedBy: "\n\(name)() {").dropFirst().first?.components(separatedBy: "\n}\n").first ?? ""
        }

        /// An archive carries no warning that a nonisolated place reads the
        /// main actor: the Release build of a full run is the archive's
        /// compile and stops on it.
        @Test("the Release build of the full run stops on an actor-isolated warning")
        func theReleaseBuildStopsOnTheWarning() throws {
            let run = try Tree.shared.file(Self.runPath)
            let needed = ["grep -c 'actor-isolated' \"$log\"", "actor-isolated im Release-Bau"]
            Fence.eachFile([run], offenders: needed.map { run.replacing($0, with: "") }) { file in
                Self.broken(Self.shellFunction("release_symbols", in: file.text), holds: needed)
            }
        }

        /// How often a script runs in a build phase of the project.
        private static func phases(_ script: String, in project: String) -> Int {
            CodeReader.occurrences(of: "/bin/sh \\\"${SRCROOT}/scripts/\(script)\\\"", in: project)
        }

        /// The app's keys lie outside git, and the build skips a missing file
        /// without a word; an archive with an empty key must stop.
        @Test("the app checks its keys in one build phase, only for an archive, and names no value")
        func theAppChecksItsKeys() throws {
            let project = try Tree.shared.file(Self.projectPath)
            let script = try Tree.shared.file("scripts/release-keys.sh")
            let onlyAnArchive = "[ \"${CONFIGURATION}\" = \"Release\" ] && [ \"${ACTION}\" = \"install\" ] || exit 0"
            let needed = [onlyAnArchive, "MAER_JAMENDO_CLIENT_ID", "MAER_PODCASTINDEX_KEY", "MAER_PODCASTINDEX_SECRET",
                          "AppKeys.local.xcconfig", "${SRCROOT}/Config"]
            try Fence.wholeSet([project, script], offenders: [
                project.replacing("release-keys.sh", with: "other.sh"),
                project.appending("/bin/sh \\\"${SRCROOT}/scripts/release-keys.sh\\\""),
                script.appending("\necho \"$value\"\n"), script.appending("\necho \"${MAER_JAMENDO_CLIENT_ID}\"\n"),
            ] + needed.map { script.replacing($0, with: "") }) { files in
                let runs = Self.phases("release-keys.sh", in: try files.at(project.path).text)
                let text = try files.at(script.path).text
                let echoes = text.components(separatedBy: "\n").filter { $0.contains("echo") }
                return allOf(
                    (runs == 1 ? [] : ["the check runs in \(runs) build phases"]) + Self.broken(text, holds: needed),
                    (echoes.isEmpty ? ["the check says nothing"] : []),
                    echoes.filter { line in ["$value", "${value}", "$MAER_", "${MAER_"].contains(where: line.contains) }.map { "prints a value: \($0)" })
            }
        }

        /// The script that proves the check cannot run in a test, so the
        /// final run asks it, and asks it first.
        @Test("the final run asks the proof of the key check before its Release build")
        func theFinalRunAsksTheWitness() throws {
            let run = try Tree.shared.file(Self.runPath)
            let asks = "release_keys_witness", builds = "    release_symbols"
            Fence.eachFile([run], offenders: [
                run.replacing(asks, with: "true"),
                run.replacing(asks, with: "later").replacing(builds, with: "    " + asks).replacing("later", with: "release_symbols"),
            ]) { file in
                guard let final = file.text.components(separatedBy: "\nabschluss)\n").dropFirst().first?.components(separatedBy: "\n    ;;\n").first,
                      let first = final.range(of: asks), let second = final.range(of: builds) else { return ["the final run does not ask both"] }
                return first.lowerBound < second.lowerBound ? [] : ["the proof is asked after the build"]
            }
        }

        /// The settings of one configuration object of the project.
        static func settings(_ project: String, id: String) -> String {
            guard let start = project.range(of: "\t\t\(id) /* ") else { return "" }
            return project[start.upperBound...].components(separatedBy: "\n\t\t};")[0]
        }

        /// A language whose translation waits for its review stays in the
        /// catalogs and leaves a Release build: the app and the widget each
        /// drop its folder before they are signed.
        @Test("a Release leaves Spanish and Italian out, in the app and in the widget, and a Debug build none")
        func theStoreLanguages() throws {
            let project = try Tree.shared.file(Self.projectPath)
            let script = try Tree.shared.file("scripts/store-languages.sh")
            let named = "MAER_STORE_LANGUAGES_OUT = \"es it\";"
            let needed = ["[ \"${CONFIGURATION}\" = \"Release\" ] || exit 0", "en|de|fr|Base)"]
            let debugHead = "\t\tCF1170FC2FF99D9E00DA1AC5 /* "
            try Fence.wholeSet([project, script], offenders: [
                project.replacing(named, with: ""), project.replacing(debugHead, with: debugHead + named),
                project.appending("/bin/sh \\\"${SRCROOT}/scripts/store-languages.sh\\\""),
            ] + needed.map { script.replacing($0, with: "") }) { files in
                let text = try files.at(project.path).text
                let release = Self.settings(text, id: "CF1170FD2FF99D9E00DA1AC5"), debug = Self.settings(text, id: "CF1170FC2FF99D9E00DA1AC5")
                let runs = Self.phases("store-languages.sh", in: text)
                return allOf(
                    (release.contains(named) ? [] : ["the Release names no languages"]),
                    (debug.isEmpty || debug.contains("MAER_STORE_LANGUAGES_OUT") ? ["the Debug build leaves a language out, or was not read"] : []),
                    (runs == 2 ? [] : ["the script runs in \(runs) targets"]),
                    Self.broken(try files.at(script.path).text, holds: needed))
            }
        }

        // MARK: Plain http

        /// `NSAllowsArbitraryLoads` does nothing while a finer key stands
        /// beside it, and covers everything once it stands alone (measured in
        /// the app). So the declaration holds exactly the global key.
        @Test("the declaration for plain http is exactly the global key")
        func thePlistHoldsExactlyTheGlobalKey() throws {
            let plist = try Tree.shared.file("Maer-Info.plist")
            let key = "<key>NSAllowsArbitraryLoads</key>"
            try Fence.eachFile([plist], offenders: [
                plist.replacing(key, with: "<key>NSAllowsArbitraryLoadsForMedia</key><true/>" + key),
                plist.replacing(key, with: "<key>NSAllowsLocalNetworking</key>"),
                plist.replacing("NSAppTransportSecurity", with: "Other"),
            ]) { file in
                let top = try PropertyListSerialization.propertyList(from: Data(file.text.utf8), format: nil) as? [String: Any]
                guard let declared = top?["NSAppTransportSecurity"] as? [String: Any] else { return ["no declaration"] }
                return declared.count == 1 && declared["NSAllowsArbitraryLoads"] as? Bool == true ? [] : ["declared: \(declared.keys.sorted())"]
            }
        }
    }
}
