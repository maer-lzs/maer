// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// THE ground of a detail page with a cover: the cover's colour from the
/// top, fading out above the middle. On a page whose text is always white it
/// ends in black, on every other one in the system's own ground, so the
/// adaptive text reads on it in both appearances (`CoverGroundRule`). It
/// stands still while the page scrolls over it.
struct CoverGround: View {
    var color: Color
    /// The page writes white in both appearances (the book in one column,
    /// the episode).
    var whiteText = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    private var stops: [Gradient.Stop] {
        if whiteText {
            return [.init(color: color, location: 0),
                    .init(color: color.opacity(0.85), location: 0.45),
                    .init(color: .black.opacity(0.75), location: 0.85)]
        }
        let dark = colorScheme == .dark
        let tone = CoverGroundRule.tone(color.components, dark: dark)
        let shown = tone.count >= 3 ? Color(red: tone[0], green: tone[1], blue: tone[2]) : color
        return CoverGroundRule.stops(dark: dark).map { .init(color: shown.opacity($0.opacity), location: $0.location) }
    }
}

private extension Color {
    /// Red, green, blue in 0...1.
    var components: [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }
}

nonisolated extension EnvironmentValues {
    /// Whether the page lies on the colour of its cover.
    @Entry var standsOnCoverGround = false
}

/// The grey of the lines a detail page or a row of it writes: the system's
/// second grey on a plain ground, a stronger one on the colour of a cover,
/// where the system's does not read (`CoverGroundRule.secondaryOpacity`).
nonisolated struct GroundGrey: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        environment.standsOnCoverGround ? AnyShapeStyle(Color.primary.opacity(CoverGroundRule.secondaryOpacity)) : AnyShapeStyle(.secondary)
    }
}

nonisolated extension ShapeStyle where Self == GroundGrey {
    static var groundGrey: GroundGrey { GroundGrey() }
}

/// The picture at the head of a page, as the source of its ground's colour.
enum CoverGroundSource {
    /// One cover; without one the page keeps the plain ground.
    case cover(URL?)
    /// A station's logo; one without a colour of its own, and a station
    /// without a logo, take the area's.
    case logo(RadioStation, area: Color)
    /// Several covers: the colour of the list's card (`PlaylistArtwork.color(for:covers:)`).
    case mosaic([URL], id: String)

    /// A list or a folder of this device, nil once it is gone: the covers its
    /// card draws.
    @MainActor
    static func list(_ list: MaerPlaylists.Playlist?, id: String, router: ItemRouter) -> CoverGroundSource {
        guard let list else { return .mosaic([], id: id) }
        return .mosaic(PlaylistCardSource.deviceCovers(list, router: router), id: id)
    }

    /// What a load of the colour depends on: a station's logo can come late
    /// from its search, so the catalog's icon gives the colour until then.
    fileprivate var key: String {
        switch self {
        case .cover(let url): url?.absoluteString ?? ""
        case .logo(let station, _): station.id
        case .mosaic(let urls, _): urls.first?.absoluteString ?? ""
        }
    }

    @MainActor
    fileprivate func load(into loader: CoverColorLoader) async {
        switch self {
        case .cover(let url): await loader.load(from: url)
        case .logo(let station, _):
            await loader.load(from: RadioArtwork.iconURL(of: station))
            await loader.load(from: RadioArtwork.logoURL(of: station))
        case .mosaic(let urls, _): await loader.load(from: urls.first)
        }
    }
}

private struct CoverGrounded: ViewModifier {
    let source: CoverGroundSource
    @StateObject private var loader = CoverColorLoader()

    private var color: Color? {
        switch source {
        case .cover: loader.hasAccent ? loader.topAccent : nil
        case .mosaic(_, let id): PlaylistArtwork.color(for: id, covers: loader)
        case .logo(_, let area):
            loader.hasAccent && CoverGroundRule.hasColour(loader.accent.components) ? loader.accent : area
        }
    }

    func body(content: Content) -> some View {
        content
            .readsOnCoverGround(color != nil)
            .scrollContentBackground(.hidden)
            .background { if let color { CoverGround(color: color) } }
            .task(id: source.key) { await source.load(into: loader) }
    }
}

extension View {
    /// Says to the grey lines in it (`GroundGrey`) that a colour lies under them.
    func readsOnCoverGround(_ stands: Bool = true) -> some View {
        environment(\.standsOnCoverGround, stands)
    }

    /// Lays the ground of the head's picture under a page.
    func coverGround(_ source: CoverGroundSource) -> some View {
        modifier(CoverGrounded(source: source))
    }
}
