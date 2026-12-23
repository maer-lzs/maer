// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The marks on a cover take their side from one rule and their ground
    /// from one tone.
    @Suite struct CoverMarksFenceTests {
        static let marks = ["KindGlyph", "PremiumLockBadge", "OfflineUnavailableBadge", "DownloadedMark", "StandardCoverMarks"]

        /// The declaration of a view, up to the next one of its file.
        static func declaration(of view: String, in files: [TreeFile]) -> String? {
            guard let file = files.first(where: { $0.code.contains("struct \(view): View") }),
                  let start = file.code.range(of: "struct \(view): View") else { return nil }
            let rest = file.code[start.upperBound...]
            return String(rest.range(of: "\nstruct ").map { rest[..<$0.lowerBound] } ?? rest)
        }

        /// What is wrong in one mark's declaration: no side from the rule,
        /// or one of its own (a text style or a scaled metric).
        static func faults(of mark: String, in files: [TreeFile]) -> [String] {
            guard let body = declaration(of: mark, in: files) else { return ["\(mark) is no view of the app"] }
            let own = [".font(.caption2)", ".font(.caption)", "@ScaledMetric"].filter { body.contains($0) }
            return (body.contains("CoverMarkSize.") ? [] : ["\(mark) takes no side from the rule"]) + own.map { "\(mark) has a size of its own: \($0)" }
        }

        @Test("every mark on a cover takes its side from the rule and none of its own", arguments: marks)
        func everyMarkAsksTheRule(mark: String) throws {
            let files = try Tree.shared.sources().filter { $0.code.contains("struct \(mark): View") }
            let path = try #require(files.first).path
            let own = "struct \(mark): View { var body: some View { icon.font(.caption2).frame(width: CoverMarkSize.diameter(.tile, size)) } }"
            let bare = "struct \(mark): View { var body: some View { icon } }"
            Fence.wholeSet(files, offenders: [own, bare, ""].map { TreeFile(path: path, text: $0) }) { Self.faults(of: mark, in: $0) }
        }

        /// The files of the marks and corner controls: each takes the tone,
        /// so a dark fill of its own is a mark outside it.
        static let darkFills: [String: (count: Int, reason: String)] = [
            "Sources/Views/KindGlyph.swift": (0, "the kind mark"),
            "Sources/Views/Podcasts/PremiumBadge.swift": (0, "the lock"),
            "Sources/Views/MediaTile.swift": (0, "the play badge"),
            "Sources/Views/FreeCatalogRows.swift": (0, "the import ring"),
            "Sources/Views/CoverBadge.swift": (0, "the offline disc and the downloaded mark"),
            "Sources/Views/BookCoverView.swift": (0, "the book cover's marks"),
            "Sources/Views/CardDownloadBadge.swift": (0, "the card's download ring and its marks"),
            "Sources/Views/CardPillControls.swift": (0, "the card's Details pill and corner button"),
            "Sources/Views/Podcasts/PodcastComponents.swift": (0, "the show tiles' marks and the subscribe control"),
            "Sources/Views/Music/MusicView.swift": (0, "the album cell's marks"),
            "Sources/Views/Music/PlaylistCard.swift": (0, "the playlist card's marks"),
            "Sources/Views/Radio/RadioComponents.swift": (2, "the ink of the radio card's title and caption on a light ground, no mark"),
        ]

        @Test("no mark and no corner control lays a dark fill of its own")
        func theMarksWearTheTone() throws {
            let files = try Tree.shared.files(Self.darkFills.keys.sorted())
            let offender = TreeFile(path: "Sources/Views/KindGlyph.swift", text: "Circle().fill(.black.opacity(0.4))")
            Fence.eachFile(files, offenders: [offender]) { file in
                let fills = file.code.components(separatedBy: ".black.opacity(").count - 1
                return fills == Self.darkFills[file.path]?.count ? [] : ["\(fills) dark fills"]
            }
        }

        static let podcasts = "Sources/Views/Podcasts/PodcastComponents.swift"
        static let ring = "Sources/Views/CardDownloadBadge.swift"
        /// Forms of a mark outside the one stack, by the file they stood in.
        static let outside: [(path: String, form: String)] = [
            ("Sources/Views/KindGlyph.swift", "alignment: .topLeading"), ("Sources/Views/CoverBadge.swift", "func offlineUnavailableBadge("),
            ("Sources/Views/BookCoverView.swift", ".overlay(alignment: .bottomLeading)"),
        ]

        @Test("the subscribe control wears the tone in its three states, the corner of the card holds only the ring, and no mark stands beside the stack")
        func theCornersSayNoStateOfTheirOwn() throws {
            let files = try Tree.shared.files([Self.podcasts, Self.ring] + Self.outside.map(\.path))
            let (podcasts, ring) = try (files.at(Self.podcasts), files.at(Self.ring))
            Fence.wholeSet(files, offenders: [
                podcasts.replacing(".glyphDisc()\n                .accessibilityLabel(Text(\"Subscribed\"))", with: ".background(Circle().fill(.green))"),
                ring.replacing("struct CardDownloadBadge: View {", with: "struct CardDownloadBadge: View {\n    let mark = DownloadedMark()"),
                try files.at("Sources/Views/KindGlyph.swift").appending("\n.overlay(alignment: .topLeading) { mark }"),
            ]) { files in
                let badge = Self.declaration(of: "PodcastSubscribeBadge", in: files) ?? ""
                let corner = Self.declaration(of: "CardDownloadBadge", in: files) ?? ""
                var found = Self.outside.filter { rule in files.contains { $0.path == rule.path && $0.squeezed.contains(rule.form) } }
                    .map { "\($0.path) draws a mark outside the stack" }
                if badge.components(separatedBy: ".glyphDisc()").count != 4 || badge.contains(".green") { found.append("the subscribe control has a colour of its own") }
                if corner.contains("DownloadedMark(") || corner.contains("wifi.slash") || !corner.contains(".glyphCapsule()") {
                    found.append("the corner of the card says a state instead of holding the ring")
                }
                return found
            }
        }
    }
}
