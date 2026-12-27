// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import SwiftUI

/// The radio source page: the stations entered by hand (name + URL). The
/// Radio Browser directory has its one switch on the radio card of the
/// sources (`SourceMapCard`), not here.
struct RadioSourceView: View {
    @State private var manualStations: [RadioStation] = []
    @State private var newName = ""
    @State private var newURL = ""
    @State private var addError: String?
    /// The station whose sign-in is entered now.
    @State private var signingIn: RadioStation?
    /// The address of the station to add, while the question for it stands.
    @State private var loginQuestion: String?

    var body: some View {
        Form {
            Section {
                ForEach(manualStations) { station in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name)
                        // The shown form, as everywhere: an address with a
                        // user, a password or a token keeps them out of sight.
                        ShownAddressText(station.streamURL)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button {
                            signingIn = station
                        } label: {
                            Text(StationAccess.isHeld(station.id) ? "Change sign-in" : "Sign in")
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(StationAccess.isHeld(station.id)
                                            ? Text("Change sign-in for \(station.name)") : Text("Sign in to \(station.name)"))
                        .accessibilityIdentifier("radio-manual-signin")
                    }
                }
                .onDelete { offsets in
                    for id in offsets.map({ manualStations[$0].id }) {
                        RadioStore.removeManualNoting(id)
                    }
                    manualStations = RadioStore.manualStations()
                }

                TextField("Name", text: $newName)
                    .accessibilityIdentifier("radio-manual-name")
                TextField("Stream URL", text: $newURL)
                    .accessibilityIdentifier("radio-manual-url")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button {
                    addStation()
                } label: {
                    Label("Add Station", systemImage: "plus")
                }
                .accessibilityIdentifier("radio-manual-add")
                .cleartextFeedLoginQuestion(address: $loginQuestion, message: CleartextSendAnyway.stationSentence) { allowed in
                    if allowed { addStation() }
                }
                .disabled(SourcePageWrite.typed(newName).isEmpty || SourcePageWrite.typed(newURL).isEmpty)
                if let addError {
                    Text(addError).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Your Own Stations")
            } footer: {
                Text("Direct stream URLs (e.g. from your AzuraCast or Icecast server) play like any catalog station.")
            }
        }
        .navigationTitle("Radio")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .onAppear { manualStations = RadioStore.manualStations() }
        .onReceive(NotificationCenter.default.publisher(for: .radioStationsChanged).receive(on: RunLoop.main)) { _ in
            manualStations = RadioStore.manualStations()
        }
        .sheet(item: $signingIn, onDismiss: { manualStations = RadioStore.manualStations() }) { station in
            NavigationStack { StationSignInPage(station: station) }
                .softTopScrollEdge()
                .followsAppearanceChoice()
        }
    }

    /// Adds the typed station. Asked again after the question gave the consent.
    private func addStation() {
        guard let station = RadioMapping.manualStation(name: newName, urlString: newURL) else {
            addError = String(localized: "Enter a name and a valid stream URL (http/https).")
            return
        }
        if let login = StationSignIn.of(station.streamURL), StationAccess.asksFirst(station.streamURL, user: login.user, password: login.password) {
            loginQuestion = station.streamURL
            return
        }
        RadioStore.addManualNoting(station)
        manualStations = RadioStore.manualStations()
        newName = ""
        newURL = ""
        addError = nil
    }
}

/// The sign-in of a station entered by hand, a page of its own: it scrolls
/// at every text size. Two empty fields take the sign-in away.
struct StationSignInPage: View {
    let station: RadioStation
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""
    /// The sentence of a sign-in the keychain did not take.
    @State private var saveError: String?

    /// Asked for the address, whatever the fields hold: the sentence stands
    /// before anything is typed.
    private var asksFirst: Bool { StationAccess.asksFirst(station.streamURL, user: "-", password: "") }

    var body: some View {
        Form {
            Section {
                Text("Sign in to \(station.name)").font(.headline)
                ShownAddressText(station.streamURL)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                CredentialField.username("Username", text: $user, id: "radio-signin-user")
                CredentialField.secret("Password", text: $password, id: "radio-signin-password")
                if asksFirst {
                    CleartextSendAnyway(address: station.streamURL, send: save)
                } else {
                    Button("Save", action: save)
                        .accessibilityIdentifier("radio-signin-save")
                }
                if let saveError {
                    Text(saveError).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text(asksFirst ? CleartextSendAnyway.stationSentence : "Username and password stay on this device.")
            }
        }
        .navigationTitle("Sign in")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    /// The page stays open when the keychain did not take the sign-in.
    private func save() {
        guard StationAccess.set(station, user: SourcePageWrite.typed(user), password: password) else {
            saveError = ErrorSentence.notStored(status: KeychainStore.failedStatus(forKey: StationAccess.account(station.id)))
            return
        }
        dismiss()
    }
}
