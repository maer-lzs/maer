// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// The cells a `ForEach` draws, made without a window.
protocol ForEachCells {
    var cellData: Any { get }
    var cells: [Any] { get }
}

extension ForEach: ForEachCells {
    var cellData: Any { data }
    var cells: [Any] { data.map { content($0) } }
}

extension ViewParts {
    /// What `pick` takes out of the evaluated view, in drawing order, the
    /// cells of every `ForEach` included. What was picked is not entered.
    static func drawn<Found>(in view: Any, _ pick: (Any) -> Found?) -> [Found] {
        var found: [Found] = []
        func walk(_ value: Any, _ depth: Int) {
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle != .optional, let taken = pick(value) {
                found.append(taken)
                return
            }
            guard depth < 100, mirror.displayStyle != .class else { return }
            if let list = value as? any ForEachCells {
                for cell in list.cells { walk(cell, depth + 1) }
                return
            }
            for child in mirror.children { walk(child.value, depth + 1) }
        }
        walk(view, 0)
        return found
    }
}

/// A view in a window of its own on the screen of the test host, so SwiftUI
/// lays it out, draws it and runs its tasks:
///
///     let shown = ViewWindow(page, size: CGSize(width: 390, height: 800))
///     defer { shown.close() }
@MainActor
struct ViewWindow {
    private let window: UIWindow

    init(_ view: some View, size: CGSize) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// A scrolling surface with the ones inside it, places in the window.
    struct Scroll {
        let frame: CGRect
        let rows: [CGRect]
    }

    /// The outermost scrolling surfaces from the leading edge on, each with
    /// the rows it holds from top to bottom, as laid out now.
    var scrolls: [Scroll] {
        window.layoutIfNeeded()
        func surfaces(below view: UIView) -> [UIScrollView] {
            view.subviews.flatMap { child in (child as? UIScrollView).map { [$0] } ?? surfaces(below: child) }
        }
        return surfaces(below: window).map { outer in
            Scroll(frame: outer.convert(outer.bounds, to: window),
                   rows: surfaces(below: outer).map { $0.convert($0.bounds, to: window) }.sorted { $0.minY < $1.minY })
        }
        .sorted { $0.frame.minX < $1.frame.minX }
    }

    /// The window as it is drawn now. The layers are drawn, not the screen,
    /// so a window wider than the screen shows all of itself.
    private var picture: CGImage {
        get throws {
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
                UIColor.white.setFill()
                context.fill(window.bounds)
                window.layer.render(in: context.cgContext)
            }
            return try #require(image.cgImage)
        }
    }

    /// The pixels of the window now, to compare with those of another moment.
    var drawn: Data {
        get throws {
            let picture = try self.picture
            return try #require(picture.dataProvider?.data) as Data
        }
    }

    /// Whether anything is drawn in `area`: its pixels are not all of one
    /// colour.
    func isDrawn(in area: CGRect) throws -> Bool {
        let picture = try self.picture
        let data = try #require(picture.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        let pixel = picture.bitsPerPixel / 8
        let place = area.integral.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        try #require(!place.isEmpty, "the asked place lies outside the window")
        func value(_ x: Int, _ y: Int) -> [Int] {
            (0..<pixel).map { Int(bytes[y * picture.bytesPerRow + x * pixel + $0]) }
        }
        let first = value(Int(place.minX), Int(place.minY))
        for y in Int(place.minY)..<Int(place.maxY) {
            for x in Int(place.minX)..<Int(place.maxX) where zip(value(x, y), first).contains(where: { abs($0 - $1) > 40 }) {
                return true
            }
        }
        return false
    }
}

struct ViewWindowTests {
    @Test("the cells of a list are handed out in drawing order, a picked part is not entered")
    func theCells() {
        let view = VStack {
            Text(verbatim: "head")
            ForEach([1, 2], id: \.self) { Text(verbatim: "cell \($0)") }
        }
        #expect(ViewParts.drawn(in: view) { $0 as? String } == ["head", "cell 1", "cell 2"])
    }

    @Test("a window names its scrolling surfaces with their rows and sees what is drawn")
    func theWindow() async throws {
        let shown = ViewWindow(ScrollView {
            Rectangle().fill(.black).frame(height: 40)
            ScrollView(.horizontal) { Color.clear.frame(width: 900, height: 60) }
        }, size: CGSize(width: 390, height: 600))
        defer { shown.close() }
        guard await eventually("the surface stands", { shown.scrolls.first?.rows.count == 1 }) else { return }
        let outer = try #require(shown.scrolls.first), row = try #require(outer.rows.first)
        #expect(shown.scrolls.count == 1)
        let above = try shown.isDrawn(in: CGRect(x: 0, y: row.minY - 60, width: 390, height: 60))
        let within = try shown.isDrawn(in: CGRect(x: 0, y: row.minY + 5, width: 390, height: 50))
        #expect(above, "the drawn block is not seen")
        #expect(!within, "an empty place counts as drawn")
    }
}
#endif
