// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What may be written in one place only: every other place goes through
    /// the door that stands there.
    @Suite struct RadioDoorFenceTests {
        struct Door: Sendable {
            /// The form as code, whitespace closed to one space.
            let form: String
            /// The files it may stand in, each of which holds it.
            let home: Set<String>
            let instead: String
            /// The form stands exactly once in its home, not only there.
            var once = false
        }

        static let doors: [Door] = [
            Door(form: "CSSearchableIndex", home: ["Sources/AppShortcuts.swift"], instead: "SpotlightIndex"),
            Door(form: "indexAppEntities(", home: ["Sources/AppShortcuts.swift"], instead: "SpotlightIndex"),
            Door(form: "deleteAppEntities(", home: ["Sources/AppShortcuts.swift"], instead: "SpotlightIndex"),
            Door(form: "SQLiteConnection(path:", home: ["Sources/Storage/MaerDatabase.swift", "Sources/Storage/CatalogRowStore.swift"],
                 instead: "the one writing connection, whose changes key the kept reading of the queries"),
            Door(form: "\"Popular: ", home: ["Sources/Models/RadioModels.swift"], instead: "RadioPopularTitle"),
            Door(form: "decode(RadioStation.self", home: ["Sources/Models/StationStatement.swift"], instead: "StationStatement.read", once: true),
            Door(form: "pick -= weight", home: ["Sources/Models/RadioModels.swift"], instead: "the one weighted draw of the rows", once: true),
            Door(form: "map(fingerprint)", home: ["Sources/AppShortcuts.swift"], instead: "SpotlightIndex.prints, beside the main thread", once: true),
            Door(form: "CPListTemplate.maximumItemCount", home: ["Sources/CarPlay/CarPlaySceneDelegate.swift"], instead: "Reads.items", once: true),
            Door(form: "CPListTemplate.maximumSectionCount", home: ["Sources/CarPlay/CarPlaySceneDelegate.swift"], instead: "Reads.sectionCount", once: true),
            Door(form: "CPListItem.maximumImageSize", home: ["Sources/CarPlay/CarPlaySceneDelegate.swift"], instead: "Reads.pictureSize", once: true),
            Door(form: "pushTemplate(", home: ["Sources/CarPlay/CarStack.swift"], instead: "the one door of the car's stack"),
            Door(form: "setRootTemplate(", home: ["Sources/CarPlay/CarStack.swift"], instead: "the one door of the car's stack"),
            Door(form: "presentTemplate(", home: ["Sources/CarPlay/CarStack.swift"], instead: "the one door of the car's stack"),
            Door(form: "pop(to:", home: ["Sources/CarPlay/CarStack.swift"], instead: "the one door of the car's stack"),
            Door(form: "dismissTemplate(", home: ["Sources/CarPlay/CarStack.swift"], instead: "the one door of the car's stack"),
            Door(form: "\"/l/\"", home: ["Sources/Models/SharedLink.swift"], instead: "SharedLink, which alone writes and reads a link"),
            Door(form: "\"/l\"", home: ["Sources/Models/SharedLink.swift"], instead: "SharedLink, which alone writes and reads a link"),
            Door(form: "ShareLink(", home: ["Sources/Views/SharedLinkButton.swift", "Sources/Views/PodcastSourceView.swift",
                                            "Sources/Views/MetricRecordsView.swift"],
                 instead: "SharedLinkButton, and the two shares of a file and a text"),
            Door(form: "SharedLinkButton(", home: ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift", "Sources/Views/Podcasts/PodcastShowView.swift",
                                                   "Sources/Views/Radio/RadioStationDetailView.swift", "Sources/Views/BookDetailScreen.swift",
                                                   "Sources/Views/CatalogSourcePage.swift"],
                 instead: "the five pages that share"),
            Door(form: "restoreLastSession(", home: ["Sources/ViewModels/PlayerCoordinator.swift"], instead: "restoreAtColdStart"),
        ]

        /// Forms that stand nowhere in the app: the way beside a door.
        static let nowhere: [Door] = [
            Door(form: "ResumeRequest.pending = true", home: [], instead: "ResumeRequest.askContinue, which lets a title named earlier go"),
            Door(form: "maer.fm/l", home: [], instead: "SharedLink, which builds the address from its host and path"),
            Door(form: "/l#", home: [], instead: "SharedLink, which builds the address from its host and path"),
            Door(form: "/l/#", home: [], instead: "SharedLink, which builds the address from its host and path"),
            Door(form: "SpotlightIndex.forget(", home: [], instead: "SpotlightIndex.forgetInLine, which nobody waits for"),
            Door(form: "SpotlightIndex.reconcileShows(", home: [], instead: "SpotlightIndex.showsChanged"),
            Door(form: "popTemplate(", home: [], instead: "CarStack.change(.back)"),
            Door(form: "popToRootTemplate(", home: [], instead: "CarStack.change(.back)"),
        ]

        @Test("each form stands behind its one door", arguments: Self.doors + Self.nowhere)
        func behindItsDoor(_ door: Door) throws {
            let files = try Tree.shared.shipped()
            let doubled = door.once ? files.filter { door.home.contains($0.path) }.map { $0.appending("\n\(door.form)next\n") } : []
            Fence.wholeSet(files, offenders: [TreeFile(path: "Sources/Planted.swift", text: "let a = 1\n\(door.form)next\n")] + doubled) { files in
                let holding = files.filter { $0.squeezed.contains(door.form) }
                let paths = Set(holding.map(\.path))
                let twice = holding.filter { door.once && $0.squeezed.components(separatedBy: door.form).count > 2 }
                return paths.subtracting(door.home).sorted().map { "\($0) holds \(door.form) beside \(door.instead)" }
                    + door.home.subtracting(paths).sorted().map { "\($0) no longer holds \(door.form)" }
                    + twice.map { "\($0.path) holds \(door.form) a second time beside \(door.instead)" }
            }
        }

        /// A form one file must not carry, where others may.
        struct Absence: Sendable {
            let form: String
            let file: String
            let because: String
        }

        static let absences: [Absence] = [
            Absence(form: "AppSwitch(", file: "Sources/Views/RadioSourceView.swift",
                    because: "the station catalog has its one switch on the card of the sources"),
            Absence(form: "String(localized:", file: "Sources/Models/OERRCuration.swift",
                    because: "the names of countries come from the system"),
        ]

        @Test("a file carries no form that belongs elsewhere", arguments: Self.absences)
        func carriesNone(_ absence: Absence) throws {
            let file = try Tree.shared.file(absence.file)
            Fence.eachFile([file], offenders: [file.appending("\n\(absence.form)\n")]) { file in
                file.squeezed.contains(absence.form) ? ["holds \(absence.form): \(absence.because)"] : []
            }
        }

        /// The probe asks the live catalog; without an answer it measures
        /// nothing and must say so.
        @Test("the probe of a family's logos stops without stations instead of passing")
        func theFamilyProbeNeedsStations() throws {
            let probe = try Tree.shared.file("MaerTests/RadioLogoAuditProbe.swift")
            let asks = "try #require(!stations.isEmpty,"
            Fence.eachFile([probe], offenders: [probe.replacing(asks, with: "print(!stations.isEmpty,")]) { file in
                file.squeezed.contains(asks) ? [] : ["an unreadable catalog leaves the probe green"]
            }
        }

        @Test("the car logs no id in clear")
        func theCarLogsIdsMasked() throws {
            let files = try Tree.shared.files(in: ["Sources/CarPlay"])
            let planted = TreeFile(path: "Sources/CarPlay/Planted.swift", text: "Logger.player.notice(\"x=\\(item.id, privacy: .public)\")\n")
            Fence.eachFile(files, offenders: [planted]) { file in
                file.squeezed.matches(of: #/\\\((?:[A-Za-z]+\??\.)*id, privacy: \.public\)/#).map { "an id stands in the log in clear: \($0.output)" }
            }
        }

        @Test("the widget runs no query of Siri and no rows of the library in its own process")
        func theWidgetHoldsNoQueries() throws {
            let project = try Tree.shared.file("Maer.xcodeproj/project.pbxproj")
            let head = "Exceptions for \"Sources\" folder in \"MaerWidgetsExtension\" target"
            Fence.eachFile([project], offenders: [
                project.replacing(head + " */ = {", with: head + " */ = {\n\t\t\t\tAppShortcuts.swift,\n"),
                TreeFile(path: project.path, text: ""),
            ]) { file in
                // The head stands in the list of exceptions and at the
                // folder that names them; the block is the one that opens.
                guard let block = file.text.components(separatedBy: head + " */ = {").dropFirst().first?
                    .components(separatedBy: "};").first else { return ["the widget's list of sources was not found"] }
                return ["AppShortcuts.swift", "Storage/"].filter { block.contains($0) }.map { "the widget compiles \($0)" }
            }
        }
    }
}
