#if canImport(UIKit)
import SwiftUI
import XCTest
@testable import FerbDesign

/// The listening shape (the owner's Silk, research/VOICE.md in his lab; Android: VoiceSilkTest): the measuring with
/// made-up tones (the lab's --voice-test), stillness in silence, and Silk's draw time off device.
@MainActor
final class VoiceSilkTests: XCTestCase {
    /// One second of a sine at `hz` whose RMS is `dbfs`, at 48 kHz.
    private func tone(_ hz: Double, dbfs: Double = -29, rate: Double = 48_000) -> [Float] {
        let amplitude = pow(10, dbfs / 20) * 2.0.squareRoot()
        return (0..<Int(rate)).map { Float(amplitude * sin(2 * .pi * hz * Double($0) / rate)) }
    }

    /// A −29 dBFS tone in each band reads about 0.66 loudness and lights only its own band (VOICE.md: "--voice-test
    /// shows a −29 dBFS tone in each band reading 0.66 loudness and lighting only its own band").
    // decision: APP-1161, APP-1172
    func testAToneInEachBandLightsOnlyItsOwnBand() {
        for (band, hz) in [160.0, 375, 750, 1_500, 3_000, 6_000].enumerated() {
            let meter = VoiceMeter(sampleRate: 48_000)
            let samples = tone(hz)
            let frames = samples.withUnsafeBufferPointer { meter.take($0) }
            XCTAssertEqual(frames.count, 50, "one frame a 20 ms block")
            guard let last = frames.last else { return XCTFail("no frame") }
            XCTAssertEqual(last.level, 0.66, accuracy: 0.03, "\(hz) Hz: loudness")
            XCTAssertGreaterThan(last.bands[band], 0.5, "\(hz) Hz lights its own band")
            for other in 0..<6 where other != band {
                XCTAssertLessThan(last.bands[other], 0.25, "\(hz) Hz leaves band \(other) dark")
            }
        }
    }

    /// Silence is nothing at all, and the frames keep the last second, newest first, with travel growing only with sound.
    func testSilenceMeasuresNothingAndTravelGrowsOnlyWithSound() {
        let meter = VoiceMeter(sampleRate: 48_000)
        let quiet = [Float](repeating: 0, count: 48_000)
        let frames = quiet.withUnsafeBufferPointer { meter.take($0) }
        XCTAssertTrue(frames.allSatisfy { $0.level == 0 && $0.bands.allSatisfy { $0 == 0 } })
        let still = VoiceSignal.silent.adding(frames)
        XCTAssertEqual(still.frames.count, VoiceSignal.length)
        XCTAssertEqual(still.travel, 0, "no sound, no travel")
        let spoken = still.adding([VoiceFrame(level: 0.5, bands: Array(repeating: 0.5, count: 6))])
        XCTAssertEqual(spoken.frames.first?.level, 0.5, "newest first")
        XCTAssertEqual(spoken.travel, 0.01, accuracy: 1e-9)
        XCTAssertEqual(spoken.frames.count, VoiceSignal.length, "the last second only")
    }

    private func picture(_ signal: VoiceSignal) -> Data? {
        let view = VoiceSilk(signal, height: 24, anchor: .bottom).frame(width: 350, height: 24).padding(20).background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }

    /// No motion without sound: silence a moment later, or after more silent blocks, draws the very same picture (no idle
    /// animation, no clock: the owner's "it should move when voice comes").
    // decision: APP-1161, APP-1172
    func testSilenceDrawsTheSamePictureEveryTime() {
        let now = picture(.silent)
        XCTAssertNotNil(now)
        XCTAssertEqual(picture(VoiceSignal(frames: VoiceSignal.silent.frames, time: 7.3, travel: 0)), now, "time alone moves nothing")
        XCTAssertEqual(picture(VoiceSignal.silent.adding(Array(repeating: .silent, count: 30))), now, "silent blocks move nothing")
        XCTAssertNotEqual(picture(SpokenSample.signal(at: SpokenSample.Moment.phrase)), now, "a voice moves it")
    }

    /// Silk's draw time off device (the simulator's CPU renderer, ImageRenderer): printed for the record, and held under a
    /// loose bound so a runaway sum shows. A phone's GPU frame time needs a device.
    func testSilksDrawTimeOffDevice() {
        let signal = SpokenSample.signal(at: SpokenSample.Moment.phrase)
        let view = VoiceSilk(signal, height: 24, anchor: .bottom).frame(width: 350, height: 24).background(Color.black)
        _ = ImageRenderer(content: view).uiImage
        let runs = 30
        let began = Date()
        for _ in 0..<runs {
            let r = ImageRenderer(content: view)
            r.scale = 3
            _ = r.uiImage
        }
        let each = Date().timeIntervalSince(began) / Double(runs) * 1000
        print("Silk draw time off device: \(String(format: "%.2f", each)) ms a frame (\(runs) runs, scale 3)")
        let fade = VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 40)
            Color.black
        }
        .frame(width: 402, height: 700)
        let fadeBegan = Date()
        for _ in 0..<runs { _ = ImageRenderer(content: fade).uiImage }
        let fadeEach = Date().timeIntervalSince(fadeBegan) / Double(runs) * 1000
        print("The chat's faded strip draw time off device: \(String(format: "%.2f", fadeEach)) ms a frame")
        XCTAssertLessThan(each, 100, "Silk's sums stay small")
    }
}
#endif
