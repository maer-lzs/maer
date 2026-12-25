// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A control or a state that only a picture carries has a name for VoiceOver.
    /// Read are the buttons whose label draws a symbol and no words, the state
    /// glyphs, and the ring of a download, which is one control.
    @Suite struct ControlNameFenceTests {
        // MARK: - Buttons

        /// A button with a drawn label: its label, and the modifiers behind it.
        struct DrawnButton {
            let label: String
            let modifiers: String
            let line: Int
        }

        private static func isNamePart(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
            default: false
            }
        }

        private static func skipSpace(_ bytes: [UInt8], _ index: Int) -> Int {
            var index = index
            while index < bytes.count, bytes[index] == UInt8(ascii: " ") || bytes[index] == UInt8(ascii: "\n") { index += 1 }
            return index
        }

        private static func startsWith(_ word: String, _ bytes: [UInt8], _ index: Int) -> Bool {
            index <= bytes.count && bytes[index...].starts(with: word.utf8)
        }

        /// `Button(action:) { label }`, `Button(…) { action } label: { label }`
        /// and `Button { action } label: { label }`. A button with a title has
        /// its words and is not read.
        static func drawnButtons(in file: TreeFile) -> [DrawnButton] {
            guard file.code.contains("Button") else { return [] }
            let bytes = Array(file.code.utf8)
            var found: [DrawnButton] = []
            for index in bytes.indices where bytes[index] == UInt8(ascii: "B") && startsWith("Button", bytes, index) {
                guard index == 0 || !isNamePart(bytes[index - 1]) else { continue }
                var next = index + 6
                var arguments = ""
                if next < bytes.count, bytes[next] == UInt8(ascii: "(") {
                    guard let end = SwiftBrackets.closing(bytes, from: next) else { continue }
                    arguments = String(decoding: bytes[next...end], as: UTF8.self)
                    next = end + 1
                }
                next = skipSpace(bytes, next)
                guard next < bytes.count, bytes[next] == UInt8(ascii: "{"), let firstEnd = SwiftBrackets.closing(bytes, from: next) else { continue }
                var label = next...firstEnd
                let behind = skipSpace(bytes, firstEnd + 1)
                if startsWith("label:", bytes, behind) {
                    let open = skipSpace(bytes, behind + 6)
                    guard open < bytes.count, bytes[open] == UInt8(ascii: "{"), let end = SwiftBrackets.closing(bytes, from: open) else { continue }
                    label = open...end
                } else if !arguments.contains("action:") { continue }
                let end = modifiersEnd(bytes, from: label.upperBound + 1)
                found.append(DrawnButton(label: String(decoding: bytes[label], as: UTF8.self),
                                         modifiers: String(decoding: bytes[(label.upperBound + 1)..<end], as: UTF8.self),
                                         line: bytes[..<index].count { $0 == UInt8(ascii: "\n") } + 1))
            }
            return found
        }

        /// The end of the chain `.name(…) { … }` that starts at `index`.
        private static func modifiersEnd(_ bytes: [UInt8], from index: Int) -> Int {
            var end = index
            while true {
                var next = skipSpace(bytes, end)
                guard next < bytes.count, bytes[next] == UInt8(ascii: ".") else { return end }
                next += 1
                while next < bytes.count, isNamePart(bytes[next]) { next += 1 }
                if next < bytes.count, bytes[next] == UInt8(ascii: "(") {
                    guard let close = SwiftBrackets.closing(bytes, from: next) else { return end }
                    next = close + 1
                }
                let block = skipSpace(bytes, next)
                if block < bytes.count, bytes[block] == UInt8(ascii: "{"), let close = SwiftBrackets.closing(bytes, from: block) { next = close + 1 }
                end = next
            }
        }

        /// A view in the label beside the symbol and its shapes may bring words
        /// of its own, so such a label is not judged.
        private static let ownView = Pattern(#"\b(?!(?:Image|Circle|RoundedRectangle|Capsule|Color|Rectangle|EdgeInsets|CGSize)\()[A-Z]\w+\("#)

        static func unnamedButtons(in file: TreeFile) -> [String] {
            drawnButtons(in: file).filter { button in
                button.label.contains("Image(systemName") && !ownView.isFound(in: button.label)
                    && !(button.label + button.modifiers).contains("accessibilityLabel") && !button.modifiers.contains("accessibilityHidden")
            }.map { "line \($0.line) of the code: a button without a name" }
        }

        /// The buttons without a name of their own, per file.
        static let unnamed: [String: (count: Int, reason: String)] = [
            "BookDetailScreen.swift": (5, "a gap of the app: check again, delete, pause and twice cancel of a download"),
            "PodcastSourceView.swift": (1, "a gap of the app: clear the search"),
            "PodcastShowView.swift": (1, "a gap of the app: download an episode"),
            "SideColumnParts.swift": (1, "named on the round around it"),
        ]

        @Test("a button whose label is only a symbol names itself, the gaps are counted")
        func everyDrawnButtonHasItsName() throws {
            let drive = try Tree.shared.file("Sources/Views/DriveModeView.swift")
            let shuffle = try Tree.shared.file("Sources/Views/Music/ShufflePlayButton.swift")
            try Fence.stock(Tree.shared.files(in: ["Sources", "LiveActivityWidget"]), Self.unnamed.mapValues(\.count), offenders: [
                .planted("Button { go() } label: { Image(systemName: \"xmark\").frame(width: 4) }\n.buttonStyle(.plain)"),
                .planted("Button(action: go) { Image(systemName: \"xmark\") }"),
                .planted("Button(role: .cancel) { go() } label: { Image(systemName: \"xmark\") }.accessibilityIdentifier(\"x\")"),
                drive.replacing(".accessibilityLabel(Text(\"Close\"))", with: ""),
                drive.replacing(".accessibilityLabel(vm.isPlaying ? Text(\"Pause\") : Text(\"Play\"))", with: ""),
                shuffle.replacing(".accessibilityLabel(Text(\"Shuffle\"))", with: ""),
            ]) { Self.unnamedButtons(in: $0).count }
            for text in ["Button { go() } label: { Label(\"Close\", systemImage: \"xmark\") }", "Button(\"Close\") { go() }",
                         "Button { go() } label: { Image(systemName: \"xmark\") }\n    .padding()\n    .accessibilityLabel(Text(\"Close\"))"] {
                #expect(Self.unnamedButtons(in: .planted(text)).isEmpty, "\(text)")
            }
        }

        /// A button in the label of another is flattened away for VoiceOver.
        private static let inner = Pattern(#"\b(?:Button|NavigationLink)\b\s*[({]"#)

        @Test("no button stands in the label of another")
        func noButtonInAButton() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]), offenders: [
                .planted("Button { open() } label: { VStack { Button(\"Play\") { play() } } }"),
                .planted("Button(action: open) { ZStack { Button { play() } label: { Text(\"x\") } } }"),
            ]) { file in
                Self.drawnButtons(in: file).filter { Self.inner.isFound(in: $0.label) }.map { "line \($0.line) of the code: a button in a button" }
            }
        }

        // MARK: - States

        /// The skips of drive mode draw their number in a view of their own.
        static let namedGlyphs: [(glyph: String, reach: Int, names: [String], why: String)] = [
            ("Image(systemName: \"wifi.slash\")", 400, [".accessibilityLabel(", "Text(\""], "the mark of an offline title"),
            ("Image(systemName: \"ellipsis.circle\")", 160, [".accessibilityLabel("], "the menu of a page's actions"),
            ("? \"drive-skip-forward\" : \"drive-skip-back\")", 200, [".accessibilityLabel("], "the skips of drive mode"),
        ]

        @Test("a glyph that stands alone has its name near it: the offline mark, the actions menu, the skips of drive mode")
        func glyphsAreNamed() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            for glyph in Self.namedGlyphs {
                #expect(views.contains { $0.count(of: glyph.glyph) > 0 }, "\(glyph.why) is gone or spelled another way")
                Fence.eachFile(views, offenders: [.planted("\(glyph.glyph).font(.body)")]) { file in
                    file.squeezed.components(separatedBy: glyph.glyph).dropFirst().filter { part in
                        !glyph.names.contains { part.prefix(glyph.reach).contains($0) }
                    }.map { _ in "\(glyph.why) has no name" }
                }
            }
        }

        /// What a view must say of itself.
        static let components: [(path: String, head: String, says: [String], never: String)] = [
            ("Sources/Views/DownloadRing.swift", "struct DownloadingRing: View {",
             [".accessibilityLabel(Text(\"Downloading\"))", ".accessibilityValue("], "Button"),
            ("Sources/Views/DownloadRing.swift", "struct CancelDownloadRing", [".accessibilityLabel(Text(\"Cancel Download\"))", ".accessibilityValue("], "onTapGesture"),
            ("Sources/Views/Podcasts/PodcastComponents.swift", "struct PodcastSubscribeBadge", [".accessibilityLabel(Text(\"Subscribed\"))"], "wifi.slash"),
        ]

        @Test("the ring says its name and progress, as a state and as a control; the subscribed check says its name")
        func theComponentsSayWhatTheyShow() throws {
            for component in Self.components {
                let file = try Tree.shared.file(component.path)
                let declared = try #require(file.declaration(component.head), "\(component.head) is gone")
                Fence.eachFile([file], offenders: component.says.map { TreeFile(path: file.path, text: file.code.replacingOccurrences(of: declared, with: declared.replacingOccurrences(of: $0, with: ""))) }) { file in
                    guard let text = file.declaration(component.head) else { return ["\(component.head) is gone"] }
                    return component.says.filter { !text.contains($0) }.map { "\(component.head) does not say \($0)" }
                        + (text.contains(component.never) ? ["\(component.head) holds \(component.never)"] : [])
                }
            }
        }

        private static let bareRing = Pattern(#"(?<![A-Za-z])DownloadRing\(fraction:"#)

        @Test("a ring is built only in the one control and the one state")
        func noBareRing() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Views"]).filter { $0.name != "DownloadRing.swift" },
                               offenders: [.planted("DownloadRing(fraction: 0.4)")]) { file in
                Self.bareRing.matches(in: file.code).map { _ in "builds a ring of its own" }
            }
        }

        /// A page that keeps its draft counts a new password as one: the field
        /// is handed to the rule, or leaving the page drops it unseen.
        @Test("each form that asks whether it holds a draft hands over its password")
        func formsCountThePassword() throws {
            let forms = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.count(of: "savesOnLeaving(") > 0 }
            #expect(forms.count == 3, "the forms with a draft: \(forms.map(\.name))")
            Fence.eachFile(forms, offenders: forms.map { $0.replacing("passwordField: password.text,", with: "") }) { file in
                let asked = file.squeezed.components(separatedBy: "savesOnLeaving(").dropFirst()
                return asked.filter { !$0.prefix(200).contains("passwordField: password.text") }.map { _ in "asks without its password" }
            }
        }
    }
}
