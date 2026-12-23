// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The catalogue of one test: a provider over a folder of its own in the
/// place of the app's. The app code runs unchanged, and what a case and the
/// tasks it starts ask of `FreeCatalogProvider.shared` they ask of it. Its
/// document of the index's bars reads empty, the case of a device whose
/// bars were written. With the trait each case has its own:
///
///     @Test("a release keeps its form", .ownCatalog)
///
/// A detached task reaches the app's own.
nonisolated struct OwnCatalogTrait: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable @concurrent () async throws -> Void) async throws {
        try await Self.run(function)
    }

    @MainActor
    private static func run(_ function: @Sendable @concurrent () async throws -> Void) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        try folder.write(Data("[]".utf8), to: FreeCatalogProvider.barsDocument)
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        try await FreeCatalogProvider.$testShared.withValue(provider) { try await function() }
        await provider.awaitPendingSave()
    }
}

extension Trait where Self == OwnCatalogTrait {
    nonisolated static var ownCatalog: Self { Self() }
}
#endif
