package com.ferb.design.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.focus.focusRequester
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.withFrameMillis
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.ui.Alignment
import androidx.compose.foundation.border
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.drawBehind
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.testTag
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone
import com.ferb.design.rememberReducedMotion
import kotlin.math.max
import kotlin.math.sin

// The conversation (MobileScreens.swift ChatPage, Conversation.swift): the owner's words on white, FERB's on black,
// a task's parts in one white card with Watch live and Stop.

/**
 * The owner's bubble (Phone.swift PhoneOwnerBubble): white, its tail corner at the bottom right, 60 kept free at its
 * left. [bubble] goes on the bubble itself, before its background (the reply swipe, kb APP-1146).
 */
@Composable
fun OwnerBubble(text: String, modifier: Modifier = Modifier, bubble: Modifier = Modifier, quote: (@Composable () -> Unit)? = null,
                mark: String? = null) {
    Box(modifier.fillMaxWidth().padding(start = Phone.bubbleFreeOwner), contentAlignment = Alignment.CenterEnd) {
        // what it quotes sits inside it, above his words (Kit+PhoneChat.swift OwnerMessage)
        Column(bubble.background(Ink.white, OwnerBubbleShape).padding(horizontal = 16.dp, vertical = 11.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            quote?.invoke()
            val at = mark?.takeIf { it.isNotEmpty() }?.let { text.indexOf(it) } ?: -1
            if (at < 0) PhoneText(text, com.ferb.design.PhoneInk.BODY, Ink.black, lineSpacing = 2f, modifier = Modifier.semantics { contentDescription = "You: $text" })
            // the words FERB kept marked in soft grey, the way a reader marks a line (re.phone.memory "Marked", PhoneKeptBubble)
            else androidx.compose.foundation.text.BasicText(
                androidx.compose.ui.text.buildAnnotatedString {
                    append(text.substring(0, at))
                    pushStyle(androidx.compose.ui.text.SpanStyle(background = KeptMarkFill)); append(mark!!); pop()
                    append(text.substring(at + mark.length))
                },
                Modifier.semantics { contentDescription = "You: $text" },
                style = com.ferb.design.FerbType.role(com.ferb.design.PhoneInk.BODY, Ink.black, 2f),
            )
        }
    }
}

/** The kept words' mark in his bubble (PhoneKeptBubble: 0xE2E2E2). */
val KeptMarkFill = androidx.compose.ui.graphics.Color(0xFFE2E2E2)

/** FERB's bubble (Phone.swift PhoneFerbBubble): FERB's surface, its tail corner at the bottom left, 50 free at its right. */
@Composable
fun FerbBubble(text: String, modifier: Modifier = Modifier, maxWidth: Dp = Phone.bubbleMaxFerb) {
    Box(modifier.fillMaxWidth().padding(end = Phone.bubbleFreeFerb), contentAlignment = Alignment.CenterStart) {
        PhoneText(
            text, com.ferb.design.PhoneInk.BODY, Ink.white, lineSpacing = 2f,
            modifier = Modifier.widthIn(max = maxWidth).background(com.ferb.design.LocalFerb.current, ferbBubbleShape)
                .padding(horizontal = 16.dp, vertical = 11.dp)
                .semantics { contentDescription = "FERB: $text" },
        )
    }
}

/** The owner's bubble's shape (its tail corner at the bottom right). */
val OwnerBubbleShape = RoundedCornerShape(Phone.bubbleCorner, Phone.bubbleCorner, Phone.bubbleTail, Phone.bubbleCorner)

private val ferbBubbleShape = RoundedCornerShape(Phone.bubbleCorner, Phone.bubbleCorner, Phone.bubbleCorner, Phone.bubbleTail)

/**
 * FERB's dots the moment a message is sent (Kit+RPhone.swift PhoneTyping, Progress.swift TypingDots): three 5-wide dots,
 * 4 apart, in a 42-high bubble of FERB's surface, each brightening and rising 1.5 in a wave that passes every 1.1 s.
 * The only thing shown while FERB works out a reply (APP-1156).
 */
@Composable
fun TypingDots(modifier: Modifier = Modifier, timeMillis: Long? = null) {
    val reduced = rememberReducedMotion()
    var now by remember { mutableLongStateOf(timeMillis ?: 0L) }
    if (timeMillis == null && !reduced) LaunchedEffect(Unit) { while (true) withFrameMillis { now = it } }
    Row(
        modifier.heightIn(min = 42.dp).background(com.ferb.design.LocalFerb.current, ferbBubbleShape).padding(horizontal = 16.dp)
            .semantics { contentDescription = "FERB is writing"; liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for (i in 0 until 3) {
            // the clock is read while drawing the dot: the dots move without recomposing or measuring anything (kb PHN-711)
            Box(
                Modifier.size(5.dp).drawBehind {
                    val t = (timeMillis ?: now) / 1000.0
                    val wave = if (reduced) 0.6 else 0.5 + 0.5 * sin((t * 1000 / 1100 - i * 0.16) * 2 * Math.PI)
                    val lift = if (reduced) 0f else (-1.5 * wave).toFloat() * density
                    drawCircle(com.ferb.design.PhoneTone.onFerbDim.copy(alpha = (0.35 + 0.65 * wave).toFloat()),
                        center = androidx.compose.ui.geometry.Offset(size.width / 2, size.height / 2 + lift))
                },
            )
        }
    }
}

/**
 * One part of a task: its mark, its title and what it is doing. Not from the lab (kb PHN-733; FERB.app's CardRowView):
 * its own answer in rich text ([rich], folded past 8 lines to 3 with "Show more"), the colour its plain words take, its
 * lines under them ("Couldn't confirm", "Updated", "You chose"), whether it was updated, and [key] (where its fold is kept).
 */
@androidx.compose.runtime.Immutable
data class PlanPart(
    val kind: MarkKind,
    val title: String,
    val detail: String? = null,
    val rich: List<RichBlock>? = null,
    val tone: PartTone = PartTone.DIM,
    val notes: List<PartNote> = emptyList(),
    val updated: Boolean = false,
    val key: String = "",
    /** The steps a waiting part waits on that no part answers (APP-895), each its own line under it. */
    val sub: List<PlanPart> = emptyList(),
    /** What the row shows now, as FERB.app's RowDisplay names it ("failed", "wontRun", "stopped", "paused", …): the slip's glyph. */
    val display: String = "",
)

/**
 * MobileScreens.swift ChatPage.task: the plan line and its count, the parts (a running one on a grey fill), and Watch
 * live and Stop while anything runs or asks.
 */
@Composable
fun TaskCard(
    headline: String,
    progress: String,
    parts: List<PlanPart>,
    modifier: Modifier = Modifier,
    onWatch: (() -> Unit)? = {},
    onStop: (() -> Unit)? = {},
    /** While it runs, FERB.app's one status line ("1 of 4 done · 2 running · 1 waiting", CardStatusLine). */
    status: String? = null,
    /** Once it ended, FERB.app's footer: the done line in semibold and code's lines after it. */
    footer: String? = null,
    footerLines: List<String> = emptyList(),
    /** Not from the lab (kb PHN-726): which parts show their own live picture (FERB.app's RowPreview), its picture once
     *  one came, and what a tap on it does. */
    watching: List<Boolean> = emptyList(),
    pictures: List<androidx.compose.ui.graphics.ImageBitmap?> = emptyList(),
    onPicture: ((Int) -> Unit)? = null,
    more: String = "Show more",
    less: String = "Show less",
) {
    val ink = CardInk.current()
    Column(modifier.fillMaxWidth().background(ink.card, RoundedCornerShape(Phone.taskCorner)).padding(8.dp)) {
        Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, top = 8.dp, bottom = 4.dp)) {
            PhoneText(headline, 14f, FerbType.Medium, ink.secondary, Modifier.weight(1f))
            PhoneText(progress, 14f, FerbType.Medium, ink.secondary, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
        parts.forEachIndexed { i, part ->
            Row(
                Modifier.fillMaxWidth()
                    .then(if (part.kind == MarkKind.RUNNING) Modifier.background(ink.fill, RoundedCornerShape(Phone.partCorner)) else Modifier)
                    .semantics(mergeDescendants = true) {}
                    .padding(10.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Mark(part.kind)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    val waiting = part.kind == MarkKind.WAITING
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        PhoneText(part.title, 15.5f, if (waiting) FerbType.Regular else FerbType.Semibold, if (waiting) ink.faint else ink.primary)
                        if (part.updated) PhoneText("UPDATED", 10f, FerbType.Bold, Ink.white,
                            Modifier.background(ink.link, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp))
                    }
                    if (part.detail != null) PhoneText(part.detail, 14f, color = part.tone.color(ink))
                    part.rich?.let { rich ->
                        // the part's own answer as FERB.app's row shows it: rich text, past 8 lines folded to 3
                        val look = RichLook(14.5f, ink.primary, ink.secondary, ink.link, ink.fill)
                        val text = androidx.compose.runtime.remember(rich, ink.onFerb) { richText(rich, look) }
                        RichWords(text, look, part.key, Fold.ROW, more = more, less = less, modifier = Modifier.padding(top = 2.dp))
                    }
                    for (n in part.notes) {
                        androidx.compose.foundation.text.BasicText(androidx.compose.ui.text.buildAnnotatedString {
                            n.label?.let { pushStyle(androidx.compose.ui.text.SpanStyle(color = n.tone.color(ink), fontWeight = FerbType.Semibold)); append(it); pop() }
                            pushStyle(androidx.compose.ui.text.SpanStyle(color = if (n.label == null) n.tone.color(ink) else ink.secondary)); append(n.text); pop()
                        }, style = FerbType.style(13.5f, color = ink.secondary), modifier = Modifier.padding(top = 2.dp))
                    }
                }
                if (watching.getOrElse(i) { false }) {
                    // the part's own live picture (FERB.app's RowPreview: a small circle with the amber ring, no dot)
                    val picture = pictures.getOrNull(i)
                    Box(Modifier.size(26.dp).clip(CircleShape).background(Ink.darkFill)
                        .border(1.dp, Ink.amber.copy(alpha = 0.65f), CircleShape)
                        .pressable(onPicture?.let { { it(i) } }, label = "Live preview of ${part.title}")) {
                        picture?.let { androidx.compose.foundation.Image(it, null, Modifier.fillMaxSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop) }
                    }
                }
            }
        }
        if (status != null) {
            PhoneText(status, 13.5f, FerbType.Medium, ink.secondary, Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, top = 6.dp)
                .semantics { liveRegion = LiveRegionMode.Polite }, maxLines = 1)
        }
        if (footer != null || footerLines.isNotEmpty()) {
            Column(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, top = 8.dp, bottom = 4.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                footer?.let { PhoneText(it, 14.5f, FerbType.Semibold, ink.primary) }
                for (l in footerLines) PhoneText(l, 13.5f, color = ink.secondary)
            }
        }
        if (parts.any { it.kind == MarkKind.RUNNING || it.kind == MarkKind.ASKING }) {
            Row(Modifier.fillMaxWidth().padding(start = 2.dp, end = 2.dp, top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill("Watch live", Modifier.weight(1f), PillKind.GREY, FerbIcons.eye, 46.dp, onClick = onWatch)
                Pill("Stop", Modifier.weight(1f), PillKind.BLACK, FerbIcons.stop, 46.dp, onClick = onStop)
            }
        }
    }
}

/** The microphone's state as the composer draws it (kb PHN-643). */
enum class MicState { IDLE, READYING, LISTENING, FINISHING }

/**
 * Mobile.swift PhoneComposer: a black capsule with + and the send arrow. With [onValueChange] it is a working text
 * field; without it shows [typed] with the lab's caret, or the placeholder.
 *
 * Hold to speak (kb PHN-603): with [onMicDown] the microphone works while it is held: [onMicDown] when the finger goes
 * down, [onMicUp] when it lifts or the touch is taken away; [onMic] is then unused. While [listening] the microphone
 * sits in a white circle (the send button's) and an empty box reads [listeningText]. The defaults draw as before.
 *
 * What the owner sees of the microphone (kb PHN-643): a lighter circle the moment the finger goes down (before FERB
 * answers), [mic] while FERB gets ready, listens and finishes. While it listens the microphone is filled ivory and
 * Silk (the owner's final listening shape, 2026-12-03, [com.ferb.design.voice.Silk]) lies on the box's bottom edge
 * behind the words, drawn from [voice]: still in silence, moving only with his voice; the words heard show the newest
 * white and the rest ivory. [micLevel] is no longer drawn (the ring by its level is gone). A finger that slides off
 * the button keeps the microphone until it lifts.
 */
@Composable
fun PhoneComposer(
    modifier: Modifier = Modifier,
    placeholder: String = "Ask FERB",
    typed: String? = null,
    onValueChange: ((String) -> Unit)? = null,
    onSend: (() -> Unit)? = {},
    onAttach: (() -> Unit)? = {},
    onMic: (() -> Unit)? = {},
    onMicDown: (() -> Unit)? = null,
    onMicUp: (() -> Unit)? = null,
    listening: Boolean = false,
    listeningText: String = placeholder,
    micLabel: String = "Speak",
    mic: MicState = if (listening) MicState.LISTENING else MicState.IDLE,
    micLevel: Float = 0f,
    /** The voice as the phone hears it while it listens: Silk is drawn from it. */
    voice: com.ferb.design.voice.VoiceSignal? = null,
    /** Files waiting in the box (kb PHN-690): drawn inside it, above the words; the box's capsule becomes a card. */
    attachments: (@Composable () -> Unit)? = null,
    /** Lets the app put the cursor in the box (a tap on FERB's question's notification, kb PHN-739). */
    focus: androidx.compose.ui.focus.FocusRequester? = null,
    /** The message he replies to (kb APP-1146, [ComposerQuote]): inside the box at its top, above its files. */
    quote: (@Composable () -> Unit)? = null,
    /**
     * While FERB works and nothing is typed, the send button's place holds Stop (Phone.swift PhoneComposer's working
     * state): what a tap does is the app's.
     */
    onStop: (() -> Unit)? = null,
    stopLabel: String = "Stop",
    /** The + that picks files (none under a docked question, whose field takes only words). */
    attach: Boolean = true,
    /** Draws its own capsule of FERB's surface; false where it is the foot of a docked question (AskDock draws it). */
    surface: Boolean = true,
) {
    val ferb = com.ferb.design.LocalFerb.current
    val canSend = !typed.isNullOrEmpty() || attachments != null
    if (attachments != null || quote != null) {
        // the composer with things on it (Kit+RPhone.swift PhoneGivenComposer): FERB's surface grown from a capsule into
        // a card, the things above the words
        Column(modifier.fillMaxWidth().background(ferb, RoundedCornerShape(com.ferb.design.PhoneRadius.card)).padding(top = 12.dp)) {
            if (quote != null) Box(Modifier.padding(horizontal = 12.dp).padding(bottom = if (attachments != null) 10.dp else 0.dp)) { quote() }
            if (attachments != null) Box(Modifier.padding(horizontal = 12.dp)) { attachments() }
            ComposerRow(Modifier, placeholder, typed, onValueChange, onSend, onAttach, onMic, onMicDown, onMicUp, listening, listeningText, micLabel, mic, micLevel, focus,
                canSend, onStop, stopLabel, voice = voice, shape = androidx.compose.ui.graphics.RectangleShape,
                // with things in it one button: the arrow (PhoneGivenComposer: no microphone while things are in)
                micShown = attachments == null)
        }
    } else {
        ComposerRow(if (surface) modifier.background(ferb, CircleShape) else modifier.padding(start = 10.dp), placeholder, typed, onValueChange, onSend,
            if (attach) onAttach else null, onMic, onMicDown, onMicUp, listening, listeningText, micLabel, mic, micLevel, focus, canSend, onStop, stopLabel, attach,
            voice = voice, shape = if (surface) CircleShape else androidx.compose.ui.graphics.RectangleShape)
    }
}

@Composable
private fun ComposerRow(
    modifier: Modifier,
    placeholder: String,
    typed: String?,
    onValueChange: ((String) -> Unit)?,
    onSend: (() -> Unit)?,
    onAttach: (() -> Unit)?,
    onMic: (() -> Unit)?,
    onMicDown: (() -> Unit)?,
    onMicUp: (() -> Unit)?,
    listening: Boolean,
    listeningText: String,
    micLabel: String,
    mic: MicState,
    micLevel: Float,
    focus: androidx.compose.ui.focus.FocusRequester? = null,
    canSend: Boolean = true,
    onStop: (() -> Unit)? = null,
    stopLabel: String = "Stop",
    attach: Boolean = true,
    voice: com.ferb.design.voice.VoiceSignal? = null,
    shape: androidx.compose.ui.graphics.Shape = CircleShape,
    micShown: Boolean = true,
) {
    val silk = mic == MicState.LISTENING && voice != null
    Box(modifier.fillMaxWidth().then(if (silk) Modifier.clip(shape) else Modifier)) {
    // the voice as light on the box's bottom edge, behind the words (the composer width less 52, 24 tall: VOICE.md)
    if (silk && voice != null) com.ferb.design.voice.Silk(voice, Modifier.align(Alignment.BottomCenter).padding(horizontal = 26.dp).fillMaxWidth()
        .height(24.dp).testTag("silk"))
    Row(
        Modifier.fillMaxWidth().heightIn(min = Phone.composerHeight).padding(horizontal = 8.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (attach) Box(
            Modifier.pressable(onAttach, label = "Attach").semantics { contentDescription = "Attach" }
                .size(Phone.composerButton).background(Ink.darkFill, CircleShape),
            contentAlignment = Alignment.Center,
        ) { FerbIcon(FerbIcons.plus, 18f, Ink.white) }
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            val style = FerbType.role(com.ferb.design.PhoneInk.BODY, Ink.white)
            if (onValueChange != null) {
                BasicTextField(
                    typed.orEmpty(), onValueChange,
                    Modifier.fillMaxWidth().then(if (focus != null) Modifier.focusRequester(focus) else Modifier).semantics { contentDescription = placeholder },
                    textStyle = style, cursorBrush = SolidColor(Ink.onDark), maxLines = 4,
                    // while it listens the newest word heard is white and the rest ivory (VOICE.md)
                    visualTransformation = if (mic == MicState.LISTENING) HeardWords else androidx.compose.ui.text.input.VisualTransformation.None,
                )
                if (typed.isNullOrEmpty()) PhoneText(if (listening) listeningText else placeholder, com.ferb.design.PhoneInk.BODY, Ink.onDark, maxLines = 1)
                // the last words on their way: the spinner after them (Kit+PhoneChat.swift ChatComposer .finishing)
                if (mic == MicState.FINISHING) Spinner(12.dp, Ink.onDark, Modifier.align(Alignment.CenterEnd))
            } else if (!typed.isNullOrEmpty()) {
                // The lab shows the end of what was typed, with a caret.
                PhoneText("$typed|", com.ferb.design.PhoneInk.BODY, Ink.white, maxLines = 1, overflow = TextOverflow.Clip)
            } else {
                PhoneText(placeholder, com.ferb.design.PhoneInk.BODY, Ink.onDark, maxLines = 1)
            }
        }
        if (!micShown) Unit
        else if (onMicDown == null) {
            Box(Modifier.size(Phone.composerButton).pressable(onMic, label = micLabel).semantics { contentDescription = micLabel }, contentAlignment = Alignment.Center) {
                FerbIcon(FerbIcons.mic, 19f, Ink.white)
            }
        } else {
            val down by rememberUpdatedState(onMicDown)
            val up by rememberUpdatedState(onMicUp)
            var pressed by remember { mutableStateOf(false) }
            val shown = if (mic == MicState.IDLE && pressed) MicState.READYING else mic
            val grow by animateFloatAsState(if (shown == MicState.IDLE) 1f else 1.12f, tween(120), label = "mic press")
            Box(
                // the circle and its ring are drawn behind the icon, so the composer's layout is the lab's in every state
                Modifier.drawBehind {
                    val r = Phone.composerButton.toPx() / 2
                    when (shown) {
                        MicState.IDLE -> Unit
                        MicState.READYING -> drawCircle(Ink.white.copy(alpha = 0.55f), radius = r * grow)
                        // filled ivory while it listens, never amber, and no ring: Silk shows the voice (VOICE.md)
                        MicState.LISTENING -> drawCircle(IVORY, radius = r * grow)
                        MicState.FINISHING -> drawCircle(IVORY.copy(alpha = 0.8f), radius = r)
                    }
                }
                    .size(Phone.composerButton)
                    .semantics { contentDescription = micLabel }
                    .pointerInput(Unit) {
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false)
                            pressed = true
                            down()
                            // held until the finger lifts, wherever it slides; a gesture the system takes ends it too
                            do {
                                val event = awaitPointerEvent()
                                event.changes.forEach { it.consume() }
                            } while (event.changes.any { it.pressed })
                            pressed = false
                            up?.invoke()
                        }
                    },
                contentAlignment = Alignment.Center,
            ) { FerbIcon(FerbIcons.mic, 19f, if (shown == MicState.IDLE) Ink.white else Ink.black) }
        }
        // send while there is something to send; else Stop while FERB works (Phone.swift PhoneComposer)
        if (canSend) {
            Box(
                Modifier.pressable(onSend, label = "Send").semantics { contentDescription = "Send" }
                    .size(Phone.composerButton).background(Ink.white, CircleShape),
                contentAlignment = Alignment.Center,
            ) { FerbIcon(FerbIcons.arrowUp, 17f, Ink.black) }
        } else if (onStop != null) {
            Box(
                Modifier.pressable(onStop, label = stopLabel).semantics { contentDescription = stopLabel }
                    .size(Phone.composerButton).background(Ink.white, CircleShape).testTag("composer-stop"),
                contentAlignment = Alignment.Center,
            ) { FerbIcon(FerbIcons.stop, 14f, Ink.black) }
        }
    }
    }
}

/** FERB's ivory (F4EFE7): the microphone while it listens, and the words heard before the newest. */
private val IVORY = androidx.compose.ui.graphics.Color(0xFFF4EFE7)

/** The words heard: the newest white, the rest ivory at 78 % (VOICE.md). */
private object HeardWords : androidx.compose.ui.text.input.VisualTransformation {
    override fun filter(text: androidx.compose.ui.text.AnnotatedString): androidx.compose.ui.text.input.TransformedText {
        val s = text.text
        val start = s.trimEnd().lastIndexOf(' ').let { if (it < 0) 0 else it + 1 }
        val styled = androidx.compose.ui.text.buildAnnotatedString {
            append(s)
            if (start > 0) addStyle(androidx.compose.ui.text.SpanStyle(color = IVORY.copy(alpha = 0.78f)), 0, start)
        }
        return androidx.compose.ui.text.input.TransformedText(styled, androidx.compose.ui.text.input.OffsetMapping.Identity)
    }
}
