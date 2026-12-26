// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// A request can wait at the network door, for the turn of its host or
    /// before a repeat, and its source can be switched off meanwhile. A
    /// caller whose source has a switch hands the question in (`still:`), and
    /// the door asks it right before it sends. Who hands none in stands here.
    @Suite struct StillAllowedFenceTests {
        /// The asks without the question, by file, each with its reason. A
        /// new one is a finding, and so is an entry above the count.
        static let without: [String: (count: Int, reason: String)] = [
            // The person's own servers and accounts hang on no source switch.
            "Sources/Networking/APIClient.swift": (5, "the person's Audiobookshelf"),
            "Sources/Networking/TokenRenewal.swift": (1, "the sign-in at the person's Audiobookshelf"),
            "Sources/ViewModels/AuthViewModel.swift": (1, "the sign-in at the person's Audiobookshelf"),
            "Sources/Networking/HTTP.swift": (1, "the door's own way for a sign-in, which only own servers take"),
            "Sources/Networking/AccessGuard.swift": (1, "looks what stands in front of an own server"),
            "Sources/Networking/ServerHeaders.swift": (1, "tries the headers of an own server"),
            "Sources/Networking/SubsonicClient.swift": (2, "the person's Subsonic server"),
            "Sources/Networking/JellyfinClient.swift": (1, "the person's Jellyfin server"),
            "Sources/Networking/PinchflatClient.swift": (1, "the person's Pinchflat server"),
            "Sources/Networking/GPodderClient.swift": (1, "the person's gpodder account"),
            "Sources/Networking/MaerSyncClient.swift": (1, "the person's sync service"),
            "Sources/Networking/PocketCastsClient.swift": (1, "an import the person starts with their own account"),
            // What a followed feed names is the feed's, not a source's.
            "Sources/Providers/PodcastTranscript.swift": (1, "the transcript a followed feed names"),
            "Sources/Providers/RSSProvider.swift": (1, "the chapters a followed feed names"),
            // The stream of a station the person keeps or plays.
            "Sources/Providers/RadioProvider.swift": (1, "whether a station the person keeps asks for a sign-in"),
            "Sources/Networking/RadioDiagnostics.swift": (1, "the stream of a station that plays"),
            "Sources/Views/Radio/RadioView.swift": (1, "the stream address the person typed in"),
            // What is started stays and keeps playing with its source off.
            "Sources/Networking/FreeCatalogClients.swift": (4, "one title by its number: a LibriVox book, an archive.org item, whether it still exists, a Jamendo track; the runtime of a tile asks its switch before the door (`ArchiveRuntimeService`), its wait there stays open"),
            "Sources/Networking/MusopenClient.swift": (1, "one recording by its number"),
            "Sources/Networking/GutenbergWorks.swift": (1, "the parts of a work that is started"),
            "Sources/Networking/GutenbergMirror.swift": (1, "whether www answers, after a part of a started work failed"),
            "Sources/ViewModels/CatalogClients.swift": (1, "the large cover of a book that is opened"),
            "Sources/Networking/Artwork.swift": (1, "the cover of a book under import; `still: stillAllowed(url)` counts as handed in, though it is nil for every host but the Cover Art Archive and Wikimedia"),
            "Sources/Providers/LibriVoxImporter.swift": (1, "the sections of a book under import"),
        ]

        /// The ways through the door that can wait.
        static let ways = ["HTTP.data(", "HTTP.bytes(", "HTTP.chunks(", "HTTP.download(", "HTTP.upload(",
                           "HTTP.SignInFlow(", "RequestRetryPolicy.fetch("]

        /// The asks of a file that hand in no question, or say `nil` where a
        /// function of its own takes one.
        static func asksWithout(in file: TreeFile) -> Int {
            let code = file.code
            var found = code.components(separatedBy: "still: nil").count - 1
            for way in ways {
                var rest = code[...]
                while let start = rest.range(of: way) {
                    rest = rest[start.upperBound...]
                    let bytes = Array(rest.utf8)
                    let end = SwiftBrackets.closing([UInt8(ascii: "(")] + bytes, from: 0) ?? bytes.count
                    let arguments = String(decoding: bytes.prefix(end), as: UTF8.self)
                    if !arguments.contains("still:") { found += 1 }
                }
            }
            return found
        }

        @Test("an ask at the network door hands in whether its source may still speak, or stands here with its reason")
        func everyAskHandsTheQuestionIn() throws {
            let unexplained = Self.without.filter { $0.value.reason.isEmpty }.map(\.key)
            #expect(unexplained.isEmpty, "\(unexplained)")
            let files = try Tree.shared.sources()
            let lyrics = try files.at("Sources/Views/Music/Lyrics.swift")
            try Fence.stock(files, keyed: Self.without.mapValues(\.count), offenders: [
                .planted("let answer = try await HTTP.data(for: request, lane: .stream)"),
                .planted("let answer = try await RequestRetryPolicy.fetch(\n    URLRequest(url: url),\n    once: true)"),
                .planted("let page = try await page(url, still: nil)"),
                lyrics.replacing(", still: ExternalSources.still(ExternalSources.lrclib)", with: ""),
                try files.at("Sources/Networking/PinchflatClient.swift").replacing("HTTP.data(for: request, lane: .api, redirects: redirects)", with: "answer()"),
            ]) { [$0.path: Self.asksWithout(in: $0)] }
        }

        /// A long rest ends a repeat before the gate asks.
        @Test("a repeat that meets a long rest asks the question before the last answer stands for it")
        func theLongRestAsksToo() throws {
            let door = try Tree.shared.file("Sources/Networking/Retry.swift")
            let asks = "if still?() == false { throw CancellationError() }"
            Fence.eachFile([door], offenders: [door.replacing(asks, with: "")]) { file in
                file.squeezed.contains("as HostCourtesy.Resting { " + asks + " if let lastAnswer { return lastAnswer }")
                    ? [] : ["the last answer stands for a source that is off"]
            }
        }

        @Test("the door asks the question after the turn of the host and before it sends")
        func theDoorAsksBeforeItSends() throws {
            let door = try Tree.shared.file("Sources/Networking/Retry.swift")
            let refusal = "if let still, !still() {"
            Fence.eachFile([door], offenders: [
                door.replacing(refusal, with: "if false {"),
                door.replacing("let pass = try await courtesy.enter(request.url)", with: "")
                    .replacing("let answer = try await ask()", with: "let pass = try await courtesy.enter(request.url)\nlet answer = try await ask()"),
            ]) { file in
                guard let body = file.declaration("static func courteously<Value>("),
                      let turn = body.range(of: "courtesy.enter(request.url)"),
                      let question = body.range(of: refusal),
                      let sending = body.range(of: "try await ask()") else { return ["a step of the door is gone"] }
                return turn.upperBound < question.lowerBound && question.upperBound < sending.lowerBound
                    ? [] : ["the question stands before the turn or after the sending"]
            }
        }
    }
}
