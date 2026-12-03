package com.ferb.design.voice

import androidx.compose.runtime.Immutable
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

// The voice as FERB hears it (the owner's final listening shape, Silk, 2026-12-03: ~/Desktop/ferb-ui-redesign
// research/VOICE.md, FerbKit Voice.swift and VoiceMeter.swift). Nothing here moves on a clock: a shape is a pure
// function of the signal, so in silence it is still ("it should move when voice comes").

/** One 20 ms block of the microphone. */
@Immutable
data class VoiceFrame(
    /** How loud, 0..1: RMS from -50 dBFS (0) to -18 dBFS (1). */
    val level: Double,
    /** The same loudness in six bands, low to high: 80-250 Hz, 250-500, 500-1k, 1-2k, 2-4k, 4-8k. Each 0..1. */
    val bands: List<Double>,
) {
    /** The body of the voice: 80-500 Hz. */
    val low: Double get() = (bands[0] + bands[1]) / 2
    /** What tells one vowel from another: 500 Hz-2 kHz. */
    val mid: Double get() = (bands[2] + bands[3]) / 2
    /** The edges of words (s, sh, t, f): 2-8 kHz. */
    val high: Double get() = (bands[4] + bands[5]) / 2

    companion object {
        val SILENT = VoiceFrame(0.0, List(6) { 0.0 })
    }
}

/** The last second of the microphone, newest first, one frame per 20 ms, and how much voice there has been. */
@Immutable
data class VoiceSignal(
    val frames: List<VoiceFrame>,
    /**
     * Loudness added up since listening began (level x 0.02 per block), in seconds of full voice. It only grows while
     * there is sound, so a shape that flows by it is still in silence.
     */
    val travel: Double = 0.0,
) {
    val now: VoiceFrame get() = frames.firstOrNull() ?: VoiceFrame.SILENT

    /** The signal with [frame] added as the newest block. */
    fun push(frame: VoiceFrame): VoiceSignal =
        VoiceSignal((listOf(frame) + frames).take(LENGTH), travel + frame.level * STEP)

    companion object {
        const val STEP = 0.02
        const val LENGTH = 48
        val SILENT = VoiceSignal(List(LENGTH) { VoiceFrame.SILENT })
    }
}

/**
 * From the microphone's samples to [VoiceFrame]s (the lab's VoiceMeter): loudness as FERB measures it, and the same
 * loudness in six bands from a 1,024-point real FFT of the latest samples (Hann window). Not thread-safe: use it from
 * the audio thread only; it is plain arithmetic, so it is tested with made-up sound.
 */
class VoiceMeter(private val sampleRate: Double) {
    private val block = max(1, Math.round(sampleRate * VoiceSignal.STEP).toInt())
    private val pending = ArrayList<Float>()
    private val recent = FloatArray(SIZE)
    private val window = FloatArray(SIZE) { (0.5 - 0.5 * cos(2 * PI * it / SIZE)).toFloat() }
    private val re = DoubleArray(SIZE)
    private val im = DoubleArray(SIZE)
    private var level = 0.0
    private val bands = DoubleArray(6)

    /** Whatever the audio thread delivered; a frame for every 20 ms it now has, oldest first. */
    fun take(samples: FloatArray, count: Int = samples.size): List<VoiceFrame> {
        for (i in 0 until count) pending += samples[i]
        val out = ArrayList<VoiceFrame>()
        while (pending.size >= block) {
            val chunk = FloatArray(block) { pending[it] }
            pending.subList(0, block).clear()
            out += measure(chunk)
        }
        return out
    }

    private fun measure(chunk: FloatArray): VoiceFrame {
        var sum = 0.0
        for (s in chunk) sum += s.toDouble() * s
        val heard = place(20 * log10(max(sqrt(sum / chunk.size), 1e-7)))
        // the last 1,024 samples, windowed, as a spectrum
        if (chunk.size >= SIZE) chunk.copyInto(recent, 0, chunk.size - SIZE) else {
            recent.copyInto(recent, 0, chunk.size)
            chunk.copyInto(recent, SIZE - chunk.size)
        }
        for (i in 0 until SIZE) { re[i] = (recent[i] * window[i]).toDouble(); im[i] = 0.0 }
        fft(re, im)
        // a real tone's power over the positive half, with Hann's 3/8: RMS^2 = sum x 16 / (3 N^2)
        val scale = 16.0 / 3.0 / (SIZE.toDouble() * SIZE)
        val width = sampleRate / SIZE
        val half = SIZE / 2
        var from = 80.0
        val raw = DoubleArray(6)
        for ((index, to) in EDGES.withIndex()) {
            val first = max(1, Math.ceil(from / width).toInt())
            val last = min(half - 1, (to / width).toInt())
            var power = 0.0
            for (bin in first..last) power += re[bin] * re[bin] + im[bin] * im[bin]
            raw[index] = place(20 * log10(max(sqrt(power * scale), 1e-7)) + LIFT[index])
            from = to
        }
        level = ease(level, heard, RELEASE)
        for (i in 0 until 6) bands[i] = ease(bands[i], raw[i], BAND_RELEASE)
        return VoiceFrame(level, bands.toList())
    }

    companion object {
        const val FLOOR = -50.0
        const val CEILING = -18.0
        val EDGES = doubleArrayOf(250.0, 500.0, 1_000.0, 2_000.0, 4_000.0, 8_000.0)
        val LIFT = doubleArrayOf(0.0, 0.0, 3.0, 6.0, 10.0, 14.0)
        const val ATTACK = 0.03
        const val RELEASE = 0.3
        const val BAND_RELEASE = 0.16
        private const val SIZE = 1_024

        fun place(decibels: Double): Double = ((decibels - FLOOR) / (CEILING - FLOOR)).coerceIn(0.0, 1.0)

        /** Quick to rise (30 ms), slow to let go ([release] seconds), per 20 ms block. */
        fun ease(value: Double, toward: Double, release: Double): Double {
            val time = if (toward > value) ATTACK else release
            return value + (toward - value) * (1 - exp(-VoiceSignal.STEP / time))
        }

        /** In place, radix 2, [re]/[im] of a power-of-two length. */
        internal fun fft(re: DoubleArray, im: DoubleArray) {
            val n = re.size
            var j = 0
            for (i in 1 until n) {
                var bit = n shr 1
                while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
                j = j xor bit
                if (i < j) { var t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t }
            }
            var len = 2
            while (len <= n) {
                val angle = -2 * PI / len
                val wr = cos(angle)
                val wi = sin(angle)
                var i = 0
                while (i < n) {
                    var cr = 1.0
                    var ci = 0.0
                    for (k in 0 until len / 2) {
                        val a = i + k
                        val b = a + len / 2
                        val tr = re[b] * cr - im[b] * ci
                        val ti = re[b] * ci + im[b] * cr
                        re[b] = re[a] - tr; im[b] = im[a] - ti
                        re[a] += tr; im[a] += ti
                        val ncr = cr * wr - ci * wi
                        ci = cr * wi + ci * wr
                        cr = ncr
                    }
                    i += len
                }
                len = len shl 1
            }
        }
    }
}

/**
 * Frames from loudness alone, at the block rate (Android's recognizer gives the app its loudness, not its samples):
 * each reading fills the 20 ms blocks since the last one, eased as [VoiceMeter] eases. Without samples the six bands
 * follow loudness, so the shape moves with the voice from the centre but can't tell a vowel from an s.
 */
class LoudnessFeed(private val now: () -> Long) {
    private var signal = VoiceSignal.SILENT
    private var level = 0.0
    private var last = -1L

    /** A reading ([heard] 0..1); the signal as it now is, or null when no new 20 ms block began. */
    fun hear(heard: Double): VoiceSignal? {
        val t = now()
        val blocks = if (last < 0) 1 else ((t - last) / 20L).toInt().coerceIn(0, VoiceSignal.LENGTH)
        if (blocks == 0) return null
        last = if (last < 0) t else last + blocks * 20L
        repeat(blocks) {
            level = VoiceMeter.ease(level, heard.coerceIn(0.0, 1.0), VoiceMeter.RELEASE)
            signal = signal.push(VoiceFrame(level, List(6) { level }))
        }
        return signal
    }

    fun reset() { signal = VoiceSignal.SILENT; level = 0.0; last = -1L }
}
