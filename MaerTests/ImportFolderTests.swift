// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Picking a target library for a LibriVox import once did nothing at all
/// when its folder could not be read: the view fetched it itself, swallowed
/// the failure and returned. The folder is now answered by one pure rule
/// with three outcomes, and the importer turns the two empty ones into its
/// visible failed state.
struct ImportFolderTests {
    struct LookupFailed: Error {}

    @Test("a listed folder applies without asking")
    func aListedFolderWinsWithoutAsking() async {
        var asked = false
        let answer = await ImportFolder.resolve(listed: [ABSFolder(id: "fo_1", fullPath: nil)]) {
            asked = true
            return []
        }
        #expect(answer == .folder("fo_1"))
        #expect(!asked, "die Liste trug den Ordner, also wird nicht nachgefragt")
    }

    @Test("without a listed folder it asks")
    func withoutAListedFolderItAsks() async {
        #expect(await ImportFolder.resolve(listed: nil) { [ABSFolder(id: "fo_2", fullPath: nil)] } == .folder("fo_2"))
        #expect(await ImportFolder.resolve(listed: []) { [ABSFolder(id: "fo_3", fullPath: nil)] } == .folder("fo_3"))
    }

    @Test("a library without folders and an unreachable one are two answers, not nothing")
    func noFolderAndUnreachableAreTwoAnswers() async {
        #expect(await ImportFolder.resolve(listed: nil) { [] } == .none)
        #expect(await ImportFolder.resolve(listed: nil) { throw LookupFailed() } == .unreachable(ErrorSentence.of(LookupFailed())))
    }

    /// Every failure read "could not be reached", without a code or a line.
    @Test("a failed lookup keeps its cause: the sentence with the code, and a line")
    func aFailedLookupNamesItsCause() async throws {
        let since = Date()
        let answer = await ImportFolder.resolve(listed: nil) { throw URLError(.secureConnectionFailed) }
        guard case .unreachable(let sentence) = answer else {
            Issue.record("\(answer)")
            return
        }
        #expect(sentence.contains("\(URLError.Code.secureConnectionFailed.rawValue)"), "no code: \(sentence)")
        #expect(try !AppLogLines.library(since: since, prefix: "IMPORT folder lookup failed").isEmpty)
    }

}
#endif
