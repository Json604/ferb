package com.ferb.app.ui
import com.ferb.design.scrollbar

import com.ferb.design.verticalScrollWithBar

import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import com.ferb.design.components.backPreview
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.terminal.FolderPick
import com.ferb.app.terminal.LiveTerminalInputView
import com.ferb.app.terminal.NewTerminal
import com.ferb.app.terminal.QuickKeys
import com.ferb.app.terminal.TerminalFit
import com.ferb.app.terminal.TerminalModel
import com.ferb.app.terminal.TerminalPage
import com.ferb.app.terminal.TerminalSession
import com.ferb.app.terminal.TerminalView
import com.ferb.app.terminal.UnwrappedTerminal
import com.ferb.app.terminal.XtermSurface
import com.ferb.app.terminal.XtermView
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.MotionKind
import com.ferb.design.MotionSwitch
import com.ferb.design.Phone
import com.ferb.design.components.Card
import com.ferb.design.components.CardInk
import com.ferb.design.components.CardRow
import com.ferb.design.components.CloseButton
import com.ferb.design.components.Divide
import com.ferb.design.components.FerbSurface
import com.ferb.design.components.LocalOnFerb
import com.ferb.design.components.Opens
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.RunningArc
import com.ferb.design.components.Sheet as SheetFrame
import com.ferb.design.components.SheetTitle
import com.ferb.design.components.pressable
import com.ferb.design.coversPage
import com.ferb.design.heldWhileLeaving
import com.ferb.design.presenceFade
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom

// Terminal (kb HAND-730, PHN-857; T-1367): the owner's experiment's screens in FERB's look. A black page as Watch live
// is, FERB's dark surface for what sits on it, the lab's white sheet for New terminal. No chat bubbles anywhere: the
// terminal is xterm.js, as he chose.

/** The Mac tab's Terminal row: the page, then the phone's prompt (kb PHN-857). */
@Composable
internal fun TerminalRow(opening: Boolean = false, onClick: () -> Unit) {
    // the redesign's phonemore.terminal.way: the spinner in place of the chevron while the fingerprint and the Mac answer
    com.ferb.design.components.WrapRow(stringResource(R.string.terminal_title), detail = stringResource(R.string.terminal_row_detail),
        icon = FerbIcons.terminal, onClick = if (opening) null else onClick,
        trailing = {
            if (opening) com.ferb.design.components.Spinner(14.dp, com.ferb.design.PhoneTone.onPaperDim)
            else FerbIcon(FerbIcons.chevronRight, 13f, com.ferb.design.PhoneTone.chevron)
        })
}

/** Terminal over everything: the list or one session, New terminal's sheet, the unlock asked again, its notes. */
@Composable
fun TerminalScreen(vm: FerbViewModel, insets: PhoneInsets) {
    val state by vm.terminal.view.collectAsState()
    val v = heldWhileLeaving(state) ?: return
    val t = vm.terminal
    // first opening: the page waits under the Mac tab's row (its spinner) until the fingerprint and the Mac answer
    if (TerminalModel.opening(v)) return
    // the page shrinks toward the edge while Back is held (phonemore.android.back), then goes back a page
    Box(Modifier.backPreview(com.ferb.design.components.BackPreview.SHRINK) { t.back() }.presenceFade().fillMaxSize().background(Ink.black).testTag("terminal")) {
        FerbSurface {
            MotionSwitch(v.page, Modifier.fillMaxSize()) { page ->
                when (page) {
                    TerminalPage.List -> TerminalListPage(v, t, insets)
                    is TerminalPage.Session -> TerminalSessionPage(page.id, v, t, insets)
                }
            }
        }
        v.note?.let { n ->
            LaunchedEffect(n) {
                kotlinx.coroutines.delay(5_000)
                t.note(null)
            }
            Card(Modifier.align(Alignment.TopCenter).padding(start = 16.dp, end = 16.dp, top = insets.top + 56.dp).pressable({ t.note(null) }), padding = 14.dp) {
                PhoneText(noteText(n), 15f, color = Ink.black, modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite })
            }
        }
        if (v.needsUnlock) UnlockAgain(v.unlocking, insets, onUnlock = t::unlockAgain, onClose = t::close)
        MotionSwitch(v.newTerminal?.let { NEW_SHEET }, Modifier.fillMaxSize(), MotionKind.SHEET) {
            val held = heldWhileLeaving(v.newTerminal)
            if (held != null) NewTerminalSheet(held, t, insets)
        }
        MotionSwitch(if (v.confirmClose) CLOSE_SHEET else null, Modifier.fillMaxSize(), MotionKind.SHEET) {
            CloseQuestion(v.closing, t, insets)
        }
    }
}

private const val NEW_SHEET = "new"
private const val CLOSE_SHEET = "close"

/** Close terminal asks first: what runs in it stops, and a Mac tab's tab closes too (the iPhone's question, PHN-416). */
@Composable
private fun CloseQuestion(closing: Boolean, t: TerminalModel, insets: PhoneInsets) {
    Confirm(stringResource(R.string.terminal_close_title), stringResource(R.string.terminal_close_text), stringResource(R.string.terminal_close), insets,
        { t.cancelClose() }, busy = closing, working = stringResource(R.string.terminal_closing), icon = FerbIcons.close) { t.closeSession() }
}

// ---- the list --------------------------------------------------------------------------------------------------------

@Composable
private fun TerminalListPage(v: TerminalView, t: TerminalModel, insets: PhoneInsets) {
    val list = v.list
    Column(Modifier.fillMaxSize().paddingOverBottom(insets, 12.dp, top = insets.top)) {
        com.ferb.design.components.DarkHead(stringResource(R.string.terminal_title), { t.close() }, closeLabel = stringResource(R.string.live_close))
        val sessions = androidx.compose.foundation.lazy.rememberLazyListState()
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth().scrollbar(sessions),
            state = sessions,
            contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = 16.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (list == null || v.reconnecting) {
                item(key = "state") { Waiting(stringResource(if (list == null) R.string.terminal_opening else R.string.terminal_reconnecting)) }
            }
            if (list != null) {
                // only when there are some (kb HAND-730): the terminals opened before the hook
                if (v.banner.isNotEmpty()) item(key = "banner") { UnwrappedBanner(v.banner, t::dismissBanner) }
                if (list.sessions.isEmpty()) {
                    item(key = "empty") { EmptyList() }
                } else {
                    item(key = "sessions") {
                        // under "Reconnecting…" the rows stay, at 55%
                        Column(Modifier.fillMaxWidth().alpha(if (v.reconnecting) 0.55f else 1f).background(TERMINAL_SURFACE, RoundedCornerShape(Phone.cardCorner))
                            .padding(6.dp).testTag("terminal-sessions")) {
                            list.sessions.forEachIndexed { i, s ->
                                if (i > 0) Box(Modifier.fillMaxWidth().padding(horizontal = 14.dp).height(1.dp).background(TERMINAL_LINE))
                                SessionRow(s, onClick = { t.openSession(s.id) }, onMore = { t.askClose(s.id) })
                            }
                        }
                    }
                }
                if (!list.hookInstalled) {
                    item(key = "hook") {
                        PhoneText(stringResource(R.string.terminal_hook_off), com.ferb.design.PhoneInk.NOTE, Ink.white.copy(alpha = 0.55f),
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp))
                    }
                }
            }
        }
        // the lab's grey pill, as Watch live's (off FERB's surface: the light grey, as the iPhone draws it)
        CompositionLocalProvider(LocalOnFerb provides false) {
            Pill(stringResource(R.string.terminal_new), Modifier.padding(horizontal = 20.dp).alpha(if (list == null) 0.45f else 1f).testTag("terminal-new"),
                PillKind.GREY, FerbIcons.plus, height = 50.dp, onClick = if (list == null || v.needsUnlock) null else ({ t.newTerminal() }))
        }
    }
}

/**
 * One session (the iPhone's TerminalRow, PHN-416): the terminal's mark, its title and where it is, its size, and ⋯ for
 * Close terminal (asked first).
 */
@Composable
private fun SessionRow(s: TerminalSession, onClick: () -> Unit, onMore: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).pressable(onClick).semantics(mergeDescendants = true) {}.padding(start = 12.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(28.dp), contentAlignment = Alignment.Center) { FerbIcon(FerbIcons.terminal, 19f, Ink.white) }
            Spacer(Modifier.width(14.dp))
            // the whole title and folder, wrapping (the redesign's phonemore.terminal.list)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText(s.title, com.ferb.design.PhoneInk.STRONG, Ink.white)
                PhoneText(sessionDetail(s), com.ferb.design.PhoneInk.NOTE, Ink.white.copy(alpha = 0.6f))
            }
            Spacer(Modifier.width(6.dp))
            Mono("${s.cols}×${s.rows}", 13f, Ink.white.copy(alpha = 0.4f), weight = FerbType.Medium)
        }
        val more = stringResource(R.string.terminal_more)
        Box(Modifier.pressable(onMore, label = more).semantics { contentDescription = more }.width(36.dp).height(44.dp), contentAlignment = Alignment.Center) {
            FerbIcon(Icons.Rounded.MoreHoriz, 16f, Ink.white.copy(alpha = 0.65f))
        }
    }
}

@Composable
private fun sessionDetail(s: TerminalSession): String =
    if (s.startedBy == "phone") "${s.shortCwd} · ${stringResource(R.string.terminal_from_phone)}"
    else listOfNotNull(s.shortCwd, s.app).joinToString(" · ")

@Composable
private fun Waiting(text: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        com.ferb.design.components.Spinner(15.dp, Ink.white.copy(alpha = 0.6f))
        PhoneText(text, com.ferb.design.PhoneInk.LABEL, Ink.white.copy(alpha = 0.6f), Modifier.padding(start = 10.dp).semantics { liveRegion = LiveRegionMode.Polite })
    }
}

/** No session: start one here, or open a terminal on the Mac; one line, as the iPhone draws it (PHN-416). */
@Composable
private fun EmptyList() {
    PhoneText(stringResource(R.string.terminal_empty), com.ferb.design.PhoneInk.BODY, Ink.white.copy(alpha = 0.7f),
        Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, top = 6.dp))
}

/**
 * The terminals FERB can't reach, only when there are some, with how to bring them in (kb HAND-730); drawn as the
 * iPhone draws it (PHN-416): an amber dot on the title's line, a quiet ×, each tty in an amber tag.
 */
@Composable
private fun UnwrappedBanner(items: List<UnwrappedTerminal>, onDismiss: () -> Unit) {
    val px = with(LocalDensity.current) { 1.dp.roundToPx() }
    Column(
        Modifier.fillMaxWidth().background(TERMINAL_SURFACE, RoundedCornerShape(Phone.cardCorner)).padding(16.dp).testTag("terminal-banner"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            // the dot's bottom 1 under the title's first baseline, the ×'s bottom on it (SwiftUI's firstTextBaseline)
            Box(Modifier.alignBy { it.measuredHeight - px }.size(9.dp).background(Ink.amber, CircleShape))
            PhoneText(stringResource(R.string.terminal_banner_title), 16f, FerbType.Semibold, Ink.white, Modifier.weight(1f).alignByBaseline())
            Spacer(Modifier.width(4.dp))
            Box(
                Modifier.alignBy { it.measuredHeight }.pressable(onDismiss, label = "Close").semantics { contentDescription = "Close" }
                    .size(30.dp).background(Color.White.copy(alpha = 0.1f), CircleShape),
                contentAlignment = Alignment.Center,
            ) { FerbIcon(FerbIcons.close, 12f, Ink.onDark) }
        }
        PhoneText(stringResource(R.string.terminal_banner_text), 14f, color = Ink.onDark)
        Column(Modifier.padding(top = 2.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (u in items) {
                Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Mono(u.tty, 12f, Ink.amber, Modifier.background(Ink.amber.copy(alpha = 0.16f), RoundedCornerShape(5.dp))
                        .padding(horizontal = 6.dp, vertical = 2.dp), weight = FerbType.Semibold)
                    PhoneText("${u.command} · ${u.shortCwd} (${u.app})", 13.5f, color = Ink.white, maxLines = 1)
                }
            }
        }
    }
}

// ---- one session -----------------------------------------------------------------------------------------------------

@Composable
private fun TerminalSessionPage(id: String, v: TerminalView, t: TerminalModel, insets: PhoneInsets) {
    val surface = remember(id) { XtermSurface() }
    var input by remember { mutableStateOf<LiveTerminalInputView?>(null) }
    var focusNext by remember { mutableStateOf(false) }
    var draftText by remember { mutableStateOf("") }
    val clipboard = LocalClipboardManager.current
    DisposableEffect(surface) {
        surface.onReady = { c, r -> t.surfaceReady(surface, c, r) }
        surface.onResize = { c, r -> t.resized(c, r) }
        surface.onInput = { t.type(it) }
        onDispose { t.surfaceGone(surface) }
    }
    // a tap on the terminal brings the keyboard (not while the draft box has it)
    SideEffect { surface.onTap = { if (!v.draft) input?.focusAndShowKeyboard() } }
    Column(Modifier.fillMaxSize().paddingOverBottom(insets, 0.dp, top = insets.top)) {
        SessionBar(v, t, surface)
        Box(Modifier.weight(1f).fillMaxWidth()) {
            if (!v.draft) {
                // the 1 by 1 field the keyboard types into (trap 6: the WebView never takes it)
                AndroidView(
                    modifier = Modifier.size(1.dp),
                    factory = { ctx ->
                        LiveTerminalInputView(ctx).also { f ->
                            input = f
                            if (focusNext) {
                                focusNext = false
                                f.post { f.focusAndShowKeyboard() }
                            }
                        }
                    },
                    update = { f ->
                        f.onSendBytes = { t.type(it) }
                        f.onPasteMultiLine = { t.paste(it) }
                        input = f
                    },
                )
            }
            // attaching or coming back: the screen at 45% under the bar's turning mark (the redesign's phonemore.terminal.session)
            XtermView(surface, Modifier.fillMaxSize().alpha(if (!v.attached || v.reconnecting) 0.45f else 1f))
            if (v.menu) SessionMenu(t, Modifier.align(Alignment.TopEnd))
        }
        // keys that may not have reached the Mac: said above the keys with an amber dot until the next one goes
        if (v.inputLost) {
            Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, bottom = 8.dp)
                .background(TERMINAL_SURFACE, RoundedCornerShape(com.ferb.design.PhoneRadius.inner)).padding(14.dp)
                .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }.testTag("terminal-input-lost"),
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.padding(top = 6.dp).size(8.dp).background(Ink.amber, CircleShape))
                PhoneText(stringResource(R.string.terminal_input_lost), com.ferb.design.PhoneInk.BODY, Ink.white)
            }
        }
        QuickKeyStrip(
            v,
            onKeyboard = {
                if (v.draft) {
                    focusNext = true
                    t.toggleDraft()
                } else {
                    input?.focusAndShowKeyboard()
                }
            },
            onKey = { key ->
                // a key that moves or ends the line starts the keyboard's word over (trap 6)
                if (QuickKeys.resetsWord(key.bytes)) input?.resetBuffer()
                t.type(key.bytes)
            },
            onCtrl = t::toggleCtrl,
            onPaste = {
                clipboard.getText()?.text?.takeIf { it.isNotEmpty() }?.let { clip -> if (v.draft) draftText += clip else t.paste(clip) }
            },
            onDraft = {
                if (!v.draft) input?.hideKeyboard()
                t.toggleDraft()
            },
        )
        if (v.draft) {
            DraftBox(draftText, { draftText = it }) {
                val text = draftText
                draftText = ""
                t.sendDraft(text)
            }
        }
    }
}

/**
 * The session's bar, drawn as the iPhone draws it (PHN-416): back, the dot (drawn) or the turning mark (attaching,
 * reconnecting), the Mac's title, the folder and the size (the folder gives way, so the size always shows), the fit,
 * the text size and More; a line under it.
 */
@Composable
private fun SessionBar(v: TerminalView, t: TerminalModel, surface: XtermSurface) {
    val s = v.session
    Row(
        Modifier.fillMaxWidth().drawBehind {
            drawLine(TERMINAL_LINE, Offset(0f, size.height), Offset(size.width, size.height), 1.dp.toPx())
        }.padding(start = 8.dp, end = 8.dp, top = 6.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        RoundButton(Icons.Rounded.ChevronLeft, stringResource(R.string.terminal_back)) { t.toList() }
        Column(Modifier.weight(1f).padding(start = 4.dp).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (v.attached && !v.reconnecting) Box(Modifier.size(7.dp).background(Ink.white, CircleShape))
                else RunningArc(11.dp, Ink.onDark, stroke = 1.8.dp)
                PhoneText(s?.title.orEmpty(), 15f, FerbType.Semibold, Ink.white, maxLines = 1)
            }
            if (v.reconnecting) {
                Mono(stringResource(R.string.terminal_reconnecting), 11.5f, Ink.onDark)
            } else if (s != null) {
                Row {
                    Mono(s.shortCwd, 11.5f, Ink.onDark, Modifier.weight(1f, fill = false))
                    Mono(" · ${s.cols}×${s.rows}", 11.5f, Ink.onDark)
                }
            }
        }
        if (s != null) {
            val label = stringResource(when (s.fit) {
                TerminalFit.AUTO -> R.string.terminal_fit_auto
                TerminalFit.PHONE -> R.string.terminal_fit_phone
                TerminalFit.MAC -> R.string.terminal_fit_mac
            })
            SmallKey(label, if (v.fitting) Ink.onDark else Ink.white, Modifier.testTag("terminal-fit")) { t.cycleFit() }
        }
        SmallKey("A−", Ink.white, description = stringResource(R.string.terminal_smaller)) { surface.adjustFontSize(-1) }
        SmallKey("A+", Ink.white, description = stringResource(R.string.terminal_larger)) { surface.adjustFontSize(1) }
        RoundButton(Icons.Rounded.MoreHoriz, stringResource(R.string.terminal_more)) { t.toggleMenu() }
    }
}

/** The lines between the bar, the terminal and the strip (FERB's line on black). */
private val TERMINAL_LINE = Color.White.copy(alpha = 0.12f)

/** The terminal's raised surface (the lab's TermTone.surface, Tone.ink2). */
private val TERMINAL_SURFACE = Color(0xFF1B1916)

/**
 * The session's menu: to the end, and Close terminal (asked first: its programs end; a Mac tab closes too). FERB's own
 * dark panel under the bar, as the iPhone's (PHN-416); a tap anywhere else puts it away.
 */
@Composable
private fun SessionMenu(t: TerminalModel, modifier: Modifier) {
    Box(Modifier.fillMaxSize().pressable({ t.toggleMenu() }, label = stringResource(R.string.terminal_more)))
    Column(modifier.padding(top = 6.dp, end = 8.dp).width(240.dp).background(Ink.darkFill, RoundedCornerShape(20.dp)).padding(6.dp).testTag("terminal-menu")) {
        MenuRow(stringResource(R.string.terminal_scroll_end), Ink.white) { t.scrollToBottom() }
        Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(1.dp).background(TERMINAL_LINE))
        MenuRow(stringResource(R.string.terminal_close), CardInk.ferb.red) { t.askClose() }
    }
}

@Composable
private fun MenuRow(text: String, ink: Color, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().pressable(onClick, label = text).heightIn(min = 48.dp).padding(horizontal = 12.dp), contentAlignment = Alignment.CenterStart) {
        PhoneText(text, 16f, FerbType.Medium, ink, maxLines = 1)
    }
}

/**
 * The quick keys (the owner's experiment's strip, in its order): the keyboard, Esc, ⇧Tab, Tab, Ctrl+C, the arrows,
 * Ctrl+O, the sticky Ctrl, Paste, /, @, F2, Ctrl+D and the draft box. 48 high, caps 34 high and at least 40 wide, as
 * the iPhone's (PHN-416).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuickKeyStrip(
    v: TerminalView,
    onKeyboard: () -> Unit,
    onKey: (QuickKeys.Key) -> Unit,
    onCtrl: () -> Unit,
    onPaste: () -> Unit,
    onDraft: () -> Unit,
) {
    val scroll = rememberScrollState()
    Row(
        Modifier.fillMaxWidth().drawBehind {
            drawLine(TERMINAL_LINE, Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx())
        }.fadeEdges(start = scroll.value > 0, end = scroll.canScrollForward)
            .horizontalScroll(scroll).padding(horizontal = 8.dp, vertical = 7.dp).testTag("terminal-keys"),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // on while the keyboard is up for the terminal (the iPhone's keyboard key, PHN-416)
        KeyChip(icon = FerbIcons.keyboard, description = stringResource(R.string.terminal_keyboard), highlighted = WindowInsets.isImeVisible && !v.draft,
            onClick = onKeyboard)
        for (k in QuickKeys.first) KeyChip(k.label, danger = k.danger) { onKey(k) }
        KeyChip(stringResource(R.string.terminal_ctrl), highlighted = v.ctrl, onClick = onCtrl)
        KeyChip(stringResource(R.string.terminal_paste), onClick = onPaste)
        for (k in QuickKeys.last) KeyChip(k.label) { onKey(k) }
        KeyChip(stringResource(R.string.terminal_draft), highlighted = v.draft, onClick = onDraft)
    }
}

/** The strip fades out where more keys wait (the redesign: 6% in from the start once scrolled, the last 12% at the end). */
private fun Modifier.fadeEdges(start: Boolean, end: Boolean): Modifier =
    graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }.drawWithContent {
        drawContent()
        val stops = arrayOf(
            0f to if (start) Color.Transparent else Color.Black,
            (if (start) 0.06f else 0f) to Color.Black,
            (if (end) 0.88f else 1f) to Color.Black,
            1f to if (end) Color.Transparent else Color.Black,
        )
        drawRect(androidx.compose.ui.graphics.Brush.horizontalGradient(*stops), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
    }

@Composable
private fun KeyChip(
    label: String? = null,
    icon: ImageVector? = null,
    description: String? = null,
    highlighted: Boolean = false,
    danger: Boolean = false,
    onClick: () -> Unit,
) {
    val view = LocalView.current
    val fg = when {
        highlighted -> Ink.black
        danger -> CardInk.ferb.red
        else -> Ink.white
    }
    Box(
        Modifier.pressable({ view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onClick() }, label = description ?: label)
            .heightIn(min = 34.dp).widthIn(min = 40.dp)
            .background(if (highlighted) Ink.white else Ink.darkFill, RoundedCornerShape(9.dp))
            .then(if (description != null) Modifier.semantics { contentDescription = description } else Modifier)
            .padding(horizontal = 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (icon != null) FerbIcon(icon, 15f, fg) else Mono(label.orEmpty(), 13f, fg, weight = FerbType.Semibold)
    }
}

/** The draft box: lines written with the keyboard's help, then sent at once with Enter after them (trap 7). */
@Composable
private fun DraftBox(text: String, onChange: (String) -> Unit, onSend: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.Bottom) {
        Box(Modifier.weight(1f).heightIn(min = 44.dp).background(Ink.darkFill, RoundedCornerShape(20.dp)).padding(horizontal = 14.dp, vertical = 10.dp),
            contentAlignment = Alignment.CenterStart) {
            val hint = stringResource(R.string.terminal_draft_hint)
            BasicTextField(
                text, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint },
                textStyle = FerbType.style(15f, color = Ink.white), cursorBrush = SolidColor(Ink.white), maxLines = 5,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = true),
            )
            if (text.isEmpty()) PhoneText(hint, 15f, color = Ink.onDark, maxLines = 1)
        }
        Spacer(Modifier.width(8.dp))
        val send = stringResource(R.string.terminal_send)
        Box(Modifier.pressable(onSend, label = send).semantics { contentDescription = send }.size(44.dp).background(Ink.white, CircleShape),
            contentAlignment = Alignment.Center) {
            FerbIcon(if (text.isEmpty()) Icons.AutoMirrored.Rounded.KeyboardReturn else FerbIcons.arrowUp, 17f, Ink.black)
        }
    }
}

/** Back and More: a 36 circle on the dark fill (the top bar's round buttons). */
@Composable
private fun RoundButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    Box(Modifier.pressable(onClick, label = description).semantics { contentDescription = description }.size(36.dp).background(Ink.darkFill, CircleShape),
        contentAlignment = Alignment.Center) {
        FerbIcon(icon, 15f, Ink.white)
    }
}

/** The fit, A− and A+: words on the dark fill, 30 high. */
@Composable
private fun SmallKey(label: String, ink: Color, modifier: Modifier = Modifier, description: String? = null, onClick: () -> Unit) {
    Box(
        modifier.pressable(onClick, label = description ?: label)
            .then(if (description != null) Modifier.semantics { contentDescription = description } else Modifier)
            .height(30.dp).background(Ink.darkFill, RoundedCornerShape(9.dp)).padding(horizontal = 9.dp),
        contentAlignment = Alignment.Center,
    ) {
        PhoneText(label, 12.5f, FerbType.Medium, ink, maxLines = 1)
    }
}

/** A line in a fixed-width face (a terminal's own words: ttys, commands, folders, sizes). */
@Composable
private fun Mono(text: String, size: Float, color: Color, modifier: Modifier = Modifier, weight: FontWeight = FontWeight.Normal) {
    BasicText(text, modifier, FerbType.style(size, weight, color).copy(fontFamily = FontFamily.Monospace, letterSpacing = 0.sp),
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}

// ---- the unlock asked again ------------------------------------------------------------------------------------------

/** The Mac wants the phone's unlock again (`fresh_unlock_required`); the prompt came by itself once, this is the way back. */
@Composable
private fun UnlockAgain(unlocking: Boolean, insets: PhoneInsets, onUnlock: () -> Unit, onClose: () -> Unit) {
    // over the page, which takes no touch while it shows
    // the redesign's phonemore.terminal.way · Locked again: the terminal's dark page with its title and ×, the lock, what
    // happened, the unlock as the one white pill ("Unlocking" while the prompt is up) and Close Terminal on colour
    Box(Modifier.fillMaxSize().coversPage().background(Color.Black).padding(top = insets.top).testTag("terminal-locked")) {
        com.ferb.design.components.DarkHead(stringResource(R.string.terminal_title), onClose, closeLabel = stringResource(R.string.live_close))
        Column(Modifier.align(Alignment.Center).padding(horizontal = 36.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            FerbIcon(FerbIcons.lockFill, 26f, Ink.white.copy(alpha = 0.7f), Modifier.padding(bottom = 6.dp))
            PhoneText(stringResource(R.string.terminal_locked_title), com.ferb.design.PhoneInk.HEADING, Ink.white, Modifier.semantics { heading() },
                align = androidx.compose.ui.text.style.TextAlign.Center)
            PhoneText(stringResource(R.string.terminal_locked_text), com.ferb.design.PhoneInk.BODY, Ink.white.copy(alpha = 0.65f),
                align = androidx.compose.ui.text.style.TextAlign.Center)
        }
        Column(Modifier.align(Alignment.BottomCenter).paddingOverBottom(insets, 12.dp, start = 20.dp, end = 20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Pill(stringResource(R.string.terminal_unlock), kind = PillKind.WHITE, icon = FerbIcons.fingerprint, height = 50.dp,
                phase = if (unlocking) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.terminal_unlocking)) else com.ferb.design.components.ActionPhase.Idle,
                onClick = if (unlocking) null else onUnlock)
            Pill(stringResource(R.string.terminal_leave), kind = PillKind.ON_COLOUR, height = 48.dp, onClick = onClose)
        }
    }
}

// ---- New terminal ----------------------------------------------------------------------------------------------------

/**
 * New terminal (the owner's experiment's sheet), drawn as the iPhone draws it (FerbDesign Terminal.swift, PHN-416): a
 * folder on the Mac (a place, then into folders, a page at a time), an optional command (empty by default; claude,
 * codex and agy one tap away), Start terminal.
 */
@Composable
private fun NewTerminalSheet(nt: NewTerminal, t: TerminalModel, insets: PhoneInsets) {
    val title = stringResource(R.string.terminal_new)
    val config = LocalConfiguration.current
    // the phone's terminal size before its first screen measured itself (12 px type: about 7.2 by 14.2 per cell)
    val estimate = remember(config) {
        ((config.screenWidthDp - 14) / 7.2f).toInt() to ((config.screenHeightDp - 160) / 14.2f).toInt()
    }
    SheetFrame(title = title, bottomInset = insets.bottom, onDismiss = { t.cancelNew() }) {
        SheetTitle(title) { t.cancelNew() }
        Label(stringResource(R.string.terminal_folder), Modifier.padding(top = 14.dp))
        Row(Modifier.padding(top = 8.dp).fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (p in TerminalModel.PLACES) {
                val name = if (p == "~") stringResource(R.string.terminal_home) else p.substringAfterLast('/')
                TermChip(name, on = nt.folder.shown == p) { t.goTo(p) }
            }
        }
        FolderBox(nt.folder, t)
        Label(stringResource(R.string.terminal_command), Modifier.padding(top = 18.dp))
        CommandField(nt.command, t::setCommand, stringResource(R.string.terminal_command_hint)) { t.start(estimate) }
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (c in TerminalModel.COMMANDS) TermChip(c, on = nt.command == c, mono = true) { t.chooseCommand(c) }
        }
        // a start that failed: one red line just above Start terminal, where the finger was
        nt.problem?.let {
            PhoneText(noteText(it), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.red,
                Modifier.fillMaxWidth().padding(top = 14.dp).semantics { liveRegion = LiveRegionMode.Polite }.testTag("terminal-start-problem"))
        }
        Pill(stringResource(R.string.terminal_start), Modifier.padding(top = if (nt.problem != null) 10.dp else 16.dp).testTag("terminal-start"),
            icon = FerbIcons.terminal,
            phase = if (nt.starting) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.terminal_starting_now)) else com.ferb.design.components.ActionPhase.Idle,
            onClick = if (nt.starting) null else ({ t.start(estimate) }))
    }
}

/** A label over a part of the sheet ("Folder on your Mac", "Command (optional)"). */
@Composable
private fun Label(text: String, modifier: Modifier) {
    PhoneText(text, com.ferb.design.PhoneInk.LABEL, com.ferb.design.PhoneTone.onPaperDim, modifier.semantics { heading() })
}

/** A small choice: a place, a command (black while it is the one chosen). */
@Composable
private fun TermChip(title: String, on: Boolean, mono: Boolean = false, onClick: () -> Unit) {
    Box(
        Modifier.pressable(onClick, label = title).semantics { selected = on }.height(34.dp)
            .background(if (on) Ink.black else Ink.fill, CircleShape).padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        val ink = if (on) Ink.white else Ink.black
        if (mono) Mono(title, 14f, ink, weight = FerbType.Semibold) else PhoneText(title, 14f, FerbType.Semibold, ink, maxLines = 1)
    }
}

/** The command typed into the new shell; Done starts it. */
@Composable
private fun CommandField(value: String, onChange: (String) -> Unit, hint: String, onDone: () -> Unit) {
    Box(Modifier.padding(top = 8.dp).fillMaxWidth().height(54.dp).background(Ink.fill, RoundedCornerShape(com.ferb.design.PhoneRadius.chip + 2.dp)).padding(horizontal = 16.dp),
        contentAlignment = Alignment.CenterStart) {
        BasicTextField(
            value, onChange, Modifier.fillMaxWidth().testTag("terminal-command").semantics { contentDescription = hint },
            textStyle = FerbType.style(15f, color = Ink.black).copy(fontFamily = FontFamily.Monospace, letterSpacing = 0.sp),
            cursorBrush = SolidColor(Ink.black), singleLine = true,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = { onDone() }),
        )
        if (value.isEmpty()) Mono(hint, 15f, Ink.faint)
    }
}

@Composable
private fun FolderBox(f: FolderPick, t: TerminalModel) {
    Column(Modifier.padding(top = 10.dp).fillMaxWidth().background(Ink.fill, RoundedCornerShape(18.dp)).testTag("terminal-folder")) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            FerbIcon(FerbIcons.folderFill, 16f, Ink.black)
            // the whole path, wrapping
            BasicText(f.shown, Modifier.weight(1f).padding(start = 8.dp, end = 8.dp),
                FerbType.style(14f, FerbType.Medium, Ink.black).copy(fontFamily = FontFamily.Monospace, letterSpacing = 0.sp))
            // no Up at the Mac's home (the redesign's phonemore.terminal.new)
            if (f.parent != null && f.shown != "~") {
                val up = stringResource(R.string.terminal_up)
                Row(Modifier.pressable({ t.up() }, label = up).height(30.dp).background(Ink.white, CircleShape).padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    FerbIcon(FerbIcons.arrowUp, 12f, Ink.black)
                    PhoneText(up, 14f, FerbType.Semibold, Ink.black)
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(Ink.line))
        Column(Modifier.fillMaxWidth().heightIn(max = 210.dp).verticalScrollWithBar()) {
            for (dir in f.folders) {
                FolderRow(dir.name, if (dir.locked) FerbIcons.lock else FerbIcons.folder) { t.browse(dir.path, dir.locked) }
            }
            if (f.next != null && !f.loading) {
                FolderRow(stringResource(R.string.terminal_more_folders), FerbIcons.chevronDown, chevron = false) { t.moreFolders() }
            }
            when {
                // the spinner after the words (the redesign's phonemore.terminal.new "Reading the folders")
                f.loading -> com.ferb.design.components.PaperLoader(stringResource(R.string.terminal_folders_loading),
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = if (f.folders.isEmpty()) 12.dp else 10.dp))
                // a folder that couldn't be read: red, with Try again
                f.problem != null -> com.ferb.design.components.PaperProblem(noteText(f.problem), Modifier.padding(8.dp),
                    action = if (f.retry != null) stringResource(R.string.try_again) else null, onAction = { t.retryFolder() })
                f.folders.isEmpty() -> PhoneText(stringResource(R.string.terminal_no_folders), com.ferb.design.PhoneInk.BODY, com.ferb.design.PhoneTone.onPaperDim,
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp).semantics { liveRegion = LiveRegionMode.Polite })
            }
        }
    }
}

/** A folder inside the one shown (a lock on a key place, PHN-121), or More folders. */
@Composable
private fun FolderRow(name: String, icon: ImageVector, chevron: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().pressable(onClick, label = name).height(42.dp).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(22.dp), contentAlignment = Alignment.Center) { FerbIcon(icon, 16f, com.ferb.design.PhoneTone.onPaperDim) }
        PhoneText(name, com.ferb.design.PhoneInk.BODY, Ink.black, Modifier.weight(1f).padding(start = 10.dp, end = 8.dp), maxLines = 1)
        if (chevron) FerbIcon(FerbIcons.chevronRight, 12f, Ink.faint)
    }
}
