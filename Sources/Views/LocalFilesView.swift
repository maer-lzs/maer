// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// Management of imported local audio files: import via the file picker (one
/// selection = one audiobook, several files are combined into one multi-file
/// title), list with delete. Playback itself goes through the normal library
/// (LocalProvider mixes the entries in there).
struct LocalFilesView: View {
    @ObservedObject private var library = LocalLibrary.shared
    var onImported: (() -> Void)?

    @State private var showImporter = false
    @State private var isImporting = false
    /// How many files of the last import could not be taken over; the page
    /// says so instead of showing fewer titles without a word.
    @State private var notTakenOver = 0

    /// What the page says after an import that left files behind; nil when
    /// every file was taken over.
    nonisolated static func notTakenOverLine(_ count: Int) -> String? {
        count > 0 ? String(localized: "Files not taken over: \(count)") : nil
    }

    var body: some View {
        List {
            Section {
                Button {
                    showImporter = true
                } label: {
                    Label("Import Audio Files", systemImage: "square.and.arrow.down")
                }
                .disabled(isImporting)
                if isImporting {
                    WorkingLine("Importing…")
                } else if let line = Self.notTakenOverLine(notTakenOver) {
                    Label(line, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Pick one or more audio files. Multiple files selected together become a single multi-part audiobook.")
            }

            if !library.entries.isEmpty {
                Section("Imported") {
                    ForEach(library.entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).lineLimit(1)
                            if let author = entry.author {
                                Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { library.entries[$0].id }
                        for id in ids { library.delete(id: id) }
                        onImported?()
                    }
                }
            }
        }
        .navigationTitle("Local Files")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            let urls = Self.picked(result).files
            guard !urls.isEmpty else { return }
            isImporting = true
            notTakenOver = 0
            Task {
                notTakenOver = await library.importFiles(urls)
                isImporting = false
                onImported?()
            }
        }
    }

    /// The files the picker gave; nil when it failed, and that is said.
    static func picked(_ result: Result<[URL], Error>) -> (files: [URL], failure: String?) {
        switch result {
        case .success(let picked): return (picked, nil)
        case .failure(let error):
            Logger.library.error("LOCAL import picker failed: \(FailureReason.of(error), privacy: .public)")
            return ([], nil)
        }
    }
}
