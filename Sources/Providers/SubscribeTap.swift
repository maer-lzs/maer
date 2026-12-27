// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What one subscribe tap of the person did (`PodcastSubscribeBadge.subscribe`),
/// and whether the subscription took the show over. Only a subscription that
/// stands takes it over: then the browsed episodes of the feed step aside for
/// the subscription stock. A tap that subscribed nothing forgets nothing; the
/// remembered episodes the person heard without a subscription carry the
/// names of their positions, and losing them on a failed tap left nameless
/// positions behind.
enum SubscribeTap: Equatable {
    /// Subscribed here (also while Audiobookshelf was unread, noted) or on
    /// the server.
    case subscribed
    /// Audiobookshelf holds the show: the server's episodes answer, bridged
    /// to the feed's ids, so the browsed half steps aside as for a
    /// subscription.
    case heldOnServer
    /// Audiobookshelf could not be read and nothing was subscribed; the
    /// notice host says it (`serverUnreadNotice`).
    case setOut
    /// Nothing subscribed: the server refused or the feed did not load.
    case failed(sentence: String)
    /// Nothing subscribed: the feed does not load over a secure connection,
    /// and the sentence says so.
    case notReached(sentence: String)
    /// Nothing subscribed: the address counts as a show followed here that
    /// is another feed (`PodcastSubscriptions.keptApart`).
    case alreadyHeld(sentence: String)

    /// The headline of the notice that says a tap subscribed nothing: an
    /// address that counts as a followed show is no failure, it says it is
    /// followed already.
    static func failureTitle(alreadyHeld: Bool) -> String {
        alreadyHeld ? String(localized: "Already subscribed") : String(localized: "Subscribe failed")
    }

    /// The answer of the local branch.
    static func local(_ answer: PodcastSubscriptions.LocalSubscription) -> SubscribeTap {
        switch answer {
        case .subscribed, .subscribedUnchecked: .subscribed
        case .onServer: .heldOnServer
        case .setOut: .setOut
        case .notSubscribed: .failed(sentence: String(localized: "This podcast could not be loaded. Try again later."))
        case .notReached(let sentence): .notReached(sentence: sentence)
        case .keptApart(let title): .alreadyHeld(sentence: PodcastSubscriptions.keptApartSentence(title))
        case .accountChanged: .failed(sentence: PodcastSubscriptions.accountChangedSentence)
        }
    }

    /// The answer of the server branch: `subscribeOnServer` hands back the
    /// reason when it failed, nil when the show stands.
    static func server(failure: String?) -> SubscribeTap {
        failure.map { .failed(sentence: $0) } ?? .subscribed
    }
}

/// What the page of a catalog title says of its feed followed on this
/// device alone: whether it stands, and why it was not subscribed.
struct LocalFeedMark: Equatable {
    var subscribed = false
    /// The sentence beside the menu.
    var refusal: String?

    /// The mark after an answer of the door. A show Audiobookshelf holds is
    /// refused with that sentence, and an unread server says so.
    func after(_ answer: PodcastSubscriptions.LocalSubscription) -> LocalFeedMark {
        var mark = self
        switch answer {
        case .subscribed, .subscribedUnchecked:
            mark.subscribed = true
            mark.refusal = nil
        case .onServer:
            mark.refusal = String(localized: "Subscribed on Audiobookshelf")
        case .setOut:
            mark.refusal = String(localized: "Audiobookshelf could not be read, so shows that may be subscribed there were not added here. Try again when the server is reachable.")
        case .notSubscribed:
            mark.subscribed = false
            mark.refusal = String(localized: "This podcast could not be loaded. Try again later.")
        case .notReached(let sentence):
            mark.subscribed = false
            mark.refusal = sentence
        case .keptApart(let title):
            mark.subscribed = false
            mark.refusal = PodcastSubscriptions.keptApartSentence(title)
        case .accountChanged:
            mark.subscribed = false
            mark.refusal = PodcastSubscriptions.accountChangedSentence
        }
        return mark
    }
}

extension SubscribeTap {
    /// THE subscribe of a tap of the person, for every button and the add by
    /// address: on Audiobookshelf when the rule sends the feed there
    /// (`FeedSubscribeWay.goesToServer`), else here through the door of the
    /// local subscriptions. `onServer` says which way it went. The server,
    /// its read, the rule and the local door are a witness's to replace.
    @MainActor
    static func subscribe(_ feedURL: String,
                          server: any SubscriptionMirrorServer = ABSPodcastProvider.shared,
                          read: () async -> Void = { await PodcastShowSources.readAbsShows() },
                          goesToServer: (String) -> Bool = { FeedSubscribeWay.goesToServer($0) },
                          here: (String) async -> PodcastSubscriptions.LocalSubscription = {
                              await PodcastSubscriptions.shared.subscribeUnlessOnServer(urlString: $0)
                          }) async -> (tap: SubscribeTap, onServer: Bool) {
        // Server or here is chosen on `hasPodcasts`, which only a read of
        // the server sets: read first, or a cold start subscribes here what
        // the person wants on the server.
        // The tap is the account's that is signed in at the tap.
        let round = AccountRound(.audiobookshelf)
        await read()
        guard round.holds else { return (.local(.accountChanged), false) }
        if server.hasPodcasts, goesToServer(feedURL) {
            return (.server(failure: await server.subscribeOnServer(feedURL: feedURL, coverURL: nil, autoDownload: true)), true)
        }
        return (.local(await here(feedURL)), false)
    }
}
