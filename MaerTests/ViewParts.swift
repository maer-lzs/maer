// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
@testable import Maer

/// What a view is made of, asked of the compiled view and not of its source
/// text. Two ways:
///
/// - `parts(of:in:)` evaluates a piece of a view and hands out the views in
///   it with what they were given: the condition that let them stand and
///   their arguments count. It does not reach behind a closure that is only
///   called while drawing (`ForEach`, `GeometryReader`, a grid of cells).
/// - `holds(_:_:)` asks the type the compiler gave the body. It reaches
///   everywhere, and it says only that a part stands there in some state:
///   a condition is asked with `parts`. A `!holds` needs a host that holds
///   the part beside it, or it is green over anything. A private or generic
///   part has no name to find and is an issue.
@MainActor
enum ViewParts {
    /// Every value of this type in the evaluated view, in drawing order.
    static func parts<Part>(of type: Part.Type, in view: Any) -> [Part] {
        parts(of: type, in: view, cast: { $0 as? Part })
    }

    private static func parts<Part>(of type: Part.Type, in view: Any, cast: (Any) -> Part?) -> [Part] {
        var found: [Part] = []
        func walk(_ value: Any, _ depth: Int) {
            let mirror = Mirror(reflecting: value)
            // An optional casts to what it holds: only its content counts.
            if mirror.displayStyle != .optional, let part = cast(value) {
                found.append(part)
                return
            }
            // An object is what a view was given, not a part of it, but for
            // the box in which `AnyView` keeps its view.
            guard depth < 100,
                  mirror.displayStyle != .class || String(describing: Swift.type(of: value)).hasPrefix("AnyViewStorage") else { return }
            for child in mirror.children { walk(child.value, depth + 1) }
        }
        walk(view, 0)
        return found
    }

    /// The words of every text in the evaluated view, in drawing order. A
    /// text also carries its font and colour, so two with the same words are
    /// not equal.
    static func words(in view: Any) -> [String] { parts(of: Text.self, in: view).map(words(of:)) }

    static func words(of text: Text) -> String { text._resolveText(in: EnvironmentValues()) }

    /// Which of these views the evaluated view draws, in drawing order.
    static func order(of types: [any View.Type], in view: Any) -> [String] {
        let wanted = Set(types.map { String(reflecting: $0) })
        return parts(of: AnyPart.self, in: view, cast: { value in
            let name = String(reflecting: type(of: value))
            return wanted.contains(name) ? AnyPart(name: String(describing: type(of: value))) : nil
        }).map(\.name)
    }

    private struct AnyPart { let name: String }

    /// Whether the body of `host` holds a `part`, in any of its states.
    static func holds<Host: View, Part: View>(_ host: Host.Type, _ part: Part.Type) -> Bool {
        mentions(Host.Body.self, part)
    }

    /// The same for a piece of a view.
    static func mentions(_ body: Any.Type, _ part: Any.Type) -> Bool {
        let name = String(reflecting: part)
        func belongs(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "." || character == "_" }
        guard name.allSatisfy(belongs) else {
            Issue.record("\(name) is private or generic: its name cannot be found in a type")
            return false
        }
        // The delimiters keep `MusopenRow` from counting as `MusopenRowKept`.
        return String(reflecting: body).split(whereSeparator: { !belongs($0) }).contains { $0 == name }
    }
}

struct ViewPartsTests {
    private struct Leaf: View {
        let name: String
        var body: some View { Text(verbatim: name) }
    }

    private struct Other: View {
        var body: some View { Text(verbatim: "other") }
    }

    private struct Host: View {
        let shows: Bool
        var body: some View {
            VStack {
                if shows { Leaf(name: "a").padding() }
                ForEach(0..<2, id: \.self) { _ in Other() }
                Leaf(name: "b")
            }
        }
    }

    @Test("the evaluated view hands out its parts with their arguments, and only those whose condition holds")
    func theParts() {
        #expect(ViewParts.parts(of: Leaf.self, in: Host(shows: true).body).map(\.name) == ["a", "b"])
        #expect(ViewParts.parts(of: Leaf.self, in: Host(shows: false).body).map(\.name) == ["b"])
    }

    @Test("the order is the drawing order, and only of the asked views")
    func theOrder() {
        #expect(ViewParts.order(of: [Leaf.self], in: Host(shows: true).body) == ["Leaf", "Leaf"])
        #expect(ViewParts.order(of: [Other.self], in: Host(shows: true).body).isEmpty, "a cell behind a closure was reached")
    }

    @Test("the type of the body names a part behind a closure too, and no part that is not there")
    func theType() {
        #expect(ViewParts.holds(Host.self, MusopenRow.self) == false)
        #expect(ViewParts.holds(ArchiveMusicPage.self, MusopenRow.self))
    }

    @Test("a private or a generic part is an issue, not an absence")
    func aNameThatCannotBeFound() {
        withKnownIssue { _ = ViewParts.holds(Host.self, Leaf.self) }
        withKnownIssue { _ = ViewParts.holds(ArchiveMusicPage.self, RowHeading<MusicRoute>.self) }
    }
}
#endif
