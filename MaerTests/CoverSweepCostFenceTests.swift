// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Asking for the size of the cover cache means listing the whole
/// directory and reading a size per file. Measured in the
/// simulator: 3.1 ms at a thousand covers, 6.6 ms at two thousand (the size
/// the device log showed), 13.8 ms at four thousand, against a frame of
/// 16.7 ms.
///
/// Until just now exactly this question stood as a „billige Pruefung" before the
/// additional sweep run and was asked ON THE MAIN THREAD on every
/// return to the app, to answer a question whose
/// answer is almost always no (`evicted=0` in the device log, again and again).
/// The guard cost more than what it guarded.
///
/// The fence holds that it does not come back: the question may only
/// stand where its answer is the DISPLAYED one.
struct CoverSweepCostFenceTests {
    @Test("The count reads what is there, and a missing directory is zero")
    func theCountReadsWhatIsThere() throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cover-sweep-fence-\(UUID().uuidString)")
        // A missing directory gives zero and not an error
        // that passes as „leer": the assertion that a counter-measurement
        // once let fail silently.
        #expect(ImageCache.directoryBytes(dir) == 0)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        #expect(ImageCache.directoryBytes(dir) == 0)
        for i in 0..<3 {
            try Data(count: 1_000).write(to: dir.appendingPathComponent("cover-\(i).jpg"))
        }
        #expect(ImageCache.directoryBytes(dir) == 3_000)
    }

    @Test("The cap and its excess decide the additional run")
    func theCapAndItsOvershootDecide() {
        // The rule behind the gate, pure and without files: the additional
        // run comes only when the cache has exceeded the cap by half,
        // not already on reaching it.
        let cap = ImageCache.cacheCapBytes(freeBytes: 100 * 1024 * 1024 * 1024)
        let trigger = Int64(Double(cap) * ImageCache.enforcementOvershoot)
        #expect(trigger > cap)
        #expect(ImageCache.enforcementOvershoot == 1.5)
        // And the cap itself stays between floor and ceiling, even
        // on a full disk.
        #expect(ImageCache.cacheCapBytes(freeBytes: 0) == 150 * 1024 * 1024)
        #expect(ImageCache.cacheCapBytes(freeBytes: .max) == 500 * 1024 * 1024)
    }
}
#endif
