package com.ferb.design.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import com.ferb.design.Ink

// FERB's surface (kb PHN-734; the owner: "why not maintain its dark color??/ it consisten - like in mac app"):
// everything FERB shows in the chat sits on its bubble's black with the on-dark inks; the owner's own messages and the
// sheets stay white. The pieces read it ([LocalOnFerb]), so no card picks a colour of its own.

/** Whether what is drawn here is FERB's: its dark surface. False: the lab's white card. */
val LocalOnFerb = staticCompositionLocalOf { false }

/** Draws [content] on FERB's dark surface. */
@Composable
fun FerbSurface(content: @Composable () -> Unit) = CompositionLocalProvider(LocalOnFerb provides true, content = content)

/**
 * A card's inks: the owner's white paper, or FERB's dark surface (the redesign's PhoneTone). On FERB's surface: white,
 * its quieter grey #A3A19D, the soft red and pale blue words, amber; on paper: black, #666666, the deep red, amber's
 * darker twin. [surface] is FERB's black for the sky behind it (lifted at night, [com.ferb.design.LocalFerb]).
 */
@Immutable
class CardInk(val onFerb: Boolean, private val surface: Color = com.ferb.design.PhoneTone.ferb) {
    val card: Color get() = if (onFerb) surface else Ink.white
    val primary: Color get() = if (onFerb) Ink.white else Ink.black
    val secondary: Color get() = if (onFerb) com.ferb.design.PhoneTone.onFerbDim else com.ferb.design.PhoneTone.onPaperDim
    val faint: Color get() = if (onFerb) Color(0xFF8E8E8E) else com.ferb.design.PhoneTone.onPaperFaint
    val fill: Color get() = if (onFerb) com.ferb.design.PhoneTone.ferbFill else com.ferb.design.PhoneTone.paperFill
    val line: Color get() = if (onFerb) Color.White.copy(alpha = 0.10f) else com.ferb.design.PhoneTone.paperLine
    val red: Color get() = if (onFerb) com.ferb.design.PhoneTone.redOnFerb else com.ferb.design.PhoneTone.red
    val link: Color get() = if (onFerb) com.ferb.design.PhoneTone.blueOnFerb else Color(0xFF1F6FEB)
    val amberText: Color get() = if (onFerb) com.ferb.design.PhoneTone.amber else com.ferb.design.PhoneTone.amberOnPaper

    companion object {
        val white = CardInk(false)
        val ferb = CardInk(true)
        @Composable fun current(): CardInk = if (LocalOnFerb.current) CardInk(true, com.ferb.design.LocalFerb.current) else white
    }
}

/** The colour a card part's words take (FERB.app's row content). */
enum class PartTone { DIM, RED, AMBER, BLUE;
    fun color(ink: CardInk): Color = when (this) { DIM -> ink.secondary; RED -> ink.red; AMBER -> ink.amberText; BLUE -> ink.link }
}

/** A line under a part's words: a label in its tone ("Couldn't confirm: ") and the words after it. */
@Immutable
data class PartNote(val text: String, val label: String? = null, val tone: PartTone = PartTone.DIM)
