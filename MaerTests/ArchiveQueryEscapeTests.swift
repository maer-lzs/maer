// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The search put the typed text unmasked into the archive's query: a
/// colon, a bracket or a quote changed the query instead of being searched.
struct ArchiveQueryEscapeTests {
    @Test("the characters of the query language are masked, plain text stays")
    func theTable() {
        #expect(GlobalSearchModel.archiveTitleClause("Moby Dick") == "title:(Moby Dick)")
        #expect(GlobalSearchModel.archiveTitleClause("a:b") == #"title:(a\:b)"#)
        #expect(GlobalSearchModel.archiveTitleClause("(x) [y] {z}") == #"title:(\(x\) \[y\] \{z\})"#)
        #expect(GlobalSearchModel.archiveTitleClause(#""quoted" +a -b !c ^d ~e *f ?g /h \i"#)
                == #"title:(\"quoted\" \+a \-b \!c \^d \~e \*f \?g \/h \\i)"#)
        #expect(GlobalSearchModel.archiveTitleClause("a && b || c") == #"title:(a \&\& b \|\| c)"#)
    }
}
#endif
