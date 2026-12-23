// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import AVFoundation
import SwiftUI
@testable import Maer

/// The sound surfaces: the player's sheet for the connected device, the
/// default and every device in the settings, one choice for all three.
struct SoundSurfaceTests {
    private static func route(_ type: String, _ uid: String, _ name: String) -> SoundRoute {
        SoundRoute(portType: type, uid: uid, name: name)
    }

    @Test("a car is named CarPlay with its name, every other device by the name the system gives")
    func theNameOfADevice() {
        #expect(SoundSurface.carPortType == AVAudioSession.Port.carAudio.rawValue, "the port type of CarPlay moved")
        #expect(SoundSurface.deviceName(Self.route(AVAudioSession.Port.carAudio.rawValue, "c1", "Golf")) == .car("Golf"))
        #expect(SoundSurface.deviceName(Self.route(AVAudioSession.Port.bluetoothA2DP.rawValue, "b1", "Phonak")) == .plain("Phonak"))
    }

    @Test("the summary of a setting as a table: none follows the default, off, a preset, a raised gain")
    func theSummaryAsATable() {
        #expect(SoundSurface.summary(nil) == .followsDefault)
        #expect(SoundSurface.summary(.off) == .off)
        #expect(SoundSurface.summary(SoundSetting(presetID: "speech", gain: 1)) == .preset(id: "speech", strength: nil, gainPercent: nil))
        #expect(SoundSurface.summary(SoundSetting(presetID: "off", gain: 1.5)) == .preset(id: "off", strength: nil, gainPercent: 150))
        #expect(SoundSurface.summary(SoundSetting(presetID: "unknown", gain: 1)) == .off, "an unknown preset reads as off")
    }

    @Test("a station is always blocked, a title only once the filter found no audio track or could not read them")
    func whereTheFilterCannotWork() {
        #expect(SoundSurface.block(isRadio: true, lastAttach: nil) == .station)
        #expect(SoundSurface.block(isRadio: false, lastAttach: nil) == nil)
        #expect(SoundSurface.block(isRadio: false, lastAttach: .hung) == nil)
        #expect(SoundSurface.block(isRadio: false, lastAttach: .noAudioTrack) == .convertedStream)
        #expect(SoundSurface.block(isRadio: false, lastAttach: .tracksNotRead(reason: "x")) == .tracksUnread,
                "tracks that could not be read are no measured conversion")
        #expect(SoundSurface.block(isRadio: false, lastAttach: .alreadyHung) == nil)
        #expect(SoundSurface.Block.station.locks && SoundSurface.Block.convertedStream.locks)
        #expect(!SoundSurface.Block.tracksUnread.locks, "unread tracks lock a choice that still applies to the next title")
        // The button shows what works on the title now.
        let speech = SoundSetting(presetID: "speech", gain: 1)
        #expect(SoundSurface.isActive(speech, block: nil))
        #expect(!SoundSurface.isActive(.off, block: nil))
        for block in [SoundSurface.Block.station, .convertedStream, .tracksUnread] {
            #expect(!SoundSurface.isActive(speech, block: block), "the button lights up while nothing works: \(block)")
        }
    }

    @Test("a tap on Off takes the gain back to 100 percent, every other preset keeps it")
    func offResetsTheGain() {
        let boosted = SoundSetting(presetID: "speech", gain: 1.6)
        #expect(SoundSurface.choosing(preset: "off", in: boosted) == .off)
        #expect(SoundSurface.choosing(preset: "louder", in: boosted) == SoundSetting(presetID: "louder", gain: 1.6))
        #expect(SoundSurface.choosing(preset: "unknown", in: boosted) == .off, "an unknown preset reads as Off")
        // Off with a gain pushed up again stays, and its row says so.
        let offBoosted = SoundSetting(presetID: "off", gain: 1.4)
        #expect(SoundSurface.summary(offBoosted) == .preset(id: "off", strength: nil, gainPercent: 140))
    }

    @Test("the gain runs from 100 to 200 percent, held at both ends")
    func theGainSteps() {
        #expect(SoundSurface.gainPercent(1) == 100)
        #expect(SoundSurface.gainPercent(1.5) == 150)
        #expect(SoundSurface.gainPercent(3) == 200)
        #expect(SoundSurface.gainPercent(.nan) == 100)
        #expect(SoundSurface.gain(percent: 50) == 1)
        #expect(SoundSurface.gain(percent: 175) == 1.75)
        #expect(SoundSurface.gain(percent: 173.4) == 1.75, "a position between two steps takes the nearer")
        #expect(SoundSurface.gain(percent: 400) == SoundSetting.gainLimit)
        #expect(SoundSurface.gain(percent: .nan) == 1)
    }

    @Test("the player's choice goes to the connected device, or to the default without a route; a device's page sets or clears its own")
    func theEditsOfTheBook() {
        let car = Self.route("CarAudio", "c1", "Golf")
        let speech = SoundSetting(presetID: "speech", gain: 1.2)
        let byPlayer = SoundBookEdit.choosing(speech, for: car, in: SoundBook())
        #expect(byPlayer.setting(for: car) == speech)
        #expect(byPlayer.fallback == .off, "the player's choice for a device moved the default")
        let noRoute = SoundBookEdit.choosing(speech, for: nil, in: SoundBook())
        #expect(noRoute.fallback == speech && noRoute.devices.isEmpty)
        let cleared = SoundBookEdit.choosing(nil, forDevice: car.key, in: byPlayer)
        #expect(cleared.devices.count == 1 && cleared.setting(for: car) == .off, "a cleared device does not follow the default")
        let louder = SoundBookEdit.defaulting(SoundSetting(presetID: "louder", gain: 1), in: cleared)
        #expect(louder.setting(for: car).presetID == "louder", "a device without its own setting does not follow the default")
        #expect(SoundBookEdit.choosing(speech, forDevice: "unknown", in: SoundBook()) == SoundBook(),
                "a page of a device no longer in the book added it")
    }

    /// A page of the settings holds its own copy of the book. A device
    /// noted while the page was open is not in that copy and stays. The
    /// title that runs sounds the new way at once.
    @Test("a settings page edits the book as it stands now, shows what it kept, and the running player takes it", .ownStores)
    @MainActor
    func oneChoiceForThreePlaces() async throws {
        let car = Self.route("CarAudio", "c1", "Golf")
        @MainActor final class Page { var book = SoundBook() }
        let page = Page()
        AppStorageKeys.soundBookValue = SoundBookEdit.choosing(SoundSetting(presetID: "louder", gain: 1), for: car, in: SoundBook())
        let speech = SoundSetting(presetID: "speech", gain: 1)
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator()
        let model = try await host.player("sound-\(UUID().uuidString)")
        defer { model.stop() }
        coordinator._testAdopt(model)
        #expect(model.soundSetting == .off, "the precondition: the default does nothing yet")
        SoundSettingsWrite.save({ SoundBookEdit.defaulting(speech, in: $0) }, into: Binding(get: { page.book }, set: { page.book = $0 }),
                                coordinator: coordinator)
        #expect(model.soundSetting == speech, "the running player keeps the sound from before")
        let kept = AppStorageKeys.soundBookValue
        #expect(kept.fallback == speech)
        #expect(kept.setting(for: car).presetID == "louder", "the page wrote its own copy over a device noted meanwhile")
        #expect(page.book == kept, "the page shows another book than the one kept")
    }
}
#endif
