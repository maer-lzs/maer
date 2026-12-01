// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// No page shows an address as its host and its path: access in the path
/// (Supercast, Steady, `…/private/<id>`) would stand on the screen. A page
/// shows a feed address through `shownFeedAddress`. Measured on the gpodder
/// conflict page, which showed `host + path` for a feed without a title.
///
/// The limit: the fence reads one line at a time. A host and a path joined
/// across lines, or through a name that holds one of them, pass it.
struct HostPathFenceTests {
    /// The lines of a file, outside comments, that name a host and a path
    /// together and do not go through `shownFeedAddress`.
    nonisolated static func hostAndPath(in text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { return nil }
            guard trimmed.contains(".host"), trimmed.range(of: #"\.path\b(?!Component|Extension)"#, options: .regularExpression) != nil,
                  !trimmed.contains("shownFeedAddress(") else { return nil }
            return trimmed
        }
    }

    /// The views that may name a host and a path together, with the reason.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [:]

    @Test("No page shows an address as its host and its path", .needsTheSources)
    func noPageShowsHostAndPath() throws {
        var counts: [String: Int] = [:]
        var found: [String: [String]] = [:]
        let views = ProjectFileIntegrityTests.sourceFiles().filter { $0.path.contains("/Sources/Views/") }
        #expect(!views.isEmpty, "the fence read no view, so it measures nothing")
        for file in views {
            let sites = Self.hostAndPath(in: try SourceTree.text(file))
            counts[file.lastPathComponent, default: 0] += sites.count
            if !sites.isEmpty { found[file.lastPathComponent, default: []] += sites }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a page shows host and path, or a stock above the count: \(drift) \(found)")
    }

    @Test("the fence finds a host joined with a path and lets the shown form, a host alone and a comment pass")
    func theFenceIsCalibrated() {
        #expect(Self.hostAndPath(in: "        return (url.host ?? \"\") + url.path") == ["return (url.host ?? \"\") + url.path"])
        #expect(Self.hostAndPath(in: "Text(\"\\(url.host ?? \"\")\\(url.path)\")").count == 1)
        #expect(Self.hostAndPath(in: "return PodcastIdentity.shownFeedAddress(url.host! + url.path)").isEmpty)
        #expect(Self.hostAndPath(in: "Text(url.host ?? \"\")").isEmpty)
        #expect(Self.hostAndPath(in: "let name = url.host ?? url.pathComponents.last").isEmpty)
        #expect(Self.hostAndPath(in: "    // url.host + url.path was shown here").isEmpty)
    }
}
#endif
