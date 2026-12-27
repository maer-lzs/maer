// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import UIKit

/// The Mär sync service the person hosts: address, account, password. A
/// sign-in trades the password for a token this device keeps in the
/// keychain; the password itself is kept nowhere. Every runner moves onto
/// the service with the sign-in and back with the sign-out, while the app
/// runs (`AccessFollowers`). A write the service refused is shown here with the
/// service's own sentence: it is the one failure that must not stay
/// silent, and the queue waits behind it.
///
/// No line about plain http here and no question before the sign-in, as
/// every other source has (`CleartextHint`). Over http too,
/// the session seals the sign-in and every document,
/// so „your password can be read on the way“ would be false here.
struct MaerSyncSettingsView: View {
    @State private var serverURL = AppStorageKeys.maerSyncURLValue
    @State private var owner = AppStorageKeys.maerSyncOwnerValue
    /// The account this device is signed in to; `owner` is only what stands
    /// in the field.
    @State private var account = AppStorageKeys.maerSyncOwnerValue
    @State private var secret = ""
    /// Through the one reader of the access, never the token beside it. An
    /// access that does not read yet (before the first unlock) is signed in,
    /// not the form of a sign-in.
    @State private var signedIn = MaerSyncAccess.read().servesFamilies
    @State private var refusal = MaerSyncCarriers.session.lastRefusal
    /// Whether the kind of that refusal rests until an update (`MaerSyncRefusalFooter`).
    @State private var refusalWaits = MaerSyncCarriers.session.refusalWaitsForUpdate
    /// What it says of the kinds held back because their document does not read.
    @State private var heldLine = MaerSyncCarriers.session.heldLine
    /// Whether this device may begin them anew, and the question before it.
    @State private var offersANewStart = MaerSyncCarriers.session.offersANewStart
    @State private var asksToStartOver = false

    @State private var isWorking = false
    /// The new password, typed twice, and whether its section is open. It
    /// opens by itself when the service knows the password in force.
    @State private var newPassword = ""
    @State private var repeatedPassword = ""
    @State private var settingNewPassword = false
    /// The token was withdrawn by a password change elsewhere.
    @State private var passwordWithdrawn = false
    /// The rounds stopped because the service is older than this app.
    @State private var serviceOlder = false
    /// The access is stored and cannot be read now.
    @State private var accessUnread = MaerSyncCarriers.session.accessUnknown
    /// The keychain did not take the service's key at a handshake.
    @State private var keyNotStored: MaerSyncKeyNotStored?
    @State private var failing = MaerSyncFailing()
    @State private var statusMessage: String?
    @State private var statusIsError = false
    /// The one switch above every carrier. It lives on the settings page,
    /// and until now this page said nothing about it: one could sign in,
    /// read "Signed in as …" and nothing travelled, because the switch was
    /// off. A promise a second surface silently withdraws.
    @AppStorage(AppStorageKeys.podcastICloudSync) private var syncAcrossDevices = true
    /// The service refused the token and the session stopped on it. Read
    /// from the session like the last refusal: the keychain still holds
    /// the token, so "signed in" alone would say the opposite of the truth.
    @State private var tokenRefused = false
    /// The runner itself, observed: its block is what the page shows, and a
    /// mirror in `@State` showed the round before this one.
    @ObservedObject private var feedAuth = FeedAuthSync.shared
    /// The service key this device holds for the address in the form, and
    /// the event of the service offering a different one. The event stays
    /// on the page until the person answers it one way or the other; the
    /// form keeps what they typed, so answering is one tap and not a second
    /// sign-in.
    @State private var heldKey: ServiceKeyPin.PinRead = .none
    @State private var keyChange: KeyChange?
    @State private var headers = CustomHeadersDraft()

    /// The event belongs to the address it came from: typing another
    /// address must not leave one service's key change standing under
    /// another service's form.
    nonisolated struct KeyChange: Equatable {
        var held: String
        var offered: String
        var address: String

        func stands(forAddress address: String) -> Bool { self.address == address }

        /// The event of a sign-in under the address that was asked; none when
        /// the field says another one by now (`now`): an accept would pin the
        /// key there without asking that host.
        static func event(held: String, offered: String, asked: String, now: String) -> KeyChange? {
            guard AskedStill.current(asked: asked, now: now) else { return nil }
            return KeyChange(held: held, offered: offered, address: asked)
        }

        /// The session's event, met by a round at the service this device is
        /// signed in to (`stored`), as the page shows it beside the address
        /// typed now; none under another address.
        static func event(ofRound change: MaerSyncKeyChange, stored: String, typed: String) -> KeyChange? {
            let event = KeyChange(held: change.held, offered: change.offered, address: stored)
            return event.stands(forAddress: typed) ? event : nil
        }

        /// Whether accepting the key takes a sign-in with it. Not when the
        /// key is of the service this device is signed in to and its token
        /// counts: then the rounds go on. At another service, or over a
        /// refused token, a key alone lets nothing travel.
        func needsSignIn(signedIn: Bool, tokenRefused: Bool, stored: String) -> Bool {
            guard signedIn, !tokenRefused, let asked = MaerSyncPaths.normalized(address),
                  let held = MaerSyncPaths.normalized(stored) else { return true }
            return ServiceKeyPin.account(for: asked) != ServiceKeyPin.account(for: held)
        }
    }

    var body: some View {
        Form {
            Section {
                CredentialField.serverURL("Server URL", text: $serverURL, id: "maer-sync-url",
                                          service: .maerSync)
                CredentialField.username("Account", text: $owner, id: "maer-sync-account")
                // While a new password is being set, the password in force
                // is typed in that section, first. The same field moves:
                // one value, never two fields for it on one page.
                if !settingNewPassword {
                    CredentialField.secret("Password", text: $secret, id: "maer-sync-password")
                }
            } header: {
                Text("Mär Sync Service")
            } footer: {
                Text("Example: https://sync.example.com. Signing in trades the password for a token this device keeps in the keychain; the password itself is not kept.")
            }

            CustomHeadersSection(address: serverURL, saved: { signedIn ? AppStorageKeys.maerSyncURLValue : "" }, idPrefix: "maer-sync", draft: $headers)

            Section {
                if signedIn {
                    Label {
                        Text("Signed in as \(account).")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .accessibilityIdentifier("maer-sync-signed-in")
                } else {
                    Label {
                        Text("Not signed in.")
                    } icon: {
                        Image(systemName: "circle.dashed")
                    }
                    .accessibilityIdentifier("maer-sync-signed-out")
                }

                // Signed in is not the same as travelling. The one switch
                // above every carrier can be off, and then this page was
                // showing a working sign-in over a service that carries
                // nothing. It is named here in both states, not only in
                // the bad one: a state that appears only when it is wrong
                // teaches nobody where the switch lives.
                switch MaerSyncStanding.standing(syncAcrossDevices: syncAcrossDevices,
                                                 signedIn: signedIn,
                                                 accessUnread: accessUnread,
                                                 tokenRefused: tokenRefused,
                                                 serviceOlder: serviceOlder,
                                                 keyChangeOpen: keyChange != nil,
                                                 keyNotStored: keyNotStored,
                                                 failing: failing) {
                case .keyChangeOpen:
                    HintLine(systemImage: "key") {
                        Text("The service shows a new key, so nothing travels until you decide below.")
                    }
                    .accessibilityIdentifier("maer-sync-key-change-open")
                case .accessUnread:
                    HintLine(systemImage: "lock") {
                        Text("The access to the service cannot be read on this device right now, so nothing travels.")
                    }
                    .accessibilityIdentifier("maer-sync-access-unread")
                case .serviceOlder:
                    HintLine(systemImage: "clock.arrow.circlepath") {
                        Text("The sync service is older than this app, so nothing travels. It works again once the service is updated.")
                    }
                    .accessibilityIdentifier("maer-sync-service-older")
                case .tokenRefused:
                    HintLine(systemImage: "person.crop.circle.badge.exclamationmark") {
                        // The service says why when the password changed on
                        // another device, and then the remedy is the new
                        // password, not the old one again.
                        if passwordWithdrawn {
                            Text("The password was changed on another device, so this device's token no longer counts. Sign in with the new password.")
                        } else {
                            Text("The service refused this device's token, so nothing travels. Sign in again.")
                        }
                    }
                    .accessibilityIdentifier("maer-sync-token-refused")
                case .failing(let status, let since, _):
                    // The rounds keep running; the line says what they meet
                    // until one answers.
                    HintLine(systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
                        Text(MaerSyncSignIn.sentence(failingWith: status, since: since))
                    }
                    .accessibilityIdentifier("maer-sync-failing")
                case .silent:
                    // The rounds keep asking; the line goes with the next answer.
                    HintLine(systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
                        Text("The service did not answer.")
                    }
                    .accessibilityIdentifier("maer-sync-silent")
                case .keyNotStored(let status):
                    // The rounds keep asking; the line stands until a
                    // handshake holds the key.
                    HintLine(systemImage: "key") {
                        Text(ErrorSentence.keyNotStored(status: status))
                    }
                    .accessibilityIdentifier("maer-sync-key-not-stored")
                case .carrying:
                    Label {
                        Text("Sync across devices is on, so what is set up here is in use.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("maer-sync-switch-on")
                case .notInUse:
                    Label {
                        Text("Not signed in, so this service carries nothing. Your devices use iCloud.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "icloud")
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("maer-sync-not-in-use")
                case .switchedOff:
                    HintLine(systemImage: "exclamationmark.triangle") {
                        Text("Sync across devices is off, so nothing travels yet. The switch is in Settings, under Sync.")
                    }
                    .accessibilityIdentifier("maer-sync-switch-off")
                }

                // Beside the standing, not a case of it: the other kinds
                // still travel.
                if signedIn, syncAcrossDevices, let heldLine {
                    HintLine(systemImage: "exclamationmark.triangle") {
                        Text(heldLine)
                    }
                    .accessibilityIdentifier("maer-sync-held")
                    if offersANewStart {
                        // It deletes what lies nowhere else, so it asks once.
                        Button("Start Over with This Device", role: .destructive) { asksToStartOver = true }
                            .disabled(isWorking)
                            .accessibilityIdentifier("maer-sync-start-over")
                            .alert("Start Over with This Device", isPresented: $asksToStartOver) {
                                Button("Start Over with This Device", role: .destructive) { startOver() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text(verbatim: heldLine)
                            }
                    }
                }

                Button {
                    headers.trying(at: serverURL) { test() }
                } label: {
                    Label("Test connection", systemImage: "bolt.horizontal")
                }
                .disabled(isWorking || SourcePageWrite.typed(serverURL).isEmpty)

                Button {
                    headers.trying(at: serverURL) { signIn() }
                } label: {
                    Label("Sign in", systemImage: "person.badge.key")
                }
                .disabled(isWorking || SourcePageWrite.typed(serverURL).isEmpty || SourcePageWrite.typed(owner).isEmpty || secret.isEmpty)

                if !settingNewPassword {
                    Button {
                        settingNewPassword = true
                    } label: {
                        Label("Change password", systemImage: "key.horizontal")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("maer-sync-change-password")
                }

                if signedIn {
                    Button(role: .destructive) {
                        signOut()
                    } label: {
                        Label("Sign out", systemImage: "person.badge.minus")
                    }
                    .disabled(isWorking)
                }

                if isWorking {
                    WorkingLine("Working…")
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                }
                LocalNetworkSettingsButton(message: statusMessage)
                // A held key that cannot be read is said, not hidden as none.
                if let line = Self.line(of: heldKey) {
                    Label {
                        Text(line)
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "key")
                    }
                    .foregroundStyle(.secondary)
                }
                if let shown = heldKey.held {
                    // Shown so it can be COMPARED: the service prints its
                    // own fingerprint to its operator, and a held key nobody
                    // can read is a promise nobody can check.
                    Label {
                        Text("Service key held by this device: \(shown)")
                            .font(.system(.footnote, design: .monospaced))
                    } icon: {
                        Image(systemName: "key")
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("maer-sync-held-key")
                }
            } footer: {
                Text("Podcast progress, the playback claim, the listening statistics, the playlists and your choices, from sorts to favorites, run over this service as soon as you sign in.")
            }

            if settingNewPassword {
                newPasswordSection
            }

            if let keyChange {
                keyChangeSection(keyChange)
            }

            if signedIn {
                feedAuthSection()
            }

            if let refusal {
                Section {
                    HintLine(systemImage: "exclamationmark.triangle") {
                        Text(refusal.sentence)
                    }
                    .accessibilityIdentifier("maer-sync-refusal")
                } footer: {
                    Text((refusalWaits ? MaerSyncRefusalFooter.waitsForUpdate : .triesAgain).sentence)
                }
            }
        }
        .navigationTitle("Mär Sync")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .onAppear {
            refreshFromSession()
            // A refusal from a round in the background reaches the open
            // page through the session's ring, not at the next own change.
            MaerSyncCarriers.session.onRefusalChange = { refreshFromSession() }
            heldKey = MaerSyncSignIn.heldKeyRead(forAddress: serverURL)
        }
        .onDisappear { MaerSyncCarriers.session.onRefusalChange = nil }
        // The held line and the key change belong to the address in the
        // form: typing another address must not leave the old address's key
        // or its event standing under it.
        .onChange(of: serverURL) { _, address in
            heldKey = MaerSyncSignIn.heldKeyRead(forAddress: address)
            if let keyChange, !keyChange.stands(forAddress: address) { self.keyChange = nil }
        }
    }

    /// The password in force, then the new one typed twice. The first field
    /// is the form's password field, moved here while the section is open;
    /// which of the two travels how is the sign-in's business, and the
    /// footer says the part a person must know.
    @ViewBuilder
    private var newPasswordSection: some View {
        Section {
            CredentialField.secret("Password in force", text: $secret, id: "maer-sync-password")
            CredentialField.secret("New password", text: $newPassword, id: "maer-sync-new-password", new: true)
            CredentialField.secret("Repeat new password", text: $repeatedPassword, id: "maer-sync-repeat-password", new: true)
            Button {
                headers.trying(at: serverURL) { changePassword() }
            } label: {
                Label("Set new password", systemImage: "key.horizontal.fill")
            }
            .disabled(isWorking || SourcePageWrite.typed(serverURL).isEmpty || SourcePageWrite.typed(owner).isEmpty || secret.isEmpty
                      || newPassword.isEmpty || repeatedPassword.isEmpty)
            .accessibilityIdentifier("maer-sync-set-new-password")
            Button(role: .cancel) {
                settingNewPassword = false
                newPassword = ""
                repeatedPassword = ""
            } label: {
                Text("Cancel")
            }
            .disabled(isWorking)
        } header: {
            Text("New password")
        } footer: {
            Text("At least 12 characters. The password in force is the old one, or a one-time password from the service's operator. The new password never leaves this device; only a proof of it does.")
        }
    }

    /// What the page says of a held key it cannot show. A damaged one does
    /// not heal by reading again: the next sign-in asks for the key like a
    /// changed one.
    static func line(of heldKey: ServiceKeyPin.PinRead) -> LocalizedStringKey? {
        switch heldKey {
        case .unreadable: "The stored key cannot be read right now."
        case .damaged: "The stored key is damaged. At the next sign-in you confirm the key of this service again."
        case .held, .none: nil
        }
    }

    /// The words in place of a held key that is no key; nil shows the key.
    static func words(forHeld held: String) -> LocalizedStringKey? {
        held == ServiceKeyTrust.unreadableHeld ? "not readable" : nil
    }

    /// The service at this address offers a key this device does not hold.
    /// Both fingerprints stand there to be compared, and the two honest
    /// reasons for a change stand beside the one dishonest one; the person
    /// accepts or keeps, and nothing is sent until they do.
    private func keyChangeSection(_ change: KeyChange) -> some View {
        Section {
            HintLine(systemImage: "exclamationmark.triangle") {
                Text("The service at this address offers a different key than the one this device holds.")
            }
            .accessibilityIdentifier("maer-sync-key-changed")
            LabeledContent("Held") {
                if let words = Self.words(forHeld: change.held) {
                    Text(words).font(.footnote)
                } else {
                    Text(change.held).font(.system(.footnote, design: .monospaced))
                }
            }
            LabeledContent("Offered") {
                Text(change.offered).font(.system(.footnote, design: .monospaced))
            }
            if !change.needsSignIn(signedIn: signedIn, tokenRefused: tokenRefused, stored: AppStorageKeys.maerSyncURLValue) {
                // Already signed in there: accepting holds the key and lets the
                // rounds run again at the next occasion; no secret needed.
                Button {
                    // A key the keychain did not take is not held: the
                    // question stays, and the page says why.
                    guard MaerSyncSignIn.acceptKey(change.offered, forAddress: serverURL) else {
                        let status = MaerSyncSignIn.keyNotStoredStatus(forAddress: serverURL)
                        setStatus(ErrorSentence.keyNotStored(status: status.map(Int.init)), isError: true)
                        return
                    }
                    keyChange = nil
                    heldKey = MaerSyncSignIn.heldKeyRead(forAddress: serverURL)
                    setStatus(String(localized: "The new key is held. Syncing goes on at the next occasion."), isError: false)
                } label: {
                    Label("Accept the new key", systemImage: "key.viewfinder")
                }
                .disabled(isWorking || SourcePageWrite.typed(serverURL).isEmpty)
                .accessibilityIdentifier("maer-sync-key-accept")
            } else {
                Button {
                    headers.trying(at: serverURL) { signIn(acceptingKey: change.offered) }
                } label: {
                    Label("Accept the new key and sign in", systemImage: "key.viewfinder")
                }
                .disabled(isWorking || SourcePageWrite.typed(serverURL).isEmpty || SourcePageWrite.typed(owner).isEmpty || secret.isEmpty)
                .accessibilityIdentifier("maer-sync-key-accept")
            }
            Button {
                keyChange = nil
                setStatus(String(localized: "The old key stays. Nothing was sent."), isError: false)
            } label: {
                Label("Keep the old key", systemImage: "lock")
            }
            .accessibilityIdentifier("maer-sync-key-keep")
        } footer: {
            Text("A key changes when the service moved to another machine or was restored from a backup. If you did not do that, someone between you and the service may be answering in its place. Compare the offered key with what the service prints about itself before you accept it.")
        }
    }

    private func test() {
        isWorking = true
        Task {
            // A test signs nobody in: its headers are kept by the sign-in.
            defer { isWorking = false; ServerHeaders.finishAttempt(signedIn: false) }
            // A press gets the answer of now, even during the rest after a
            // refused connection.
            switch await LookupOccasion.deliberate({ await MaerSyncSignIn.test(address: serverURL) }) {
            case .reached:
                setStatus(String(localized: "Connected."), isError: false)
            case .badAddress:
                setStatus(MaerSyncPaths.badAddressSentence(for: serverURL), isError: true)
            case .blockedHere:
                // The same sentence the sign-in gives for the same answer,
                // so the two buttons cannot tell two stories about one 403.
                setStatus(await AccessGuard.sentence(after: String(localized: "The service is not reachable from this network."),
                                                     address: serverURL), isError: true)
            case .answeredWithError(let status):
                setStatus(MaerSyncSignIn.sentence(answeredWithError: status), isError: true)
            case .answerUnreadable:
                setStatus(MaerSyncSignIn.sentenceForUnreadableAnswer(), isError: true)
            case .silent:
                setStatus(await AccessGuard.sentence(after: String(localized: "The service did not answer."),
                                                     address: serverURL), isError: true)
            case .plainAddressRefused:
                setStatus(String(localized: "iOS does not allow plain http for this address, so the service was never asked."), isError: true)
            }
        }
    }

    private func signIn(acceptingKey: String? = nil) {
        isWorking = true
        let asked = serverURL
        Task {
            defer { isWorking = false; ServerHeaders.finishAttempt(signedIn: false) }
            show(await LookupOccasion.deliberate {
                await MaerSyncSignIn.perform(address: asked, owner: owner, password: secret,
                                             acceptingKey: acceptingKey)
            }, asked: asked)
        }
    }

    /// The new password, with its repetition; the sign-in asks the rule
    /// before it asks the service. The password in force is the one typed
    /// first in the section (the old one, or the operator's one-time password).
    private func changePassword() {
        isWorking = true
        let asked = serverURL
        Task {
            defer { isWorking = false; ServerHeaders.finishAttempt(signedIn: false) }
            // A press gets the answer of now, like the test and the sign-in,
            // even during the rest after a refused connection.
            show(await LookupOccasion.deliberate {
                await MaerSyncSignIn.changePassword(address: asked, owner: owner, current: secret,
                                                    new: newPassword, repeated: repeatedPassword)
            }, asked: asked)
        }
    }

    /// One sentence for every outcome, whichever button asked. `asked`: the
    /// address the question went to.
    private func show(_ outcome: MaerSyncSignIn.Outcome, asked: String) {
        switch outcome {
        case .signedIn(let access, let account, let feed):
            newPassword = ""
            repeatedPassword = ""
            settingNewPassword = false
            if !MaerSyncSignIn.store(access, owner: account, feed: feed) {
                // The service took the sign-in, the keychain not its token:
                // the session holds no access, and the page says why
                // instead of „Signed in.“.
                refreshFromSession()
                setStatus(MaerSyncSignIn.notStoredSentence ?? ErrorSentence.notStored(status: nil), isError: true)
                return
            }
            ServerHeaders.finishAttempt(signedIn: true)
            serverURL = access.baseURL.absoluteString
            owner = account
            secret = ""
            signedIn = true
            // `store` told the session to read its access again, which
            // lifts the stop and the refusal; the page follows the
            // session's values.
            refreshFromSession()
            keyChange = nil
            heldKey = MaerSyncSignIn.heldKeyRead(forAddress: serverURL)
            setStatus(String(localized: "Signed in."), isError: false)
        case .keyChanged(let held, let offered):
            // The key belongs to the address that was asked. Typed over
            // meanwhile, the event does not stand under the new one.
            if let event = KeyChange.event(held: held, offered: offered, asked: asked, now: serverURL) {
                keyChange = event
            }
            setStatus(String(localized: "The service's key has changed. Nothing was sent."), isError: true)
        case .serviceHasNoKey:
            setStatus(String(localized: "The service has no key yet. Its operator starts it once so it makes one."), isError: true)
        case .keyPinUnreadable:
            setStatus(String(localized: "The stored key of this service cannot be read right now. Try again in a moment. Your password was not sent."), isError: true)
        case .keyPinNotStored(let status):
            heldKey = MaerSyncSignIn.heldKeyRead(forAddress: serverURL)
            setStatus(ErrorSentence.keyNotStoredAtSignIn(status: status.map(Int.init)), isError: true)
        case .serviceIsOlder:
            setStatus(String(localized: "The service does not offer a key, so it is older than this Mär. Update the service."), isError: true)
        case .serviceIsNewer:
            setStatus(String(localized: "The service is newer than this Mär. Update the app, then sign in."), isError: true)
        case .needsNewPassword:
            settingNewPassword = true
            setStatus(String(localized: "This account needs a new password before it can sign in. Nothing was sent."), isError: true)
        case .tooManyAttempts(let seconds):
            if let seconds {
                setStatus(String(localized: "Too many failed attempts. Try again in \(DurationText.length(minutes: MaerSyncWait.minutes(seconds)))."), isError: true)
            } else {
                setStatus(String(localized: "Too many failed attempts. Try again later."), isError: true)
            }
        case .unsafeParameters:
            setStatus(String(localized: "The service asked for sign-in settings this Mär does not accept. Nothing was sent."), isError: true)
        case .newPasswordTooShort(let missing):
            setStatus(String(localized: "The new password needs \(missing) more characters."), isError: true)
        case .newPasswordSameAsCurrent:
            setStatus(String(localized: "The new password must differ from the current one."), isError: true)
        case .newPasswordRepeatDiffers:
            setStatus(String(localized: "The two new passwords differ."), isError: true)
        case .localFailure:
            setStatus(String(localized: "This device could not prepare the new password. Nothing was sent."), isError: true)
        case .missing:
            setStatus(String(localized: "Please fill in every field."), isError: true)
        case .badAddress:
            setStatus(MaerSyncPaths.badAddressSentence(for: serverURL), isError: true)
        case .refused:
            setStatus(String(localized: "The service refused the sign-in."), isError: true)
        case .blockedHere:
            setStatus(String(localized: "The service is not reachable from this network."), isError: true)
        case .answeredWithError(let status):
            setStatus(MaerSyncSignIn.sentence(answeredWithError: status), isError: true)
        case .answerUnreadable:
            setStatus(MaerSyncSignIn.sentenceForUnreadableAnswer(), isError: true)
        case .unreachable:
            setStatus(String(localized: "The service did not answer."), isError: true)
        case .plainAddressRefused:
            // The platform said no before a byte left; the same
            // sentence as the test button, one story for one refusal.
            setStatus(String(localized: "iOS does not allow plain http for this address, so the service was never asked."), isError: true)
        case .overtaken:
            break
        }
    }

    /// The service is asked once more first: what reads again by then is
    /// taken, and a device the question did not name is asked about before
    /// anything is written (`MaerSyncSession.startAnew`).
    private func startOver() {
        isWorking = true
        Task {
            await MaerSyncCarriers.session.startAnew(by: "page")
            isWorking = false
            refreshFromSession()
        }
    }

    private func signOut() {
        MaerSyncSignIn.signOut()
        signedIn = false
        headers.signedOut(typed: serverURL)
        refreshFromSession()
        setStatus(String(localized: "Signed out."), isError: false)
    }

    /// What the page reads off the session, read again after every change
    /// this page makes and at every ring of a round in the background: the
    /// account, the last refusal and everything that stops the rounds.
    private func refreshFromSession() {
        account = AppStorageKeys.maerSyncOwnerValue
        accessUnread = MaerSyncCarriers.session.accessUnknown
        // Only an event that stands is taken: the page may show one of its
        // own sign-in, which the session never heard of.
        if let change = MaerSyncCarriers.session.keyChange,
           let event = KeyChange.event(ofRound: change, stored: AppStorageKeys.maerSyncURLValue, typed: serverURL) {
            keyChange = event
        }
        refusal = MaerSyncCarriers.session.lastRefusal
        refusalWaits = MaerSyncCarriers.session.refusalWaitsForUpdate
        heldLine = MaerSyncCarriers.session.heldLine
        offersANewStart = MaerSyncCarriers.session.offersANewStart
        tokenRefused = MaerSyncCarriers.session.unauthorized
        passwordWithdrawn = MaerSyncCarriers.session.passwordWithdrawn
        serviceOlder = MaerSyncCarriers.session.serviceOlder
        keyNotStored = MaerSyncCarriers.session.keyNotStored
        failing = MaerSyncCarriers.session.failing
    }

    private func setStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    /// The feed credentials: the state of the far side. They are sealed with
    /// a key that comes from the account's password, so there is no code to
    /// show or to carry to another device.
    ///
    /// **The price stands in the footer and not in an error.** Whoever relies
    /// on this has to know beforehand what a forgotten password costs;
    /// afterwards it is an apology.
    @ViewBuilder
    private func feedAuthSection() -> some View {
        let standing = FeedAuthStanding.standing(syncAcrossDevices: syncAcrossDevices,
                                                 hasService: signedIn,
                                                 block: feedAuth.block,
                                                 sealedFeedsNeedPassword: feedAuth.sealedFeedsNeedPassword)
        Section {
            switch standing {
            case .carrying:
                EmptyView()
            case .needsCode:
                // Another device's block does not open here: sealed with a
                // password this device did not sign in with.
                Label {
                    Text("Another device sealed its feed credentials with a password this device did not sign in with.")
                } icon: {
                    Image(systemName: "lock")
                }
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("feed-auth-waiting")
            case .newerBuild:
                Label {
                    Text("A newer version of Mär wrote these credentials. This device leaves them alone.")
                } icon: {
                    Image(systemName: "info.circle")
                }
                .foregroundStyle(.secondary)
            case .switchedOff, .noService:
                EmptyView()
            }

            if FeedAuthStanding.notice(addressIsSecure: FeedAuthStanding.addressIsSecure(serverURL),
                                       standing: standing) == .plainAddress {
                // Named, never refused: the people this is built for are the
                // ones who cannot get a certificate. The sentence says what
                // is open on the wire, which since the sealed session is the
                // first key fetch and the reachability check, not the token.
                HintLine(systemImage: "exclamationmark.triangle") {
                    Text("This address is plain http. Your sign-in and everything the app exchanges with the service travel sealed inside the session. Only the first fetch of the service's key and the reachability check are open on the wire; from then on the app holds that key.")
                }
                .accessibilityIdentifier("feed-auth-plain-address")
            }
        } header: {
            Text("Feed credentials")
        } footer: {
            Text("Usernames and passwords of private and paid feeds travel sealed with a key that comes from your account password, which the service never sees. If the password is forgotten and no device holds the credentials any more, they are gone.")
        }
    }

}
