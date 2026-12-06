// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// Which colour a surface carries, for the view of the type colours: a
/// media tab its own colour, Start, search and settings the neutral accent
/// (nil), the player the colour of what plays. Start in colour gives each
/// element the colour of its medium; a widget row the colour of its medium,
/// its heading neutral or the colour of its first entry.
struct SurfaceTintTests {
    @Test("the four media tabs carry their colour; Start, search and settings stay neutral")
    func tabs() {
        #expect(SurfaceTint.type(of: .tab(.audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .tab(.podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .tab(.music)) == .music)
        #expect(SurfaceTint.type(of: .tab(.radio)) == .radio)
        #expect(SurfaceTint.type(of: .tab(.home)) == nil)
        #expect(SurfaceTint.type(of: .search) == nil)
        #expect(SurfaceTint.type(of: .settings) == nil)
    }

    @Test("the player carries the colour of what plays, neutral when nothing does")
    func player() {
        #expect(SurfaceTint.type(of: .player(playing: .audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .player(playing: .podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .player(playing: nil)) == nil)
        #expect(SurfaceTint.type(of: .player(playing: .home)) == nil)
    }

    @Test("Start is neutral; in colour each element carries its medium, what has none stays neutral")
    func start() {
        #expect(SurfaceTint.type(of: .startElement(.podcasts)) == nil)
        #expect(SurfaceTint.type(of: .startElement(.podcasts), colourfulStart: true) == .podcasts)
        #expect(SurfaceTint.type(of: .startElement(.radio), colourfulStart: true) == .radio)
        #expect(SurfaceTint.type(of: .startElement(nil), colourfulStart: true) == nil)
    }

    @Test("a widget row carries its medium; the heading is neutral or takes the first entry's colour")
    func widget() {
        #expect(SurfaceTint.type(of: .widgetRow(.audiobooks)) == .audiobooks)
        #expect(SurfaceTint.type(of: .widgetRow(.podcasts)) == .podcasts)
        #expect(SurfaceTint.type(of: .widgetRow(nil)) == nil)
        #expect(SurfaceTint.type(of: .widgetHeading(first: .podcasts)) == nil)
        #expect(SurfaceTint.type(of: .widgetHeading(first: .podcasts), heading: .firstEntry) == .podcasts)
        #expect(SurfaceTint.type(of: .widgetHeading(first: nil), heading: .firstEntry) == nil)
    }

    /// Red, green and blue of a hex colour, 0 to 1.
    static func rgb(_ hex: Int) -> [Double] {
        [Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255]
    }

    /// The WCAG contrast of two colours, lighter over darker.
    static func ratio(_ a: [Double], _ b: [Double]) -> Double {
        let la = TextContrast.luminance(red: a[0], green: a[1], blue: a[2])
        let lb = TextContrast.luminance(red: b[0], green: b[1], blue: b[2])
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test("in the light appearance each type tone carries white text and stands on white with 4.5:1")
    func lightTonesReachFourAndAHalf() throws {
        let tones: [(MediaType, Int)] = [(.audiobooks, 0xB2621C), (.music, 0xE03135), (.podcasts, 0xA64AD8), (.radio, 0x00819C)]
        for (type, hex) in tones {
            let tone = try #require(SurfaceTint.tone(type, dark: false), "\(type) has a light tone")
            #expect(tone == Self.rgb(hex))
            #expect(TextContrast.againstWhite(red: tone[0], green: tone[1], blue: tone[2]) >= TextContrast.readable)
        }
        #expect(SurfaceTint.tone(.home, dark: false) == nil, "Start has no colour of its own")
    }

    @Test("a type colour resolves off the main actor, as SwiftUI resolves it while drawing")
    func theTypeColourResolvesAnywhere() async {
        let tint = await MainActor.run { UIColor(MediaType.podcasts.tint) }
        let rgb = await Task.detached { () -> [Double] in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            tint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b].map(Double.init)
        }.value
        #expect(zip(rgb, Self.rgb(0xA64AD8)).allSatisfy { abs($0 - $1) < 0.01 }, "the light tone of the podcasts")
    }

    @Test("in the dark appearance every type keeps the system's light tone")
    func darkKeepsTheLightTone() {
        for type in MediaType.allCases {
            #expect(SurfaceTint.tone(type, dark: true) == nil)
        }
    }

    @Test("Start stays grey: no element of Start and no Start tab carries a type colour")
    func startStaysGrey() {
        for kind in MediaType.allCases.map(Optional.some) + [nil] {
            #expect(SurfaceTint.type(of: .startElement(kind)) == nil)
        }
        #expect(SurfaceTint.type(of: .tab(.home)) == nil)
        #expect(SurfaceTint.type(of: .player(playing: .home)) == nil)
    }

    @Test("the player keeps its white, takes the tone lifted against its ground, or the tone as it is")
    func thePlayerVariants() {
        let orange = [1.0, 0.57, 0.19]
        let brown = [0.40, 0.26, 0.12]
        #expect(SurfaceTint.playerTone(orange, ground: brown, variant: .white) == nil, "white stays")
        #expect(SurfaceTint.playerTone(nil, ground: brown, variant: .toneOnGround) == nil, "nothing typed plays")
        #expect(SurfaceTint.playerTone(orange, ground: brown, variant: .plain) == orange)
        // On brown the orange falls short and is lifted until it reads.
        #expect(Self.ratio(orange, brown) < TextContrast.readable)
        let lifted = SurfaceTint.playerTone(orange, ground: brown, variant: .toneOnGround)
        #expect(lifted.map { Self.ratio($0, brown) >= TextContrast.readable } == true)
        // On a very dark ground it reads already and stays.
        let night = [0.05, 0.05, 0.08]
        #expect(SurfaceTint.playerTone(orange, ground: night, variant: .toneOnGround) == orange)
        // On a ground where not even white reaches it, white.
        let pale = [0.75, 0.72, 0.68]
        #expect(SurfaceTint.playerTone(orange, ground: pale, variant: .toneOnGround) == nil)
    }

    @Test("a type colour on a surface asks SurfaceTint, and a light tone asks the rule", .needsTheSources)
    func noTypeColourWithoutSurfaceTint() throws {
        // A type's colour read in the app or the widget: `type.tint`,
        // `tab.tint`, `kind.tint` or an optional `)?.tint`. Each line that
        // reads one names SurfaceTint; the colour's own file is the source.
        let pattern = try Regex(#"\b(type|tab|kind)\??\.tint\b|\)\?\.tint\b"#)
        var unasked: [String] = []
        for folder in ["Sources", "LiveActivityWidget"] {
            let root = SourceTree.root.appendingPathComponent(folder)
            let files = SourceTree.files(under: root).filter { $0.pathExtension == "swift" }
            for file in files where file.lastPathComponent != "MediaType+Tint.swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let code = line.trimmingCharacters(in: .whitespaces)
                    guard !code.hasPrefix("//"), code.contains(pattern), !code.contains("SurfaceTint") else { continue }
                    unasked.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(unasked.isEmpty, "a type colour without SurfaceTint: \(unasked)")
        let tint = try FetchAnswerTests.squeezedSource("Sources/Views/MediaType+Tint.swift")
        #expect(tint.contains("SurfaceTint.tone("), "the type colour asks the rule for its light tone")
    }

    @Test("the mini player draws its ring and its sleep timer in the bar's tint", .needsTheSources)
    func theMiniPlayerTakesTheBarsTint() throws {
        let bar = try FetchAnswerTests.squeezedSource("Sources/Views/MiniPlayerBar.swift")
        #expect(bar.contains(".stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))"))
        #expect(bar.contains(".labelStyle(.titleAndIcon) .foregroundStyle(.tint)"))
        #expect(!bar.contains("AppTheme.accent"), "no fixed accent left in the bar")
    }

    @Test("the question in the player keeps its own tint in every variant", .needsTheSources)
    func theQuestionKeepsItsTint() throws {
        let player = try FetchAnswerTests.squeezedSource("Sources/Views/PlayerView.swift")
        #expect(player.contains("} message: { words in Text(words.message) } .tint(Self.decisionText(dark: colorScheme == .dark))"))
    }

    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let la = TextContrast.luminance(red: a[0], green: a[1], blue: a[2])
        let lb = TextContrast.luminance(red: b[0], green: b[1], blue: b[2])
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The pill of a chosen tab: its tone at the pill's opacity over the
    /// bar's ground.
    static func pill(_ tone: [Double], ground: [Double]) -> [Double] {
        (0..<3).map { ground[$0] * (1 - SurfaceTint.pillOpacity) + tone[$0] * SurfaceTint.pillOpacity }
    }

    @Test("the word of a chosen tab reads 4.5:1 on its own pill, light and dark, and a word that reads stays")
    func theTabWordReadsOnItsPill() throws {
        let white = [1.0, 1.0, 1.0], black = [0.0, 0.0, 0.0]
        for type in [MediaType.audiobooks, .podcasts, .music, .radio] {
            let tone = try #require(SurfaceTint.tone(type, dark: false))
            let word = SurfaceTint.pillWord(tone, grounds: [white])
            #expect(Self.contrast(word, Self.pill(tone, ground: white)) >= TextContrast.readable, "\(type) light")
        }
        // The system's tones of the dark appearance: orange, purple, red, cyan.
        let darkTones: [[Double]] = [[1.0, 0.624, 0.039], [0.749, 0.353, 0.949], [1.0, 0.271, 0.227], [0.392, 0.824, 1.0]]
        for tone in darkTones {
            let word = SurfaceTint.pillWord(tone, grounds: [black])
            #expect(Self.contrast(word, Self.pill(tone, ground: black)) >= TextContrast.readable, "\(tone) dark")
        }
        // A word that reads on its pill keeps its colour.
        let ink = [0.0, 0.0, 0.0]
        #expect(SurfaceTint.pillWord(ink, grounds: [white]) == ink)
    }

    @Test("one way to the word of a chosen tab: the form over the grounds, the one the app calls", .needsTheSources)
    func oneWayToTheWord() throws {
        let tint = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/SurfaceTint.swift"))
        #expect(tint.components(separatedBy: "static func pillWord(").count - 1 == 1, "a second form of the word without a caller")
        #expect(tint.contains("static func pillWord(_ tone: [Double], grounds: [[Double]]) -> [Double]"))
    }

    /// Measured in the pictures: the bar's ground is not pure white or
    /// black. The light ground sat near 0.99, the dark one near 0.15, and a
    /// word made exactly 4.5:1 against a pure ground fell to 4.42 (light,
    /// audiobooks) and 3.73 (dark, music).
    @Test("the word reads past 4.5:1 with room on every ground of its appearance")
    func theWordReadsOnEveryGround() throws {
        let light = SurfaceTint.pillGrounds(dark: false), dark = SurfaceTint.pillGrounds(dark: true)
        #expect(!light.isEmpty && !dark.isEmpty)
        for type in [MediaType.audiobooks, .podcasts, .music, .radio] {
            let tone = try #require(SurfaceTint.tone(type, dark: false))
            let word = SurfaceTint.pillWord(tone, grounds: light)
            for ground in light {
                #expect(Self.contrast(word, Self.pill(tone, ground: ground)) >= SurfaceTint.pillTarget, "\(type) light on \(ground)")
            }
        }
        let darkTones: [[Double]] = [[1.0, 0.624, 0.039], [0.749, 0.353, 0.949], [1.0, 0.271, 0.227], [0.392, 0.824, 1.0]]
        for tone in darkTones {
            let word = SurfaceTint.pillWord(tone, grounds: dark)
            for ground in dark {
                #expect(Self.contrast(word, Self.pill(tone, ground: ground)) >= SurfaceTint.pillTarget, "\(tone) dark on \(ground)")
            }
        }
        #expect(SurfaceTint.pillTarget > TextContrast.readable)
    }

    /// Measured over coloured content: the pill took the colour of what lay
    /// under the glass, and „Podcasts“ in the light over a violet cover
    /// stood at 2.75:1. An opaque neutral base under the pill's tint makes
    /// its ground the same over any content.
    @Test("the pill stands on an opaque neutral base, and the word is reckoned on exactly that base")
    func thePillStandsOnItsOwnBase() {
        #expect(SurfaceTint.pillBase(dark: false) == [0.97, 0.97, 0.97])
        #expect(SurfaceTint.pillBase(dark: true) == [0.11, 0.11, 0.11])
        #expect(SurfaceTint.pillGrounds(dark: false) == [SurfaceTint.pillBase(dark: false)])
        #expect(SurfaceTint.pillGrounds(dark: true) == [SurfaceTint.pillBase(dark: true)])
    }

    @Test("the bar lays the base under the tint of the chosen pill", .needsTheSources)
    func theBarLaysTheBase() throws {
        let bar = try FetchAnswerTests.squeezedSource("Sources/Views/MediaTabBar.swift")
        #expect(bar.contains("Capsule() .fill(SurfaceTint.pillBaseColor) .overlay(Capsule().fill(cell.tint.opacity(SurfaceTint.pillOpacity)))"))
    }

    @Test("the podcasts take the violet in the light appearance, and no switch for it is left", .needsTheSources)
    func thePodcastsTakeTheViolet() throws {
        #expect(SurfaceTint.tone(.podcasts, dark: false) == Self.rgb(0xA64AD8))
        let tints = try FetchAnswerTests.squeezedSource("Sources/Views/MediaType+Tint.swift")
        #expect(!tints.contains("colourPreviewViolet"))
        #expect(!tints.contains("violet:"))
    }

    @Test("the bar draws the chosen word in its own colour and the pill in the tone", .needsTheSources)
    func theBarDrawsTheWordInItsOwnColour() throws {
        let bar = try FetchAnswerTests.squeezedSource("Sources/Views/MediaTabBar.swift")
        #expect(bar.contains(".foregroundStyle(selected == cell.id ? cell.wordTint : Color.primary)"))
        #expect(bar.contains("Capsule().fill(cell.tint.opacity(SurfaceTint.pillOpacity))"))
        #expect(bar.contains("wordTint: SurfaceTint.wordColor(.tab(type), neutral: .primary)"))
        let library = try FetchAnswerTests.squeezedSource("Sources/Views/LibraryView.swift")
        #expect(library.contains("wordTint: SurfaceTint.wordColor(.tab(scope.tab), neutral: .primary)"))
    }

    @Test("the inventory row of the type colours says what was chosen and names the word on the pill", .needsTheSources)
    func theInventoryNamesTheChoice() throws {
        let rows = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/components.md"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.hasPrefix("| **Typfarben") })
        #expect(row.contains("`SurfaceTint.pillWord`"))
        #expect(row.contains("#A64AD8"))
    }
}
#endif
