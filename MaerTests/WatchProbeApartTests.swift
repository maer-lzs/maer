// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The measuring app for the watch is a project of its own under `tools/`,
/// only for TestFlight: an embedded watch target travels with every
/// submission of Mär, so Mär's project holds none.
struct WatchProbeApartTests {
    static func text(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("Mär's project holds no watchOS target and embeds no watch app", .needsTheSources)
    func maerHoldsNoWatchTarget() throws {
        let project = try Self.text("Maer.xcodeproj/project.pbxproj")
        #expect(!project.contains("SDKROOT = watchos"))
        #expect(!project.contains("WatchProbe"))
        #expect(!project.contains("Embed Watch Content"))
    }

    @Test("the measuring app is a watch-only app of its own with its own bundle id", .needsTheSources)
    func theProbeStandsApart() throws {
        let probe = try Self.text("tools/watch-probe/WatchProbe.xcodeproj/project.pbxproj")
        #expect(probe.contains("SDKROOT = watchos"))
        #expect(probe.contains("INFOPLIST_KEY_WKWatchOnly = YES"))
        #expect(probe.contains("PRODUCT_BUNDLE_IDENTIFIER = fm.maer.probe;"))
        #expect(!probe.contains("PRODUCT_BUNDLE_IDENTIFIER = fm.maer.app"))
        // The form of the watch-only template: an iOS container carries the
        // watch app, so its archive can go to App Store Connect.
        #expect(probe.contains("com.apple.product-type.application.watchapp2-container"))
        #expect(probe.contains("PRODUCT_BUNDLE_IDENTIFIER = fm.maer.probe.watchkitapp;"))
        #expect(probe.contains("Embed Watch Content"))
    }

    /// Each build configuration of an app target in the project: its bundle
    /// id, its name, and the settings in between.
    static func appConfigurations(_ project: String) -> [(id: String, name: String, body: String)] {
        project.components(separatedBy: "isa = XCBuildConfiguration;").dropFirst().compactMap { block in
            let body = block.components(separatedBy: "\n\t\t};").first ?? block
            guard let idRange = body.range(of: "PRODUCT_BUNDLE_IDENTIFIER = "),
                  let nameRange = body.range(of: "name = ") else { return nil }
            let id = body[idRange.upperBound...].prefix { $0 != ";" }
            let name = body[nameRange.upperBound...].prefix { $0 != ";" }
            return (String(id), String(name), body)
        }
    }

    @Test("every configuration of both targets, the container and the watch app, says it uses only the system's encryption", .needsTheSources)
    func theProbeAnswersTheEncryptionQuestion() throws {
        let probe = try Self.text("tools/watch-probe/WatchProbe.xcodeproj/project.pbxproj")
        let configurations = Self.appConfigurations(probe)
        #expect(Set(configurations.map { "\($0.id) \($0.name)" }) == [
            "fm.maer.probe Debug", "fm.maer.probe Release",
            "fm.maer.probe.watchkitapp Debug", "fm.maer.probe.watchkitapp Release",
            "fm.maer.probe.tests Debug", "fm.maer.probe.tests Release",
        ], "the precondition: the three targets read as \(configurations.map { "\($0.id) \($0.name)" })")
        let silent = configurations.filter { !$0.body.contains("INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;") }
        #expect(silent.isEmpty, "the encryption question comes back with every build of \(silent.map { "\($0.id) \($0.name)" })")
    }

    @Test("Fence: every check of the measuring app starts with the line of the path monitor", .needsTheSources)
    func everyCheckStartsWithTheMonitor() throws {
        let app = try Self.text("tools/watch-probe/WatchProbe/WatchProbeApp.swift")
        #expect(app.contains("let network = await Probes.network()"), "a check runs without the monitor line")
        #expect(app.contains("results[key] = network + \" · \" + line"), "the result does not start with the monitor line")
    }

    @Test("Fence: the server check runs twice, first without an audio session, then while one plays", .needsTheSources)
    func theServerRunsTwice() throws {
        let probes = try Self.text("tools/watch-probe/WatchProbe/Probes.swift")
        guard let without = probes.range(of: "reachServer(address, withAudio: false)"),
              let with = probes.range(of: "reachServer(address, withAudio: true)") else {
            Issue.record("the server check does not run with and without an audio session")
            return
        }
        #expect(without.lowerBound < with.lowerBound, "the check with the session runs first")
    }

    @Test("Fence: the measuring app logs no address in clear text, only a hash or a kind", .needsTheSources)
    func theLogCarriesNoAddress() throws {
        let probes = try Self.text("tools/watch-probe/WatchProbe/Probes.swift")
        let logLines = probes.components(separatedBy: "\n").filter { $0.contains("log.notice(") }
        #expect(!logLines.isEmpty, "the precondition: the probe logs")
        let open = logLines.filter { $0.contains("\\(url") || $0.contains("localAddress") || $0.contains("\\(address") }
        #expect(open.isEmpty, "a log line carries an address: \(open)")
    }
}
#endif
