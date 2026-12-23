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

    @Test("an interpolated secret still writes dots, the value comes out only through reveal()")
    func theDotsStay() {
        let secret = Secret("probe value")
        #expect("\(secret)" == "••••")
        #expect("\(secret.reveal())" == "probe value")
    }
}
#endif
