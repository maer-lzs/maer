// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import UIKit
import WidgetKit

/// Feeds the home-screen "Continue" widget: writes a snapshot (JSON) + cover
/// thumbnail into the App Group container and triggers a widget reload, on
/// state changes only: widget reloads have a system budget, and while
/// playing the widget runs on by itself from the snapshot's steps.
extension PlayerViewModel {
    private static var lastWidgetCoverItemId: String?
    /// The bottom colour of the cover the shared file holds, for the item of
    /// `lastWidgetCoverItemId`.
    private static var lastWidgetCoverTint: [Double]?

    /// How far ahead the widget runs on by itself while playing.
    static let widgetMinutesAhead = 60

    /// Written on state changes (load, play, pause, jump, rate, end) and,
    /// while playing, once before the steps run out: the snapshot carries a
    /// step per minute for the next hour, and the widget shows them by
    /// itself (`WidgetSnapshot.steps`); the tick renews them after
    /// `widgetMinutesAhead` less the margin of `needsRenewal`.
    func updateWidgetSnapshot() {
        guard let item, !awaitsPlace else { return }
        let now = Date().timeIntervalSince1970
        // A live station's duration grows with its position, so it is
        // written as live and never by its length.
        let markedForm = ListeningStore.startedForm(item.id)
        guard var snapshot = WidgetSnapshot.of(
            itemId: item.id,
            title: item.media.metadata?.title ?? "",
            author: item.media.metadata?.authorName,
            kindSymbol: MediaFamily.placeholderSymbol(for: item.id, markedForm: markedForm),
            isLive: isLiveStream,
            source: ContinueBySource.source(for: item.id, markedForm: markedForm),
            heardAtMs: ListeningStore.mark(item.id)?.updatedAtMs,
            position: currentTime, duration: duration, rate: Double(playbackRate), isPlaying: isPlaying, now: now,
            minutesAhead: Self.widgetMinutesAhead, remaining: Self.widgetRemainingText
        ) else { return }
        if Self.lastWidgetCoverItemId == item.id { snapshot.coverTint = Self.lastWidgetCoverTint }
        widgetWrites += 1
        // Only a snapshot with steps needs renewing.
        widgetPlayingSavedAt = snapshot.steps == nil ? nil : now
        snapshot.save()

        // Copy the cover only on a book change (the thumbnail tier is plenty for
        // the widget).
        if Self.coverNeedsRewrite(previous: Self.lastWidgetCoverItemId, current: item.id) {
            let itemId = item.id
            let coverURL = provider.coverURL(forItemId: item.id)
            Task { @MainActor [weak self] in
                var image: UIImage?
                if let coverURL { image = await Artwork.thumbnail(for: coverURL) }
                guard let self else { return }
                // A model that stopped no longer says what the widget shows:
                // the saved snapshot does, its own title or the next one.
                let shown = self.isStopped ? WidgetSnapshot.load()?.itemId : self.item?.id
                guard Self.coverStillWanted(loaded: shown, requested: itemId) else { return }
                let written = Self.writeSharedCover(image?.pngData())
                Self.noteSharedCover(itemId: itemId, image: written ? image : nil)
                WidgetCenter.shared.reloadTimelines(ofKind: "ContinueListeningWidget")
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "ContinueListeningWidget")
    }

    /// Whether a cover loaded for one title may still go into the shared
    /// file: only while that title is loaded. A late cover went in after
    /// another title, and a failed load removed the file of the new one.
    nonisolated static func coverStillWanted(loaded: String?, requested: String) -> Bool {
        loaded == requested
    }

    /// The shared cover file must be rewritten exactly when the
    /// item changes (incl. the first item). Never for the same item.
    static func coverNeedsRewrite(previous: String?, current: String) -> Bool {
        previous != current
    }

    /// The item whose cover the shared file holds after a write attempt: the
    /// new one only when its picture was written, otherwise the mark stays,
    /// so the next update tries again.
    static func coverMark(previous: String?, current: String, written: Bool) -> String? {
        written ? current : previous
    }

    /// Writes the shared cover file, or removes it when there is no picture,
    /// so the widget never shows the previous title's cover under a new one.
    /// True when written.
    @discardableResult
    static func writeSharedCover(_ data: Data?) -> Bool {
        guard let target = WidgetSnapshot.coverURL else { return false }
        do {
            if let data {
                try data.write(to: target, options: .atomic)
                return true
            }
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
        } catch {
            Logger.library.error("WIDGET cover not written: \(FailureReason.of(error), privacy: .public)")
        }
        return false
    }

    /// Write a small cover PNG (from the reliably-loaded lock-screen
    /// artwork) into the shared app-group file the home widget reads, then
    /// refresh it. Dependable across item changes, unlike the
    /// ImageCache-thumbnail path which is often empty right after a switch.
    func refreshSharedCover(from image: UIImage) {
        let thumb = Self.downscaled(image, maxPixel: 300)
        let written = Self.writeSharedCover(thumb.pngData())
        if let itemId = item?.id {
            Self.noteSharedCover(itemId: itemId, image: written ? thumb : nil)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "ContinueListeningWidget")
    }

    /// After a write of the shared cover: the item the file holds, and its
    /// bottom colour into the saved snapshot of that item, so the widget's
    /// gradient follows the cover without computing it. A failed write
    /// (`image` nil) keeps the mark, so the next update tries again.
    private static func noteSharedCover(itemId: String, image: UIImage?) {
        let knownTint = lastWidgetCoverItemId == itemId && lastWidgetCoverTint != nil
        lastWidgetCoverItemId = coverMark(previous: lastWidgetCoverItemId, current: itemId, written: image != nil)
        guard let image, tintNeeded(knownForThisItem: knownTint) else { return }
        lastWidgetCoverTint = CoverColorLoader.bottomComponents(of: image)
        guard var saved = WidgetSnapshot.load(), saved.itemId == itemId else { return }
        saved.coverTint = lastWidgetCoverTint
        saved.save()
    }

    /// Whether the bottom colour of a written cover is computed: not when
    /// the file already holds this title with its colour. The thumbnail way
    /// and the lock screen way both write it, and each computed the colour
    /// on the main actor, twice per title.
    nonisolated static func tintNeeded(knownForThisItem: Bool) -> Bool { !knownForThisItem }

    /// Aspect-preserving downscale so the shared cover PNG stays small.
    nonisolated static func downscaled(_ image: UIImage, maxPixel: CGFloat) -> UIImage {
        let maxSide = max(image.size.width, image.size.height)
        guard maxSide > maxPixel, maxSide > 0 else { return image }
        let scale = maxPixel / maxSide
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: newSize).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// The one duration rule, as everywhere else.
    private static func widgetRemainingText(_ seconds: Double) -> String {
        DurationText.remaining(seconds: seconds)
    }
}
