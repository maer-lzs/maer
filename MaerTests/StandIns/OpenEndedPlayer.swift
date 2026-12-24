// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Synchronization

/// A file that is ready and stands where the case puts it. It names its
/// length only when the case gives one: a stream sent without its size, and
/// a station, name none, and no file made by a case is like that.
final class OpenEndedItem: AVPlayerItem {
    private nonisolated let place: Mutex<Double>
    private nonisolated let length: Double?

    init(at place: Double, length: Double? = nil) {
        self.place = Mutex(place)
        self.length = length
        super.init(asset: AVURLAsset(url: URL(fileURLWithPath: "/dev/null")), automaticallyLoadedAssetKeys: nil)
    }

    nonisolated func stands(at seconds: Double) { place.withLock { $0 = seconds } }

    nonisolated override var status: AVPlayerItem.Status { .readyToPlay }
    nonisolated override var duration: CMTime {
        length.map { CMTime(seconds: $0, preferredTimescale: 1000) } ?? .indefinite
    }
    nonisolated override func currentTime() -> CMTime {
        CMTime(seconds: place.withLock { $0 }, preferredTimescale: 1000)
    }
}

/// An engine that plays such a file: every jump lands at once and is noted,
/// and its clock runs only when the case calls it (`clockCalled`).
nonisolated final class OpenEndedPlayer: AVQueuePlayer {
    private let file: OpenEndedItem
    private let landed = Mutex<[Double]>([])

    init(_ file: OpenEndedItem) {
        self.file = file
        super.init()
    }

    /// Where the jumps went, in order.
    var jumps: [Double] { landed.withLock { $0 } }

    override var currentItem: AVPlayerItem? { file }

    override func seek(to time: CMTime, completionHandler: @escaping @Sendable (Bool) -> Void) {
        file.stands(at: time.seconds)
        landed.withLock { $0.append(time.seconds) }
        completionHandler(true)
    }

    /// The model asks this for the observer it hung on the engine before.
    override func removeTimeObserver(_ observer: Any) {}
}
#endif
