// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// A download a person started, held while the question about cellular
/// data stands.
struct PendingDownload: Identifiable {
    let id = UUID()
    let start: @MainActor () async -> Void
}

/// Hands a held download to the host that asks about it. A page reads it
/// from the environment; a context menu takes it from the page it is on,
/// so the question stands after the menu closed.
struct HoldDownload: Sendable {
    let hold: @MainActor @Sendable (PendingDownload) -> Void
}

private struct HoldDownloadKey: EnvironmentKey {
    static let defaultValue = HoldDownload { _ in
        Logger.library.error("DOWNLOAD not started: no host asks about cellular data here")
    }
}

extension EnvironmentValues {
    var holdDownload: HoldDownload {
        get { self[HoldDownloadKey.self] }
        set { self[HoldDownloadKey.self] = newValue }
    }
}

/// The one place a download started by hand asks before it may use
/// cellular data: the setting „Warn When Not on Wi-Fi“ holds on every way
/// that starts one (decided 13.12.2026).
enum CellularDownload {
    /// Whether to ask first.
    nonisolated static func asksFirst(warnOn: Bool, onWiFi: Bool) -> Bool {
        warnOn && !onWiFi
    }

    /// Starts at once, or hands the start to `hold` to be asked about.
    @MainActor
    static func start(hold: HoldDownload, _ start: @escaping @MainActor () async -> Void) async {
        let warnOn = AppStorageKeys.warnCellularDownloadValue
        // With the warning off nothing waits on the network.
        if warnOn, asksFirst(warnOn: warnOn, onWiFi: await NetworkStatus.isOnWiFi()) {
            hold.hold(PendingDownload(start: start))
        } else {
            await start()
        }
    }
}

extension View {
    /// The host of the question, at the root of the window: every page and
    /// menu below hands its held download here.
    func cellularDownloadHost() -> some View {
        modifier(CellularDownloadHost())
    }
}

private struct CellularDownloadHost: ViewModifier {
    @State private var pending: PendingDownload?

    func body(content: Content) -> some View {
        content
            .environment(\.holdDownload, HoldDownload { pending = $0 })
            .alert("No Wi-Fi Detected",
                   isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                   presenting: pending) { held in
                Button("Download Anyway") {
                    Task { await held.start() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("You're not on Wi-Fi. This download may use cellular data.")
            }
    }
}
