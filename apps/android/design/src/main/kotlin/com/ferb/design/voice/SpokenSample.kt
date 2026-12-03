package com.ferb.design.voice

import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.sin

/**
 * A voice to draw when there is no microphone (the lab's SpokenSample, for previews, pictures and tests only): three
 * phrases with pauses between them, sound by sound, so a shape can be judged on vowels, on s and sh, and on silence.
 * A pure function of time.
 */
object SpokenSample {
    private class Sound(val start: Double, val length: Double, val peak: Double, val bands: DoubleArray)

    private val a = doubleArrayOf(0.55, 0.95, 1.00, 0.65, 0.25, 0.08)
    private val o = doubleArrayOf(0.75, 1.00, 0.70, 0.28, 0.12, 0.04)
    private val e = doubleArrayOf(0.60, 0.75, 0.40, 0.85, 0.45, 0.12)
    private val u = doubleArrayOf(0.50, 0.65, 0.50, 0.30, 0.12, 0.03)
    private val n = doubleArrayOf(0.95, 0.60, 0.18, 0.08, 0.03, 0.00)
    private val s = doubleArrayOf(0.00, 0.03, 0.08, 0.30, 0.85, 1.00)
    private val t = doubleArrayOf(0.15, 0.25, 0.40, 0.60, 0.75, 0.50)

    private class P(val bands: DoubleArray, val length: Double, val peak: Double)

    /** "find my notes about the launch" ... "and the budget sheet" ... "from last week". */
    private val script: List<Pair<Double, List<List<P>>>> = listOf(
        0.9 to listOf(
            listOf(P(s, 0.09, 0.35), P(a, 0.20, 0.95), P(n, 0.07, 0.5), P(t, 0.04, 0.4)),
            listOf(P(n, 0.07, 0.5), P(a, 0.16, 0.8)),
            listOf(P(n, 0.06, 0.5), P(o, 0.20, 1.0), P(t, 0.04, 0.45), P(s, 0.11, 0.5)),
            listOf(P(u, 0.08, 0.5), P(t, 0.04, 0.5), P(o, 0.18, 0.9), P(t, 0.05, 0.4)),
            listOf(P(u, 0.09, 0.4)),
            listOf(P(n, 0.07, 0.55), P(o, 0.24, 1.0), P(n, 0.06, 0.5), P(s, 0.14, 0.55)),
        ),
        4.0 to listOf(
            listOf(P(a, 0.12, 0.8), P(n, 0.06, 0.5), P(t, 0.03, 0.35)),
            listOf(P(u, 0.08, 0.4)),
            listOf(P(t, 0.04, 0.5), P(u, 0.14, 0.9), P(s, 0.07, 0.4), P(e, 0.10, 0.7), P(t, 0.04, 0.4)),
            listOf(P(s, 0.14, 0.6), P(e, 0.22, 0.95), P(t, 0.05, 0.4)),
        ),
        6.4 to listOf(
            listOf(P(s, 0.08, 0.35), P(n, 0.05, 0.5), P(u, 0.10, 0.7), P(n, 0.08, 0.55)),
            listOf(P(n, 0.06, 0.5), P(a, 0.22, 1.0), P(s, 0.10, 0.5), P(t, 0.04, 0.4)),
            listOf(P(o, 0.07, 0.5), P(e, 0.22, 0.9), P(t, 0.05, 0.45)),
        ),
    )

    private val sounds: List<Sound> = buildList {
        for ((start, words) in script) {
            var at = start
            for (word in words) {
                for (p in word) { add(Sound(at, p.length, p.peak, p.bands)); at += p.length }
                at += 0.03
            }
        }
    }

    private val words = listOf("find", "my", "notes", "about", "the", "launch", "and", "the", "budget", "sheet", "from", "last", "week")
    private val wordStarts: List<Double> = buildList {
        for ((start, phrase) in script) {
            var at = start
            for (word in phrase) { add(at); at += word.sumOf { it.length } + 0.03 }
        }
    }

    /** The sample runs this long, then starts again. */
    const val LENGTH = 9.0

    /** A moment worth a still picture: the "o" of "notes". */
    const val VOWEL = 1.78

    /** The words a recogniser would have by [time]: each appears a moment after it was begun. */
    fun heard(time: Double): String {
        val at = time % LENGTH
        return words.zip(wordStarts).filter { it.second + 0.18 <= at }.joinToString(" ") { it.first }
    }

    fun frame(time: Double, gain: Double = 1.0): VoiceFrame {
        val at = time % LENGTH
        val bands = DoubleArray(6)
        for (sound in sounds) {
            val into = at - sound.start
            if (into <= 0 || into >= sound.length + 0.6) continue
            val envelope = when {
                into < 0.03 -> { val x = into / 0.03; x * x * (3 - 2 * x) }
                into < sound.length -> 1 - 0.08 * (0.5 + 0.5 * sin(at * 38 + sound.start * 9))
                else -> exp(-(into - sound.length) / 0.11)
            }
            for (i in 0 until 6) bands[i] = maxOf(bands[i], sound.peak * sound.bands[i] * envelope * gain)
        }
        val sum = bands.sum()
        val top = bands.max()
        return VoiceFrame(minOf(1.0, 0.85 * (0.25 * sum + 0.45 * top)), bands.map { minOf(1.0, it) })
    }

    private val sums: DoubleArray by lazy {
        var total = 0.0
        DoubleArray((LENGTH / VoiceSignal.STEP).toInt() + 1) { step ->
            total += frame(step * VoiceSignal.STEP).level * VoiceSignal.STEP
            total
        }
    }

    private fun travel(time: Double): Double {
        val loops = floor(time / LENGTH)
        val place = (time - loops * LENGTH) / VoiceSignal.STEP
        val index = place.toInt().coerceIn(0, sums.size - 2)
        val part = place - index
        return loops * sums.last() + sums[index] * (1 - part) + sums[index + 1] * part
    }

    /** The signal at [time]: the last second, newest first. */
    fun signal(time: Double, gain: Double = 1.0): VoiceSignal =
        VoiceSignal(List(VoiceSignal.LENGTH) { frame(maxOf(0.0, time - it * VoiceSignal.STEP), gain) }, travel(time) * gain)
}
