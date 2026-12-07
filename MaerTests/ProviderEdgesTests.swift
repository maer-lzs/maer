// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 6, points 1, 2, 3 and 7: numbers from outside that stop the app,
/// and the block mark of a feed. A crash is not run: the witness stands at
/// the pure rule, and at the source that each way asks it.
@Suite(.serialized)
struct ProviderEdgesTests {
    @Test("point 1: a foreign duration that cannot be counted is no duration, and the push counts its total whole")
    func aForeignDurationIsCounted() {
        #expect(UsableDuration.of(1800) == 1800)
        #expect(UsableDuration.of(0) == nil && UsableDuration.of(nil) == nil && UsableDuration.of(-3) == nil)
        #expect(UsableDuration.of(.infinity) == nil, "an infinite duration becomes the episode's duration")
        #expect(UsableDuration.of(.nan) == nil, "a duration that is no number becomes the episode's duration")
        #expect(GPodderPushRules.total(1800.7) == 1800, "the push's total is not the duration's whole seconds")
        #expect(GPodderPushRules.total(.infinity) == 0 && GPodderPushRules.total(.nan) == 0)
    }

    @Test("point 1: the import, the adoption and the push ask the rules", .needsTheSources)
    func theWaysAskTheDurationRules() throws {
        #expect(try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastImport.swift").contains("UsableDuration.of("),
                "the import takes a foreign duration as it is")
        #expect(try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptions.swift").contains("UsableDuration.of("),
                "the adoption takes a foreign duration as it is")
        let push = try FetchAnswerTests.squeezedSource("Sources/Networking/GPodderSync.swift")
        #expect(push.contains("GPodderPushRules.total(") && !push.contains("Int(entry.duration)"),
                "the push counts the duration with Int(), which stops the app at infinity")
    }

    @Test("point 2: a body JSON cannot carry throws instead of stopping the app")
    func aBodyWithoutANumberThrows() throws {
        #expect(throws: (any Error).self) { _ = try APIClient.jsonBody(["currentTime": Double.nan]) }
        let data = try APIClient.jsonBody(["currentTime": 12.5])
        let back = try JSONSerialization.jsonObject(with: data) as? [String: Double]
        #expect(back == ["currentTime": 12.5], "a body that JSON carries does not come back")
    }

    /// Not only the client: every place that makes JSON bytes from an
    /// object stops the app at a number JSON cannot carry, and a `try?`
    /// does not catch the exception. One rule for all, `JSONBody`.
    @Test("point 2: every JSON made from an object goes through the one rule", .needsTheSources)
    func everyBodyAsksTheRule() throws {
        var free: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let count = try SourceTree.text(file).components(separatedBy: "JSONSerialization.data(withJSONObject:").count - 1
            if count > 0 { free[file.lastPathComponent] = count }
        }
        #expect(free == ["JSONBody.swift": 1], "JSON is made without the rule: \(free)")
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/APIClient.swift")
        #expect(client.contains("JSONBody.data("), "the client makes its bodies without the rule")
    }

    @Test("point 3: the page count of a catalog is bounded for any total the server reports")
    func thePageCountIsBounded() {
        #expect(CatalogShuffle.pageCount(total: 100, pageSize: 32) == 4)
        #expect(CatalogShuffle.pageCount(total: 0, pageSize: 32) == 1)
        #expect(CatalogShuffle.pageCount(total: -5, pageSize: 32) == 1)
        #expect(CatalogShuffle.pageCount(total: .max, pageSize: 32) == Int.max / 32 + 1, "a total near the end of Int stops the app")
    }

    @Test("point 3: the shuffle asks the rule", .needsTheSources)
    func theShuffleAsksThePageCount() throws {
        let shuffle = try FetchAnswerTests.squeezedSource("Sources/Providers/CatalogShuffle.swift")
        #expect(shuffle.contains("Self.pageCount(total:") && !shuffle.contains("+ gutenbergPageSize - 1"),
                "the shuffle adds to the total without a bound")
    }

    @Test("point 7: a feed's block mark is noted with access only and cleared by a whole free read")
    func theBlockMarkFollowsTheFeed() {
        #expect(FeedBlockMark.after(blocked: true, withAccess: true, read: true) == .note)
        #expect(FeedBlockMark.after(blocked: true, withAccess: false, read: true) == .keep,
                "a preview or a shared link notes the block for the account")
        #expect(FeedBlockMark.after(blocked: false, withAccess: true, read: true) == .clear,
                "a free feed keeps its block mark for ever")
        #expect(FeedBlockMark.after(blocked: false, withAccess: true, read: false) == .keep,
                "a feed that did not read clears its mark")
        #expect(FeedBlockMark.after(blocked: false, withAccess: false, read: true) == .keep)
    }

    @Test("point 7: the fetch asks the rule and a clear has a way", .needsTheSources)
    func theFetchAsksTheBlockRule() throws {
        let subs = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptions.swift")
        #expect(subs.contains("FeedBlockMark.after("), "the fetch notes the block whatever sent it")
        #expect(subs.contains("func clearFeedBlocked("), "the block mark has no way out")
    }
}
#endif
