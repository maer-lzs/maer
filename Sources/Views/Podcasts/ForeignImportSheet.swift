// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// The ONE file picker of every file-based source, the preview sheet and
/// the read-failure alert, as one modifier on the page that hosts the
/// import buttons. A view carries a single file picker presentation:
/// with three `.fileImporter` modifiers on one view only the last one
/// ever opened, so the buttons set the source and this decides the
/// accepted types from it.
struct ForeignImportEntries: ViewModifier {
    /// The source whose picker is open; nil while none is.
    @Binding var pickerSource: ForeignSource?
    @Binding var pending: PendingForeignImport?
    @Binding var message: String?
    let onPick: (Result<[URL], Error>, ForeignSource) -> Void
    /// The source the open picker was built for. The completion may run
    /// after the presentation flag has already dropped the source, so it
    /// reads this copy, never the binding.
    @State private var openedFor: ForeignSource = .opml

    static func allowedTypes(for source: ForeignSource) -> [UTType] {
        switch source {
        case .opml: [UTType(filenameExtension: "opml") ?? .xml, .xml]
        case .applePodcasts: [UTType(filenameExtension: "sqlite") ?? .database, .database, .data]
        case .antennaPod: [UTType(filenameExtension: "db") ?? .database, .database, .data]
        case .pocketCasts: []
        }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: pickerSource) { _, source in
                if let source { openedFor = source }
            }
            .fileImporter(
                isPresented: Binding(get: { pickerSource != nil },
                                     set: { if !$0 { pickerSource = nil } }),
                allowedContentTypes: Self.allowedTypes(for: pickerSource ?? openedFor),
                allowsMultipleSelection: false
            ) { onPick($0, openedFor) }
            .sheet(item: $pending) { pending in
                ForeignImportSheet(pending: pending)
                    .followsAppearanceChoice()
            }
            .task {
                // The harness hands a read library in directly; the file
                // picker cannot be driven from a journey. The seed exists
                // in Debug only, so this compiles out of Release with it.
                #if DEBUG
                if pending == nil, let seeded = UITestSeed.foreignImportLibrary {
                    pending = PendingForeignImport(source: .opml, library: seeded)
                }
                #endif
            }
            .alert("Import", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("OK", role: .cancel) { message = nil }
            } message: {
                if let message { Text(message) }
            }
    }
}

/// A foreign library that has been read but not yet applied. The sheet's
/// item: it exists exactly while the preview is open.
/// Reads a picked file into the common library; the sheet applies it.
/// A broken file never imports a silent partial list: it answers with the
/// one message per source instead.
enum ForeignImportReading {
    static func read(_ result: Result<[URL], Error>, source: ForeignSource) async
        -> (pending: PendingForeignImport?, message: String?) {
        let urls: [URL]
        switch result {
        case .success(let picked): urls = picked
        case .failure(let error):
            Logger.rss.error("IMPORT picker failed source=\(source.rawValue, privacy: .public): \(FailureReason.of(error), privacy: .public)")
            // A picker the person closed is no failure.
            if error.isCancellation || (error as? CocoaError)?.code == .userCancelled { return (nil, nil) }
            return (nil, ErrorSentence.with(String(localized: "This file could not be read. Save it on this device and choose it again."), code: ErrorSentence.code(of: error)))
        }
        guard let url = urls.first else { return (nil, nil) }
        // File is outside the sandbox → request access explicitly.
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let library = await PodcastImport.readLibrary(source: source, at: url) {
            return (PendingForeignImport(source: source, library: library), nil)
        }
        let message = switch source {
        case .opml: String(localized: "Could not read this file as OPML.")
        case .applePodcasts: String(localized: "Could not read this file as an Apple Podcasts database.")
        case .antennaPod: String(localized: "Could not read this file as an AntennaPod database.")
        case .pocketCasts: String(localized: "This file could not be read. Save it on this device and choose it again.")
        }
        return (nil, message)
    }
}

struct PendingForeignImport: Identifiable {
    let id = UUID()
    let source: ForeignSource
    /// nil for a source that is read behind a sign-in inside the sheet.
    let library: ForeignLibrary?
}

/// The one surface for every foreign import: what the file carries,
/// measured, then the result of applying it. Nothing is written before
/// the reader taps Apply, and nothing that fails to match is dropped
/// without a name.
struct ForeignImportSheet: View {
    let pending: PendingForeignImport
    @Environment(\.dismiss) private var dismiss
    @State private var isApplying = false
    /// Where the running import stands, as the import reports it.
    @State private var progress: PodcastSubscriptions.ImportProgress?
    @State private var result: PodcastSubscriptions.ImportResult?
    /// The library on show: the file's, or the one the sign-in read.
    @State private var library: ForeignLibrary?
    @State private var email = ""
    @State private var password = ""
    @State private var isReading = false
    @State private var readProgress: (done: Int, total: Int)?
    @State private var readError: String?

    init(pending: PendingForeignImport) {
        self.pending = pending
        _library = State(initialValue: pending.library)
    }

    private var preview: ForeignImportPreview? {
        guard let library else { return nil }
        let subs = PodcastSubscriptions.shared
        let subscribed = Set(subs.shows.map { PodcastIdentity.feedKey($0.feedURL) })
        return ForeignImportPreview.make(library, subscribedFeedKeys: subscribed,
                                         serverFeedKeys: Set(subs.serverOnlyShows().keys),
                                         feedKeyOf: PodcastIdentity.feedKey)
    }

    var body: some View {
        NavigationStack {
            List {
                if let result {
                    resultSection(result)
                } else if library != nil {
                    previewSection
                } else {
                    signInSection
                }
            }
            .accessibilityIdentifier(result == nil ? "foreign-import-preview" : "foreign-import-result")
            .navigationTitle(sourceName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Cancel" : "Done") { dismiss() }
                        .disabled(isApplying || isReading)
                }
                if result == nil, let library {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") { apply() }
                            .disabled(isApplying || (library.feedURLs.isEmpty && library.states.isEmpty))
                            .accessibilityIdentifier("foreign-import-apply")
                    }
                }
            }
            .interactiveDismissDisabled(isApplying || isReading)
        }
        .softTopScrollEdge()
    }

    private var sourceName: LocalizedStringKey {
        switch pending.source {
        case .opml: "OPML"
        case .applePodcasts: "Apple Podcasts"
        case .antennaPod: "AntennaPod"
        case .pocketCasts: "Pocket Casts"
        }
    }

    /// The one sign-in surface: the credentials go to Pocket Casts once
    /// and are kept nowhere; the token dies with the read. The person
    /// sees that this is unofficial and what leaves the device before
    /// anything does.
    @ViewBuilder
    private var signInSection: some View {
        Section {
            CredentialField.username("Email", text: $email, id: "pocketcasts-email")
                .keyboardType(.emailAddress)
            CredentialField.secret("Password", text: $password, id: "pocketcasts-password")
            Button {
                read()
            } label: {
                if isReading, let readProgress {
                    WorkingLine("Reading \(readProgress.done) of \(readProgress.total)…")
                } else if isReading {
                    WorkingLine("Signing in…")
                } else {
                    Label("Sign in and read", systemImage: "arrow.down.circle")
                }
            }
            .disabled(isReading || SourcePageWrite.typed(email).isEmpty || password.isEmpty)
            .accessibilityIdentifier("pocketcasts-read")
            if let readError {
                Text(readError).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Your Pocket Casts account")
        } footer: {
            Text("Unofficial: this reads your own account once through Pocket Casts' private interface, which can change at any time.")
                + Text(verbatim: " ")
                + Text(LocalizedStringKey(ImportGuide.pocketCastsPrivacyLine))
                + Text(verbatim: " ")
                + Text("Signed in with Apple or Google? Set a password on pocketcasts.com under “Forgot password” with the account's email address, then sign in here. With Apple's “Hide My Email”, change the email address in Pocket Casts first.")
        }
    }

    /// What the sign-in sends: the address without what a paste left around
    /// it, the password as typed.
    nonisolated static func typedAccount(email: String, password: String) -> (email: String, password: String) {
        (SourcePageWrite.typed(email), password)
    }

    private func read() {
        isReading = true
        readError = nil
        readProgress = nil
        let account = Self.typedAccount(email: email, password: password)
        Task {
            defer { isReading = false }
            do {
                library = try await PocketCastsClient.readLibrary(email: account.email, password: account.password) { done, total in
                    Task { @MainActor in readProgress = (done, total) }
                }
                self.password = ""
            } catch {
                readError = ErrorSentence.of(error)
            }
        }
    }

    /// "~12 KB of 1 MB": bytes the states will take of the shared pot.
    private func potEstimate(_ p: ForeignImportPreview) -> String {
        let kb = max(1, (p.estimatedPotBytes + 999) / 1000)
        return "~\(kb) KB / 1 MB"
    }

    @ViewBuilder
    private var previewSection: some View {
        let p = preview ?? ForeignImportPreview()
        Section {
            LabeledContent("Shows", value: "\(p.shows)")
            // A file that names shows but follows none: why nothing comes.
            NoneFollowedLine(feeds: library?.feedURLs.count ?? 0, inSource: library?.showsInSource)
            if p.alreadySubscribed > 0 {
                LabeledContent("Already subscribed", value: "\(p.alreadySubscribed)")
            }
            if p.onServer > 0 {
                LabeledContent("Subscribed on Audiobookshelf", value: "\(p.onServer)")
            }
            if p.unimportablePaid > 0 {
                LabeledContent("Paid, no public feed", value: "\(p.unimportablePaid)")
            }
        } header: {
            Text("Subscriptions")
        }
        Section {
            let unread = library?.showsWithoutStates ?? 0
            if unread > 0 {
                Text("The progress of \(unread) podcasts could not be read.")
                    .accessibilityIdentifier("foreign-import-progress-unread")
            }
            if p.states == 0 {
                // With some unread, nobody knows that there are none.
                if unread == 0 {
                    Text("This file carries no listening states.")
                        .foregroundStyle(.secondary)
                }
            } else {
                LabeledContent("Episodes with a state", value: "\(p.states)")
                LabeledContent("Finished", value: "\(p.finished)")
                LabeledContent("In progress", value: "\(p.inProgress)")
                // What the import will take of the shared iCloud pot, so
                // a large import is not a silent refusal later.
                LabeledContent("iCloud space", value: potEstimate(p))
                if pending.source.carriesMoments {
                    LabeledContent("Heard at a known time", value: "\(p.withMoment) / \(p.states)")
                } else {
                    Text("This source does not record when an episode was heard; these states only fill gaps.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Listening states")
        } footer: {
            Text(sourceNote)
        }
        if isApplying {
            Section {
                // Which show of how many, then the matching of the rest: a
                // long run shows that it moves, and where it stands.
                Group {
                    if let progress, progress.matching {
                        WorkingLine("Matching listening states…")
                    } else if let progress, progress.total > 0 {
                        WorkingLine("Show \(progress.done) of \(progress.total)")
                    } else {
                        WorkingLine("Importing…")
                    }
                }
                .accessibilityIdentifier("foreign-import-progress")
            }
        }
    }

    /// What the format can carry, so the reader knows what not to expect.
    private var sourceNote: LocalizedStringKey {
        switch pending.source {
        case .opml:
            "A plain OPML carries subscriptions only. Overcast's extended OPML also carries positions, played marks and when they were recorded. A state without a timestamp only fills gaps; a newer one wins; a finished episode stays finished."
        case .applePodcasts:
            "Apple's database carries subscriptions, positions, played marks and when they were recorded. A newer state wins; a finished episode stays finished."
        case .antennaPod:
            "AntennaPod's database carries subscriptions, positions, played marks and when an episode last played. An episode marked played by hand carries no timestamp and only fills gaps. A newer state wins; a finished episode stays finished."
        case .pocketCasts:
            "Pocket Casts carries subscriptions, positions and played marks, but not when they were recorded. Archived episodes count as finished and come back out as archived. Every state only fills gaps; what this device already knows stays. A finished episode stays finished."
        }
    }

    /// The ladder's reasons for one show, as one line: "n: reason, m: reason".
    private func unmatchedReasons(_ group: PodcastSubscriptions.UnmatchedGroup) -> String {
        ForeignStateMatcher.UnmatchedReason.allCases.compactMap { reason -> String? in
            guard let n = group.reasons[reason], n > 0 else { return nil }
            let text: String
            switch reason {
            case .showUnknown:
                text = String(localized: "Show not subscribed or without a feed address")
            case .notInFeed:
                let oldest = group.oldestInFeed
                    .map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .omitted) } ?? "?"
                text = String(localized: "Episode not in the feed (feed has \(group.feedEpisodes) episodes, oldest from \(oldest))")
            case .noHandle:
                text = String(localized: "No title or address from the source")
            case .titleAmbiguous:
                text = String(localized: "Title ambiguous, address differs from the feed")
            }
            return "\(n): \(text)"
        }.joined(separator: ", ")
    }

    @ViewBuilder
    private func resultSection(_ r: PodcastSubscriptions.ImportResult) -> some View {
        // Audiobookshelf could not be read: the import set out, said first.
        if r.serverUnread {
            Section {
                Text("Audiobookshelf could not be read, so shows that may be subscribed there were not added here. Try again when the server is reachable.")
                    .accessibilityIdentifier("foreign-import-server-unread")
            }
        }
        // Another account signed in while it ran: said first as well.
        if r.accountChanged {
            Section {
                Text(verbatim: PodcastSubscriptions.accountChangedSentence)
                    .accessibilityIdentifier("foreign-import-account-changed")
            }
        }
        // The system ended the time while the app was in the background:
        // said first, with where, and that starting again continues.
        if let stoppedAt = r.stoppedAt {
            Section {
                Text("The import stopped at show \(stoppedAt) of \(stoppedAt + r.notAsked) while Mär was in the background. What it took over is kept. Start the import again to continue.")
                    .accessibilityIdentifier("foreign-import-stopped")
            }
        }
        Section {
            LabeledContent("Subscriptions imported", value: "\(r.subscribed)")
            NoneFollowedLine(feeds: library?.feedURLs.count ?? 0, inSource: r.showsInSource)
            if r.alreadySubscribed > 0 {
                LabeledContent("Already subscribed", value: "\(r.alreadySubscribed)")
            }
            if r.onServer > 0 {
                LabeledContent("Subscribed on Audiobookshelf", value: "\(r.onServer)")
            }
            if r.failed > 0 {
                LabeledContent("Feeds not loadable", value: "\(r.failed)")
            }
            // Subscribed, but the feed brought nothing yet. Here and not as
            // an alert per feed: this is where the other numbers of the same
            // run stand, and the person is looking at them.
            if r.emptyFeeds > 0 {
                LabeledContent("Subscribed, no episodes yet", value: "\(r.emptyFeeds)")
            }
            if r.paidSkipped > 0 {
                LabeledContent("Paid, no public feed", value: "\(r.paidSkipped)")
            }
            if r.freeTwinsSkipped > 0 {
                LabeledContent("Skipped, because you have a paid podcast with this name", value: "\(r.freeTwinsSkipped)")
                ForEach(Array(r.freeTwinTitles.prefix(40).enumerated()), id: \.offset) { _, title in
                    Text(verbatim: title).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Subscriptions")
        }
        if !r.subscribedTitles.isEmpty {
            Section {
                ForEach(Array(r.subscribedTitles.prefix(40).enumerated()), id: \.offset) { _, title in
                    Text(verbatim: title).font(.footnote)
                }
                if r.subscribedTitles.count > 40 {
                    Text("and \(r.subscribedTitles.count - 40) more").foregroundStyle(.secondary)
                }
            } header: {
                Text("Newly subscribed")
            }
        }
        // Feeds that did not answer in this run, by name and reason. They
        // wait in "Not followed yet" on the Podcasts tab, where Retry asks
        // each one again.
        if !r.unreached.isEmpty {
            Section {
                ForEach(r.unreached.prefix(40)) { feed in
                    LabeledContent {
                        Text(FeedAdoptionPending.phrase(feed.reason, status: feed.status))
                    } label: {
                        Text(verbatim: feed.title)
                    }
                    .font(.footnote)
                }
                if r.unreached.count > 40 {
                    Text("and \(r.unreached.count - 40) more").foregroundStyle(.secondary)
                }
            } header: {
                Text("Not reached")
            } footer: {
                Text("These wait under Not followed yet on the Podcasts tab, where you can try each again.")
            }
        }
        if library?.states.isEmpty == false {
            Section {
                LabeledContent("Episodes with progress", value: "\(r.progressApplied)")
                    .accessibilityIdentifier("foreign-import-applied")
                    .accessibilityValue("\(r.progressApplied)")
                LabeledContent("Finished", value: "\(r.finishedApplied)")
                LabeledContent("In progress", value: "\(r.progressApplied - r.finishedApplied)")
                // Two lines, not one: on a fresh device "knew better" must
                // read zero, or a tester reads an error where none is.
                if r.keptKnown > 0 {
                    LabeledContent("Already known on this device", value: "\(r.keptKnown)")
                        .accessibilityIdentifier("foreign-import-kept-known")
                }
                if r.nothingToAdopt > 0 {
                    LabeledContent("Nothing to take over (under a second played)", value: "\(r.nothingToAdopt)")
                        .accessibilityIdentifier("foreign-import-nothing")
                }
                if r.sentToServer > 0 {
                    LabeledContent("Sent to Audiobookshelf", value: "\(r.sentToServer)")
                        .accessibilityIdentifier("foreign-import-sent-to-server")
                }
            } header: {
                Text("Listening states")
            }
            if !r.notSent.isEmpty {
                // States of shows on Audiobookshelf the server did not
                // take, by show; a second run sends them again.
                Section {
                    ForEach(r.notSent) { group in
                        Text("\(group.show): \(group.count) states")
                            .font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("foreign-import-not-sent-group")
                    }
                } header: {
                    Text("Not sent to Audiobookshelf")
                } footer: {
                    Text("Audiobookshelf did not take these states. Start the import again to send them.")
                }
            }
            if !r.lookupGroups.isEmpty {
                // What asking Pocket Casts for the episode itself gained,
                // per show, so the person sees it without a log.
                Section {
                    // The identifier sits on the LINE, not on the ForEach:
                    // on the container it named nothing the witness can grab.
                    ForEach(r.lookupGroups) { group in
                        Text("\(group.show): \(group.count) states")
                            .font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("foreign-import-lookup-group")
                    }
                } header: {
                    Text("Placed by asking Pocket Casts for the episode: \(r.lookupGroups.reduce(0) { $0 + $1.count })")
                } footer: {
                    Text("These states carried no title or address in the show's listing. Pocket Casts named the episode when asked for it alone (\(r.lookupAnswered) of \(r.lookupAsked) answered).")
                }
            }
            if !r.unmatched.isEmpty {
                // Grouped by the show the source named, each with the
                // ladder's reasons: without the show nobody can place a
                // title, and the reasons say where the ladder stopped.
                Section {
                    ForEach(r.unmatchedGroups) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(group.show): \(group.count) states")
                                .font(.subheadline.weight(.medium))
                            Text(verbatim: unmatchedReasons(group))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(group.titles.prefix(10).enumerated()), id: \.offset) { _, title in
                                Text(verbatim: title).font(.footnote)
                            }
                            if group.count > 10 {
                                Text("and \(group.count - 10) more").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("foreign-import-unmatched-group")
                    }
                } header: {
                    Text("No matching episode: \(r.unmatched.count)")
                } footer: {
                    Text("These states name no episode of the subscribed shows. Nothing was written for them.")
                }
            }
        }
    }

    private func apply() {
        // Nothing is locked while there is no library to apply: the lock is
        // set only where the run that releases it begins.
        guard let library else { return }
        isApplying = true
        Task {
            let outcome = await PodcastSubscriptions.shared.importForeignLibrary(library) { progress = $0 }
            progress = nil
            result = outcome
            // The guide's tick is measured here: something was taken over.
            if outcome.subscribed + outcome.progressApplied > 0 {
                ImportGuidesDone.mark(pending.source)
            }
            isApplying = false
        }
    }
}

/// Why nothing comes from a file that names shows but follows none, the one
/// sentence of the preview and the result. Empty when the rule says nothing
/// (`ForeignImportPreview.namesNoFollowedShow`).
private struct NoneFollowedLine: View {
    let feeds: Int
    let inSource: Int?

    var body: some View {
        if let named = ForeignImportPreview.namesNoFollowedShow(feeds: feeds, inSource: inSource) {
            Text("The file names \(named) shows, but none of them is followed there. Nothing was subscribed; listening progress is applied once you follow a show.")
                .accessibilityIdentifier("foreign-import-none-followed")
        }
    }
}
