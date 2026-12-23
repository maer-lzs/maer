// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A log line describes an error only through a form that carries no address:
    /// `FailureReason.of`, `FreeCatalog.logReason` or `ErrorSentence`. The free
    /// description of a failed request names its address, query and user part
    /// included, and that is where a server's access stands.
    ///
    /// The limit: the fence reads a log call on one line and an error by the
    /// name `error`. An error named otherwise, or described on a line before,
    /// passes it.
    @Suite struct ErrorLogFenceTests {
        private static let call = Pattern(#"(?:Logger\.[A-Za-z]+|WidgetLog\.logger)\.[a-z]+\("#)
        private static let free = Pattern(#"\\\((?:String\(describing: *error\)|error\.localizedDescription|error)(?:, *privacy: *\.public)?\)"#)

        static func freeDescriptions(in file: TreeFile) -> Int {
            guard free.isFound(in: file.code) else { return 0 }
            return file.codeLines.map(String.init).filter { call.isFound(in: $0) }.reduce(0) { $0 + free.count(in: $1) }
        }

        private static let device = "an error of the device (a file, the database), no address"
        private static let cloud = "a CloudKit error, no address"
        private static let catalogue = "a public catalogue; its addresses carry no access of the person"

        /// The files that still describe an error freely, with the count and
        /// the reason why no address with access can be in it.
        static let stock: [String: (count: Int, reason: String)] = [
            "Ablage.swift": (5, device),
            "AppShortcuts.swift": (2, device),
            "ArchiveMusicLoader.swift": (2, catalogue),
            "ArchiveMusicPages.swift": (1, catalogue),
            "ArtistPortraitService.swift": (1, catalogue),
            "CatalogIndexShelf.swift": (3, "the catalogue index of the service as read from the device"),
            "CatalogSourcePage.swift": (1, catalogue),
            "CatalogStockService.swift": (1, catalogue),
            "CatalogStockStore.swift": (2, device),
            "CloudZoneRound.swift": (2, cloud),
            "DownloadManager.swift": (2, "the folder of the downloads on the device"),
            "FeedAuthSync.swift": (1, device),
            "FreeCatalogLoader.swift": (5, "a public catalogue; the Jamendo address carries the app's public client id, no access of the person"),
            "GPodderSync.swift": (4, "the holder on the device, and the gpodder push whose client turns every transport error into its own (`GPodderError.network`), so no failed address reaches the line"),
            "JamendoLoader.swift": (2, "Jamendo; its address carries the app's public client id, no access of the person"),
            "LibraryViewModel.swift": (1, device),
            "ListeningStats.swift": (7, device),
            "MaerDatabase.swift": (1, device),
            "MaerSyncCarriers.swift": (1, device),
            "MetricReceiver.swift": (1, device),
            "MusopenLoader.swift": (1, catalogue),
            "PlaybackNotices.swift": (1, device),
            "PodcastImport.swift": (1, "a file the person picked"),
            "PodcastRowStore.swift": (1, device),
            "LocalAddress.swift": (1, "the OPML file on the device"),
            "PodcastSubscriptions.swift": (3, device),
            "RadioView.swift": (1, catalogue),
            "RowChain.swift": (2, device),
            "RowKeeper.swift": (2, device),
            "ShelfFollower.swift": (2, device),
            "ShellacSection.swift": (1, catalogue),
            "StandMirror.swift": (3, device),
            "WidgetShared.swift": (2, "a file in the app group's folder on the device, no address"),
        ]

        /// Where a cancelled question is answered with an empty value.
        static let emptied: [String: (count: Int, reason: String)] = [
            "RadioView.swift": (1, "the run that asked checks for its cancellation behind the call and applies nothing"),
            "FetchHoldback.swift": (1, "the question whether the failure holds the next fetch back; a cancelled one does not"),
            "SubsonicClient.swift": (1, "the question whether the server refused; a cancelled request was refused by nobody"),
            "FreeCatalogProvider.swift": (1, "the songs of a release for a play that was called off; an empty list there means the title alone"),
        ]

        /// A cancellation says nothing about the source: an empty list or a
        /// plain yes or no in its place is shown and kept as the answer.
        @Test("a cancellation is not answered with an empty value")
        func aCancellationIsNoAnswer() throws {
            let translated = Pattern(#"isCancellation\b[^{}]*\{ return \(?(?:\[:?\]|""|false|true|0|\.empty)(?![A-Za-z0-9_.])"#)
            let row = try Tree.shared.file("Sources/Views/Music/ShellacSection.swift")
            Fence.stock(try Tree.shared.shipped(), Self.emptied.mapValues(\.count), offenders: [
                row.replacing("guard !error.isCancellation else { return nil }", with: "guard !error.isCancellation else { return [] }"),
                .planted("if error.isCancellation {\n    return false\n}"), .planted("guard !error.isCancellation, !Task.isCancelled else { return ([], nil) }"),
            ]) { translated.count(in: $0.squeezed) }
        }

        @Test("a log line describes an error freely only where the stock names it")
        func freeDescriptionsStayInTheStock() throws {
            // A way of sending the access is no reason: the address goes too.
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty && !$0.reason.contains("rides in the header") })
            let forms = ["String(describing: error), privacy: .public", "error", "error.localizedDescription, privacy: .public"]
            // The three requests whose address can carry a typed user part.
            let typed = try Tree.shared.files(["Sources/Networking/PodcastServerSave.swift", "Sources/Providers/LibriVoxImporter.swift",
                                               "Sources/Providers/JellyfinProvider.swift"])
            try Fence.stock(Tree.shared.sources(), Self.stock.mapValues(\.count),
                            offenders: forms.map { TreeFile.planted("Logger.music.error(\"x failed: \\(\($0))\")") }
                                + [TreeFile.planted("WidgetLog.logger.error(\"WIDGET x: \\(error)\")")]
                                + typed.map { $0.appending("\nLogger.music.error(\"x failed: \\(error)\")") },
                            sites: Self.freeDescriptions)
        }

        @Test("the safe form, a comment and a text that is no log line are no site")
        func whatIsNoSite() {
            for text in [#"Logger.music.error("x failed: \(FailureReason.of(error), privacy: .public)")"#,
                         #"    // Logger.music.error("x failed: \(error)")"#, #"let text = "\(error)""#] {
                #expect(Self.freeDescriptions(in: .planted(text)) == 0, "\(text)")
            }
        }
    }
}
