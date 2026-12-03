import Foundation

// The voice the phone hears, from the owner's lab (~/Desktop/ferb-ui-redesign Sources/FerbKit/Voice.swift, research/
// VOICE.md, "ok its final", 2026-12-03): one 20 ms block of the microphone, the last second of them, and the running
// travel. Nothing here moves on a clock: Silk is a pure function of the signal, so in silence it is still (the owner:
// "it should move when voice comes"). Android: the design module's VoiceSignal.kt, the same numbers.

// MARK: - The signal

/// One 20 ms block of the microphone.
public struct VoiceFrame: Equatable, Sendable {
    /// How loud, 0…1: RMS mapped from −50 dBFS (0) to −18 dBFS (1), as today (today's measuring).
    public var level: Double
    /// The same loudness in six bands, low to high: 80–250 Hz, 250–500, 500–1k, 1–2k, 2–4k, 4–8k. Each 0…1.
    public var bands: [Double]

    public init(level: Double, bands: [Double]) {
        self.level = level
        self.bands = bands
    }

    public static let silent = VoiceFrame(level: 0, bands: Array(repeating: 0, count: 6))

    /// The body of a voice: vowels, m, n. 80–500 Hz.
    public var low: Double { (bands[0] + bands[1]) / 2 }
    /// What tells one vowel from another. 500 Hz–2 kHz.
    public var mid: Double { (bands[2] + bands[3]) / 2 }
    /// The edges of words: s, sh, t, f. 2–8 kHz.
    public var high: Double { (bands[4] + bands[5]) / 2 }
}

/// The last second of the microphone, newest first, one frame per 20 ms.
public struct VoiceSignal: Equatable, Sendable {
    public static let step = 0.02
    public static let length = 48

    public var frames: [VoiceFrame]
    /// Seconds since listening began, at the newest frame.
    public var time: Double
    /// How much voice there has been since listening began: loudness added up over time, in seconds of full
    /// voice. It only grows while there is sound, so a shape that flows by it is still in silence.
    public var travel: Double

    public init(frames: [VoiceFrame], time: Double, travel: Double = 0) {
        self.frames = frames
        self.time = time
        self.travel = travel
    }

    public static let silent = VoiceSignal(frames: Array(repeating: .silent, count: length), time: 0)

    public var now: VoiceFrame { frames.first ?? .silent }

    /// One value per frame, newest first.
    public func series(_ pick: (VoiceFrame) -> Double) -> [Double] { frames.map(pick) }

    /// The value `seconds` ago, between frames.
    public func value(ago seconds: Double, _ pick: (VoiceFrame) -> Double) -> Double {
        let place = max(0, seconds / Self.step)
        let index = Int(place)
        guard index < frames.count - 1 else { return frames.last.map(pick) ?? 0 }
        let part = place - Double(index)
        return pick(frames[index]) * (1 - part) + pick(frames[index + 1]) * part
    }
}

// MARK: - A spoken sample

/// A voice to draw when there is no microphone: three phrases with pauses between them, sound by sound, so a
/// shape can be judged on vowels, on s and sh, and on silence. A pure function of time.
public enum SpokenSample {
    struct Sound {
        var start: Double
        var length: Double
        var peak: Double
        var bands: [Double]
    }

    // Where the energy of each kind of sound sits, low to high.
    private static let a: [Double] = [0.55, 0.95, 1.00, 0.65, 0.25, 0.08]
    private static let o: [Double] = [0.75, 1.00, 0.70, 0.28, 0.12, 0.04]
    private static let e: [Double] = [0.60, 0.75, 0.40, 0.85, 0.45, 0.12]
    private static let u: [Double] = [0.50, 0.65, 0.50, 0.30, 0.12, 0.03]
    private static let n: [Double] = [0.95, 0.60, 0.18, 0.08, 0.03, 0.00]
    private static let s: [Double] = [0.00, 0.03, 0.08, 0.30, 0.85, 1.00]
    private static let t: [Double] = [0.15, 0.25, 0.40, 0.60, 0.75, 0.50]

    /// "find my notes about the launch" … "and the budget sheet" … "from last week".
    private static let script: [(Double, [[([Double], Double, Double)]])] = [
        (0.9, [[(s, 0.09, 0.35), (a, 0.20, 0.95), (n, 0.07, 0.5), (t, 0.04, 0.4)],
               [(n, 0.07, 0.5), (a, 0.16, 0.8)],
               [(n, 0.06, 0.5), (o, 0.20, 1.0), (t, 0.04, 0.45), (s, 0.11, 0.5)],
               [(u, 0.08, 0.5), (t, 0.04, 0.5), (o, 0.18, 0.9), (t, 0.05, 0.4)],
               [(u, 0.09, 0.4)],
               [(n, 0.07, 0.55), (o, 0.24, 1.0), (n, 0.06, 0.5), (s, 0.14, 0.55)]]),
        (4.0, [[(a, 0.12, 0.8), (n, 0.06, 0.5), (t, 0.03, 0.35)],
               [(u, 0.08, 0.4)],
               [(t, 0.04, 0.5), (u, 0.14, 0.9), (s, 0.07, 0.4), (e, 0.10, 0.7), (t, 0.04, 0.4)],
               [(s, 0.14, 0.6), (e, 0.22, 0.95), (t, 0.05, 0.4)]]),
        (6.4, [[(s, 0.08, 0.35), (n, 0.05, 0.5), (u, 0.10, 0.7), (n, 0.08, 0.55)],
               [(n, 0.06, 0.5), (a, 0.22, 1.0), (s, 0.10, 0.5), (t, 0.04, 0.4)],
               [(o, 0.07, 0.5), (e, 0.22, 0.9), (t, 0.05, 0.45)]]),
    ]

    static let sounds: [Sound] = {
        var all: [Sound] = []
        for (start, words) in script {
            var at = start
            for word in words {
                for (bands, length, peak) in word {
                    all.append(Sound(start: at, length: length, peak: peak, bands: bands))
                    at += length
                }
                at += 0.03
            }
        }
        return all
    }()

    private static let words = ["find", "my", "notes", "about", "the", "launch", "and", "the", "budget", "sheet", "from", "last", "week"]

    /// When each word of the sample begins.
    private static let wordStarts: [Double] = {
        var starts: [Double] = []
        for (start, phrase) in script {
            var at = start
            for word in phrase {
                starts.append(at)
                at += word.reduce(0) { $0 + $1.1 } + 0.03
            }
        }
        return starts
    }()

    /// The words a recogniser would have by `time`: each appears a moment after it was begun.
    public static func heard(at time: Double) -> String {
        let t = time.truncatingRemainder(dividingBy: length)
        return zip(words, wordStarts).filter { $0.1 + 0.18 <= t }.map(\.0).joined(separator: " ")
    }

    /// The sample runs this long, then starts again.
    public static let length = 9.0

    /// Moments worth a still picture.
    public enum Moment {
        public static let silence = 0.4
        public static let vowel = 1.78      // the "o" of "notes"
        public static let hiss = 1.97       // its "s"
        public static let phrase = 2.80     // the "au" of "launch", the loudest of the phrase
        public static let trailing = 3.30   // just after the phrase: the last of it leaving
    }

    public static func frame(at time: Double, gain: Double = 1) -> VoiceFrame {
        let t = time.truncatingRemainder(dividingBy: length)
        var bands = Array(repeating: 0.0, count: 6)
        for sound in sounds {
            let into = t - sound.start
            guard into > 0, into < sound.length + 0.6 else { continue }
            let envelope: Double
            if into < 0.03 {
                let x = into / 0.03
                envelope = x * x * (3 - 2 * x)
            } else if into < sound.length {
                envelope = 1 - 0.08 * (0.5 + 0.5 * sin(t * 38 + sound.start * 9))
            } else {
                envelope = exp(-(into - sound.length) / 0.11)
            }
            for index in 0..<6 {
                bands[index] = max(bands[index], sound.peak * sound.bands[index] * envelope * gain)
            }
        }
        let sum = bands.reduce(0, +), top = bands.max() ?? 0
        return VoiceFrame(level: min(1, 0.85 * (0.25 * sum + 0.45 * top)), bands: bands.map { min(1, $0) })
    }

    public static func signal(at time: Double, gain: Double = 1) -> VoiceSignal {
        VoiceSignal(frames: (0..<VoiceSignal.length).map { frame(at: max(0, time - Double($0) * VoiceSignal.step), gain: gain) },
                    time: time, travel: travel(at: time) * gain)
    }

    /// The sample's loudness added up from its start, one sum per 20 ms.
    private static let sums: [Double] = {
        var total = 0.0
        return (0...Int(length / VoiceSignal.step)).map { step in
            total += frame(at: Double(step) * VoiceSignal.step).level * VoiceSignal.step
            return total
        }
    }()

    static func travel(at time: Double) -> Double {
        let loops = (time / length).rounded(.down)
        let place = (time - loops * length) / VoiceSignal.step
        let index = min(sums.count - 2, max(0, Int(place)))
        let part = place - Double(index)
        return loops * (sums.last ?? 0) + sums[index] * (1 - part) + sums[index + 1] * part
    }
}

/// A five-tap smoothing along the series (VoiceRibbon.smooth in the lab), so the sheets have no corners.
public enum VoiceSmooth {
    /// Rounds the series off along its length, so the ribbon has no corners.
    public static func smooth(_ values: [Double]) -> [Double] {
        let weights = [1.0, 2, 3, 2, 1]
        return values.indices.map { index in
            var sum = 0.0, total = 0.0
            for (offset, weight) in weights.enumerated() {
                let at = index + offset - 2
                guard values.indices.contains(at) else { continue }
                sum += values[at] * weight
                total += weight
            }
            return sum / total
        }
    }
}

public extension VoiceSignal {
    /// The signal with `new` frames added (oldest first, as the meter gives them): the last second kept, newest first,
    /// and the travel grown by each frame's loudness (loudness × 0.02 per block: it only grows while there is sound).
    func adding(_ new: [VoiceFrame]) -> VoiceSignal {
        var frames = self.frames, travel = self.travel, time = self.time
        for f in new {
            frames.insert(f, at: 0)
            travel += f.level * Self.step
            time += Self.step
        }
        if frames.count > Self.length { frames.removeLast(frames.count - Self.length) }
        return VoiceSignal(frames: frames, time: time, travel: travel)
    }
}
