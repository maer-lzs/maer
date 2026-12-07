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

    @Test("the measuring app says in both configurations that it uses only the system's encryption", .needsTheSources)
    func theProbeAnswersTheEncryptionQuestion() throws {
        let probe = try Self.text("tools/watch-probe/WatchProbe.xcodeproj/project.pbxproj")
        let said = probe.components(separatedBy: "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;").count - 1
        #expect(said == 2, "the encryption question comes back with every build: \(said) configurations answer it")
    }
}
#endif
