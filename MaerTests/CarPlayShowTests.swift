// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the car starts and shows: the list as it stands, an answer of the
/// rebuild that asked, the stations as they change, the tabs before the
/// first unlock, a sentence on an empty page, the limits of a list, the
/// gate of a station's picture and the log of a failure.
struct CarPlayShowTests {
    private func car() throws -> String {
        try FetchAnswerTests.squeezedSource("Sources/CarPlay/CarPlaySceneDelegate.swift")
    }

    // MARK: A list starts as it stands

    @Test("every list the car starts is read from the store at the tap", .needsTheSources)
    func aListStartsAsItStands() throws {
        let code = try car()
        #expect(code.components(separatedBy: "RoutinePlayback.start(").count - 1 == 1,
                "a list starts from a copy taken when the tabs were built")
        #expect(code.contains("guard let list = store.playlist(id: id) else"), "the one start does not read the store")
    }

    // MARK: The answer of a cancelled rebuild

    @Test("a cancelled rebuild keeps no answer for the newer one")
    func aCancelledRebuildKeepsNothing() {
        #expect(!CarPlayRebuild.keepsAnswer(cancelled: true), "a cancelled fetch stands for the newer rebuild")
        #expect(CarPlayRebuild.keepsAnswer(cancelled: false))
    }

    @Test("the recent albums keep their answer only for a rebuild that was not cancelled", .needsTheSources)
    func theRecentAlbumsAskTheRule() throws {
        #expect(try car().contains("if CarPlayRebuild.keepsAnswer(cancelled: Task.isCancelled) { recentAnswer = answer }"))
    }

    // MARK: The stations as they change

    @Test("a change of the device's stations is announced")
    func aChangeOfStationsIsAnnounced() async throws {
        let suite = "carplay-radio-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let station = RadioStation(id: "radio:manual:zz-\(UUID().uuidString)", name: "Probe", streamURL: "https://stream.example/live")
        var heard = 0
        let token = NotificationCenter.default.addObserver(forName: .radioStationsChanged, object: nil, queue: nil) { _ in
            heard += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        RadioStore.toggleFavorite(station, defaults: defaults)
        #expect(heard >= 1, "a new favourite reaches the car only at a rebuild for another reason")
        let before = heard
        RadioStore.recordRecent(station, defaults: defaults)
        #expect(heard > before, "a station heard is not announced")
    }

    @Test("the car rebuilds on a change of the stations", .needsTheSources)
    func theCarFollowsTheStations() throws {
        let code = try car()
        let observe = code.components(separatedBy: "private func observe() {").dropFirst().first?
            .components(separatedBy: "Publishers.MergeMany").first ?? ""
        #expect(observe.contains(".radioStationsChanged"), "the car does not hear a change of the stations")
    }

    // MARK: Before the first unlock

    @Test("before the first unlock the audiobooks are not read and not signed out")
    func beforeTheUnlockTheTabStays() {
        let read = CarPlayLayout.storesRead(read: true, accessUnknown: true)
        let setUp = CarPlayLayout.audiobooksSetUp(signedIn: false, accessUnknown: true)
        #expect(!read, "a store that could not be read counts as read and empty")
        #expect(setUp, "an access that could not be read counts as signed out")
        #expect(CarPlayLayout.showsTab(enabled: true, holds: false, read: read, setUp: setUp),
                "the audiobooks tab is gone before the first unlock")
        #expect(CarPlayLayout.storesRead(read: true, accessUnknown: false))
        #expect(!CarPlayLayout.audiobooksSetUp(signedIn: false, accessUnknown: false))
    }

    @Test("the car asks the rules for its tabs and rebuilds after the first unlock", .needsTheSources)
    func theCarFollowsTheUnlock() throws {
        let code = try car()
        #expect(code.contains("CarPlayLayout.storesRead(read: read, accessUnknown:"))
        #expect(code.contains("CarPlayLayout.audiobooksSetUp(signedIn: signedIn, accessUnknown:"))
        let observe = code.components(separatedBy: "private func observe() {").dropFirst().first?
            .components(separatedBy: "Publishers.MergeMany").first ?? ""
        #expect(observe.contains("protectedDataDidBecomeAvailableNotification"), "the car does not rebuild after the first unlock")
    }

    // MARK: An empty page says so

    @Test("every page and tab of the car says when it is empty")
    func everyEmptyPageSaysSo() {
        let silent = CarPlayLayout.Page.allCases.filter { (CarPlayLayout.emptyTitle($0) ?? "").isEmpty }
        #expect(silent.isEmpty, "these pages stay blank when empty: \(silent)")
    }

    @Test("every page the car shows names its empty sentence, and a filled tab keeps it", .needsTheSources)
    func everyPageNamesItsSentence() throws {
        let code = try car()
        let calls = Self.calls(of: ["pushList(", "pushRows("], in: code)
        #expect(!calls.isEmpty, "no page call found: the witness reads another form")
        let silent = calls.filter { !$0.contains("empty:") }
        #expect(silent.isEmpty, "a page is pushed without its empty sentence: \(silent)")
        #expect(!code.contains("template.emptyViewTitleVariants = []"), "a filled tab drops its empty sentence")
    }

    /// The argument lists of every call of `names` in `code`, each up to its
    /// matching parenthesis; a declaration (`func name(`) is no call.
    static func calls(of names: [String], in code: String) -> [String] {
        var found: [String] = []
        for name in names {
            var rest = code[...]
            while let range = rest.range(of: name) {
                let before = rest[..<range.lowerBound].suffix(5)
                var depth = 1
                var end = range.upperBound
                while end < rest.endIndex, depth > 0 {
                    if rest[end] == "(" { depth += 1 } else if rest[end] == ")" { depth -= 1 }
                    end = rest.index(after: end)
                }
                if before != "func " { found.append(String(rest[range.upperBound..<end])) }
                rest = rest[end...]
            }
        }
        return found
    }

    @Test("the reader of the page calls takes calls, leaves declarations and reads to the matching parenthesis")
    func theCallReaderReadsCalls() {
        let code = "private func pushRows(_ a: Int, empty page: Page) { } pushRows(a, b(c), empty: .x) pushList(t, f(g(h)))"
        #expect(Self.calls(of: ["pushList(", "pushRows("], in: code) == ["t, f(g(h)))", "a, b(c), empty: .x)"])
    }

    // MARK: The limits of a list

    @Test("the sections of a list share its limits")
    func theSectionsShareTheLimits() {
        #expect(CarPlayLayout.fit(counts: [12, 12], maxItems: 12, maxSections: 5) == [12, 0],
                "two full sections exceed what the list may hold")
        #expect(CarPlayLayout.fit(counts: [5, 12], maxItems: 12, maxSections: 5) == [5, 7])
        #expect(CarPlayLayout.fit(counts: [1, 1, 1], maxItems: 12, maxSections: 2) == [1, 1, 0])
        #expect(CarPlayLayout.fit(counts: [], maxItems: 12, maxSections: 5) == [])
    }

    @Test("the radio tab fits its sections through the rule", .needsTheSources)
    func theRadioTabFits() throws {
        let code = try car()
        let radio = code.components(separatedBy: "private func radioSections() async -> [CPListSection] {").dropFirst().first?
            .components(separatedBy: "private func stationSection").first ?? ""
        #expect(radio.contains("CarPlayLayout.fit(counts:"), "the radio tab cuts each section by itself")
        #expect(code.contains("CPListTemplate.maximumSectionCount"))
    }

    // MARK: The gate of a station's picture

    @Test("a station's picture comes only through the gate", .needsTheSources)
    func theStationPictureKeepsTheGate() throws {
        let code = try car()
        // The squeezed text has no line breaks: the body ends where the
        // next function begins.
        let image = code.components(separatedBy: "private func stationImage(_ station: RadioStation) async -> UIImage {").dropFirst().first?
            .components(separatedBy: "private static func isWide").first ?? ""
        #expect(!image.contains("artwork("), "a wide logo loads the icon past the gate")
    }

    // MARK: The log of a failure

    @Test("the car logs a title's id masked", .needsTheSources)
    func theCarLogsIdsMasked() throws {
        #expect(!(try car()).contains("\\(id, privacy: .public)"), "a title's id stands in the log in clear")
    }
}
#endif
