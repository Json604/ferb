import Foundation
import Accelerate

// From the microphone's samples to `VoiceFrame`s (the owner's lab, Sources/FerbKit/VoiceMeter.swift; research/VOICE.md):
// loudness as FERB measures it (RMS of 20 ms blocks, −50..−18 dBFS, 30 ms attack, 300 ms release), and the same loudness
// in six bands (the last 1,024 samples, Hann, real FFT) so Silk can tell a vowel from an s. Plain arithmetic on the
// samples it is given, run in the audio tap off the main thread; tested with made-up tones (VoiceMeterTests).
// Android: VoiceMeter.kt, the same numbers.

/// Turns microphone samples into one `VoiceFrame` per 20 ms. Not thread-safe: use it from the audio tap only.
public final class VoiceMeter {
    /// Loudness is shown from `floor` dBFS (nothing) to `ceiling` dBFS (full), as today.
    public static let floor: Float = -50, ceiling: Float = -18
    /// Where each band ends, in Hz. The first starts at 80.
    public static let edges: [Float] = [250, 500, 1_000, 2_000, 4_000, 8_000]
    /// Speech is quieter the higher it goes; this much is added to each band, in dB, so s and sh show.
    public static let lift: [Float] = [0, 0, 3, 6, 10, 14]
    /// Smoothing, in seconds. Loudness lets go slowly (300 ms, as today); bands let go faster so a consonant
    /// is a flick, not a smear.
    public static let attack = 0.03, release = 0.3, bandRelease = 0.16

    private static let size = 1_024, log2Size: vDSP_Length = 10

    private let sampleRate: Double
    private let block: Int
    private var pending: [Float] = []
    private var recent = [Float](repeating: 0, count: VoiceMeter.size)
    private let window: [Float]
    private let setup: FFTSetup
    private var level = 0.0
    private var bands = [Double](repeating: 0, count: 6)

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        self.block = max(1, Int((sampleRate * VoiceSignal.step).rounded()))
        var hann = [Float](repeating: 0, count: Self.size)
        vDSP_hann_window(&hann, vDSP_Length(Self.size), Int32(vDSP_HANN_DENORM))
        self.window = hann
        self.setup = vDSP_create_fftsetup(Self.log2Size, FFTRadix(kFFTRadix2))!
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Give it whatever the tap delivered; it returns a frame for every 20 ms it now has, oldest first.
    public func take(_ samples: UnsafeBufferPointer<Float>) -> [VoiceFrame] {
        pending.append(contentsOf: samples)
        var frames: [VoiceFrame] = []
        while pending.count >= block {
            let chunk = Array(pending.prefix(block))
            pending.removeFirst(block)
            frames.append(measure(chunk))
        }
        return frames
    }

    private func measure(_ chunk: [Float]) -> VoiceFrame {
        // Loudness: RMS of the block, in dBFS, placed between the floor and the ceiling.
        var rms: Float = 0
        vDSP_rmsqv(chunk, 1, &rms, vDSP_Length(chunk.count))
        let heard = Self.place(20 * log10(max(rms, 1e-7)))

        // The last 1,024 samples, windowed, as a spectrum.
        if chunk.count >= Self.size {
            recent = Array(chunk.suffix(Self.size))
        } else {
            recent.removeFirst(chunk.count)
            recent.append(contentsOf: chunk)
        }
        var windowed = [Float](repeating: 0, count: Self.size)
        vDSP_vmul(recent, 1, window, 1, &windowed, 1, vDSP_Length(Self.size))
        let half = Self.size / 2
        var real = [Float](repeating: 0, count: half), imaginary = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { realPart in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPart in
                var split = DSPSplitComplex(realp: realPart.baseAddress!, imagp: imaginaryPart.baseAddress!)
                windowed.withUnsafeBufferPointer { samples in
                    samples.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }

        // Each band's own RMS from its bins. vDSP's real transform is twice the mathematical one and the plain
        // Hann window keeps 3/8 of the power: together a factor of 4/3 over size squared.
        let scale = Float(4.0 / 3.0) / Float(Self.size * Self.size)
        let width = Float(sampleRate) / Float(Self.size)
        var raw = [Double](repeating: 0, count: 6)
        var from: Float = 80
        for (index, to) in Self.edges.enumerated() {
            let first = max(1, Int((from / width).rounded(.up))), last = min(half - 1, Int(to / width))
            var sum: Float = 0
            if last >= first { for bin in first...last { sum += power[bin] } }
            let bandRMS = (sum * scale).squareRoot()
            raw[index] = Self.place(20 * log10(max(bandRMS, 1e-7)) + Self.lift[index])
            from = to
        }

        // Quick to rise, slow to let go.
        level = Self.ease(level, toward: heard, release: Self.release)
        for index in 0..<6 { bands[index] = Self.ease(bands[index], toward: raw[index], release: Self.bandRelease) }
        return VoiceFrame(level: level, bands: bands)
    }

    private static func place(_ decibels: Float) -> Double {
        Double(min(1, max(0, (decibels - floor) / (ceiling - floor))))
    }

    private static func ease(_ value: Double, toward target: Double, release: Double) -> Double {
        let time = target > value ? attack : release
        return value + (target - value) * (1 - exp(-VoiceSignal.step / time))
    }
}
