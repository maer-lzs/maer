// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A source whose titles lie at one host, for the cases about what a title
/// that was left still asks there. The files of a title are sixty seconds
/// each; a title whose files the model gets as local ones asks nothing.
final class HostedTitles: AudioProvider {
    let host: LoopbackServer
    init(_ host: LoopbackServer) { self.host = host }

    var providerId: String { "hosted-titles" }
    var keepsMarksOnDevice: Bool { true }
    var capabilities: ProviderCapabilities { [] }
    var streamAuthHeaders: [String: String] { [:] }
    var isAvailable: Bool { true }
    var accessUnknown: Bool { false }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { Self.title(itemId) }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? { host.url(contentPath) }
    func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    static func title(_ id: String = "hosted-\(UUID().uuidString)", files: Int = 1) -> LibraryItemDetail {
        let tracks = (0..<files).map {
            ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: "/\(id)/\($0).wav", metadata: nil)
        }
        return LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: Double(files) * 60, chapters: nil, tracks: tracks),
                                 userMediaProgress: nil)
    }

    /// A model that plays from here; `local` are the files a title has on the device.
    func model(local: @escaping (String) -> [Int: URL] = { _ in [:] }) -> PlayerViewModel {
        PlayerViewModel(provider: self, localTracks: local, isOnline: { true }, stats: OwnStats.make())
    }
}

/// The ways a person leaves a title for the next one.
enum LeftBy: String, CaseIterable, CustomTestStringConvertible {
    /// The same model loads the next title.
    case nextTitle
    /// The model stops, and the next title has a model of its own.
    case stop

    var testDescription: String { rawValue }

    /// The model the next title goes to.
    @MainActor
    func leave(_ model: PlayerViewModel, for next: @autoclosure () -> PlayerViewModel) -> PlayerViewModel {
        guard self == .stop else { return model }
        model.stop()
        return next()
    }
}
#endif
