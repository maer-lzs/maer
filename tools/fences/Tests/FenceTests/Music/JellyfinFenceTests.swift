// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a Jellyfin server of today no longer takes, and who answers
    /// what a source serves.
    @Suite struct JellyfinFenceTests {
        @Test("no request authorizes by the legacy header and no media address by the legacy query name")
        func noLegacySignIn() throws {
            let header = TreeFile(path: "Sources/X.swift", text: "request.setValue(t,\n    forHTTPHeaderField: \"X-Emby-Token\")")
            let query = TreeFile(path: "Sources/X.swift", text: "URLQueryItem(name: \"api_key\", value: t)")
            try Fence.eachFile(Tree.shared.sources(), offenders: [header, query]) { file in
                // The strip list of the image cache names the word alone.
                ["forHTTPHeaderField: \"X-Emby-Token\"", "URLQueryItem(name: \"api_key\""]
                    .filter { file.squeezed.contains($0) }.map { "Jellyfin 12 rejects \($0)" }
            }
        }

        /// The sources that can be pointed at another library of the same
        /// type, the local files, whose titles change by an import or a
        /// removal, and the default beside the protocol.
        static let answering = ["Sources/Providers/AudioProvider.swift", "Sources/Providers/JellyfinProvider.swift",
                                "Sources/Providers/LocalProvider.swift", "Sources/Providers/SubsonicProvider.swift"]

        @Test("exactly the sources whose content can change in place say what they serve a type from")
        func onlySourcesWithSeveralLibrariesAnswer() throws {
            let more = TreeFile(path: "Sources/Providers/X.swift", text: "func servingSignature(for type: MediaType) -> String { \"x\" }")
            let gone = TreeFile(path: "Sources/Providers/JellyfinProvider.swift", text: "final class JellyfinProvider {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [more, gone]) { files in
                let declaring = files.filter { $0.code.contains("func servingSignature(for type: MediaType) -> String {") }.map(\.path)
                return Set(declaring).symmetricDifference(Self.answering).sorted().map { "\($0): the answer came or went" }
            }
        }

        /// The one view that means the main library itself: its settings.
        static let meansTheMainLibrary = "Sources/Views/ABSSourceView.swift"

        @Test("no view asks the coordinator's own source about a title: that source is always the main library's")
        func noViewAsksTheMainSourceAboutATitle() throws {
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "let p = own ? playerCoordinator.provider : router.provider(id)")
            let files = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.path != Self.meansTheMainLibrary }
            Fence.eachFile(files, offenders: [offender]) { file in
                file.code.range(of: #"(?i)coordinator\.provider\b"#, options: .regularExpression) == nil
                    ? [] : ["the main library's source answers for a title"]
            }
        }

        @Test("the page of a book and the grid of the books ask the router for the source of a title")
        func theBookSurfacesRouteByTheTitle() throws {
            let files = try Tree.shared.files(["Sources/Views/BookDetailScreen.swift", "Sources/Views/BookGridComponents.swift"])
            Fence.eachFile(files, offenders: files.map { $0.replacing("router.provider(", with: "source(") }) { file in
                file.code.contains("router.provider(") ? [] : ["routes no title by its id"]
            }
        }
    }
}
