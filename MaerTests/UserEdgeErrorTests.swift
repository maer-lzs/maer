// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// At the edge where a person acts, an error has its line and a visible
/// action an outcome; a tap that is turned away changes nothing.
struct UserEdgeErrorTests {
    private func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    /// A tap offline on a title that is not downloaded is turned away
    /// before it touches the lists: the context stays and the title stays in
    /// Up Next. That an overtaken open takes nothing over is `EdgeFenceTests`.
    @MainActor
    @Test("a turned-away tap leaves context and Up Next alone")
    func aRefusedTapLeavesTheLists() async {
        let id = "jf:album:edge-\(UUID().uuidString)", other = "jf:album:edge-other-\(UUID().uuidString)"
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator.context.replace(ids: [other, id], source: "witness")
        coordinator.orders.playLast(id)
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        await Reachability.$assumed.withValue(false) {
            await coordinator.open(item: Maer.LibraryItem(id: id, media: media, addedAt: nil))
        }
        #expect(coordinator.viewModel == nil && coordinator.loadError != nil, "the precondition: the tap was turned away")
        #expect(coordinator.orders.contains(id), "a turned-away tap took the title out of Up Next")
        #expect(coordinator.context.ids == [other, id], "a turned-away tap changed the context: \(coordinator.context.ids)")
    }

    /// The real open, online, of a title whose detail cannot be fetched and
    /// that has no stored detail: it ends in the sentence, and the context
    /// and Up Next stand as they were. The late refusal, after the offline
    /// check, used to empty the context and take the title out of Up Next.
    @MainActor
    @Test("an open whose detail does not arrive leaves context and Up Next alone")
    func aFailedFetchLeavesTheLists() async {
        let id = "jf:album:w4010-\(UUID().uuidString)"
        let other = "jf:album:w4010-other-\(UUID().uuidString)"
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let context = coordinator.context
        context.replace(ids: [other, id], source: "witness")
        coordinator.orders.playLast(id)
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: Maer.LibraryItem(id: id, media: media, addedAt: nil))
        }
        #expect(coordinator.viewModel == nil && coordinator.loadError != nil, "the precondition: the open failed at the fetch")
        #expect(coordinator.orders.contains(id), "a failed open took the title out of Up Next")
        #expect(context.ids == [other, id], "a failed open changed the context: \(context.ids)")
    }

    /// The part of a region list in the log line: a failure names its
    /// reason, an answer its count (an empty answer is an answer).
    @Test("a failed list of the region says failed with its reason in the log line, an answered one its count")
    func aRegionListLogsItsReason() async {
        let failure = URLError(.timedOut)
        let failed = await RadioRegionList.fetch { throw failure }
        #expect(failed.stations == nil)
        #expect(failed.logged == "failed(\(FailureReason.of(failure)))", "the log line lost the reason: \(failed.logged)")
        let station = RadioStation(id: "radio:manual:probe", name: "Probe", streamURL: "https://probe.example/stream")
        let answered = await RadioRegionList.fetch { [station, station] }
        #expect(answered.logged == "2")
        let empty = await RadioRegionList.fetch { [] }
        #expect(empty.logged == "0", "an empty answer reads as a failure")
    }

    @Test("the region has failed if every name variant failed; an empty success is none, a single answer is enough")
    func aRegionFailsOnlyWhenEveryVariantFailed() {
        #expect(!RadioStore.regionFailed(variantAnswered: []), "no variant asked counts as failed")
        #expect(RadioStore.regionFailed(variantAnswered: [false]))
        #expect(RadioStore.regionFailed(variantAnswered: [false, false, false]))
        #expect(!RadioStore.regionFailed(variantAnswered: [false, true]), "one answer was not enough")
        #expect(!RadioStore.regionFailed(variantAnswered: [true]))
    }

    /// In a list section the failure reads like the empty text beside it
    /// ("No playlists yet."): body size, leading, Retry at the end. The small
    /// centred line stays for the places below rows already read. Which
    /// surface takes which form is `EdgeFenceTests`.
    @MainActor
    @Test("in a list section a load error stands in the form of the empty line beside it, not as a small line in the middle")
    func aFailureInAListReadsLikeItsEmptyText() throws {
        #expect(LoadFailedView.rowStacks(accessibilitySize: true) && !LoadFailedView.rowStacks(accessibilitySize: false),
                "Retry does not move under the sentence at an accessibility size")
        // The sentence as a plain bar, so its place and size can be read.
        let bar = "████"
        func ink(_ form: LoadFailedView.Form) throws -> CGRect {
            let view = LoadFailedView(form: form, sentence: Text(verbatim: bar)) {}
            let picture = try ViewPicture(view.background(.white).environment(\.colorScheme, .light), width: 340)
            // The bar is the one thing drawn in the left two thirds.
            return try #require(picture.box { $0.red < 200 && $0.distance(to: ViewPicture.Pixel(red: $0.red, green: $0.red, blue: $0.red)) < 12 })
        }
        let row = try ink(.row), line = try ink(.line)
        #expect(row.minX < 4, "the row is not leading: \(row)")
        #expect(line.minX > 20, "the precondition: the line below rows stands in the middle: \(line)")
        #expect(row.height > line.height, "the row is smaller than the empty text beside it")
        func height(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude)).height
        }
        // One letter never wraps, so beside the pill it adds no height.
        let short = Text(verbatim: "█")
        let failure = LoadFailedView(form: .row, sentence: short) {}
        let under = height(short, .accessibility3) + height(RetryPill {}, .accessibility3)
        #expect(height(failure, .accessibility3) >= under, "at an accessibility size Retry stands beside its sentence")
        #expect(height(failure, .large) < height(short, .large) + height(RetryPill {}, .large), "at the usual size Retry stands under it")
    }

    /// A playlist the source answers with no song is empty, not broken: its
    /// page says "No tracks" with a sentence of its own and offers no retry.
    /// The failure stays for a load that threw (`EdgeFenceTests`).
    @Test("an empty playlist says No tracks and offers no retry, an empty album does")
    func anEmptyPlaylistIsNotAFailure() {
        let playlist = MusicAlbumView.emptyWording(isPlaylist: true)
        #expect(playlist.sentence.key == "This playlist has no tracks yet.")
        #expect(!playlist.offersRetry)
        let album = MusicAlbumView.emptyWording(isPlaylist: false)
        #expect(album.sentence.key == "The source answered without any audio track for this item.")
        #expect(album.offersRetry)
    }
}
#endif
