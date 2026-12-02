// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A secret set into a string writes dots, and a read back of the same dots
/// does not notice. The overload of `appendInterpolation` for `Secret` is
/// deprecated with a message of its own, and the run stops on that message
/// at a place under `Sources/`, in the test build and in the Release build
/// (`secret_in_string` in `scripts/lauf.sh`). Other deprecations stay
/// warnings: a deprecation made an error breaks the build on an update of
/// Xcode for reasons of its own (the warning gate of the inventory).
///
/// A file the build does not compile again prints no warning again (measured
/// on a second build without a change); Xcode keeps its diagnostic file, and
/// the check reads those of the app target as well, for files that still
/// stand under `Sources/`.
///
/// The limits: a log line of `Logger` interpolates through its own type and
/// passes the overload; so do an optional or a generic value,
/// `String(describing:)` and `print`.
struct SecretInterpolationFenceTests {
    static let message = "a secret comes out only through reveal() at a door"

    @Test("the interpolation of a secret is deprecated with its own message", .needsTheSources)
    func theOverloadIsDeprecated() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/Secret.swift"))
        #expect(text.contains("@available(*, deprecated, message: \"\(Self.message)\")"),
                "die Ueberladung traegt die Meldung nicht")
        #expect(text.contains("mutating func appendInterpolation(_ secret: Secret)"),
                "die Ueberladung fehlt")
    }

    /// A log line interpolates through `OSLogInterpolation`, not the overload
    /// above. An overload there does not build where it is chosen: the
    /// compiler refuses extensions of the os types in a log message
    /// (measured on 2.12.2026: "invalid log message; extending types defined
    /// in the os module is not supported", with the deprecation warning
    /// beside it). That refusal is the tripwire: a log line with a secret
    /// does not build. No witness can show it here, the test targets would
    /// not build; the probe of that day is the evidence.
    @Test("a log line with a secret meets an overload that does not build, with the message of the run", .needsTheSources)
    func theLogLineHasItsTripwire() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/Secret.swift"))
        let start = try #require(text.range(of: "extension OSLogInterpolation {"), "no tripwire for log lines")
        let body = text[start.upperBound...].prefix(600)
        #expect(body.contains("@available(*, deprecated, message: \"\(Self.message)\")"), "the tripwire carries not the message of the run")
        #expect(body.contains("mutating func appendInterpolation(_ secret: Secret, privacy: OSLogPrivacy = .auto)"))
        let head = text[..<start.lowerBound].suffix(900)
        #expect(head.contains("not supported"), "the head does not say why a call does not build")
    }

    @Test("the run stops on the message in the test build and in the Release build", .needsTheSources)
    func theRunStopsOnTheMessage() throws {
        let script = try SourceTree.text(SourceTree.root.appendingPathComponent("scripts/lauf.sh"))
        #expect(script.contains("SECRET_MESSAGE='\(Self.message)'"), "das Laufskript kennt die Meldung nicht")
        let tests = script.components(separatedBy: "run_tests() {").dropFirst().first?
            .components(separatedBy: "\n}\n").first ?? ""
        let release = script.components(separatedBy: "release_symbols() {").dropFirst().first?
            .components(separatedBy: "\n}\n").first ?? ""
        // The log and the kept diagnostic files of the build folder: a file
        // the build does not compile again prints its warning not again.
        #expect(tests.contains("secret_in_string \"$STORE/lauf.log\" \"$BAU_ROOT/${udid:0:8}\""),
                "der Testbau prueft die Meldung nicht in Log und Bau-Ablage")
        #expect(release.contains("secret_in_string \"$log\" \"$dd\""),
                "der Release-Bau prueft die Meldung nicht in Log und Bau-Ablage")
    }

    @Test("an interpolated secret still writes dots, the value comes out only through reveal()")
    func theDotsStay() {
        let secret = Secret("probe value")
        #expect("\(secret)" == "••••")
        #expect("\(secret.reveal())" == "probe value")
    }
}
#endif
