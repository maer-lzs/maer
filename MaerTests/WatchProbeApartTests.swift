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
        ], "the precondition: the two targets read as \(configurations.map { "\($0.id) \($0.name)" })")
        let silent = configurations.filter { !$0.body.contains("INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;") }
        #expect(silent.isEmpty, "the encryption question comes back with every build of \(silent.map { "\($0.id) \($0.name)" })")
    }
}
#endif
