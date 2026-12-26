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
    @State private var user = ""
    @State private var password = ""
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
                        Button(StationAccess.isHeld(station.id) ? "Change sign-in" : "Sign in") {
                            (user, password) = ("", "")
                            signingIn = station
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Sign in to \(station.name)"))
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
        .alert("Sign in to \(signingIn?.name ?? "")", isPresented: Binding(get: { signingIn != nil }, set: { if !$0 { signingIn = nil } }),
               presenting: signingIn) { station in
            TextField("Username", text: $user)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $password)
            if asksFirst(station) {
                CleartextSendAnyway(address: station.streamURL) { signIn(to: station) }
            } else {
                Button("Save") { signIn(to: station) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { station in
            Text(asksFirst(station) ? CleartextSendAnyway.stationSentence : "The sign-in stays on this device.")
        }
    }

    /// Asked for the address, whatever the fields hold: the sentence stands
    /// before anything is typed.
    private func asksFirst(_ station: RadioStation) -> Bool {
        StationAccess.asksFirst(station.streamURL, user: "-", password: "")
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

    private func signIn(to station: RadioStation) {
        let taken = StationAccess.set(station, user: SourcePageWrite.typed(user), password: password)
        addError = taken ? nil : ErrorSentence.notStored(status: KeychainStore.failedStatus(forKey: StationAccess.account(station.id)))
        manualStations = RadioStore.manualStations()
    }
}
