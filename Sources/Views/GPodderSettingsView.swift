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
    @State private var password = SecretField(Self.secret.field)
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
    /// Whether the status belongs to the sign-in in the browser, whose
    /// button stands a page above the other two.
    @State private var statusAtBrowser = false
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
    @State private var headers = CustomHeadersDraft()
    /// The sign-in in the browser while it waits for the person.
    @State private var browserTask: Task<Void, Never>?
    @Environment(\.openURL) private var openURL

    private func signInAsking(_ action: @escaping () -> Void) {
        guard CleartextAddress.asksBeforeSignIn(serverURL) else { return action() }
        cleartextSignIn = action
        askingCleartext = true
    }

    /// Where the page offers to disconnect, read from what is stored, not
    /// from the typed fields; read again with every state the page changes.
    private var disconnectPlace: GPodderDisconnectPlace? {
        GPodderSync.storedDisconnectPlace(rest: rest)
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
                CredentialField.username("Username", text: $username,
                                         id: "gpodder-username")
                CredentialField.secret("Password", text: $password.typing,
                                       id: "gpodder-password")
                if password.wasLeft {
                    Text(SecretField.leftSentence)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("gpodder-secret-left")
                }
                // Another address, user or password stays a draft until the
                // person signs in; below the fields, since it may be any.
                if hasDraft {
                    Text("Not saved yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("gpodder-draft-note")
                }
            } header: {
                Text("gpodder Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Works with oPodSync, Nextcloud GPodder and gpodder.net. Example: https://sync.example.com")
                    CleartextHint(address: serverURL)
                }
            }

            Section {
                if browserTask != nil {
                    WorkingLine("Allow access in the browser, then come back here.")
                    Button("Cancel", role: .cancel) { browserTask?.cancel() }
                } else {
                    Button {
                        signInAsking { headers.trying(at: serverURL) { signInInBrowser() } }
                    } label: {
                        Label("Sign In with Nextcloud", systemImage: "safari")
                    }
                    .disabled(isTesting || SourcePageWrite.typed(serverURL).isEmpty)
                    .accessibilityIdentifier("gpodder-browser-sign-in")
                    footer(atBrowser: true)
                }
            } footer: {
                Text("Enter the address above. The browser opens, and you need no password here.")
            }

            CustomHeadersSection(address: serverURL, saved: { AppStorageKeys.gpodderServerURLValue }, idPrefix: "gpodder", draft: $headers)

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
                Text("Subscriptions (and listening history) sync with this server, alongside iCloud and Audiobookshelf. Feeds with a user name and password never travel this way; they go over iCloud or Mär Sync. Whether premium feeds sync is decided under Podcasts, where this account acts.")
            }

            Section {
                Button {
                    signInAsking {
                        statusAtBrowser = false
                        headers.trying(at: serverURL) { testConnection() }
                    }
                } label: {
                    Label(LocalizedStringKey(SourcePageWrite.buttonTitle(draft: hasDraft)), systemImage: "bolt.horizontal")
                }
                .disabled(isTesting || browserTask != nil || SourcePageWrite.typed(serverURL).isEmpty)

                Button {
                    signInAsking { syncNow() }
                } label: {
                    Label("Sync Now", systemImage: "arrow.clockwise")
                }
                .disabled(isSyncing || browserTask != nil || !enabled || SourcePageWrite.typed(serverURL).isEmpty)

                footer(atBrowser: false)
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
                    }
                    if let error = stored.report.error {
                        Label(error, systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                    Text(stored.report.countsLine)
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
        .tellsSourceStatus(isWorking: isTesting || isSyncing, message: statusMessage)
        .navigationTitle("gpodder Sync")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Podcast source changed", isPresented: Binding(
            get: { podcastServerNote != nil }, set: { if !$0 { podcastServerNote = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(podcastServerNote ?? "") }
        // Don't let the mini-player overlay overlap.
        .bottomBarClearance()
        // Leaving stores the fields of the stored account; another address
        // or user stays a draft.
        .onDisappear {
            browserTask?.cancel()
            saveKeepingDraft()
        }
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
            if password.text.isEmpty { password.fill(Self.secret.field) }
            // A round of the background or the conflict page may have
            // written another report since.
            storedReport = GPodderSync.shared.storedReport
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
        var dropped = false
        if hasDraft {
            dropped = save(committed: true)
            SourceDraft.clear(service: Self.draftService)
        }
        if sayNotStored() { return }
        // The note under the field says what is missing.
        if password.wasLeft {
            statusMessage = nil
            ServerHeaders.finishAttempt(signedIn: false)
            return
        }
        isTesting = true
        Task {
            let answer = await SourceConnectionTest.run(
                service: .gpodder, storedAddress: AppStorageKeys.gpodderServerURLValue, fieldAddress: serverURL) {
                await GPodderSync.shared.testConnection()
            }
            setStatus(SourcePageWrite.afterSignIn(answer, dropped: dropped), isError: answer.isError)
            isTesting = false
        }
    }

    /// Signs in at the typed address through the server's own page, and then
    /// asks the server like the other way does.
    private func signInInBrowser() {
        statusAtBrowser = true
        guard browserTask == nil, let typed = GPodderSync.baseURL(from: SourcePageWrite.typed(serverURL)) else {
            setStatus(SourceReadiness.unreadableAddress.sentence, isError: true)
            ServerHeaders.finishAttempt(signedIn: false)
            return
        }
        statusMessage = nil
        // An open keyboard would come back with the app and cover the answer.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        browserTask = Task {
            defer {
                browserTask = nil
                // Refused or cancelled, nothing of its headers stays.
                ServerHeaders.finishAttempt(signedIn: false)
            }
            let outcome = await NextcloudSignIn.run(at: typed, open: { page in
                if let url = OpenableLink.url(page.absoluteString) { openURL(url) }
            }, keep: { address, user, word in
                !Self.keep(serverURL: address, username: user, password: word, passwordTyped: true).refused
            })
            switch outcome {
            case .cancelled: return
            case .failed(let sentence): setStatus(sentence, isError: true)
            case .signedIn:
                serverURL = AppStorageKeys.gpodderServerURLValue
                username = AppStorageKeys.gpodderUsernameValue
                password.fill(Self.secret.field)
                SourceDraft.clear(service: Self.draftService)
                ServerHeaders.finishAttempt(signedIn: true)
                testConnection()
            }
        }
    }

    private func syncNow() {
        statusAtBrowser = false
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

    /// The secret of this form and the keychain's word on it (`FormSecret`).
    private static let secret = FormSecret.gpodder

    /// Continuing with this account, its question hung on the button as
    /// the question of disconnecting is: on the form, iOS showed it at the
    /// top of the page.
    private func continueButton() -> some View {
        Button("Continue with this account…") { confirmsContinue = true }
            .disabled(isSyncing)
            .confirmationDialog("Continue with this account…", isPresented: $confirmsContinue, titleVisibility: .visible) {
                Button("Continue with this account") {
                    statusAtBrowser = false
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
            .disabled(isSyncing || browserTask != nil)
            .confirmationDialog("Disconnect gpodder", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
                Button("Disconnect gpodder", role: .destructive) {
                    let access = NextcloudAccess.stored
                    statusAtBrowser = false
                    guard GPodderSync.shared.disconnect() else {
                        sayNotStored()
                        return
                    }
                    Task {
                        // The sign-out itself worked, so this is no error.
                        if let sentence = await NextcloudSignIn.signedOut(with: access) { setStatus(sentence, isError: false) }
                    }
                    // Disconnected is off: the switch writes it, and leaving
                    // the page does not turn it on again.
                    enabled = false
                    storedReport = nil
                    serverURL = ""
                    username = ""
                    password.fill("")
                    headers.signedOut(typed: serverURL)
                    SourceDraft.clear(service: Self.draftService)
                    rest = GPodderSync.rest(on: MaerDatabase.restingShelf, quietly: true)
                }
            }
    }

    static let draftService = "gpodder"

    /// Another address, user or password than the stored one stands in the
    /// fields.
    private var hasDraft: Bool {
        !SourcePageWrite.savesOnLeaving(addressField: serverURL, userField: username,
                                        passwordField: password.text,
                                        storedAddress: AppStorageKeys.gpodderServerURLValue,
                                        storedUser: AppStorageKeys.gpodderUsernameValue,
                                        storedPassword: Self.secret.field)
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
    /// account); otherwise only the switch. Answers whether the stored
    /// address lost its encryption.
    @discardableResult
    private func save(committed: Bool) -> Bool {
        let dropped = committed && saveFields()
        // Only a switch moved on this page is written (it enforces
        // gpodder↔ABS exclusivity); one that came from the other device
        // meanwhile stays.
        if let write = SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled) {
            AppStorageKeys.setGpodderEnabled(write)
            enabledAtOpen = write
        }
        return dropped
    }

    private func saveFields() -> Bool {
        let kept = Self.keep(serverURL: serverURL, username: username, password: password.text, passwordTyped: password.isTyped)
        password.settle(kept.password, stored: Self.secret.field, saysWhy: !kept.dropped)
        // The stored address stands without a login typed into it; the field
        // follows, or it would read as a draft.
        if !kept.refused, !SourcePageWrite.typed(serverURL).isEmpty { serverURL = AppStorageKeys.gpodderServerURLValue }
        if kept.refused { sayNotStored() }
        if kept.dropped { setStatus(ErrorSentence.encryptionDropped, isError: true) }
        return kept.dropped
    }

    /// The one way an account is stored from the fields, as on the Jellyfin
    /// page. Answers the password that stays, whether the keychain refused
    /// it, and whether the encryption was dropped.
    static func keep(serverURL: String, username: String, password: String,
                     passwordTyped: Bool = false) -> (password: String, refused: Bool, dropped: Bool) {
        var password = password
        var refused = false
        // As on the music source page: a transiently EMPTY
        // field must never erase the stored value. The unconditional save on
        // disappear could nuke URL, user AND the keychain password. Clearing
        // the source is done via the toggle, not by emptying fields.
        let trimmedURL = SourcePageWrite.typed(serverURL)
        let typedUser = SourcePageWrite.typed(username)
        let newUser = typedUser.isEmpty ? AppStorageKeys.gpodderUsernameValue : typedUser
        // Another server or user is another account: its password and the
        // state of its rounds go to no other one. Asked with the stored
        // address when the field is empty, so another user at the stored
        // server counts too.
        let address = trimmedURL.isEmpty ? AppStorageKeys.gpodderServerURLValue : trimmedURL
        let dropped = ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.gpodderServerURLValue, to: SourcePageWrite.typed(serverURL))
        let storedUser = AppStorageKeys.gpodderUsernameValue
        password = GPodderSync.forgetAccessOnSwitch(to: address, user: newUser, typed: password, isTyped: passwordTyped)
        guard !Self.secret.outlives(from: AppStorageKeys.gpodderServerURLValue, fromUser: storedUser, to: address, toUser: newUser) else {
            return (password, true, false)
        }
        if !trimmedURL.isEmpty { AppStorageKeys.gpodderServerURLValue = trimmedURL }
        let trimmedUser = SourcePageWrite.typed(username)
        if !trimmedUser.isEmpty {
            AppStorageKeys.gpodderUsernameValue = trimmedUser
        }
        if !password.isEmpty {
            if !AppStorageKeys.setGpodderPassword(password) { refused = true }
        }
        if !refused { NextcloudSignIn.settle() }
        return (password, refused, dropped)
    }

    /// One round and its report, from the button and after going on with
    /// this account.
    private func runRound() async {
        let r = await GPodderSync.shared.reconcile(byPerson: true)
        setStatus(r.summaryLine, isError: r.error != nil)
        storedReport = GPodderSync.shared.storedReport
    }

    /// The status at the button it belongs to.
    @ViewBuilder
    private func footer(atBrowser: Bool) -> some View {
        if statusAtBrowser == atBrowser {
            SourceStatusFooter(isWorking: isTesting || isSyncing, message: statusMessage, isError: statusIsError)
        }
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
        guard let sentence = Self.secret.notStoredSentence else { return false }
        setStatus(sentence, isError: true)
        return true
    }
}
