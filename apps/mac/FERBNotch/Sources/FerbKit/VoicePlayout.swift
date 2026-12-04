import Foundation

/// The microphone's frames shown at the pace they were spoken (owner 2026-12-04: "the animation is lagging a LOT").
///
/// A Mac's microphone tap brings its 20 ms frames in batches: AVAudioEngine's buffers are 100 to 400 ms whatever is asked
/// (AVAudioNode.h), so five frames came at once ten times a second and Silk jumped by 100 ms of voice each time. The
/// playout shows them one display frame at a time instead: the newest frame shown runs on a steady clock a batch and a
/// frame behind the newest heard, between frames by interpolation, so the shape moves on every display frame while
/// there is voice. What it shows is still only the microphone's frames, in order; in silence it is still and asks for no
/// frames at all.
public struct VoicePlayout: Equatable, Sendable {
    /// What was heard, newest first: the last second and the frames not yet shown.
    private var frames: [VoiceFrame] = []
    /// The voice so far after each of those frames (VoiceSignal.travel), in the same order.
    private var travels: [Double] = []
    /// Frames heard since listening began.
    public private(set) var heard = 0
    /// The largest batch the microphone has brought.
    private var batch = 1
    /// The presentation clock: frame `index` (counted from the first heard, fractional) was shown at `time`.
    private var anchor: (time: Double, index: Double)?
    /// Frames kept past the shown second, for the delay.
    static let slack = 2 * maxDelay + 8
    /// The delay never grows past 400 ms, the tap's longest buffer.
    public static let maxDelay = 20

    public init() {}

    public static func == (a: VoicePlayout, b: VoicePlayout) -> Bool {
        a.frames == b.frames && a.travels == b.travels && a.heard == b.heard && a.batch == b.batch
            && a.anchor?.time == b.anchor?.time && a.anchor?.index == b.anchor?.index
    }

    /// How far behind the newest heard frame the shown one runs: one batch and one frame.
    public var delay: Int { min(Self.maxDelay, batch + 1) }

    /// A batch from the microphone, oldest first, heard at `time` (seconds, any steady clock).
    public mutating func add(_ batch: [VoiceFrame], at time: Double) {
        guard !batch.isEmpty else { return }
        var travel = travels.first ?? 0
        for frame in batch {
            travel += frame.level * VoiceSignal.step
            frames.insert(frame, at: 0)
            travels.insert(travel, at: 0)
        }
        heard += batch.count
        self.batch = max(self.batch, batch.count)
        let keep = VoiceSignal.length + Self.slack
        if frames.count > keep {
            frames.removeLast(frames.count - keep)
            travels.removeLast(travels.count - keep)
        }
        // The clock starts a delay behind the first frames; it starts again only when it has run past what was heard
        // (the tap came late) or fallen far behind it (it came early, or the display slept).
        let newest = Double(heard - 1)
        if let anchor {
            let lead = newest - (anchor.index + (time - anchor.time) / VoiceSignal.step)
            if lead >= 0, lead <= Double(2 * delay + 4) { return }
        }
        anchor = (time, newest - Double(delay))
    }

    /// The newest frame shown at `time`, counted from the first heard; never past the newest heard.
    func shownIndex(at time: Double) -> Double {
        guard let anchor else { return -1 }
        return min(Double(heard - 1), anchor.index + max(0, time - anchor.time) / VoiceSignal.step)
    }

    /// What Silk draws at `time`: the second up to the shown frame, newest first.
    public func signal(at time: Double) -> VoiceSignal {
        guard !frames.isEmpty else { return .silent }
        let lag = Double(heard - 1) - shownIndex(at: time)
        let whole = Int(lag.rounded(.down)), part = lag - Double(whole)
        func frame(_ at: Int) -> VoiceFrame { frames.indices.contains(at) ? frames[at] : .silent }
        let shown: [VoiceFrame] = (0..<VoiceSignal.length).map { offset in
            let a = frame(whole + offset)
            guard part > 0 else { return a }
            let b = frame(whole + offset + 1)
            return VoiceFrame(level: a.level + (b.level - a.level) * part,
                              bands: zip(a.bands, b.bands).map { $0 + ($1 - $0) * part })
        }
        // before the first frame heard there was no voice yet
        func travel(_ at: Int) -> Double { travels.indices.contains(at) ? travels[at] : at >= heard ? 0 : (travels.last ?? 0) }
        let a = travel(whole), b = travel(whole + 1)
        return VoiceSignal(frames: shown, time: 0, travel: part > 0 ? a + (b - a) * part : a)
    }

    /// Whether what is shown changes after `time`: frames are still to be shown and there is voice among them or in the
    /// second shown. False in silence, and once everything heard is shown.
    public func moving(at time: Double) -> Bool {
        let lag = Double(heard - 1) - shownIndex(at: time)
        guard lag > 0 else { return false }
        let reach = min(frames.count, Int(lag.rounded(.up)) + VoiceSignal.length + 1)
        return frames.prefix(reach).contains { $0 != .silent }
    }
}
