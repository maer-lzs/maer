// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import UIKit
@testable import Maer

/// The day labels of the 14-day chart: at AX3 a two-digit day split into a
/// digit over a digit. The rule thins them at an accessibility size, and the
/// label stands in one line in its own width over its empty neighbours.
struct StatsChartLabelTests {
    @Test("the day labels of the 14 days: every second, at AX3 every third")
    func theDayLabelsThinAtAccessibilitySizes() {
        let normal = (0..<14).filter { StatsView.labelsDay(at: $0, of: 14, accessibilitySize: false) }
        let large = (0..<14).filter { StatsView.labelsDay(at: $0, of: 14, accessibilitySize: true) }
        #expect(normal == [1, 3, 5, 7, 9, 11, 13])
        #expect(large == [1, 4, 7, 10, 13])
        #expect(normal.contains(13) && large.contains(13), "the anchor is today, the right end; today always carries its date")
    }

    @Test("every bar tells VoiceOver its day and its listening time")
    func eachBarSpeaksItsDayAndTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 5)))
        let parts = StatsView.barAccessibility(date: date, seconds: 3_660)
        #expect(parts.label == date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        #expect(parts.label.contains("5"), "the label names the day: \(parts.label)")
        #expect(parts.value == DurationText.length(seconds: 3_660), "the value is the listening time")
        #expect(StatsView.barAccessibility(date: date, seconds: 0).value == DurationText.length(seconds: 0))
    }

    @Test("the bars grow with the chart: the longest takes three quarters of it at every text size")
    func theBarsScaleWithTheChart() {
        #expect(StatsView.barHeight(60, of: 60, chart: 120) == 90)
        #expect(StatsView.barHeight(60, of: 60, chart: 240) == 180, "the frame grows and the bars do not")
        #expect(StatsView.barHeight(30, of: 60, chart: 240) == 90)
        #expect(StatsView.barHeight(0, of: 60, chart: 240) == 4, "a day without listening keeps its dot")
    }

    /// A bar at AX3 is narrower than two digits: offered its width, the
    /// label keeps its own and one line.
    @Test("the day label sits in one line in its own width above the bar", arguments: [DynamicTypeSize.large, .accessibility3])
    @MainActor
    func theDayLabelStandsInOneLine(size: DynamicTypeSize) throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28)))
        let label = UIHostingController(rootView: StatsView.dayLabel(date).environment(\.dynamicTypeSize, size))
        let free = label.sizeThatFits(in: CGSize(width: 400, height: 400))
        let offered = label.sizeThatFits(in: CGSize(width: 8, height: 400))
        try #require(free.width > 8, "the precondition: the label is wider than the bar")
        #expect(abs(offered.width - free.width) < 1 && abs(offered.height - free.height) < 1, "\(offered) against \(free)")
    }
}
#endif
