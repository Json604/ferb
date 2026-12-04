import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// The listening shape (VOICE.md, Silk; the owner's "ok its final", 3 December, superseding APP-674): it is drawn from
/// the microphone and moves only with the voice ("it should move when voice comes"). These check the measuring (the
/// kit's VoiceMeter: loudness as FERB measured it, and six bands), the signal the shape draws (still in silence), and
/// where the voice is drawn.
@MainActor
final class VoiceSilkTests: XCTestCase {
    private static let rate = 48_000.0

    /// A sine `seconds` long at `hertz`, `amplitude` peak, as the microphone's tap would deliver it.
    private func tone(_ hertz: Double, amplitude: Float, seconds: Double) -> [Float] {
        (0..<Int(Self.rate * seconds)).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / Self.rate)) }
    }

    private func measure(_ meter: VoiceMeter, _ samples: [Float]) -> [VoiceFrame] {
        samples.withUnsafeBufferPointer { meter.take($0) }
    }

    /// The loudness is FERB's own, kept (VOICE.md "What is measured"): RMS of 20 ms blocks from −50 to −18 dBFS, 30 ms to
    /// rise and 300 ms to let go; it rises fast, falls slower, and settles to still.
    // decision: APP-1161, APP-1172
    func testLoudnessRisesFastFallsSlowerAndSettlesToStill() {
        XCTAssertEqual([VoiceMeter.floor, VoiceMeter.ceiling], [-50, -18])
        XCTAssertEqual([VoiceMeter.attack, VoiceMeter.release], [0.03, 0.3])
        let meter = VoiceMeter(sampleRate: Self.rate)
        let loud = measure(meter, tone(300, amplitude: 0.07, seconds: 0.04))           // about −26 dBFS
        XCTAssertEqual(loud.count, 2, "one frame per 20 ms block")
        let peak = loud.last?.level ?? 0
        let full = (20 * log10(0.07 / 2.0.squareRoot()) + 50) / 32                       // the tone's own loudness
        XCTAssertGreaterThan(peak, full * 0.7)                                         // two blocks reach most of it
        let after = measure(meter, [Float](repeating: 0, count: Int(Self.rate * 0.04)))
        XCTAssertGreaterThan(after.last?.level ?? 0, peak * 0.8)                       // 40 ms of silence keeps most
        let later = measure(meter, [Float](repeating: 0, count: Int(Self.rate * 2)))
        XCTAssertEqual(ListeningSignal.floored(later.last ?? .silent), .silent, "it settles to still")
    }

    /// A quiet tone in one band lights that band and not the others (the lab's --voice-test): the shape can tell a
    /// vowel from an s.
    // decision: APP-1161, APP-1172
    func testEachBandHearsItsOwnSound() {
        for (band, hertz) in [(0, 160.0), (1, 350), (2, 700), (3, 1_400), (4, 2_800), (5, 5_600)] {
            let meter = VoiceMeter(sampleRate: Self.rate)
            let frames = measure(meter, tone(hertz, amplitude: 0.05, seconds: 0.5))      // about −29 dBFS
            let last = try! XCTUnwrap(frames.last)
            XCTAssertEqual(last.level, 0.66, accuracy: 0.05, "\(hertz) Hz: the loudness FERB always showed")
            let loudest = last.bands.indices.max { last.bands[$0] < last.bands[$1] }
            XCTAssertEqual(loudest, band, "\(hertz) Hz lights its own band: \(last.bands)")
        }
    }

    /// Silence changes nothing the shape draws, so nothing is drawn again and no display frame is asked for; the voice
    /// moves it, and the ripples run only as far as there has been voice ("it should move when voice comes"). The
    /// frames are shown at the pace they were spoken, one display frame at a time (VoicePlayout), on a clock the test
    /// moves.
    // decision: APP-1161, APP-1172
    func testTheShapeIsStillInSilenceAndMovesWithTheVoice() {
        var now = 0.0
        let ticker = CountingTicker()
        let listening = ListeningSignal(clock: { now }, ticker: ticker)
        var published = 0
        let watch = listening.objectWillChange.sink { published += 1 }
        defer { watch.cancel() }
        let meter = VoiceMeter(sampleRate: Self.rate)
        /// The frames as the tap brings them: five every 100 ms, the display's frames between.
        func hear(_ samples: [Float]) {
            let frames = measure(meter, samples)
            for start in stride(from: 0, to: frames.count, by: 5) {
                listening.add(Array(frames[start..<min(frames.count, start + 5)]))
                for _ in 0..<6 {
                    now += 1.0 / 60
                    if ticker.running { listening.tick() }
                }
            }
        }
        hear(tone(300, amplitude: 0.0005, seconds: 1))        // a quiet room, about −66 dBFS
        XCTAssertEqual(listening.signal, .silent)
        XCTAssertEqual(published, 0, "a quiet room redraws nothing")
        XCTAssertFalse(ticker.running, "and asks for no display frames")

        var syllables: [Float] = []
        for block in 0..<40 { syllables += tone(300, amplitude: block % 8 < 5 ? 0.07 : 0.002, seconds: 0.02) }
        let before = published
        hear(syllables)
        XCTAssertGreaterThan(published - before, 30, "the voice moves it on the display's frames, not ten times a second")
        XCTAssertGreaterThan(listening.signal.now.level, 0)
        XCTAssertGreaterThan(listening.signal.travel, 0)
        XCTAssertEqual(listening.signal.frames.count, VoiceSignal.length, "the last second, newest first")

        // the level lets go in 300 ms and is silence below the floor after about 1.7 s; a second of frames later,
        // everything the shape draws is still
        hear([Float](repeating: 0, count: Int(Self.rate * 3)))
        let travelled = listening.signal.travel
        let settled = published
        XCTAssertFalse(ticker.running, "still: no display frames")
        hear([Float](repeating: 0, count: Int(Self.rate * 1)))
        XCTAssertEqual(listening.signal.travel, travelled, "the ripples stop with the voice")
        XCTAssertEqual(published, settled, "and silence redraws nothing")
        XCTAssertEqual(listening.signal.frames, VoiceSignal.silent.frames)
    }

    /// The tap's batches (five 20 ms frames at once) are shown one display frame at a time, in order and between
    /// frames, a batch and a frame behind; the shown voice never runs ahead of what was heard, and a late batch holds
    /// it rather than jumping.
    // decision: APP-1172
    func testThePlayoutShowsTheVoiceAtThePaceItWasSpoken() {
        var playout = VoicePlayout()
        let frames = (0..<100).map { SpokenSample.frame(at: 1.6 + Double($0) * VoiceSignal.step) }
        var time = 0.0, last: VoiceSignal?
        var shownTravel: [Double] = []
        var moved = 0, still = 0
        for batch in 0..<20 {
            playout.add(Array(frames[(batch * 5)..<(batch * 5 + 5)]), at: time)
            XCTAssertEqual(playout.delay, 6, "a batch and a frame behind")
            for _ in 0..<6 {
                let shown = playout.signal(at: time)
                if let last, batch > 0 { if shown != last { moved += 1 } else { still += 1 } }
                last = shown
                shownTravel.append(shown.travel)
                time += 1.0 / 60
            }
        }
        XCTAssertGreaterThan(moved, 19 * 6 - 6, "the display's frames move with the voice (\(still) still)")
        XCTAssertEqual(shownTravel, shownTravel.sorted(), "the voice is shown in order, never backwards")
        let heard = frames.reduce(0) { $0 + $1.level * VoiceSignal.step }
        XCTAssertLessThan(shownTravel.last ?? 0, heard, "never ahead of what was heard")
        // the tap is late: the shown voice stops at the newest frame heard, and moves on when the batch comes
        let held = playout.signal(at: time + 1)
        XCTAssertEqual(held.travel, heard, accuracy: 1e-9)
        XCTAssertFalse(playout.moving(at: time + 1))
    }

    /// Where the voice is drawn (VOICE.md "Where Silk goes"): the keys held with the notch closed in the hardware notch
    /// show the drop alone; dictating while the chat shows goes into the composer's field; otherwise the panel.
    // decision: APP-1161, APP-1172
    func testWhereTheVoiceIsDrawn() {
        func place(held: Bool, open: Bool, window: Bool = false, notch: Bool = true, tour: Bool = false) -> ListeningPlace {
            ListeningPlace.choose(held: held, open: open, inWindow: window, inHardwareNotch: notch, tour: tour)
        }
        XCTAssertEqual(place(held: true, open: false), .drop)
        XCTAssertEqual(place(held: true, open: false, notch: false), .panel, "a pill has no housing to grow from")
        XCTAssertEqual(place(held: true, open: false, window: true), .panel)
        XCTAssertEqual(place(held: true, open: true), .composer)
        XCTAssertEqual(place(held: false, open: true), .composer, "the composer's own microphone")
        XCTAssertEqual(place(held: true, open: false, tour: true), .panel, "the tour speaks over the panel")
    }

    /// The light never stops at a straight edge of Silk's own drawing (owner 2026-12-04: "silk's own bounding box"):
    /// at the loudest word, rows near the top of the drawing hold no light, and the haze above the sheets thins out
    /// row by row instead of ending in a step.
    // decision: APP-1172, APP-1176
    func testSilksLightThinsAwayBeforeTheEdgeOfItsDrawing() throws {
        let height: CGFloat = 18, size = CGSize(width: 420, height: 140)
        let signal = SpokenSample.signal(at: SpokenSample.Moment.phrase)
        // the sheets' line 30 points above the foot, the room above them well inside the picture
        let view = VStack(spacing: 0) {
            Spacer(minLength: 0)
            VoiceSilk(signal, height: height, anchor: .bottom).padding(.horizontal, 20)
            Color.clear.frame(height: 30)
        }
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color.black)
            .environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsHigh) / size.height
        func light(_ yPoints: CGFloat) -> Double {
            // the brightest of a few columns around the middle, at that height from the top
            let y = Int(yPoints * scale)
            return (-3...3).map { dx -> Double in
                let c = rep.colorAt(x: rep.pixelsWide / 2 + dx * Int(scale) * 8, y: y)?.usingColorSpace(.deviceRGB)
                return Double(max(c?.redComponent ?? 0, c?.greenComponent ?? 0, c?.blueComponent ?? 0))
            }.max() ?? 0
        }
        let line = size.height - 30
        XCTAssertGreaterThan(light(line - 2), 0.5, "the sheets are lit at the loudest word")
        // the drawing reaches 1.6 heights above the sheets' box; its top rows hold nothing
        let top = line - height - height * 1.6
        XCTAssertLessThan(light(top + 1), 1.0 / 255, "no light at the top edge of Silk's drawing")
        // coming down from the top, the first light there is is faint: it thinned to nothing, it wasn't cut off
        var y = top - 20, first = 0.0
        while y < line - height {
            let now = light(y)
            if now > 0.5 / 255 { first = now; break }
            y += 1 / scale
        }
        XCTAssertLessThan(first, 1.6 / 255, "the haze above the sheets fades out; it doesn't end at an edge")
    }

    /// Holding the keys with the notch closed shows the drop and keeps the chat closed; letting go opens it with the
    /// words in the composer.
    // decision: APP-1161, APP-1172
    func testTheDropShowsWhileTheKeysAreHeldAndTheChatOpensAfter() throws {
        let microphone = HeldVoice()
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("VoiceDrop"), microphone: microphone)
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        XCTAssertFalse(model.expanded)
        model.beginHeldVoice()
        XCTAssertEqual(model.listeningPlace, .drop)
        XCTAssertTrue(model.voiceDropShows)
        XCTAssertFalse(model.expanded, "the chat stays closed while the keys are held")
        XCTAssertTrue(model.surfaceVisible)
        microphone.frames?(SpokenSample.signal(at: SpokenSample.Moment.phrase).frames.reversed())
        XCTAssertGreaterThan(model.voiceSignal.signal.now.level, 0)
        microphone.update?("remind me to call Sam")
        model.finishHeldVoice()
        microphone.completion?(.success("remind me to call Sam"))
        XCTAssertFalse(model.voiceDropShows)
        XCTAssertTrue(model.expanded, "letting go opens the chat with the words")
        XCTAssertEqual(model.session.draft, "remind me to call Sam")
    }

    /// The shapes draw off screen at the lab's sizes, for the owner to compare (FERB_REDESIGN_SHOTS): the panel's row,
    /// the composer's edge, the drop, in silence and while speaking.
    // decision: APP-1161, APP-1172
    func testTheShapesDraw() throws {
        func draw<V: View>(_ view: V, _ size: CGSize, _ name: String) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Color.black).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else { return }
            let folder = URL(fileURLWithPath: dir).appendingPathComponent("voice", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
        }
        let moments: [(String, VoiceSignal)] = [("silent", .silent),
                                                ("the-loudest-word", SpokenSample.signal(at: SpokenSample.Moment.phrase)),
                                                ("a-vowel", SpokenSample.signal(at: SpokenSample.Moment.vowel)),
                                                ("an-s", SpokenSample.signal(at: SpokenSample.Moment.hiss))]
        for (name, signal) in moments {
            try draw(VoiceSilk(signal, height: 46).padding(.horizontal, 34 + 24), CGSize(width: 440, height: 120),
                     "voice.silk--\(name).png")
            try draw(ZStack(alignment: .bottom) {
                Color(white: 0.08)
                VoiceSilk(signal, height: 18, anchor: .bottom).padding(.horizontal, 8).opacity(0.85)
                Text("find my notes about the launch").ink(.body).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Space.m).frame(maxHeight: .infinity)
            }.clipShape(Radius.shape(Radius.control + 2)).padding(20), CGSize(width: 420, height: 78),
                     "voice.places--\(name).png")
            try draw(VoiceDrop(signal), CGSize(width: 300, height: 150), "voice.drop--\(name).png")
        }
        try draw(VoiceSilk(SpokenSample.signal(at: SpokenSample.Moment.phrase), height: 46).padding(.horizontal, 58)
                    .environment(\.forcedReduceMotion, true), CGSize(width: 440, height: 120), "voice.silk--reduce-motion.png")
    }
}

/// Holding the keys "hears" what the test gives it; nothing opens the microphone.
@MainActor
private final class HeldVoice: VoiceCapturing {
    var update: ((String) -> Void)?
    var frames: (([VoiceFrame]) -> Void)?
    var completion: ((Result<String, Error>) -> Void)?

    func start(update: @escaping (String) -> Void, level: @escaping ([VoiceFrame]) -> Void,
               completion: @escaping (Result<String, Error>) -> Void) {
        self.update = update
        self.frames = level
        self.completion = completion
    }

    func finish() {}
    func cancel() { completion = nil }
}

/// Display frames, run by the test.
@MainActor
private final class CountingTicker: FrameTicker {
    var tick: (() -> Void)?
    private(set) var running = false
    func start() { running = true }
    func stop() { running = false }
}
