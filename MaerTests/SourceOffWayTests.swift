// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
@testable import Maer

/// Where the app says that a source is off, one tap leads to its switch, and
/// the page asks again once the source is on.
@MainActor
@Suite(.serialized, .ownStores)
struct SourceOffWayTests {
    private static let sentence = FreeCatalog.SourceSwitchedOff().errorDescription ?? ""

    /// The surfaces that say it, by what the compiler gave them.
    nonisolated enum Place: CaseIterable, Sendable { case page, line, album, stationLink, player }

    private static func drawn(_ place: Place) -> Any.Type {
        switch place {
        case .page: SourceOffPage.Body.self
        case .line: type(of: TitleProblem.sourceOffLine)
        case .album: type(of: MusicAlbumView.sourceOffPage)
        case .stationLink: SharedStationLinkPage.Body.self
        case .player: PlayerScreen.Body.self
        }
    }

    /// Whether the way stands in this type, itself or in the shared page.
    private static func leads(_ type: Any.Type) -> Bool {
        let name = String(reflecting: type), way = "Maer.SourcesLink"
        return name.contains(way) || name.contains("Maer.SourceOffPage") && String(reflecting: SourceOffPage.Body.self).contains(way)
    }

    @Test("every surface that says that a source is off has the way to its switch", arguments: Place.allCases)
    func theWayStandsBesideTheSentence(_ place: Place) {
        #expect(Self.leads(Self.drawn(place)), "\(place) says where the switch is and does not lead there")
    }

    @Test("the full player leads to the switches for this one sentence and for no other failed open")
    func thePlayerLeadsOnlyForThisSentence() {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        func ways() -> Int {
            ViewParts.drawn(in: PlayerScreen(coordinator: coordinator).body) { String(describing: type(of: $0)) == "SourcesLink" ? true : nil }.count
        }
        coordinator.sayOpenFailure("Offline.", cause: .network, title: "A")
        #expect(ways() == 0, "a failure of the network leads to the switches")
        coordinator.sayOpenFailure(Self.sentence, cause: .server, title: "A")
        #expect(ways() == 1, "the sentence stands without its way")
    }

    /// What VoiceOver names as the end of a tap on the pill.
    private static func tap(on notice: PlaybackNotice, canDecide: Bool) -> String {
        notice.leadsToSources ? ResumeMessageBanner.tapHint(leadsToDecision: false, leadsToSources: true, canDecide: canDecide)
            : ResumeMessageBanner.tapHint(leadsToDecision: notice.leadsToDecision, canDecide: canDecide)
    }

    @Test("a tap on the notice of a source that is off leads to the switches, on every other notice where it led before", arguments: [true, false])
    func theNoticeLeadsToTheSwitches(canDecide: Bool) {
        #expect(Self.tap(on: .openFailed(Self.sentence, .server), canDecide: canDecide) == "External Sources & Privacy")
        #expect(Self.tap(on: .openFailed("Offline.", .network), canDecide: canDecide) == "Shows all notices")
        #expect(Self.tap(on: .cannotPlay(Self.sentence), canDecide: canDecide) == "Shows all notices", "a held error is no failed open")
        #expect(Self.tap(on: .conflict, canDecide: canDecide) == (canDecide ? "Opens the question" : "Shows all notices"))
    }

    // MARK: Back from the switch

    /// The settings lie over the page: it does not appear again when they
    /// close.
    @Test("a title that said that its source is off is asked for again once the source is on")
    func theTitleIsAskedForAgain() async {
        let store = AppStorageKeys.store
        store.set(false, forKey: ExternalSources.jamendo.storageKey)
        var asked = 0
        let failure = LoadFailedView(form: .line) { asked += 1 }
        let shown = ViewWindow(TitleProblem(itemId: "jam:1", sourceIsOff: true, failure: failure), size: CGSize(width: 390, height: 300))
        defer { shown.close() }
        for _ in 0..<50 { await Task.yield() }
        #expect(asked == 0, "the precondition: nothing is asked while the source is off")
        store.set(true, forKey: ExternalSources.jamendo.storageKey)
        await eventually("the title is asked for") { asked > 0 }
    }

    @Test("the page of a shared station asks again once the radio catalog is on")
    func theStationIsAskedForAgain() async {
        let store = AppStorageKeys.store
        store.set(false, forKey: ExternalSources.radioBrowser.storageKey)
        var asked = 0
        var page = SharedStationLinkPage(uuid: "u", gap: .sourceOff, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        page.lookUp = { _ in
            asked += 1
            return .notLoaded
        }
        let shown = ViewWindow(page, size: CGSize(width: 390, height: 600))
        defer { shown.close() }
        for _ in 0..<50 { await Task.yield() }
        #expect(asked == 0, "the precondition: nothing is asked while the source is off")
        store.set(true, forKey: ExternalSources.radioBrowser.storageKey)
        await eventually("the station is asked for") { asked > 0 }
    }

    // MARK: A row of the settings without a source

    /// The rows that carry the way beside their switch. A switch is not
    /// entered: a way in its label would not be found.
    private static func rowsThatLead() -> [String] {
        func body(of view: some View) -> Any { view.body }
        let rows = ViewParts.drawn(in: RowsSettingsView().body) { value -> (any View)? in
            String(describing: type(of: value)) == "RowToggleRow" ? value as? any View : nil
        }
        return rows.compactMap { row in
            let ways = ViewParts.drawn(in: body(of: row)) { part -> Bool? in
                let name = String(describing: type(of: part))
                return name == "SourcesLink" ? true : name.hasPrefix("AppSwitch<") ? false : nil
            }
            let key = Mirror(reflecting: row).children.compactMap { ($0.value as? AppRow)?.key }.first
            return ways.contains(true) ? key : nil
        }
    }

    @Test("a row whose sources are all off leads to their switches beside its own switch, any other row does not")
    func aRowWithoutASourceLeadsThere() {
        func turn(_ isOn: Bool) { for source in ExternalSources.all { AppStorageKeys.store.set(isOn, forKey: source.storageKey) } }
        turn(false)
        let without = AppRows.all.filter { row in
            row.toggleable && AppRows.isVisible(row)
                && AppRows.unsourcedTitles(row, podcastIndexConfigured: AppStorageKeys.podcastIndexConfigured) { _ in false } != nil
        }.map(\.key)
        #expect(without.count > 1, "the precondition: rows stand without a source")
        #expect(Set(Self.rowsThatLead()) == Set(without))
        turn(true)
        #expect(Self.rowsThatLead().isEmpty, "a row that has its sources leads to their switches")
    }

    // MARK: The way itself

    @Test("the way goes through the one navigation point, which says in the log whether the library hears it")
    func theWayGoesThroughTheRouter() {
        var steps: [String] = []
        let router = PlayerSourceRouter(log: { steps.append($0) })
        SourcesLink.open(through: router)
        #expect(steps == ["PLAYERSOURCE route sources handler=false"], "a tap without a receiver leaves no trace")
        router.sourcesHandler = { steps.append("opened") }
        SourcesLink.open(through: router)
        #expect(steps.suffix(2) == ["PLAYERSOURCE route sources handler=true", "opened"])
    }

    /// 288 points: the smallest iPhone without the margins of a page; 240: a
    /// row of the settings there, indented under the title of its group.
    @Test("at the largest text the way takes further lines instead of cutting its words", arguments: [288.0, 240])
    func theWayWrapsAtTheLargestText(width: Double) {
        func size(_ width: CGFloat?) -> CGSize {
            DrawnSurface.size(SourcesLink().environment(\.dynamicTypeSize, .accessibility5), width: width)
        }
        let whole = size(nil), narrow = size(width)
        #expect(whole.width > 288, "the precondition: the words do not fit on one line, \(whole)")
        #expect(narrow.height > whole.height * 1.5, "the words are cut: \(narrow) beside \(whole)")
    }
}
#endif
