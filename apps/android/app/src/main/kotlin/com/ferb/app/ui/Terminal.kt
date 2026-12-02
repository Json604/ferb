package com.ferb.app.ui

import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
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
internal fun TerminalRow(onClick: () -> Unit) {
    CardRow(stringResource(R.string.terminal_title), stringResource(R.string.terminal_row_detail), onClick = onClick,
        leading = { RowIcon(FerbIcons.terminal) }, trailing = { Opens() })
    Divide()
}

/** Terminal over everything: the list or one session, New terminal's sheet, the unlock asked again, its notes. */
@Composable
fun TerminalScreen(vm: FerbViewModel, insets: PhoneInsets) {
    val state by vm.terminal.view.collectAsState()
    val v = heldWhileLeaving(state) ?: return
    val t = vm.terminal
    BackHandler { t.back() }
    Box(Modifier.presenceFade().fillMaxSize().background(Ink.black).testTag("terminal")) {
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
    }
}

private const val NEW_SHEET = "new"

// ---- the list --------------------------------------------------------------------------------------------------------

@Composable
private fun TerminalListPage(v: TerminalView, t: TerminalModel, insets: PhoneInsets) {
    val list = v.list
    Column(Modifier.fillMaxSize().paddingOverBottom(insets, 8.dp, top = insets.top + 8.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(stringResource(R.string.terminal_title), 22f, FerbType.Semibold, Ink.white, Modifier.weight(1f).semantics { heading() })
            CloseButton({ t.close() })
        }
        LazyColumn(
            Modifier.weight(1f).fillMaxWidth(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (list == null || v.reconnecting) {
                item(key = "state") { Waiting(stringResource(if (list == null) R.string.terminal_opening else R.string.terminal_reconnecting)) }
            }
            if (list != null) {
                // only when there are some (kb HAND-730): the terminals opened before the hook
                if (v.banner.isNotEmpty()) item(key = "banner") { UnwrappedBanner(v.banner, t::dismissBanner) }
                if (list.sessions.isEmpty()) {
                    item(key = "empty") { EmptyList(list.hookInstalled) }
                } else {
                    item(key = "sessions") {
                        Column(Modifier.fillMaxWidth().background(Ink.darkFill, RoundedCornerShape(Phone.cardCorner)).padding(Phone.cardPadding).testTag("terminal-sessions")) {
                            list.sessions.forEachIndexed { i, s ->
                                if (i > 0) Divide()
                                CardRow(s.title, sessionDetail(s), onClick = { t.openSession(s.id) },
                                    leading = { RowIcon(FerbIcons.terminal) }, trailing = { Opens() })
                            }
                        }
                    }
                }
                if (!list.hookInstalled) {
                    item(key = "hook") {
                        PhoneText(stringResource(R.string.terminal_hook_off), 14f, color = Ink.onDark, lineSpacing = 2f,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp), align = androidx.compose.ui.text.style.TextAlign.Center)
                    }
                }
            }
        }
        Pill(stringResource(R.string.terminal_new), Modifier.padding(horizontal = 16.dp).testTag("terminal-new"), icon = FerbIcons.plus,
            onClick = if (list == null || v.needsUnlock) null else ({ t.newTerminal() }))
    }
}

@Composable
private fun sessionDetail(s: TerminalSession): String =
    if (s.startedBy == "phone") "${s.shortCwd} · ${stringResource(R.string.terminal_from_phone)}"
    else listOfNotNull(s.shortCwd, s.app).joinToString(" · ")

@Composable
private fun Waiting(text: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        RunningArc(16.dp, Ink.onDark)
        PhoneText(text, 15f, FerbType.Medium, Ink.onDark, Modifier.padding(start = 10.dp).semantics { liveRegion = LiveRegionMode.Polite })
    }
}

/** No session: start one here, or (with the Mac's hook on) open a tab there. */
@Composable
private fun EmptyList(hook: Boolean) {
    Column(Modifier.fillMaxWidth().padding(top = 48.dp, start = 16.dp, end = 16.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        FerbIcon(FerbIcons.terminal, 30f, Ink.onDark)
        PhoneText(stringResource(R.string.terminal_empty), 17f, FerbType.Semibold, Ink.white, Modifier.padding(top = 12.dp))
        PhoneText(stringResource(if (hook) R.string.terminal_empty_hint else R.string.terminal_empty_hint_here), 15f, color = Ink.onDark,
            modifier = Modifier.padding(top = 6.dp), align = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

/** The terminals FERB can't reach, only when there are some, with how to bring them in (kb HAND-730). */
@Composable
private fun UnwrappedBanner(items: List<UnwrappedTerminal>, onDismiss: () -> Unit) {
    Column(Modifier.fillMaxWidth().background(Ink.darkFill, RoundedCornerShape(Phone.cardCorner)).padding(16.dp).testTag("terminal-banner")) {
        Row(verticalAlignment = Alignment.Top) {
            FerbIcon(FerbIcons.alert, 17f, Ink.amber, Modifier.padding(top = 1.dp))
            PhoneText(pluralStringResource(R.plurals.terminal_banner_title, items.size, items.size), 15.5f, FerbType.Semibold, Ink.white,
                Modifier.weight(1f).padding(start = 10.dp, end = 8.dp))
            CloseButton(onDismiss)
        }
        PhoneText(stringResource(R.string.terminal_banner_text), 14f, color = Ink.onDark, lineSpacing = 2f, modifier = Modifier.padding(top = 4.dp, bottom = 6.dp))
        for (u in items) {
            Mono("${u.tty} · ${u.command} · ${u.shortCwd} (${u.app})", 12.5f, Ink.white.copy(alpha = 0.86f), Modifier.padding(top = 4.dp))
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
            XtermView(surface, Modifier.fillMaxSize())
            if (v.menu) SessionMenu(t, Modifier.align(Alignment.TopEnd))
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

@Composable
private fun SessionBar(v: TerminalView, t: TerminalModel, surface: XtermSurface) {
    val s = v.session
    Row(
        Modifier.fillMaxWidth().drawBehind {
            drawLine(Color.White.copy(alpha = 0.12f), Offset(0f, size.height), Offset(size.width, size.height), 1.dp.toPx())
        }.padding(start = 8.dp, end = 8.dp, top = 6.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        RoundButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.terminal_back)) { t.toList() }
        Column(Modifier.weight(1f).padding(start = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // drawn: a quiet white dot; attaching or reconnecting: the turning arc
                if (!v.attached || v.reconnecting) RunningArc(11.dp, Ink.onDark, stroke = 1.8.dp)
                else Box(Modifier.size(7.dp).background(Ink.white, CircleShape))
                PhoneText(s?.command?.ifEmpty { s.kind } ?: "", 15f, FerbType.Semibold, Ink.white, Modifier.padding(start = 7.dp), maxLines = 1)
            }
            // the folder's own name and the size, so the size always shows (the whole folder is in the list)
            val line = when {
                v.reconnecting -> stringResource(R.string.terminal_reconnecting)
                s != null -> "${s.shortCwd.trimEnd('/').substringAfterLast('/').ifEmpty { s.shortCwd }} · ${s.cols}×${s.rows}"
                else -> ""
            }
            Mono(line, 11.5f, Ink.onDark, Modifier.padding(top = 1.dp))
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

/** The session's menu: to the bottom, and Close this terminal (its programs end; a Mac tab closes too). */
@Composable
private fun SessionMenu(t: TerminalModel, modifier: Modifier) {
    Box(Modifier.fillMaxSize().pressable({ t.toggleMenu() }, label = stringResource(R.string.terminal_more)))
    Column(modifier.padding(top = 6.dp, end = 8.dp).widthIn(min = 220.dp).background(Ink.darkFill, RoundedCornerShape(20.dp)).padding(6.dp)) {
        MenuRow(stringResource(R.string.terminal_bottom), Ink.white) { t.scrollToBottom() }
        Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(1.dp).background(Color.White.copy(alpha = 0.12f)))
        MenuRow(stringResource(R.string.terminal_close), CardInk.ferb.red) { t.closeSession() }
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
 * Ctrl+O, the sticky Ctrl, Paste, /, @, F2, Ctrl+D and the draft box.
 */
@Composable
private fun QuickKeyStrip(
    v: TerminalView,
    onKeyboard: () -> Unit,
    onKey: (QuickKeys.Key) -> Unit,
    onCtrl: () -> Unit,
    onPaste: () -> Unit,
    onDraft: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().drawBehind {
            drawLine(Color.White.copy(alpha = 0.12f), Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx())
        }.horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp, vertical = 7.dp).testTag("terminal-keys"),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        KeyChip(icon = FerbIcons.keyboard, description = stringResource(R.string.terminal_keyboard), highlighted = !v.draft, onClick = onKeyboard)
        for (k in QuickKeys.first) KeyChip(k.label, danger = k.danger) { onKey(k) }
        KeyChip(stringResource(R.string.terminal_ctrl), highlighted = v.ctrl, onClick = onCtrl)
        KeyChip(stringResource(R.string.terminal_paste), onClick = onPaste)
        for (k in QuickKeys.last) KeyChip(k.label) { onKey(k) }
        KeyChip(stringResource(R.string.terminal_draft), highlighted = v.draft, onClick = onDraft)
    }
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
            .heightIn(min = 36.dp).widthIn(min = 40.dp)
            .background(if (highlighted) Ink.white else Ink.darkFill, RoundedCornerShape(10.dp))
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
    Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, top = 2.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
        Box(Modifier.weight(1f).background(Ink.darkFill, RoundedCornerShape(18.dp)).padding(horizontal = 14.dp, vertical = 11.dp)) {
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
        Box(Modifier.pressable(onSend, label = send).semantics { contentDescription = send }.size(42.dp).background(Ink.white, CircleShape),
            contentAlignment = Alignment.Center) {
            FerbIcon(if (text.isEmpty()) Icons.AutoMirrored.Rounded.KeyboardReturn else FerbIcons.arrowUp, 18f, Ink.black)
        }
    }
}

@Composable
private fun RoundButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    Box(Modifier.pressable(onClick, label = description).semantics { contentDescription = description }.size(36.dp).background(Ink.darkFill, CircleShape),
        contentAlignment = Alignment.Center) {
        FerbIcon(icon, 15f, Ink.white)
    }
}

@Composable
private fun SmallKey(label: String, ink: Color, modifier: Modifier = Modifier, description: String? = null, onClick: () -> Unit) {
    Box(
        modifier.pressable(onClick, label = description ?: label)
            .then(if (description != null) Modifier.semantics { contentDescription = description } else Modifier)
            .heightIn(min = 30.dp).background(Ink.darkFill, RoundedCornerShape(9.dp)).padding(horizontal = 9.dp),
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
    Box(Modifier.fillMaxSize().coversPage().background(Color.Black.copy(alpha = 0.55f)).testTag("terminal-locked")) {
        Card(Modifier.align(Alignment.BottomCenter).paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp), padding = 16.dp) {
            PhoneText(stringResource(R.string.terminal_locked_title), 20f, FerbType.Semibold, Ink.black, Modifier.fillMaxWidth().semantics { heading() })
            PhoneText(stringResource(R.string.terminal_locked_text), 15.5f, color = Ink.detail, lineSpacing = 2f,
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 14.dp))
            Pill(stringResource(R.string.terminal_unlock), icon = FerbIcons.fingerprint, onClick = if (unlocking) null else onUnlock)
            Pill(stringResource(R.string.terminal_leave), Modifier.padding(top = 4.dp), PillKind.PLAIN, height = 44.dp, onClick = onClose)
        }
    }
}

// ---- New terminal ----------------------------------------------------------------------------------------------------

/**
 * New terminal (the owner's experiment's sheet): a folder of the Mac, and a command typed into the new shell (blank by
 * default: a plain zsh), with claude, codex and agy one tap away.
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
        PhoneText(stringResource(R.string.terminal_new_text), 15.5f, color = Ink.detail, modifier = Modifier.padding(top = 6.dp))
        FolderBox(nt.folder, t)
        Field(nt.command, t::setCommand, stringResource(R.string.terminal_command_hint), Modifier.padding(top = 12.dp).testTag("terminal-command"),
            KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Done))
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (cmd in QUICK_COMMANDS) Pill(cmd, kind = PillKind.GREY, height = 40.dp, fill = false, onClick = { t.setCommand(cmd) })
        }
        Pill(stringResource(if (nt.starting) R.string.terminal_starting else R.string.terminal_start), Modifier.padding(top = 16.dp).testTag("terminal-start"),
            icon = FerbIcons.terminal, onClick = if (nt.starting) null else ({ t.start(estimate) }))
    }
}

/** The quick fills of New terminal's command (the owner's three agents); the field stays blank until one is tapped. */
private val QUICK_COMMANDS = listOf("claude", "codex", "agy")

@Composable
private fun FolderBox(f: FolderPick, t: TerminalModel) {
    Column(Modifier.padding(top = 14.dp).fillMaxWidth().background(Ink.fill, RoundedCornerShape(18.dp)).padding(6.dp).testTag("terminal-folder")) {
        Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 4.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            FerbIcon(FerbIcons.folderFill, 17f, Ink.black)
            Mono(f.shown, 14f, Ink.black, Modifier.weight(1f).padding(start = 9.dp, end = 8.dp))
            if (f.parent != null) {
                Box(Modifier.pressable({ t.up() }, label = stringResource(R.string.terminal_up)).heightIn(min = 32.dp)
                    .background(Ink.white, RoundedCornerShape(10.dp)).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                    PhoneText(stringResource(R.string.terminal_up), 14f, FerbType.Semibold, Ink.black)
                }
            }
        }
        Divide()
        Column(Modifier.fillMaxWidth().heightIn(max = 236.dp).verticalScroll(rememberScrollState())) {
            for (dir in f.folders) {
                CardRow(dir.name, onClick = { t.browse(dir.path, dir.locked) },
                    leading = { RowIcon(if (dir.locked) FerbIcons.lock else FerbIcons.folder) }, trailing = { Opens() })
            }
            if (f.next != null && !f.loading) {
                CardRow(stringResource(R.string.terminal_more_folders), onClick = { t.moreFolders() }, leading = { RowIcon(FerbIcons.chevronDown) })
            }
            when {
                f.loading -> Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    RunningArc(16.dp, Ink.detail)
                }
                f.problem != null -> PhoneText(noteText(f.problem), 14f, color = Ink.detail, modifier = Modifier.padding(14.dp))
                f.folders.isEmpty() -> PhoneText(stringResource(R.string.terminal_no_folders), 14f, color = Ink.detail, modifier = Modifier.padding(14.dp))
            }
        }
    }
}
