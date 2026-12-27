// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Local listening stats: listening time today/7 days/total, bars of the last
/// 14 days (own capsules, no chart framework), day streak and number of finished
/// books. Data comes from the ListeningStatsStore.
struct StatsView: View {
    @ObservedObject private var stats = ListeningStatsStore.shared
    var libraryViewModel: LibraryViewModel?
    /// Chart height follows the (now scaling) day labels.
    @ScaledMetric(relativeTo: .caption2) private var chartHeight: CGFloat = 120
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Which bars carry their day under them: every other one, and at an
    /// accessibility size every third, so a two-digit day has the width of
    /// its empty neighbours and stands in one line (at AX3 it split into a
    /// digit over a digit; at AX5 on a 375 pt screen it still stands in one
    /// line). The count starts at today, the right end, so today always
    /// carries its date and the others step back from it.
    nonisolated static func labelsDay(at index: Int, of count: Int, accessibilitySize: Bool) -> Bool {
        (count - 1 - index) % (accessibilitySize ? 3 : 2) == 0
    }

    /// What VoiceOver says for one bar: the day as its label, the listening
    /// time as its value. The bars carry the numbers only in their height.
    nonisolated static func barAccessibility(date: Date, seconds: Int) -> (label: String, value: String) {
        (date.formatted(.dateTime.weekday(.wide).day().month(.wide)), DurationText.length(seconds: Double(seconds)))
    }

    var body: some View {
        Form {
            // A write held over unread rows keeps this run's listening in
            // memory only; it is said where the numbers are read.
            if stats.rowsHeld {
                Section {
                    HintLine(systemImage: "exclamationmark.triangle") {
                        Text("The listening statistics cannot be read, so the listening time of this session is not saved.")
                    }
                    .accessibilityIdentifier("stats-held-warning")
                }
            }
            // Without the ledger the device's own listening cannot be told
            // from another account's; none of it is shown, and that is said.
            if stats.ledgerUnread {
                Section {
                    HintLine(systemImage: "exclamationmark.triangle") {
                        Text("The statistics of this account cannot be read on this device, so this device's listening time is not shown.")
                    }
                    .accessibilityIdentifier("stats-ledger-unread")
                }
            }
            Section("Listening Time") {
                LabeledContent("Today") { Text(formatted(stats.seconds(on: Date()))) }
                LabeledContent("Last 7 Days") { Text(formatted(stats.seconds(lastDays: 7))) }
                LabeledContent("Total") { Text(formatted(stats.totalSeconds())) }
            }

            Section("Last 14 Days") {
                barChart
                    .frame(height: chartHeight)
                    .padding(.vertical, 4)
            }

            mostListenedShows
            mostListenedStations

            Section {
                LabeledContent("Days in a Row") {
                    // Counted once per drawing: the walk over the days ran
                    // twice, for the number and for its colour.
                    let streak = stats.currentStreak()
                    Label("\(streak)", systemImage: "flame.fill")
                        .foregroundStyle(streak > 0 ? AppTheme.accent : .secondary)
                }
                if let libraryViewModel {
                    LabeledContent("Finished Books") {
                        Text("\(libraryViewModel.entries.filter { $0.progress?.countsAsFinished == true }.count)")
                    }
                }
            }
        }
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
    }

    /// Podcast shows by MEASURED listening time: the seconds per title Total
    /// counts by day, summed per show, so their sum never stands above
    /// Total. A show nobody can name is no row.
    @ViewBuilder
    private var mostListenedShows: some View {
        let top = Self.topShows(of: stats)
        if !top.isEmpty {
            Section {
                ForEach(top, id: \.id) { entry in
                    // A total the device cannot count shows no row.
                    if let seconds = WholeNumber.of(entry.seconds) {
                        rankedRow(entry.title, seconds: seconds)
                    }
                }
            } header: {
                Text("Most Listened Shows")
            } footer: {
                // Over iCloud only this device's titles count; Total counts
                // every device.
                Text(ListeningByClass.showsFooter(itemsTravel: stats.itemsTravel))
            }
        }
    }

    /// Radio stations by MEASURED listening time. A live stream has no position
    /// to derive from, which is exactly why it is the one class that gets its
    /// own seconds. So this section can say a plainer sentence than the one
    /// above.
    @ViewBuilder
    private var mostListenedStations: some View {
        let top = Self.topStations(of: stats)
        if !top.isEmpty {
            Section {
                ForEach(top, id: \.id) { entry in
                    rankedRow(Self.stationName(entry.id), seconds: entry.seconds)
                }
            } header: {
                Text("Most Listened Stations")
            } footer: {
                Text(ListeningByClass.stationsFooter(stationsTravel: stats.stationsTravel))
            }
        }
    }

    private static let topLimit = 5
    /// Below a minute a "most listened" entry reads "0 min" and says
    /// nothing; it stays out and takes no place in the five.
    static let shortest = 60

    /// The shows of the page, longest first, each with its name. `title`
    /// names a show from its id and its episodes, `row` says where a show of a
    /// server stands (`ServerShowRow`); a witness hands in its own.
    static func topShows(of stats: ListeningStatsStore,
                         title: (String, [String]) -> String? = { PodcastShowSources.statsTitle(forShowId: $0, episodeIds: $1) },
                         row: (String) -> String? = PodcastShowSources.statsRow())
        -> [(id: String, title: String, seconds: Double)] {
        ListeningByClass.topShows(seconds: stats.itemSeconds(matching: ItemNamespace.isPodcastEpisode),
                                  limit: Self.topLimit, atLeast: Double(Self.shortest), row: row) {
            $0 == ServerShowRow.unnamed ? String(localized: "Podcasts on your server, not named yet") : title($0, $1)
        }
    }

    /// The stations of the page, longest first.
    static func topStations(of stats: ListeningStatsStore) -> [(id: String, seconds: Int)] {
        stats.topItems(limit: Self.topLimit, atLeast: Self.shortest,
                       matching: ListeningClasses.isLive)
    }

    /// The name of a station's row; one nobody can name says so, never its id.
    static func stationName(_ id: String, in defaults: UserDefaults = AppStorageKeys.store) -> String {
        RadioStore.stationName(forId: id, defaults: defaults) ?? String(localized: "Unknown Station")
    }

    private func rankedRow(_ name: String, seconds: Int) -> some View {
        StatsRankedRow(name: name, duration: formatted(seconds))
    }

    /// Plain capsule bars; the day only under some bars (`labelsDay`), in
    /// one line, wider than its bar into the empty neighbours, so nothing
    /// collides and nothing wraps.
    private var barChart: some View {
        let days = stats.dailySeconds(lastDays: 14)
        let maxSeconds = max(days.map(\.seconds).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(day.seconds > 0 ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(.quaternary))
                        .frame(height: Self.barHeight(day.seconds, of: maxSeconds, chart: chartHeight))
                        .frame(maxHeight: Self.barHeight(maxSeconds, of: maxSeconds, chart: chartHeight), alignment: .bottom)
                    // The line's height, in the bar's width; the day lies
                    // over it in its own width, so the bars stay equal.
                    // Fixed 9pt ignored Dynamic Type entirely.
                    Text(verbatim: " ")
                        .font(.caption2)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            if Self.labelsDay(at: index, of: days.count, accessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                                Self.dayLabel(day.date)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(Self.barAccessibility(date: day.date, seconds: day.seconds).label))
                .accessibilityValue(Text(Self.barAccessibility(date: day.date, seconds: day.seconds).value))
            }
        }
    }

    /// A bar's height: the longest takes three quarters of the chart, the
    /// day labels the rest, at every text size.
    nonisolated static func barHeight(_ seconds: Int, of longest: Int, chart: CGFloat) -> CGFloat {
        max(4, CGFloat(seconds) / CGFloat(longest) * chart * 0.75)
    }

    /// The day under a bar: one line in its own width, however narrow the bar.
    static func dayLabel(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.day()))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }

    private func formatted(_ seconds: Int) -> String {
        DurationText.length(seconds: Double(seconds))
    }
}

/// A ranked row: the name on the left, the duration always on the right.
/// `LabeledContent` put the value under a long name and beside a short one,
/// so the list changed shape row by row. A name is never an id: a
/// key nobody can read is not an answer, so an unresolvable entry says it
/// is unknown.
///
/// At an accessibility size a name beside the time shrank to a letter or
/// two (measured at AX3: "De ut…", "S …"), because the time keeps its whole
/// width. There the name takes the full line and the time stands on the
/// right below it.
struct StatsRankedRow: View {
    let name: String
    let duration: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(verbatim: name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    time
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: name)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    time.fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var time: some View {
        Text(verbatim: duration)
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}
