// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A finished download control shows a state and deletes nothing when
/// tapped. The album has no control of its own: its download entries stand
/// in the page's menu, the cover's long press and every track's menu, and
/// deleting is a named entry there.
struct FinishedDownloadControlTests {
    /// The body of one type declaration: from its `struct` line to the next
    /// closing brace at the start of a line.
    nonisolated static func body(of type: String, in text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let start = lines.firstIndex(where: {
            $0.firstMatch(of: #/^(?:private |fileprivate )?struct (\w+)\b/#).map { String($0.output.1) } == type
        }) else { return nil }
        guard let end = lines[start...].firstIndex(where: { $0.hasPrefix("}") }) else { return nil }
        return lines[start...end].map(IdQuestionDoorFenceTests.withoutComment).joined(separator: "\n")
    }

    static func source(_ path: String) throws -> String {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.path.hasSuffix(path) })
        return try SourceTree.text(file)
    }

    @Test("the body finder cuts out exactly one type")
    func theBodyFinderCutsOneType() {
        let text = "struct A: View {\n    var body: some View { x.deleteDownload(itemId: i) }\n}\n\nprivate struct B {\n    let y = 1\n}\n"
        #expect(Self.body(of: "A", in: text)?.contains("deleteDownload(") == true)
        #expect(Self.body(of: "B", in: text)?.contains("deleteDownload(") == false)
        #expect(Self.body(of: "AB", in: text) == nil)
    }
}
#endif
