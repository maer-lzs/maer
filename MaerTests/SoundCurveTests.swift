// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The curve of the effects sheet: what each setting does to the audio
/// track, from the player's own chain, and the same in words.
struct SoundCurveTests {
    static func setting(_ preset: String, percent: Double = 100) -> SoundSetting {
        SoundSetting(presetID: preset, gain: SoundSurface.gain(percent: percent))
    }

    @Test("Original is flat, the boost lifts the whole curve by its decibels, and each band shows at its centre")
    func theCurveReadsTheChain() {
        for frequency in SoundCurve.frequencies(count: 40) {
            #expect(abs(SoundCurve.decibels(Self.setting("off"), at: frequency)) < 0.001, "Original moves \(frequency) Hz")
            #expect(abs(SoundCurve.decibels(Self.setting("off", percent: 200), at: frequency) - 20 * log10(2)) < 0.001)
        }
        // At a band's centre the curve carries that band's gain, give or
        // take what the neighbouring bands add.
        for preset in SoundPresets.all where !preset.isFlat {
            for (center, gain) in zip(SoundPresets.bandCenters, preset.bandGainsDB) {
                let shown = SoundCurve.decibels(Self.setting(preset.id), at: center)
                #expect(abs(shown - gain) < 1.6, "\(preset.id) at \(center) Hz shows \(shown) dB for a band of \(gain) dB")
            }
        }
        // The extremes stay inside the drawn range.
        for preset in SoundPresets.all {
            for (gain, strength) in [(1.0, 4), (2.0, 4), (2.0, 1)] {
                let curve = SoundCurve.curve(SoundSetting(presetID: preset.id, gain: gain, strength: strength), count: 200)
                #expect(curve.allSatisfy { $0 >= SoundCurve.floorDB && $0 <= SoundCurve.ceilingDB },
                        "\(preset.id) at strength \(strength) and gain \(gain) leaves the drawing")
            }
        }
        #expect(SoundCurve.frequencies(count: 3).map { $0.rounded() } == [20, 632, 20_000])
    }

    /// The filter of the player itself, fed with sines: what comes out is
    /// what the curve shows, at the preset's own strength and at the top one.
    @Test("the curve shows what the player's filter does to a tone", arguments: SoundPresets.all.map(\.id), [1, 4])
    func oneFormula(preset: String, strength: Int) {
        let setting = SoundSetting(presetID: preset, gain: 1, strength: strength)
        for frequency in [60.0, 1_000, 3_600, 10_000] {
            let rate = SoundCurve.sampleRate, count = Int(rate)
            // Quiet enough that the limiter has nothing to do.
            var samples = (0..<count).map { Float(0.01 * sin(2 * .pi * frequency * Double($0) / rate)) }
            func level(_ part: ArraySlice<Float>) -> Double { sqrt(part.reduce(0) { $0 + Double($1) * Double($1) } / Double(part.count)) }
            // The second half: the filter has settled.
            let before = level(samples[(count / 2)...])
            SoundChain(setting: setting, sampleRate: rate, channels: 1).process(&samples, count: count, stride: 1, channel: 0)
            let heard = 20 * log10(level(samples[(count / 2)...]) / before)
            let shown = SoundCurve.decibels(setting, at: frequency)
            #expect(abs(heard - shown) < 0.2, "\(preset) at strength \(strength), \(frequency) Hz: heard \(heard) dB, shown \(shown) dB")
        }
    }

    @Test("the setting in words: bass, voice and treble as moved, then the boost; Original says the sound is unchanged")
    func theWords() {
        #expect(SoundCurve.changes(Self.setting("speech")) == [.lowered(.bass), .raised(.voice)])
        #expect(SoundCurve.changes(Self.setting("oldRecordings")) == [.lowered(.bass), .raised(.voice), .lowered(.treble)])
        #expect(SoundCurve.changes(Self.setting("louder")) == [.raised(.bass), .raised(.treble)])
        #expect(SoundCurve.changes(Self.setting("off", percent: 140)) == [.louder(percent: 140)])
        #expect(SoundCurve.changes(Self.setting("off")).isEmpty)
        #expect(SoundCurveView.words([]) == String(localized: "Sound unchanged"))
    }

    @Test("the light ground lifts a dark cover colour in its tone, keeps a grey grey, and white text always reads on it")
    func theLiftedGround() {
        func contrast(_ c: [Double]) -> Double { TextContrast.againstWhite(red: c[0], green: c[1], blue: c[2]) }
        let darkTeal = [0.05, 0.18, 0.2, 1.0]
        let lifted = PlayerGround.lifted(darkTeal)
        let (h0, s0, v0) = PlayerGround.hsv(darkTeal[0], darkTeal[1], darkTeal[2])
        let (h1, s1, v1) = PlayerGround.hsv(lifted[0], lifted[1], lifted[2])
        #expect(abs(h0 - h1) < 0.01, "the tone changed")
        #expect(s1 > s0 && v1 > v0, "a dark teal is not clearer: \(lifted)")
        #expect(contrast(lifted) >= TextContrast.readable - 0.01)
        let grey = PlayerGround.lifted([0.2, 0.2, 0.2, 1])
        #expect(abs(grey[0] - grey[1]) < 0.001 && abs(grey[1] - grey[2]) < 0.001, "a grey took a colour")
        for colour in [[1.0, 0.9, 0.2, 1], [0.9, 0.1, 0.1, 1], [0.0, 0.0, 0.0, 1], [1.0, 1.0, 1.0, 1]] {
            #expect(contrast(PlayerGround.lifted(colour)) >= TextContrast.readable - 0.01, "white does not read on \(colour)")
        }
        // The two conversions are each other's inverse.
        let (h, s, v) = PlayerGround.hsv(0.3, 0.6, 0.9)
        let back = PlayerGround.rgb(h, s, v)
        #expect(abs(back.0 - 0.3) < 1e-9 && abs(back.1 - 0.6) < 1e-9 && abs(back.2 - 0.9) < 1e-9)
    }

    @Test("the strength multiplies the preset's bands 1, 1.5, 2, 2.5; a setting stored without it reads as 1")
    func theStrength() throws {
        #expect(SoundSetting.strengths.map(SoundSetting.factor) == [1, 1.5, 2, 2.5])
        #expect(SoundSetting.factor(0) == 1 && SoundSetting.factor(9) == 2.5, "a strength outside the steps is held at the nearest")
        var speech = Self.setting("speech")
        #expect(speech.shapedPreset.bandGainsDB == [-4, -2, 2, 4, 1])
        speech.strength = 4
        #expect(speech.shapedPreset.bandGainsDB == [-10, -5, 5, 10, 2.5])
        // The curve follows the strength: at the voice band four steps lift about 2.5 times as much.
        let gentle = SoundCurve.decibels(Self.setting("speech"), at: 3600)
        #expect(abs(SoundCurve.decibels(speech, at: 3600) - gentle * 2.5) < 0.6)
        #expect(SoundCurve.changes(SoundSetting(presetID: "louder", gain: 1, strength: 4))
                == [.raised(.bass), .raised(.voice), .raised(.treble)], "a band lifted past the threshold at a higher strength is named")
        // Original stays flat at any strength.
        #expect(SoundSetting(presetID: "off", gain: 1, strength: 4).isOff)
        let stored = try JSONDecoder().decode(SoundSetting.self, from: Data(#"{"presetID":"speech","gain":1.2}"#.utf8))
        #expect(stored.strength == 1 && stored.presetID == "speech" && stored.gain == 1.2)
        let again = try JSONDecoder().decode(SoundSetting.self, from: JSONEncoder().encode(speech))
        #expect(again == speech)
        #expect(SoundSurface.summary(speech) == .preset(id: "speech", strength: 4, gainPercent: nil))
        #expect(SoundSurface.summary(SoundSetting(presetID: "off", gain: 1.4, strength: 3)) == .preset(id: "off", strength: nil, gainPercent: 140))
    }

    @Test("the presets carry the names used elsewhere, the flat position is called Original")
    func theSurfaces() {
        #expect(SoundPresetName.name("speech") == "Spoken Word")
        #expect(SoundPresetName.name("oldRecordings") == "Old Recordings")
        #expect(SoundPresetName.name("louder") == "Fuller")
        #expect(SoundPresetName.name("off") == "Original")
        #expect(SoundPresets.all.count == 4, "a new preset needs its name here")
    }
}
#endif
