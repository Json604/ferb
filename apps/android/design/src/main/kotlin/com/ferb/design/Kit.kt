package com.ferb.design

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.tween
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

// The owner's redesign (kb APP-1161, T-1369): the phone's one set of numbers, from ~/Desktop/ferb-ui-redesign
// (tokens.json; Sources/FerbKit/Phone.swift, Theme.swift, Motion.swift, Progress.swift). Eight type sizes where the app
// had eighteen, four radii, one spacing scale, and the colours that mean something. RedesignTokensTest holds these to
// the lab's tokens.json (src/test/resources/lab/redesign-tokens.json, copied from the lab).

/** Phone.swift `PhoneInk`: the phone's type, the system face at eight sizes. */
enum class PhoneInk(val size: Float, val weight: FontWeight) {
    /** 40 medium: the greeting. */
    GREETING(40f, FontWeight.Medium),
    /** 28 semibold: a page's or a sheet's title. */
    TITLE(28f, FontWeight.SemiBold),
    /** 20 semibold: a card's headline, a question. */
    HEADING(20f, FontWeight.SemiBold),
    /** 16 regular: what is said; a row's detail when it matters. */
    BODY(16f, FontWeight.Normal),
    /** 16 semibold: a row's title, a button. */
    STRONG(16f, FontWeight.SemiBold),
    /** 14 regular: secondary lines. */
    NOTE(14f, FontWeight.Normal),
    /** 14 semibold: section labels on the sky, small buttons. */
    LABEL(14f, FontWeight.SemiBold),
    /** 12 medium: status words, times. */
    CAPTION(12f, FontWeight.Medium),

    /**
     * 13 medium: the status words beside or under something (the lab's `statusFont` and PhoneStatus, PHN-660's size).
     * Not one of the eight: the lab draws it apart from them ("PhoneInk has no 13", Kit+RPhone.swift statusFont).
     */
    STATUS(13f, FontWeight.Medium);

    /** Only large type is tightened: -0.8 from 28, -0.3 from 20 (Phone.swift PhoneInk.tracking). */
    val tracking: Float get() = if (size >= 28f) -0.8f else if (size >= 20f) -0.3f else 0f
}

/** Phone.swift `PhoneRadius`: four radii, each the one outside it less the gap between them. */
object PhoneRadius {
    /** A sheet (inset 8 from the screen). */
    val sheet = 38.dp
    /** A card on the sky. */
    val card = 28.dp
    /** A bubble, a box inside a card (28 less 8). */
    val inner = 20.dp
    /** A chip, a thumbnail, a code box. */
    val chip = 12.dp
    /** A bubble's tail corner. */
    val tail = 6.dp
}

/** Phone.swift `PhoneTone`: the phone's two surfaces and their inks. */
object PhoneTone {
    /** FERB's surface. */
    val ferb = hex(0x000000)
    /** FERB's surface over a dark sky, lifted one step so it never melts into the night. */
    val ferbLifted = hex(0x1A1917)
    val onFerb = Color.White
    val onFerbDim = hex(0xA3A19D)
    /** A quiet surface on FERB's black: a chip, the + button, a quiet verb. */
    val ferbFill = hex(0x2C2C2E)
    /** The owner's surface, and every sheet. */
    val paper = Color.White
    val onPaper = Color.Black
    val onPaperDim = hex(0x666666)
    val onPaperFaint = hex(0x8E8E8E)
    val paperFill = hex(0xF2F2F2)
    val paperLine = hex(0xE8E8E8)
    /** Amber as the Mac has it, so "wants you" is one colour on every device. */
    val amber = Lamp.amber
    val amberOnPaper = hex(0xB06A00)
    /** Red on white paper: words, and the ink of a button that stops or deletes. */
    val red = hex(0xC4291D)
    /** Red's and blue's words on FERB's dark surface. */
    val redOnFerb = hex(0xFFA69E)
    val blueOnFerb = hex(0x9CC7FF)
    /** The grabber of a sheet; a row's chevron on white. */
    val grabber = hex(0xD1D1D1)
    val chevron = hex(0xBDBDBD)
    /** The switch's track when off (Phone.swift PhoneSwitch). */
    val switchOff = hex(0xE0E0E0)
}

/** What a whole card says by its colour (Theme.swift `CardTint`, on the phone Phone.swift's phoneWash/phoneAccent). */
enum class Tint {
    NONE, ASKS, FAILED, PAUSED;

    /** The deep tint laid over FERB's dark surface: never a bright block (owner, 3 December). */
    val wash: Color get() = when (this) {
        ASKS -> Lamp.amber.copy(alpha = 0.22f)
        FAILED -> Lamp.red.copy(alpha = 0.22f)
        PAUSED -> hex(0x3B82F6, 0.13f)
        NONE -> Color.Transparent
    }

    /** Secondary words on a card of this colour. */
    val inkDim: Color get() = when (this) {
        ASKS, FAILED -> Color.White.copy(alpha = 0.66f)
        PAUSED -> Color.White.copy(alpha = 0.5f)
        NONE -> PhoneTone.onFerbDim
    }

    /** The one coloured word on the card: its label, or the line that says its state. */
    val accent: Color get() = when (this) {
        ASKS -> PhoneTone.amber
        FAILED -> PhoneTone.redOnFerb
        PAUSED -> PhoneTone.blueOnFerb
        NONE -> PhoneTone.onFerbDim
    }
}

/** Theme.swift `Lamp`'s two the phone adds to Colours.kt's: failure words on a red card, and the timer's orange. */
object Lamps {
    val redSoft = hex(0xFFA69E)
    val orange = hex(0xFA8A3C)
}

/**
 * FERB's surface for the sky behind it (Phone.swift `SkyTime.ferb`): black, lifted one step over a dark sky (dawn, dusk
 * and night in the lab) so it never melts into it. The screen provides it from the sky ([ferbFor]).
 */
val LocalFerb = staticCompositionLocalOf { PhoneTone.ferb }

/**
 * The lab lifts FERB's black over its dawn, dusk and night skies and keeps it over golden hour, noon and morning. On
 * the real sky that is the sky's own lightness at its top: the lab's darkest lit sky (golden hour, #5C83B8) is OKLab L
 * 0.60 and its brightest dark one (dawn, #27345F) 0.31; the line is drawn between them.
 */
const val LIFTED_BELOW_L = 0.45

fun ferbFor(lightTop: Double): Color = if (lightTop < LIFTED_BELOW_L) PhoneTone.ferbLifted else PhoneTone.ferb

/** Theme.swift `Space`: gaps. Nothing sits at 5, 7, 9 or 25. */
object Spacing {
    val xxs = 2.dp
    val xs = 4.dp
    val s = 8.dp
    val m = 12.dp
    val l = 16.dp
    val xl = 24.dp
    val xxl = 32.dp
}

/** Sizes the phone's pieces agree on (tokens.json `metric`, Phone.swift). */
object PhoneMetric {
    /** The smallest target a finger gets (the lab's 44; Android's guidance asks 48, reached without changing what is drawn). */
    val hitTarget = 44.dp
    /** A pill's height. */
    val pill = 52.dp
    /** A verb's height (Kit+RPhone.swift VerbPill). */
    val verb = 44.dp
    /** The top bar's round buttons and the tab capsule's height (the top bar exhibit's ShellBar). */
    val barButton = 48.dp
    /** A running task's round live picture on the phone (PreviewCircle at the phone's 30). */
    val previewCircle = 30.dp
    /** The composer's height and its round buttons. */
    val composer = 56.dp
    val composerButton = 40.dp
}

/**
 * The redesign's movements (DESIGN.md "Motion", Motion.swift): quick for a label, glyph or tick changing in place, move
 * for a list making room or a card growing, settle for the tick when something is done (the only bounce), and progress
 * for a bar or ring catching up. Enter (0.22 s ease-out), exit (0.12 s linear), panel (0.30 s, bounce 0.08) and the
 * tab's spring are the shared table's already (Motion.kt). The press stays PairIt's (kb PHN-620): see the journal.
 */
object KitMotion {
    val EaseOut = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)
    const val QUICK_MS = 180
    val move = LabSpring(0.30, 0.0)
    val settle = LabSpring(0.40, 0.30)
    val progress = LabSpring(0.60, 0.0)
    /** One turn of the spinner (PHN-851) and how much of the circle it draws. */
    const val SPINNER_TURN_MS = 900
    const val SPINNER_ARC = 0.7f
    /** A skeleton's breath (Progress.swift Skeleton): 0.9 s each way, down to 45 % (50 % for the phone's). */
    const val SKELETON_MS = 900
    /** Items arriving together are 0.04 s apart, at most six steps. */
    const val STAGGER_MS = 40

    fun <T> quick(): FiniteAnimationSpec<T> = tween(QUICK_MS, easing = EaseOut)
}
