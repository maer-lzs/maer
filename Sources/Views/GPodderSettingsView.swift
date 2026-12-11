// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Access to a gpodder-compatible sync server (oPodSync, Nextcloud GPodder,
/// gpodder.net). On par with iCloud and ABS. Enter server/user/password, test
/// the connection, enable it; subscriptions (and history) then reconcile
/// automatically when opening the podcast tab.
struct GPodderSettingsView: View {
    @State private var serverURL = AppStorageKeys.gpodderServerURLValue
    @State private var username = AppStorageKeys.gpodderUsernameValue
    @State private var password = Self.storedPassword()
    @State private var enabled = AppStorageKeys.gpodderEnabledValue
    /// The switch as the page last read or wrote it: leaving writes it only
    /// when it changed on the page.
    @State private var enabledAtOpen = AppStorageKeys.gpodderEnabledValue
    /// Exclusivity note (gpodder turned ABS-podcasts off, or vice versa).
    @State private var podcastServerNote: String?

    @State private var isTesting = false
    @State private var isSyncing = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    // Last sync outcome, persisted across restarts (sticky guard warning).
    @State private var storedReport = GPodderSync.shared.storedReport
    /// Whether gpodder runs or rests after a change of account.
    @State private var rest = GPodderSync.rest(on: MaerDatabase.restingShelf, quietly: true)
    @State private var confirmsContinue = false
    @State private var confirmsDisconnect = false
    /// The question before a sign-in at a public http address, and the
    /// action it holds until „Sign In Anyway“.
    @State private var askingCleartext = false
    @State private var cleartextSignIn: (() -> Void)?

    private func signInAsking(_ action: @escaping () -> Void) {
        guard CleartextAddress.asksBeforeSignIn(serverURL) else { return action() }
        cleartextSignIn = action
        askingCleartext = true
    }

    /// Where the page offers to disconnect, read from what is stored, not
    /// from the typed fields; read again with every state the page changes.
    private var disconnectPlace: GPodderDisconnectPlace? {
        GPodderSync.disconnectPlace(
            signedIn: GPodderSync.isSignedIn(address: AppStorageKeys.gpodderServerURLValue, name: AppStorageKeys.gpodderUsernameValue),
            rest: rest)
    }

    var body: some View {
        Form {
            if disconnectPlace == .inRest, let sentence = rest.sentence {
                Section {
                    HintLine(systemImage: "pause.circle") { Text(sentence) }
                    continueButton()
                    disconnectButton()
                }
            }
            Section {
                CredentialField.serverURL("Server URL", text: $serverURL,
                                          id: "gpodder-url",
                                          service: .gpodder,
                                          asksBeforeCleartext: true)
                // Another address stays a draft until the person signs in.
                if SourcePageWrite.isDraft(field: serverURL, stored: AppStorageKeys.gpodderServerURLValue) {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("gpodder-draft-note")
                }
                CredentialField.username("Username", text: $username,
                                         id: "gpodder-username")
                CredentialField.secret("Password", text: $password,
                                       id: "gpodder-password")
            } header: {
                Text("gpodder Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Works with oPodSync, Nextcloud GPodder and gpodder.net. Example: https://sync.example.com")
                    CleartextHint(address: serverURL)
                }
            }

            CustomHeadersSection(address: serverURL, idPrefix: "gpodder")

            Section {
                AppSwitch("Sync podcasts via gpodder", isOn: $enabled)
                    // gpodder ↔ ABS-podcasts are mutually exclusive (one podcast
                    // server at a time; RSS untouched). Enabling gpodder turns ABS
                    // off, with a note so it's not surprising.
                    .onChange(of: enabled) {
                        enabledAtOpen = enabled
                        if AppStorageKeys.setGpodderEnabled(enabled) {
                            podcastServerNote = String(localized: "Audiobookshelf podcasts were turned off: only one podcast server at a time.")
                        }
                    }
                if let deviceId = AppStorageKeys.gpodderDeviceIdValue {
                    LabeledContent("Device", value: deviceId)
                }
            } footer: {
                Text("Subscriptions (and listening history) sync with this server, alongside iCloud and Audiobookshelf. Feeds with a user name and password never travel this way; they follow your iCloud keychain. Whether premium feeds sync is decided under Podcasts, where this account acts.")
            }

            Section {
                Button {
                    signInAsking { testConnection() }
                } label: {
                    Label(LocalizedStringKey(SourcePageWrite.buttonTitle(draft: hasDraft)), systemImage: "bolt.horizontal")
                }
                .disabled(isTesting || serverURL.isEmpty)

                Button {
                    signInAsking { syncNow() }
                } label: {
                    Label("Sync Now", systemImage: "arrow.clockwise")
                }
                .disabled(isSyncing || !enabled || serverURL.isEmpty)

                if isTesting || isSyncing {
                    HStack { ProgressView(); Text("Working…").foregroundStyle(.secondary) }
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                }
            }

            // Persisted last-sync outcome. Survives an app restart, and
            // the mass-delete guard warning stays until the next clean sync.
            if let stored = storedReport {
                Section {
                    LabeledContent("Last Sync",
                                   value: stored.date.formatted(date: .abbreviated, time: .shortened))
                    if let warning = stored.warning {
                        HintLine(systemImage: "exclamationmark.triangle.fill") { Text(warning) }
                        // The guard blocks but doesn't resolve. Offer a manual
                        // merge screen so the divergence can be converged.
                        NavigationLink {
                            GPodderConflictResolutionView()
                        } label: {
                            Label("Resolve conflict…", systemImage: "arrow.triangle.merge")
                        }
                        .onDisappear { storedReport = GPodderSync.shared.storedReport }
                    }
                    if let error = stored.report.error {
                        Label(error, systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                    Text(countsSummary(stored.report))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Last Sync")
                } footer: {
                    if stored.warning != nil {
                        Text("The subscription guard blocked an implausible mass removal. This warning stays until the next clean sync.")
                    }
                }
            }

            // Signed in without a rest: the way out at the end of the page,
            // the same question and action as in the rest.
            if disconnectPlace == .atBottom {
                Section {
                    disconnectButton()
                        .accessibilityIdentifier("gpodder-disconnect")
                }
            }
        }
        .navigationTitle("gpodder Sync")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Podcast source changed", isPresented: Binding(
            get: { podcastServerNote != nil }, set: { if !$0 { podcastServerNote = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(podcastServerNote ?? "") }
        // Don't let the mini-player overlay overlap.
        .bottomBarClearance()
        // Leaving stores the fields of the stored account; another address
        // or user stays a draft.
        .onDisappear { saveKeepingDraft() }
        // The mask always prefills the LAST stored state.
        // Also refills fields the early @State init may have read empty.
        .onAppear {
            // A draft left on the page comes back into its fields.
            if let draft = SourceDraft.load(service: Self.draftService) {
                serverURL = draft.address
                username = draft.user
            }
            if serverURL.isEmpty { serverURL = AppStorageKeys.gpodderServerURLValue }
            if username.isEmpty { username = AppStorageKeys.gpodderUsernameValue }
            if password.isEmpty { password = Self.storedPassword() }
            sayNotStored()
        }
        .cleartextSignInQuestion(isPresented: $askingCleartext, address: serverURL) {
            cleartextSignIn?()
            cleartextSignIn = nil
        }
    }

    /// Signs in with a draft (stores it, and the switch of server goes with
    /// it); without one it only asks the server with what is stored.
    private func testConnection() {
        if hasDraft {
            save(committed: true)
            SourceDraft.clear(service: Self.draftService)
        }
        if sayNotStored() { return }
        isTesting = true
        Task {
            // A press gets the answer of now, even during the
            // rest after a refused connection.
            var err = await LookupOccasion.deliberate { await GPodderSync.shared.testConnection() }
            // Only a WORKING address is remembered: the stored
            // one the test asked, not what the field holds now.
            if err == nil { KnownServers.remember(AppStorageKeys.gpodderServerURLValue, service: .gpodder) }
            if let failure = err { err = await AccessGuard.sentence(after: failure, address: serverURL) }
            setStatus(err ?? String(localized: "Connected."), isError: err != nil)
            isTesting = false
        }
    }

    private func syncNow() {
        saveKeepingDraft()
        if sayNotStored() { return }
        // While gpodder rests, the button says so instead of a
        // round that ran nothing and would read "in sync".
        rest = GPodderSync.rest(on: MaerDatabase.restingShelf, quietly: true)
        if let sentence = rest.sentence {
            setStatus(sentence, isError: false)
            return
        }
        isSyncing = true
        Task {
            await runRound()
            isSyncing = false
        }
    }

    /// The stored password into the field the person edits: a secure field
    /// edits a string. The one place the view takes the secret out.
    private static func storedPassword() -> String {
        AppStorageKeys.gpodderStoredPassword?.reveal() ?? ""
    }

    /// Continuing with this account, its question hung on the button as
    /// the question of disconnecting is: on the form, iOS showed it at the
    /// top of the page.
    private func continueButton() -> some View {
        Button("Continue with this account…") { confirmsContinue = true }
            .disabled(isSyncing)
            .confirmationDialog("Continue with this account…", isPresented: $confirmsContinue, titleVisibility: .visible) {
                Button("Continue with this account") {
                    saveKeepingDraft()
                    isSyncing = true
                    Task {
                        if let error = await GPodderSync.shared.continueWithThisAccount() {
                            setStatus(error, isError: true)
                        } else {
                            await runRound()
                        }
                        rest = GPodderSync.rest(on: MaerDatabase.restingShelf, quietly: true)
                        isSyncing = false
                    }
                }
            } message: {
                Text("Feeds that are only on the gpodder server stay there and are not added to this account.")
            }
    }

    /// The way out with its question hung on it: on the form, iOS showed
    /// the question at the top of the page with its arrow on the sign-in
    /// fields. Only one of the two places stands at a time.
    private func disconnectButton() -> some View {
        Button("Disconnect gpodder", role: .destructive) { confirmsDisconnect = true }
            .disabled(isSyncing)
            .confirmationDialog("Disconnect gpodder", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
                Button("Disconnect gpodder", role: .destructive) {
                    GPodderSync.shared.disconnect()
                    // Disconnected is off: the switch writes it (and gives
                    // Audiobookshelf podcasts their place back), and leaving
                    // the page does not turn it on again.
                    enabled = false
                    serverURL = ""
                    username = ""
                    password = ""
                    SourceDraft.clear(service: Self.draftService)
                    rest = GPodderSync.rest(on: MaerDatabase.restingShelf, quietly: true)
                }
            }
    }

    static let draftService = "gpodder"

    /// Another address or user than the stored one stands in the fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        storedAddress: AppStorageKeys.gpodderServerURLValue,
                                        storedUser: AppStorageKeys.gpodderUsernameValue)
    }

    /// What leaving, a sync and going on with the account store: the fields
    /// only for the stored account. Another address or user is kept as a
    /// draft under its own key and stores nothing, so no switch of server
    /// happens on the way out; the switch of the page is written all the same.
    private func saveKeepingDraft() {
        if hasDraft {
            SourceDraft.save(SourceDraft.Draft(address: serverURL, user: username), service: Self.draftService)
            save(committed: false)
        } else {
            SourceDraft.clear(service: Self.draftService)
            save(committed: true)
        }
    }

    /// `committed`: the fields are stored (signing in, or the stored
    /// account); otherwise only the switch.
    private func save(committed: Bool) {
        if committed { saveFields() }
        // Only a switch moved on this page is written (it enforces
        // gpodder↔ABS exclusivity); one that came from the other device
        // meanwhile stays.
        if let write = SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled) {
            AppStorageKeys.setGpodderEnabled(write)
            enabledAtOpen = write
        }
    }

    private func saveFields() {
        // As on the music source page: a transiently EMPTY
        // field must never erase the stored value. The unconditional save on
        // disappear could nuke URL, user AND the keychain password. Clearing
        // the source is done via the toggle, not by emptying fields.
        let trimmedURL = serverURL.trimmingCharacters(in: .whitespaces)
        let typedUser = username.trimmingCharacters(in: .whitespaces)
        let newUser = typedUser.isEmpty ? AppStorageKeys.gpodderUsernameValue : typedUser
        // Another server or user is another account: its password and the
        // state of its rounds go to no other one. Asked with the stored
        // address when the field is empty, so another user at the stored
        // server counts too.
        let address = trimmedURL.isEmpty ? AppStorageKeys.gpodderServerURLValue : trimmedURL
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.gpodderServerURLValue, to: serverURL.trimmingCharacters(in: .whitespaces))
        password = GPodderSync.forgetAccessOnSwitch(to: address, user: newUser, typed: password)
        if !trimmedURL.isEmpty { AppStorageKeys.gpodderServerURLValue = trimmedURL }
        let trimmedUser = username.trimmingCharacters(in: .whitespaces)
        if !trimmedUser.isEmpty {
            AppStorageKeys.gpodderUsernameValue = trimmedUser
        }
        if !password.isEmpty {
            if !AppStorageKeys.setGpodderPassword(password) { sayNotStored() }
        }
        if dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
    }

    /// One round and its report, from the button and after going on with
    /// this account.
    private func runRound() async {
        let r = await GPodderSync.shared.reconcile()
        setStatus(syncSummary(r), isError: r.error != nil)
        storedReport = GPodderSync.shared.storedReport
    }

    private func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    /// Says the sentence of a password the keychain did not take, after a
    /// save and when the form opens; true when it said it, and then a
    /// button does not go on to the server with no password.
    @discardableResult
    private func sayNotStored() -> Bool {
        guard let sentence = KeychainStore.notStoredSentence(forKeys: [KeychainKey.gpodderPassword]) else { return false }
        setStatus(sentence, isError: true)
        return true
    }

    private func syncSummary(_ r: GPodderSync.Report) -> String {
        if let error = r.error { return error }
        // Surface the mass-delete guard prominently instead of "in sync".
        if let warning = r.warning { return warning }
        var parts: [String] = []
        if r.addedLocally > 0 { parts.append(String(localized: "\(r.addedLocally) added from server")) }
        if r.pushedToServer > 0 { parts.append(String(localized: "\(r.pushedToServer) pushed to server")) }
        if r.historyPulled > 0 { parts.append(String(localized: "\(r.historyPulled) positions received")) }
        if r.historyPushed > 0 { parts.append(String(localized: "\(r.historyPushed) positions sent")) }
        return parts.isEmpty ? String(localized: "Already in sync.") : parts.joined(separator: " · ")
    }

    /// Counts only (no warning/error). For the persisted last-sync section.
    private func countsSummary(_ r: GPodderSync.Report) -> String {
        var parts: [String] = []
        if r.addedLocally > 0 { parts.append(String(localized: "\(r.addedLocally) added from server")) }
        if r.pushedToServer > 0 { parts.append(String(localized: "\(r.pushedToServer) pushed to server")) }
        if r.historyPulled > 0 { parts.append(String(localized: "\(r.historyPulled) positions received")) }
        if r.historyPushed > 0 { parts.append(String(localized: "\(r.historyPushed) positions sent")) }
        return parts.isEmpty ? String(localized: "Already in sync.") : parts.joined(separator: " · ")
    }
}
