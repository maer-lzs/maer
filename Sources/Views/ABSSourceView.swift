// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Audiobookshelf as ONE source page like every other service.
/// The shared source pattern: access (connect/log out), per-source sync
/// button, source-specific extras (library picker). Reached from the
/// tab-independent source map (Areas → Audiobooks).
struct ABSSourceView: View {
    @ObservedObject private var authViewModel = AppSession.shared.authViewModel
    @ObservedObject var coordinator: PlayerCoordinator
    /// The books a choice of library loads. Every host has one, so none
    /// leaves the choice stored and the old library standing.
    let libraryViewModel: LibraryViewModel
    let onLogout: () -> Void

    @State private var showABSSetup = false
    @State private var showLogoutConfirm = false
    @State private var pendingSyncCount = 0
    @State private var isSyncing = false
    @State private var unplaced: UnplacedStands?
    @State private var availableLibraries: [ABSLibrary] = []
    @State private var librariesFailed = false
    @AppStorage(AppStorageKeys.selectedLibraryId) private var selectedLibraryId = ""

    var body: some View {
        Form {
            Section {
                if authViewModel.isLoggedIn {
                    LabeledContent {
                        // Before the first unlock the address does not read,
                        // and the client stands on a placeholder: the page
                        // says that instead of showing it as signed in.
                        if authViewModel.accessUnknown {
                            Text("The server access can be read once this device is unlocked.")
                                .foregroundStyle(.secondary)
                        } else {
                            Text(authViewModel.serverAddress)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } label: {
                        Label("Address", systemImage: "server.rack")
                    }
                    if !authViewModel.accessUnknown { ServerMovedLine(servers: [authViewModel.serverAddress]) }
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        Label("Log Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    // Serverless mode. Audiobookshelf attaches HERE.
                    Button {
                        showABSSetup = true
                    } label: {
                        Label("Connect to Audiobookshelf", systemImage: "server.rack")
                    }
                }
            } header: {
                Text("Server")
            } footer: {
                if authViewModel.isLoggedIn, !authViewModel.accessUnknown {
                    CleartextHint(address: authViewModel.serverAddress)
                }
            }

            if authViewModel.isLoggedIn {
                // The ONE per-source sync pattern (like music/gpodder): a
                // visible button + what is still pending.
                Section {
                    LabeledContent {
                        Text("\(pendingSyncCount)")
                    } label: {
                        Label("Pending Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        Task { await syncNow() }
                    } label: {
                        if isSyncing {
                            ProgressView()
                        } else {
                            Label("Sync Now", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(pendingSyncCount == 0 || isSyncing)
                } header: {
                    Text("Sync")
                } footer: {
                    Text("Progress updates that could not reach the server yet are sent automatically as soon as possible.")
                }

                if let unplaced {
                    UnplacedStandsSection(stands: unplaced, isBusy: isSyncing) {
                        Task {
                            await authViewModel.sendUnplaced(unplaced)
                            await syncNow()
                        }
                    } remove: {
                        Task {
                            await authViewModel.removeUnplaced(unplaced)
                            self.unplaced = authViewModel.unplacedStands
                        }
                    }
                }

                if availableLibraries.count > 1 {
                    Section("Library") {
                        // Shows what the load takes; writes only a pick.
                        Picker(selection: Binding(
                            get: { LibraryChoice.shown(selected: selectedLibraryId, answer: availableLibraries.map(\.id)) },
                            set: { selectedLibraryId = $0 })) {
                            ForEach(availableLibraries) { library in
                                Text(library.name).tag(library.id)
                            }
                        } label: {
                            Label("Library", systemImage: "books.vertical")
                        }
                        .onChange(of: selectedLibraryId) { _, _ in
                            Task { await libraryViewModel.loadLibrary() }
                        }
                    }
                } else if librariesFailed {
                    // The list could not be read: not "one library".
                    Section("Library") {
                        LoadFailedView(form: .row) { Task { await loadLibraries() } }
                    }
                }
            }
        }
        .navigationTitle("Audiobookshelf")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        // Another session: the libraries of the last one are no choice here.
        .onChange(of: sessionKey) {
            availableLibraries = []
            librariesFailed = false
        }
        .task(id: sessionKey) {
            pendingSyncCount = SyncQueue.shared.sendableCount(where: ItemNamespace.isAudiobookshelf) + authViewModel.waitingBesideStands
            unplaced = authViewModel.unplacedStands
            await loadLibraries()
        }
        .sheet(isPresented: $showABSSetup) {
            // The login form alone. Presenting the whole first screen here
            // would offer "start without a server" to someone who is already
            // in the app and looking for the opposite.
            NavigationStack { ABSLoginPage(viewModel: authViewModel) }
                .softTopScrollEdge()
                .followsAppearanceChoice()
        }
        .onChange(of: authViewModel.isLoggedIn) { _, loggedIn in
            if loggedIn { showABSSetup = false }
        }
        .confirmationDialog("Log out from the server?", isPresented: $showLogoutConfirm) {
            Button("Log Out", role: .destructive) { onLogout() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var sessionKey: String? {
        ABSPageSession.key(isLoggedIn: authViewModel.isLoggedIn, address: authViewModel.serverAddress)
    }

    private func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        // The whole pass, which asks first who is signed in where that is
        // open, and the played marks.
        await AppHousekeeping.flushQueues(provider: coordinator.provider)
        // The marks wait until the shows are read, and the read sends them
        // at its end.
        let podcasts = AppSession.shared.absPodcastProvider
        if podcasts.showsRead { await podcasts.flushPendingPlayedWrites() } else { await podcasts.refresh() }
        pendingSyncCount = SyncQueue.shared.sendableCount(where: ItemNamespace.isAudiobookshelf) + authViewModel.waitingBesideStands
        unplaced = authViewModel.unplacedStands
        isSyncing = false
    }

    /// The server's book libraries for the picker. ONLY book libraries:
    /// podcast libraries belong to the podcast source. A failure says so in
    /// the library section with a retry and keeps the choice made.
    private func loadLibraries() async {
        guard authViewModel.isLoggedIn else { return }
        let provider = coordinator.provider
        switch await FetchAnswer.of("abs libraries", logger: .library, { try await provider.fetchLibraries() }) {
        case .value(let libraries):
            availableLibraries = libraries.filter { !$0.isPodcast }
            librariesFailed = false
            // An empty answer keeps the choice; a list without it takes its first.
            let kept = LibraryChoice.kept(selected: selectedLibraryId, answer: availableLibraries.map(\.id))
            if kept != selectedLibraryId { selectedLibraryId = kept }
        case .failed:
            librariesFailed = availableLibraries.isEmpty
        case .cancelled:
            break
        }
    }
}
