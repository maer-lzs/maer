// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import OSLog
import SwiftUI

/// The one body of a music page around its content: every state that is not
/// content has one sentence and a way out (`MusicPageState` decides which).
/// The tab's server section and every library page draw it, so no surface
/// keeps its own chain of empty, error and "no server" states.
struct MusicPageBody<Content: View>: View {
    let state: MusicPageState
    let emptyTitle: LocalizedStringKey
    var emptyDetail: LocalizedStringKey?
    var loadingHeight: CGFloat = 200
    let retry: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch state {
        case .missing:
            MusicServerMissingHere(retry: retry)
        case .content:
            content()
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: loadingHeight)
        case .failed(let sentence):
            LoadFailedView(form: .page(title: Text("Music unavailable"), systemImage: "music.note"),
                           sentence: Text(sentence), retry: retry)
            .frame(maxWidth: .infinity)
        case .empty:
            EmptyStateView(emptyTitle, systemImage: "music.note", description: emptyDetail.map { Text($0) }) {
                RetryPill(action: retry)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// The one way a library page asks the device's music server: the server is
/// asked first (no server is never "none"), a failure is logged and becomes
/// the page's sentence, and a cancellation decides nothing. Neither does a
/// run the page has moved past (`isCurrent`, from its `PageRuns`): an
/// answer landing after a reload, a new sort or filter is dropped, value
/// and failure alike.
enum MusicPageLoad {
    enum Outcome<Value> {
        case missing
        case loaded(Value)
        case failed(String)
        case cancelled

        var isCancelled: Bool { if case .cancelled = self { true } else { false } }
        var isMissing: Bool { if case .missing = self { true } else { false } }
        var failure: String? { if case .failed(let sentence) = self { sentence } else { nil } }
        var value: Value? { if case .loaded(let value) = self { value } else { nil } }
    }

    static func run<Value>(_ page: String, reachable: Bool, isCurrent: () -> Bool,
                           fetch: () async throws -> Value) async -> Outcome<Value> {
        guard reachable else {
            Logger.music.notice("MUSIC page=\(page, privacy: .public) no server to ask on this device")
            return .missing
        }
        do {
            let value = try await fetch()
            if superseded(page, isCurrent()) { return .cancelled }
            return .loaded(value)
        } catch {
            if error.isCancellation || superseded(page, isCurrent()) { return .cancelled }
            Logger.music.error("MUSIC page=\(page, privacy: .public) load failed reason=\(FailureReason.of(error), privacy: .public)")
            return .failed(ErrorSentence.of(error))
        }
    }

    /// Whether a landing run is past its page, with the log line. Also asked
    /// by a page whose loader is not this one.
    static func superseded(_ page: String, _ isCurrent: Bool) -> Bool {
        guard !isCurrent else { return false }
        Logger.music.notice("MUSIC page=\(page, privacy: .public) superseded, answer dropped")
        return true
    }

    /// The work within a deadline. Past it the work is cancelled and the
    /// answer is a server that takes too long (`URLError.timedOut`), so the
    /// page shows that sentence with its retry instead of a bar that waits
    /// as long as the session's own limits, a minute and more with the retry
    /// of the first load. The first to end answers; the other is cancelled
    /// and not waited for, so work that does not hear its cancellation holds
    /// no page past the deadline, and none that was left.
    static func withDeadline<Value: Sendable>(_ limit: Duration,
                                              _ work: @escaping @MainActor @Sendable () async throws -> Value) async throws -> Value {
        let (ends, line) = AsyncStream.makeStream(of: Result<Value, any Error>.self, bufferingPolicy: .bufferingOldest(1))
        let asked = Task {
            do { line.yield(.success(try await work())) } catch { line.yield(.failure(error)) }
        }
        let deadline = Task {
            await WaitLimit.pause(limit)
            line.yield(.failure(URLError(.timedOut)))
        }
        defer {
            asked.cancel()
            deadline.cancel()
        }
        for await first in ends { return try first.get() }
        // The stream ends without an answer only when the page was left.
        throw CancellationError()
    }

    /// One line per step of a load, with its time and how it ended.
    static func logStep(_ step: String, since start: ContinuousClock.Instant, failure: Error? = nil, count: Int? = nil) {
        let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
        if let failure {
            let outcome = failure.isCancellation ? "cancelled" : "failed reason=\(FailureReason.of(failure))"
            Logger.music.notice("MUSIC load step=\(step, privacy: .public) ms=\(ms) outcome=\(outcome, privacy: .public)")
        } else {
            Logger.music.notice("MUSIC load step=\(step, privacy: .public) ms=\(ms) outcome=ok count=\(count ?? 0)")
        }
    }
}

extension View {
    /// Runs when the sources change (an address or account added or removed
    /// here). The one place a music surface listens for it.
    func onMusicSourcesChange(_ action: @escaping () -> Void) -> some View {
        onReceive(AppSession.shared.$sourcesVersion.dropFirst()) { _ in action() }
    }

    /// The same for a page that keeps its own state: the reachability is
    /// asked on every change (`MusicPageState.onSourcesChange`), a server
    /// that went away shows the way out, one that came loads the page, and so
    /// does a page that never asked (`asked`, from its runs).
    /// After a switch of the music account the page loads anew (`reload`
    /// replaces its lists).
    func reasksOnSourcesChange(serverMissing: Binding<Bool>, asked: @escaping () -> Bool,
                               reachable: @escaping () -> Bool,
                               reload: @escaping () async -> Void) -> some View {
        modifier(ReasksOnSourcesChange(serverMissing: serverMissing, asked: asked, reachable: reachable, reload: reload))
    }
}

/// The page's answer to a change of the sources, holding the switch of the
/// music account it loaded under.
private struct ReasksOnSourcesChange: ViewModifier {
    let serverMissing: Binding<Bool>
    let asked: () -> Bool
    let reachable: () -> Bool
    let reload: () async -> Void
    @State private var loadedUnder = MusicAccountSwitch.generation

    func body(content: Content) -> some View {
        content.onMusicSourcesChange {
            switch MusicPageState.onSourcesChange(reachableNow: reachable(), wasMissing: serverMissing.wrappedValue,
                                                  asked: asked(),
                                                  accountChanged: loadedUnder != MusicAccountSwitch.generation) {
            case .showMissing: serverMissing.wrappedValue = true
            case .reload: Task { await reload() }
            case .startOver:
                loadedUnder = MusicAccountSwitch.generation
                Task { await reload() }
            case .keep: break
            }
        }
    }
}
