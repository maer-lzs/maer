// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a surface hands on: an address to the system only through one of
    /// the two rules, a station to the logo chain only with its stream.
    @Suite struct HandedOnFenceTests {
        /// The places that hand an address to the system: a link, an open,
        /// and every share but one of text, which its item names.
        static func handsOnAnAddress(_ line: String) -> Bool {
            if line.contains("Link(destination:") && !line.contains("ShareLink(") { return true }
            if line.contains("openURL(") || line.contains("UIApplication.shared.open(") { return true }
            guard let share = line.range(of: "ShareLink(item:") else { return false }
            return !line[share.upperBound...].prefix { $0 != "," && $0 != ")" }.lowercased().contains("text")
        }

        /// The pages of a feed, whose links are all remote.
        private static let remoteOnly: Set<String> = ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift",
                                                      "Sources/Views/Podcasts/PodcastShowView.swift"]

        @Test("every place that hands an address to the system asks exactly one of the two rules, a feed's page the one for remote addresses")
        func everyAddressAsksOneRule() throws {
            let files = try Tree.shared.sources()
            let lines = files.flatMap { $0.code.components(separatedBy: "\n") }
            #expect(lines.contains(where: Self.handsOnAnAddress), "no place that hands on an address was found")
            let remote = Self.remoteOnly.sorted()[0]
            Fence.eachFile(files, offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "if let url = URL(string: text) {\n    Link(destination: url) {"),
                TreeFile(path: "Sources/Views/Planted.swift", text: "let a = 1\nShareLink(item: offer.url, subject: s)"),
                TreeFile(path: remote, text: "if let url = LocalAddress.settings {\n    Link(destination: url) {"),
            ]) { file in
                let lines = file.code.components(separatedBy: "\n")
                return lines.enumerated().compactMap { index, line in
                    guard Self.handsOnAnAddress(line) else { return nil }
                    let here = line + (index > 0 ? lines[index - 1] : "")
                    let asksRemote = here.contains("OpenableLink.url("), asksLocal = here.contains("LocalAddress.")
                    let kept = asksRemote != asksLocal && (asksRemote || !Self.remoteOnly.contains(file.path))
                    return kept ? nil : "an address goes on past the rules: \(line.trimmingCharacters(in: .whitespaces).prefix(60))"
                }
            }
        }

        /// The item of a catalog id is a stub with a placeholder name; the
        /// session knows the running title.
        @Test("the surfaces of the running title read it from the session, not from the item")
        func surfacesReadTheSessionTitle() throws {
            let files = try Tree.shared.files(["Sources/Views/DriveModeView.swift", "Sources/Views/MiniPlayerBar.swift"])
            Fence.eachFile(files, offenders: files.flatMap { file in
                [file.appending("\nlet a = Text(item.title)\n"), file.appending("\nlet a = Text(coordinator.activeItem?.title ?? \"\")\n"),
                 TreeFile(path: file.path, text: "Text(\"Mär\")")]
            }) { file in
                let packed = file.squeezed.replacingOccurrences(of: " ", with: "")
                let fromItem = ["Text(item.title)", "Text(coordinator.activeItem?.title"].filter { packed.contains($0) }
                return fromItem.map { "the title comes from the item: \($0)" }
                    + (packed.contains("nowPlayingTitle") ? [] : ["the session's title is not read"])
            }
        }

        @Test("whoever hands a station's homepage to the logo chain hands its stream beside it")
        func everySurfaceHandsTheStream() throws {
            Fence.eachFile(try Tree.shared.files(in: ["Sources/Views/Radio", "Sources/Networking"]), offenders: [
                TreeFile(path: "Sources/Views/Radio/Planted.swift", text: "RadioLogo(name: station.name, homepage: station.homepage)"),
                TreeFile(path: "Sources/Views/Radio/Planted.swift", text: "stations.map { (id: $0.id, homepage: $0.homepage) }"),
            ]) { file in
                file.squeezed.matches(of: #/homepage: (?:\$0|[a-z]+)\.homepage(?!, stream: )/#).map { "a station without its stream: \($0.output)" }
            }
        }
    }
}
