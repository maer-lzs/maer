// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// `.ownWidgetFiles` on a case or a suite: the files the app shares with its
/// widgets lie in an empty folder of the case, for its task and every task
/// it starts, and go with it.
nonisolated struct OwnWidgetFilesTrait: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable @concurrent () async throws -> Void) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        try await AppGroup.$ownContainer.withValue(own.url) { try await function() }
    }
}

extension Trait where Self == OwnWidgetFilesTrait {
    nonisolated static var ownWidgetFiles: Self { Self() }
}
#endif
