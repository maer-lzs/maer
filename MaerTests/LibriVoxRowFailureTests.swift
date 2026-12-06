// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// LibriVox has two rows, the new readings and the popular ones, and both
/// booked their failure under the one key of the source: a failed row of
/// new readings marked LibriVox as failed while its popular row had come.
struct LibriVoxRowFailureTests {
    @Test("a failed row of new readings is its own failure, the source stands")
    func theNewRowFailsAlone() async {
        var clients = CatalogLoaderWitness.answering()
        clients.librivox.newBooks = { _, _ in throw CatalogLoaderWitness.offline }
        let rows = await CatalogSourceLoader.load(using: clients, gates: CatalogLoaderWitness.allOn, keptStock: { _ in nil })
        #expect(!rows.librivoxPopular.isEmpty, "the precondition: the popular row came")
        #expect(rows.failures[.librivox] == nil, "the failure of the new readings marked the whole source")
        #expect(rows.librivoxNewFailure == CatalogLoaderWitness.offlineSentence)
    }
}
#endif
