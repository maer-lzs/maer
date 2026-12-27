// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// A view drawn for a case, and the pixels of it: what a person sees, for a
/// promise only the drawn view can show.
@MainActor
enum DrawnSurface {
    /// The drawn pixels, eight bits each of red, green, blue and alpha.
    struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        struct Colour: Equatable {
            let red: Int, green: Int, blue: Int, alpha: Int
            /// How far the channels lie apart: a grey has almost none.
            var spread: Int { max(red, green, blue) - min(red, green, blue) }
            var brightest: Int { max(red, green, blue) }
        }

        subscript(x: Int, y: Int) -> Colour {
            let at = (y * width + x) * 4
            return Colour(red: Int(bytes[at]), green: Int(bytes[at + 1]), blue: Int(bytes[at + 2]), alpha: Int(bytes[at + 3]))
        }

        var all: [Colour] { (0..<height).flatMap { y in (0..<width).map { self[$0, y] } } }
    }

    static func pixels(of image: CGImage) throws -> Pixels {
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return Pixels(width: width, height: height, bytes: bytes)
    }

    /// Drawn without a window. Views of UIKit inside it are not drawn.
    static func pixels(_ view: some View, scheme: ColorScheme = .light, scale: CGFloat = 1) throws -> Pixels {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = scale
        return try pixels(of: try #require(renderer.cgImage))
    }

    /// The size the view takes at a proposed width.
    static func size(_ view: some View, width: CGFloat? = nil) -> CGSize {
        let renderer = ImageRenderer(content: view.frame(width: width))
        renderer.scale = 1
        return renderer.uiImage?.size ?? .zero
    }

    /// The view hosted in a window of its own for as long as `body` runs.
    static func inWindow<Answer>(_ view: some View, size: CGSize, style: UIUserInterfaceStyle = .light,
                                 _ body: (UIWindow) async throws -> Answer) async rethrows -> Answer {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        return try await body(window)
    }

    static func pixels(_ window: UIWindow) throws -> Pixels {
        try pixels(of: try #require(image(window).cgImage))
    }

    static func image(_ window: UIWindow, scale: CGFloat = 1) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// The window kept with the result of the run, for a person to look at.
    static func keep(_ window: UIWindow, as name: String) throws {
        Attachment.record(try #require(image(window, scale: 2).pngData()), named: "\(name).png")
    }

    /// Every view of one kind below `view`.
    static func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        view.subviews.flatMap { ($0 as? Kind).map { [$0] } ?? views(kind, in: $0) }
    }
}
#endif
