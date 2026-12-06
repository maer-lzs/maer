// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library skips a write whose state it already wrote, by a signature.
/// The signature was set before the write was handed to the chain, so a
/// write that failed or found the rows closed was never tried again for
/// the same state.
struct LibraryRowsRetryTests {
    @Test("the signature of a written state is set only after the write landed", .needsTheSources)
    func theSignatureFollowsTheWrite() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        let gate = try #require(model.range(of: "guard signature != lastSavedSignature else { return }"))
        let chain = try #require(model.range(of: "rowChain.write(read:", range: gate.upperBound..<model.endIndex))
        let before = model[gate.upperBound..<chain.lowerBound]
        #expect(!before.contains("lastSavedSignature = signature"), "the signature is set before the write")
        let after = model[chain.lowerBound...].prefix(2400)
        #expect(after.contains("self.lastSavedSignature = signature"), "a landed write does not set the signature")
    }
}
#endif
