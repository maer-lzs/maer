// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

extension View {
    /// At accessibility sizes a menu picker cuts its value to a few letters
    /// (measured at AX3: „Wie für…lle (Alle)“), so there the choices stand
    /// as rows, each whole.
    func choicesAsRowsWhenLarge() -> some View {
        modifier(ChoicesAsRowsWhenLarge())
    }
}

private struct ChoicesAsRowsWhenLarge: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.pickerStyle(.inline)
        } else {
            content.pickerStyle(.menu)
        }
    }
}

/// What the general settings of podcasts show and ask. The settings page keeps
/// it, because the page asks the question: a picker that lays its choices out
/// as rows would carry it once per choice.
struct PodcastGeneralChoices {
    private(set) var generals: [PodcastGeneralField: String] = [:]
    private(set) var shows: [PodcastShow] = []
    /// Audiobookshelf did not answer, so the shows there are not among
    /// `shows`, and none of the questions names them.
    private(set) var serverIsSilent = false
    var question: PodcastGeneralSettings.Question?

    /// In order with All for all shows: the section says it can load whole archives.
    var warnsOfArchive: Bool { PodcastGeneralSettings.warnsOfArchive(generals) }

    /// The stored general value, so a cancelled question leaves the picker
    /// where it was. A new value asks first when there is something to say.
    subscript(field: PodcastGeneralField) -> String {
        get { generals[field] ?? field.general }
        set {
            if let asked = PodcastGeneralSettings.question(field: field, new: newValue, shows: shows) {
                question = asked
            } else {
                PodcastGeneralSettings.apply(field: field, new: newValue, answer: .keepOwn, shows: shows)
                reload()
            }
        }
    }

    mutating func answer(_ asked: PodcastGeneralSettings.Question, _ answer: PodcastGeneralRule.Answer) {
        PodcastGeneralSettings.apply(field: asked.field, new: asked.new, answer: answer, shows: shows)
        question = nil
        reload()
    }

    mutating func reload() {
        shows = PodcastGeneralSettings.shows()
        serverIsSilent = PodcastShowSources.absDidNotAnswer()
        generals = Dictionary(uniqueKeysWithValues: PodcastGeneralField.allCases.map { ($0, $0.general) })
    }
}

extension View {
    /// The question before a general podcast setting changes, for the page as
    /// a whole: there it stands once at every text size and never scrolls away.
    func asksForAllShows(_ choices: Binding<PodcastGeneralChoices>) -> some View {
        alert("Change for all shows?",
              isPresented: Binding(get: { choices.wrappedValue.question != nil },
                                   set: { if !$0 { choices.wrappedValue.question = nil } }),
              presenting: choices.wrappedValue.question) { asked in
            if asked.own.isEmpty {
                Button("Change", role: .destructive) { choices.wrappedValue.answer(asked, .keepOwn) }
            } else {
                Button("Overwrite All", role: .destructive) { choices.wrappedValue.answer(asked, .overwriteAll) }
                Button("Only Shows Without Their Own") { choices.wrappedValue.answer(asked, .keepOwn) }
            }
            Button("Cancel", role: .cancel) { choices.wrappedValue.question = nil }
        } message: { asked in
            Text(verbatim: asked.message)
        }
    }
}

/// "For all shows" on the Podcasts pill: the three values
/// every show follows unless it has its own, and below them the shows that
/// do, each opening its own sheet. A change that would meet a show's own
/// value, or cost followers episodes, asks first (`asksForAllShows`).
struct PodcastGeneralSection: View {
    @Binding var choices: PodcastGeneralChoices
    @State private var opened: PodcastShow?

    private var ownShows: [(show: PodcastShow, differences: [String])] {
        choices.shows.compactMap { show in
            let differences = PodcastGeneralSettings.differences(of: show)
            // The show whose sheet is open keeps its row, which carries it.
            return differences.isEmpty && opened?.id != show.id ? nil : (show, differences)
        }
    }

    var body: some View {
        Group {
            Section {
                ForEach(PodcastGeneralField.allCases) { field in
                    Picker(field.name, selection: binding(field)) {
                        ForEach(field.choices, id: \.self) { raw in
                            Text(field.label(raw)).tag(raw)
                        }
                    }
                    .choicesAsRowsWhenLarge()
                }
            } header: {
                Text("For All Shows").onAppear { choices.reload() }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if choices.warnsOfArchive {
                        Text(PodcastGeneralSettings.archiveWarning)
                    }
                    Text("A new show follows these. A show with its own setting keeps it unless you overwrite all.")
                    if choices.serverIsSilent {
                        LoadFailedView(form: .row, sentence: "Audiobookshelf did not answer. Podcasts there that have their own settings keep them.") {
                            Task {
                                await PodcastShowSources.askAbsAgain()
                                choices.reload()
                            }
                        }
                    }
                }
            }
            let own = ownShows
            if !own.isEmpty {
                Section {
                    ForEach(own, id: \.show.id) { entry in
                        Button { opened = entry.show } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.show.title).foregroundStyle(.primary)
                                Text(verbatim: entry.differences.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .sheet(item: $opened.only(entry.show), onDismiss: { choices.reload() }) { show in
                            PodcastShowSettingsEntry(show: show).followsAppearanceChoice()
                        }
                    }
                } header: {
                    Text("Shows With Their Own Settings (\(own.count))")
                }
            }
        }
    }

    private func binding(_ field: PodcastGeneralField) -> Binding<String> {
        Binding(get: { choices[field] }, set: { choices[field] = $0 })
    }
}
