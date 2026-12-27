// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// What a person looks at before a change of these surfaces goes on: each
/// drawn at the size of an iPad and kept with the result of the run. The
/// same case on two builds gives the picture before and after.
@MainActor
struct PadPicturesTests {
    /// How the iPad is held and which appearance it wears.
    nonisolated struct Pad: Sendable, CustomTestStringConvertible {
        let across: Bool
        let dark: Bool
        var size: CGSize { across ? CGSize(width: 1194, height: 834) : CGSize(width: 834, height: 1194) }
        var style: UIUserInterfaceStyle { dark ? .dark : .light }
        var testDescription: String { "ipad-\(across ? "across" : "upright")-\(dark ? "dark" : "light")" }
        static let all = [true, false].flatMap { across in [false, true].map { Pad(across: across, dark: $0) } }
    }

    @Test("the folders with one to five covers and the marks of a tile, kept as pictures", arguments: Pad.all)
    func theTiles(on pad: Pad) async throws {
        let colours: [UIColor] = [.systemIndigo, .systemTeal, .systemBrown, .systemPink, .systemGreen]
        var covers: [String: URL] = [:]
        for (index, colour) in colours.enumerated() {
            covers["show-\(index)"] = try await ViewPicture.cover(colour, letter: "\(index + 1)")
        }
        let known = covers
        var router = ItemRouter.empty
        router.coverURL = { known[$0] }
        let folders = (1...5).map { count in
            MaerPlaylists.Playlist(id: "pad-\(count)", name: "Folder of \(count)", updatedAt: 1,
                                   itemIds: (0..<count).map { "show-\($0)" })
        }
        let marks: [(String, StandardCoverMarks)] = [
            ("Lock", StandardCoverMarks(lock: .premium, count: 7, coverSide: 160)),
            ("Offline", StandardCoverMarks(availability: .offline, count: 7, coverSide: 160)),
            ("Heard", StandardCoverMarks(finished: true, count: 7, coverSide: 160)),
            ("Kind", StandardCoverMarks(kind: .podcasts, count: 12, coverSide: 160)),
            ("Small", StandardCoverMarks(lock: .premium, availability: .offline, count: 7, coverSide: 48)),
        ]
        let page = VStack(alignment: .leading, spacing: 24) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], alignment: .leading, spacing: 20) {
                ForEach(folders) { PodcastFolderTile(folder: $0, newCount: 3, start: {}) }
                ForEach(marks, id: \.0) { name, marks in
                    let side = marks.coverSide ?? 160
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 12).fill(.indigo)
                            .frame(width: side, height: side)
                            .overlay(alignment: .topTrailing) { marks }
                        Text(verbatim: name).font(.subheadline.bold())
                    }
                }
            }
            Spacer()
        }
        .padding(24)
        .environment(\.itemRouter, router)
        try await DrawnSurface.inWindow(page, size: pad.size, style: pad.style) { window in
            await eventually("the red numbers are drawn") {
                ((try? DrawnSurface.pixels(window))?.all.contains { $0.red > 180 && $0.green < 40 && $0.blue < 60 }) ?? false
            }
            try DrawnSurface.keep(window, as: "tiles-\(pad)")
        }
    }

    @Test("the wide bar at rest, faster and with the timer running, kept as pictures", arguments: Pad.all)
    func theWideBar(on pad: Pad) async throws {
        let models = [WideBarDrawnTests.model(), WideBarDrawnTests.model(rate: 1.25),
                      WideBarDrawnTests.model(rate: 1.5, sleep: 600), WideBarDrawnTests.model(sleep: 600, chapter: false)]
        let page = VStack(spacing: 24) {
            Spacer()
            ForEach(models.indices, id: \.self) { WideBarDrawnTests.bar(models[$0]) }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 24)
        .tint(AppTheme.accent)
        try await DrawnSurface.inWindow(page, size: pad.size, style: pad.style) { window in
            await eventually("the bars are laid out and drawn") {
                (try? DrawnSurface.pixels(window)).map { Set($0.all.map(\.brightest)).count > 20 } ?? false
            }
            try DrawnSurface.keep(window, as: "bar-\(pad)")
        }
    }
}
#endif
