package com.ferb.app.ui

import com.ferb.design.verticalScrollWithBar

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.TextObfuscationMode
import androidx.compose.foundation.text.input.clearText
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import com.ferb.design.components.pressable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.width
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.PhoneSettings
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.UiState
import com.ferb.app.model.Question
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.ExactCommand
import com.ferb.design.components.PhoneSwitch
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.SecretCodeBoxes
import com.ferb.design.components.SecretKeypad
import com.ferb.design.components.Sheet as SheetFrame
import com.ferb.design.components.SheetIcon
import com.ferb.design.components.SheetTitle
import com.ferb.design.components.WrapRow
import com.ferb.design.components.SwitchRow
import com.ferb.design.components.RowStack
import com.ferb.design.components.LongSheet
import com.ferb.design.components.PaperSaved
import com.ferb.design.components.PaperChip
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.ProfileSheet
import com.ferb.design.screens.QuestionSheet
import com.ferb.design.screens.RelaySheet
import com.ferb.app.model.SpeechKind
import com.ferb.mobile.AnswerInput
import java.text.DateFormat
import java.util.Date

/** What the sheets ask of the activity: the switches that act on Android itself. */
interface Host {
    fun stayConnected(on: Boolean)
    fun blockScreenshots(on: Boolean)
    fun askNotifications()

    /** The one tap that lets FERB's questions reach this phone again (kb PHN-765): Android's page, or Stay connected. */
    fun fixNotifications(b: com.ferb.app.NotifyBlocker) {}

    /** Android's page for FERB, where a permission he said no to is turned on (a toast's Open settings, APP-1165). */
    fun openAppSettings() {}

    /** The system's picker for files to send to the Mac ([forChat]: they go with the next message). */
    fun pickFiles(forChat: Boolean)

    /** The owner's tap on a fetched file: the system's Open with or Share sheet. */
    fun handOut(key: String, file: java.io.File, name: String, share: Boolean)

    /** The system's folder picker (ACTION_OPEN_DOCUMENT_TREE, no storage permission): a folder to send whole. */
    fun pickFolder(forChat: Boolean) {}

    /** A fetched folder's files, shared together (a folder can't be opened in another app). */
    fun shareMany(files: List<java.io.File>) {}

    /** The owner's switch for sharing this phone's city (SENSE-420): Android's own question when turned on. */
    fun shareCity(on: Boolean) {}

    /** The owner said yes to the Mac's request for the exact location: Android's question if needed, then the fix. */
    fun shareExact(requestId: String) {}

    /** Android allowed FERB the microphone (speaking to FERB, PHN-604). */
    fun microphoneAllowed(): Boolean = false

    /** The owner read FERB's words about speaking ([kind]; null: he had already) and goes on: Android's question if needed. */
    fun allowMicrophone(kind: com.ferb.app.model.SpeechKind?) {}
}

/** The sheet over the page (Mobile.swift Sheet; MobileScreens.swift's sheets), or nothing. */
@Composable
fun Sheets(vm: FerbViewModel, ui: UiState, sheet: Sheet?, insets: PhoneInsets, host: Host) {
    val close = { vm.show(null) }
    when (sheet) {
        null -> Unit
        // phonemore.sheet.relay: the link's real state; "Trying for a direct connection" only while on the shared relay
        // and the link keeps looking (PHN-425); when it goes direct while open, "Connected directly" with a done mark
        Sheet.Relay -> {
            val path = ui.link?.takeIf { it.phase == com.ferb.mobile.LinkPhase.ONLINE }?.path
            val direct = path == com.ferb.mobile.LinkPath.DIRECT
            RelaySheet(relayCopy(ui), insets, onClose = close, trying = path == com.ferb.mobile.LinkPath.PUBLIC_RELAY, direct = direct)
        }
        Sheet.Connection -> ConnectionSheetFor(vm, ui, insets, close)
        Sheet.Profile -> Profile(vm, ui, insets, host, close)
        // the redesign's confirm (phonemore.sheet.stop)
        Sheet.StopAll -> StopAllSheet(vm, ui, insets, close)
        Sheet.Settings -> SettingsSheet(vm, ui, insets, close)
        is Sheet.Days -> DaysSheet(vm, ui, sheet.key, insets)
        is Sheet.Live -> LiveScreen(vm, insets)
        Sheet.Insomnia -> InsomniaSheet(vm, ui, insets)
        Sheet.Camera -> CameraScreen(vm, ui, insets)
        // a running task's short view (kb PHN-725; FERB.app's TaskShortView): its picture, title, line, Watch live, Stop
        is Sheet.Task -> {
            val r = ui.running?.tasks?.firstOrNull { it.taskId == sheet.taskId }
            val shown by vm.live.view.collectAsState()
            val picture = shown?.frame?.let { androidx.compose.runtime.remember(it) { it.asImageBitmap() } }
            // a task that waits on his answer: the sheet says FERB has a question, and the question itself (phonemore.sheet.task)
            val open = ui.questions.firstOrNull { it.taskId == sheet.taskId && !it.held }
            val title = if (open != null) stringResource(R.string.task_short_question_title) else r?.title ?: stringResource(R.string.question_default_title)
            SheetFrame(title = title, bottomInset = insets.bottom, onDismiss = close) {
                SheetTitle(title, close)
                val asking = androidx.compose.runtime.remember(sheet.taskId) { androidx.compose.runtime.mutableStateOf(false) }
                val progress = (ui.work.running + ui.work.waiting).firstOrNull { it.taskId == sheet.taskId }?.progress
                val res = androidx.compose.ui.platform.LocalContext.current.resources
                com.ferb.design.components.TaskShortView(
                    com.ferb.design.components.WorkTask(sheet.taskId, r?.title ?: "", shown?.line ?: r?.line ?: "", r?.waiting == true, r?.paused == true, picture),
                    empty = shown?.ended?.let { noteText(it) } ?: shown?.empty,
                    onWatch = { vm.watchLive(sheet.taskId) }, onStop = { asking.value = false; vm.stop(sheet.taskId) },
                    watchLive = stringResource(R.string.live_title), words = stopWords(),
                    stage = stopStage(vm, ui, sheet.taskId, asking.value), onAsk = { asking.value = it },
                    progress = progress, count = progressCount(),
                    countDone = { a, b -> res.getString(R.string.task_short_done_count, a, b) },
                    question = open?.let { it.title ?: it.reason.takeIf(String::isNotBlank) },
                    short = com.ferb.design.components.ShortWords(stringResource(R.string.live_waiting), stringResource(R.string.task_short_stopping),
                        stringResource(R.string.stopped), stringResource(R.string.task_short_stopped_kept), stringResource(R.string.task_short_waiting_answer)),
                )
            }
        }
        // every running task, from a tap on the work row's picture when more than one runs (APP-1229; FERB.app's list
        // behind +N): each row its live picture, name and line, opening its short view; it folds once nothing runs
        Sheet.Running -> {
            // the chat's own tasks: the temporary chat's while it is on, as its work row shows them
            val tasks = (if (ui.temporary != null) ui.temporary.running else ui.running)?.tasks.orEmpty()
            androidx.compose.runtime.LaunchedEffect(tasks.isEmpty()) { if (tasks.isEmpty()) close() }
            val pictures by vm.thumbnails.pictures.collectAsState()
            LongSheet(stringResource(R.string.tasks_running), insets.bottom, insets.top + 72.dp, close, Modifier.testTag("running-tasks")) {
                com.ferb.design.components.RunningTasksList(
                    tasks.map { t ->
                        // its own picture, or (a task whose parts show theirs, APP-891) one of its parts'
                        val picture = t.taskId?.let { id -> pictures[id] ?: pictures.entries.firstOrNull { it.key.startsWith(id + '\u001F') }?.value }
                        com.ferb.design.components.WorkTask(t.entry, t.title, t.line, t.waiting, t.paused, picture)
                    },
                    onTask = { w -> vm.showTask(tasks.firstOrNull { it.entry == w.key }?.taskId) },
                )
            }
        }
        Sheet.Review -> ReviewSheet(vm, ui, insets, close)
        // phonemore.sheet.sites: one row per site straight on the sheet, each opening in the browser with the arrow that
        // says it leaves FERB; a long list scrolls under a soft fade with the title kept. Each leads with the site's own icon
        // (22 in a 26 slot, PS-G30: the Mac's sites.icon through LocalSiteIcon, else the kit's lettered tile).
        is Sheet.Sites -> {
            val sites = ui.rows.firstNotNullOfOrNull { (it as? com.ferb.app.model.ChatRow.Answer)?.takeIf { a -> a.key == sheet.row }?.ui?.sites }.orEmpty()
            val uri = androidx.compose.ui.platform.LocalUriHandler.current
            LongSheet(stringResource(R.string.sites_visited), insets.bottom, insets.top + 72.dp, close) {
                RowStack(sites.map { h ->
                    @Composable {
                        WrapRow(h, onClick = { com.ferb.app.model.Present.siteLink(h)?.let { runCatching { uri.openUri(it) } } },
                            leading = { androidx.compose.foundation.layout.Box(Modifier.width(26.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
                                com.ferb.design.components.Favicon(h, 22.dp) } },
                            trailing = { com.ferb.design.components.PaperLeaves() })
                    }
                })
            }
        }
        is Sheet.Trail -> TrailSheet(vm, ui, insets, close)
        Sheet.Forget -> ForgetSheet(vm, ui, insets, close)
        is Sheet.Confirming -> AskSheet(vm, sheet.ask, insets, close)
        Sheet.TypeCode -> TypeCodeSheet(vm, ui, ui.gate == com.ferb.app.Gate.MAIN, insets, close)
        Sheet.Scan -> Unit // a page of its own (Root's Pair), not a sheet
        // phonemore.sheet.relay · Your own relay, No relay of your own: the words and Done
        Sheet.OwnRelay -> {
            val url = ui.link?.ownRelayUrl
            Plain(stringResource(R.string.mac_own_relay_title),
                if (url != null) stringResource(R.string.mac_own_relay_set, host(url)) else stringResource(R.string.mac_own_relay_none), insets, close) {
                Pill(stringResource(R.string.sheet_done), kind = PillKind.GREY, height = 48.dp, onClick = close)
            }
        }
        is Sheet.CantNotify -> CantNotifySheet(vm, sheet.blocker, insets, host, close)
        Sheet.Notifications -> {
            Plain(stringResource(R.string.notify_title), stringResource(R.string.notify_text), insets, close) {
                Pill(stringResource(R.string.notify_allow), onClick = host::askNotifications)
                Pill(stringResource(R.string.cancel), kind = PillKind.GREY, height = 48.dp, onClick = close)
            }
        }
        is Sheet.Voice -> {
            val text = stringResource(if (sheet.kind == SpeechKind.ON_DEVICE) R.string.voice_text_device else R.string.voice_text_service)
            // what Android asks next sits apart, faint, as the next step (phonemore.android.voice)
            val ask = if (host.microphoneAllowed()) null else stringResource(R.string.voice_ask_next)
            Plain(stringResource(R.string.voice_title), text, insets, close) {
                ask?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperFaint) }
                Pill(stringResource(R.string.voice_continue), icon = FerbIcons.mic, onClick = { host.allowMicrophone(sheet.kind) })
                Pill(stringResource(R.string.cancel), kind = PillKind.GREY, height = 48.dp, onClick = close)
            }
        }
        is Sheet.Location -> LocationSheet(vm, ui, sheet.requestId, insets, host, close)
        Sheet.City -> Plain(stringResource(R.string.city_title), stringResource(R.string.city_text), insets, close) {
            Pill(stringResource(R.string.city_continue), onClick = { host.shareCity(true) })
            Pill(stringResource(R.string.cancel), kind = PillKind.GREY, height = 48.dp, onClick = { vm.show(Sheet.Profile) })
        }
        // phonemore.sheet.pairing · Pairing help: the words and Done
        Sheet.Help -> Plain(stringResource(R.string.help_title), stringResource(R.string.help_text), insets, close) {
            Pill(stringResource(R.string.sheet_done), kind = PillKind.GREY, height = 48.dp, onClick = close)
        }
        Sheet.Account -> AccountSheet(vm, ui, insets, close)
        Sheet.SignOut -> SignOutSheet(vm, ui, insets)
        Sheet.DeleteAccount -> DeleteAccountSheet(vm, ui, insets)
        // the Mac's terminals, full screen on FERB's black (kb HAND-730, PHN-857)
        Sheet.Terminal -> TerminalScreen(vm, insets)
        is Sheet.Memory -> MemorySheet(vm, ui, sheet.used, insets, close)
    }
}

/**
 * What keeps FERB's questions from reaching this phone (phonemore.android.cantnotify): its sentence, its fix and Not
 * now. Turning Stay connected on is the app's own switch: the pill says "Turning on" with Not now gone, then the sheet
 * closes; the others go to Android's page at once.
 */
@Composable
private fun CantNotifySheet(vm: FerbViewModel, b: com.ferb.app.NotifyBlocker, insets: PhoneInsets, host: Host, close: () -> Unit) {
    val s by vm.settings.collectAsState()
    var turning by remember(b) { mutableStateOf(false) }
    if (turning) androidx.compose.runtime.LaunchedEffect(s.stayConnected) { if (s.stayConnected) close() }
    Plain(stringResource(R.string.cant_notify_title), stringResource(b.words), insets, if (turning) null else close) {
        Pill(stringResource(b.fix), phase = if (turning) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.cant_notify_turning_on))
            else com.ferb.design.components.ActionPhase.Idle, onClick = {
            if (b == com.ferb.app.NotifyBlocker.STAY_CONNECTED_OFF) { turning = true; host.fixNotifications(b) } else { close(); host.fixNotifications(b) }
        })
        androidx.compose.animation.AnimatedVisibility(!turning) {
            Pill(stringResource(R.string.first_run_not_now), kind = PillKind.GREY, height = 48.dp, onClick = close)
        }
    }
}

/**
 * The Mac asks for this phone's exact location (phonemore.sheet.location): the words stay; Share once becomes "Finding
 * where this phone is" (Don't share gone), then "Sent to your Mac" with its tick and a success tap; a fix not found in
 * time is said in red, with Close. Closing the sheet before he answers is a no.
 */
@Composable
private fun LocationSheet(vm: FerbViewModel, ui: UiState, requestId: String, insets: PhoneInsets, host: Host, close: () -> Unit) {
    val busy = "location" in ui.busy
    val said = ui.said?.at
    val sent = said == com.ferb.app.SheetSaid.LOCATION_SENT
    val none = said == com.ferb.app.SheetSaid.LOCATION_NONE
    val answered = sent || none
    val haptics = com.ferb.design.components.rememberHaptics()
    androidx.compose.runtime.LaunchedEffect(sent) { if (sent) haptics.success() }
    val decline: () -> Unit = { vm.declineLocation(requestId) }
    Plain(stringResource(R.string.exact_title), stringResource(R.string.exact_text), insets,
        onClose = when { answered -> close; busy -> null; else -> decline }) {
        if (none) PhoneText(noteText(ui.said!!.note), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.red)
        Pill(stringResource(R.string.exact_share), icon = FerbIcons.nearMeFill, phase = when {
            sent -> com.ferb.design.components.ActionPhase.Done(stringResource(R.string.sheet_exact_sent))
            busy -> com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_exact_finding))
            else -> com.ferb.design.components.ActionPhase.Idle
        }, onClick = if (busy || answered) null else ({ host.shareExact(requestId) }))
        if (!busy && !sent) {
            Pill(stringResource(if (none) R.string.sheet_close else R.string.exact_no), kind = PillKind.GREY, height = 48.dp,
                onClick = if (none) close else decline)
        }
    }
}

/** A sheet with a title, a close button, its words and what else it holds (the relay and profile sheets' frame). */
/**
 * "How it went" (the lab's re.phone.request "The trail", Request.swift `trailSheet`; e3 §9b): how many sites and steps,
 * then one row per site with its icon, what FERB took there and the one it chose; a tap opens the site. Done closes it.
 */
@Composable
private fun TrailSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val page by vm.trail.collectAsState()
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    val problem = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.TRAIL }?.note
    com.ferb.design.components.PaperSheet(stringResource(R.string.trail_title), insets.bottom, close) {
        val p = page
        when {
            p != null -> Column {
                PhoneText(trailLine(p.trailSites.size, p.trail.size), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim,
                    Modifier.padding(bottom = 8.dp))
                p.trailSites.forEachIndexed { i, t ->
                    if (i > 0) Box(Modifier.padding(start = 42.dp).fillMaxWidth().height(1.dp).background(com.ferb.design.PhoneTone.paperLine))
                    com.ferb.design.components.TrailRow(t.site, t.took ?: t.title.orEmpty(), t.chosen, stringResource(R.string.trail_chosen),
                        onOpen = { com.ferb.app.model.Present.siteLink(t.site)?.let { runCatching { uri.openUri(it) } } })
                }
            }
            problem != null -> com.ferb.design.components.PaperProblem(noteText(problem))
            com.ferb.app.SheetSaid.TRAIL in ui.busy -> com.ferb.design.components.PaperLoader(stringResource(R.string.trail_loading))
        }
        Pill(stringResource(R.string.sheet_done), kind = PillKind.GREY, height = 52.dp, onClick = close)
    }
}

/** "Four sites, four steps. …": the counts in words, as the lab writes them. */
@Composable
private fun trailLine(sites: Int, steps: Int): String {
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    // ICU's spelled-out numbers ("four"), as the lab writes the counts
    val spell = remember(locale) { android.icu.text.MessageFormat("{0,spellout}", locale) }
    val a = stringResource(if (sites == 1) R.string.trail_sites_one else R.string.trail_sites, spell.format(arrayOf<Any>(sites)))
    val b = stringResource(if (steps == 1) R.string.trail_steps_one else R.string.trail_steps, spell.format(arrayOf<Any>(steps)))
    return stringResource(R.string.trail_line, a.replaceFirstChar { it.titlecase(locale) }, b)
}

@Composable
internal fun Plain(title: String, text: String, insets: PhoneInsets, onClose: (() -> Unit)?, more: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit = {}) {
    // Kit+PhoneMore.swift PaperSheet with SheetWords: the title, the words and what follows, 16 apart
    com.ferb.design.components.PaperSheet(title, insets.bottom, onClose) {
        com.ferb.design.components.SheetWords(text)
        more()
    }
}

/**
 * The question before something the owner presses that is hard to undo (the owner, 2026-12-03: "a confirmation to close
 * terminal and other things that do these hard-to-undo things"; kb APP-1168): one look for every such question on this
 * phone, the redesign's ConfirmSheet (phonemore.sheet.stop). Its title asks and its line says what goes; the act is red
 * words on a pale red wash that becomes its own progress while it runs ([busy]); the safe answer under it in grey
 * (Cancel, or a "Keep …" that says it better), gone while the act runs. Never for what is easily undone (hiding,
 * folding, switching tabs).
 */
@Composable
internal fun Confirm(
    title: String,
    text: String,
    act: String,
    insets: PhoneInsets,
    onCancel: () -> Unit,
    keep: String = stringResource(R.string.cancel),
    busy: Boolean = false,
    working: String = act,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    onAct: () -> Unit,
) {
    com.ferb.design.components.ConfirmSheet(title, text, act, insets.bottom, onCancel, icon = icon, cancel = keep,
        phase = if (busy) com.ferb.design.components.ActionPhase.Working(working) else com.ferb.design.components.ActionPhase.Idle, onAct = onAct)
}

/**
 * Stop everything (phonemore.sheet.stop): the red pill becomes "Stopping everything" with Cancel gone, then "Stopped"
 * with its tick and a heavy tap; the sheet folds and the Mac tab's row says everything is stopped.
 */
@Composable
private fun StopAllSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val stopped = ui.said?.at == com.ferb.app.SheetSaid.STOPPED
    val haptics = com.ferb.design.components.rememberHaptics()
    androidx.compose.runtime.LaunchedEffect(stopped) { if (stopped) haptics.heavy() }
    val phase = when {
        stopped -> com.ferb.design.components.ActionPhase.Done(stringResource(R.string.sheet_stopped))
        "stop-all" in ui.busy -> com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_stopping_all))
        else -> com.ferb.design.components.ActionPhase.Idle
    }
    com.ferb.design.components.ConfirmSheet(stringResource(R.string.stop_all_title), stringResource(R.string.stop_all_text), stringResource(R.string.stop_all_yes),
        insets.bottom, close, icon = FerbIcons.stop, phase = phase, cancel = stringResource(R.string.cancel)) { vm.stopEverything() }
}

/**
 * Forget this Mac (phonemore.sheet.forget): "Forgetting" while it works; if the Mac couldn't be told, the sheet says so
 * in red and its pill "Forgotten on this phone" with a tick, before it closes. A firm success tap when the pairing is
 * removed; an error tap if the Mac couldn't be told.
 */
@Composable
private fun ForgetSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val kept = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.FORGOT }?.note
    val haptics = com.ferb.design.components.rememberHaptics()
    androidx.compose.runtime.LaunchedEffect(kept) { if (kept != null) haptics.error() }
    val phase = when {
        kept != null -> com.ferb.design.components.ActionPhase.Done(stringResource(R.string.sheet_forgotten))
        "forget" in ui.busy -> com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_forgetting))
        else -> com.ferb.design.components.ActionPhase.Idle
    }
    com.ferb.design.components.ConfirmSheet(stringResource(R.string.forget_title), stringResource(R.string.forget_text), stringResource(R.string.forget_yes),
        insets.bottom, close, icon = FerbIcons.link, phase = phase, problem = kept?.let { noteText(it) }, cancel = stringResource(R.string.cancel)) {
        vm.forget()
    }
}

/**
 * A memory an answer relied on, as the redesign draws it (re.phone.memory "Changing it" and "Forget asks first", IC-G36;
 * the iPhone's MemorySheet): his words in a box he can change, the day he said them, Save (the fingerprint first:
 * `editMemory`) and Forget this in red; Forget this asks the Mac what would go and shows it ("FERB deletes:", the Mac's
 * list), then Forget (the fingerprint first) or Keep it.
 */
@Composable
private fun MemorySheet(vm: FerbViewModel, ui: UiState, memory: com.ferb.app.model.UsedShown, insets: PhoneInsets, close: () -> Unit) {
    val m = vm.memories.collectAsState().value
    val saving = "memory-save" in ui.busy
    val forgetting = "memory-forget" in ui.busy
    val f = m.forgetting
    if (f != null) {
        com.ferb.design.components.PaperSheet(stringResource(R.string.memory_forget_title), insets.bottom, close) {
            PhoneText(stringResource(R.string.memory_deletes), com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.onPaper)
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (line in f.willDelete) PhoneText("\u2022 $line", com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
            }
            PhoneText(stringResource(R.string.memory_forget_keeps), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
            val forget = stringResource(R.string.memory_forget)
            Pill(forget, kind = PillKind.RED, icon = FerbIcons.fingerprint,
                phase = if (forgetting) com.ferb.design.components.ActionPhase.Working(forget) else com.ferb.design.components.ActionPhase.Idle,
                onClick = { vm.forgetMemory(memory.id) })
            Pill(stringResource(R.string.memory_keep_it), kind = PillKind.GREY, onClick = if (forgetting) null else ({ vm.keepMemory() }))
            PhoneText(stringResource(R.string.memory_forget_asks), com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim,
                Modifier.fillMaxWidth(), align = androidx.compose.ui.text.style.TextAlign.Center)
        }
    } else {
        var words by androidx.compose.runtime.saveable.rememberSaveable(memory.id) { mutableStateOf(m.words[memory.id] ?: memory.words) }
        val title = stringResource(R.string.memory_title)
        com.ferb.design.components.PaperSheet(title, insets.bottom, close) {
            Box(Modifier.fillMaxWidth().heightIn(min = 88.dp)
                .background(com.ferb.design.PhoneTone.paperFill, RoundedCornerShape(com.ferb.design.PhoneRadius.inner)).padding(16.dp)) {
                BasicTextField(words, { words = it }, Modifier.fillMaxWidth().semantics { contentDescription = title },
                    enabled = !saving && !forgetting, textStyle = FerbType.role(com.ferb.design.PhoneInk.BODY, Ink.black), cursorBrush = SolidColor(Ink.black))
            }
            if (memory.saidByOwner) memoryFrom(memory.keptAt)?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim) }
            val save = stringResource(R.string.memory_save)
            Pill(save, kind = PillKind.BLACK, icon = FerbIcons.fingerprint,
                phase = if (saving) com.ferb.design.components.ActionPhase.Working(save) else com.ferb.design.components.ActionPhase.Idle,
                onClick = if (words.isBlank() || forgetting) null else ({ vm.saveMemory(memory.id, words) }))
            PhoneText(stringResource(R.string.memory_save_asks), com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim,
                Modifier.fillMaxWidth(), align = androidx.compose.ui.text.style.TextAlign.Center)
            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).pressable(if (saving || forgetting) null else ({ vm.forgetMemory(memory.id) })),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
                PhoneText(stringResource(R.string.memory_forget_this), com.ferb.design.PhoneInk.STRONG, com.ferb.design.PhoneTone.red)
                if (forgetting) com.ferb.design.components.Spinner(14.dp, com.ferb.design.PhoneTone.red)
            }
        }
    }
}

/** "From what you said on Thursday.": the day a memory was kept, in the phone's words; null when the Mac gave none. */
@Composable
private fun memoryFrom(at: java.time.Instant?): String? {
    if (at == null) return null
    val zone = java.time.ZoneId.systemDefault()
    val day = at.atZone(zone).toLocalDate()
    val days = java.time.temporal.ChronoUnit.DAYS.between(day, java.time.LocalDate.now(zone))
    val locale = java.util.Locale.getDefault()
    return when {
        days <= 0 -> stringResource(R.string.memory_from_today)
        days == 1L -> stringResource(R.string.memory_from_yesterday)
        days < 7 -> stringResource(R.string.memory_from_on, day.format(java.time.format.DateTimeFormatter.ofPattern("EEEE", locale)))
        else -> stringResource(R.string.memory_from_on, day.format(java.time.format.DateTimeFormatter.ofPattern("d MMM", locale)))
    }
}

/** The questions of [com.ferb.app.Ask], in [Confirm]'s look; the Yes goes to the view model, which does the act. */
@Composable
private fun AskSheet(vm: FerbViewModel, ask: com.ferb.app.Ask, insets: PhoneInsets, close: () -> Unit) {
    val yes = { vm.confirmed(ask) }
    when (ask) {
        is com.ferb.app.Ask.RemoveUnsent -> Confirm(stringResource(R.string.confirm_unsent_title), stringResource(R.string.confirm_unsent_text),
            stringResource(R.string.outbox_remove), insets, close, keep = stringResource(R.string.confirm_keep_it), onAct = yes)
        is com.ferb.app.Ask.RemoveSending -> Confirm(stringResource(R.string.confirm_unsent_title), stringResource(R.string.confirm_sending_text),
            stringResource(R.string.outbox_remove), insets, close, keep = stringResource(R.string.confirm_keep_it), onAct = yes)
        com.ferb.app.Ask.EndTemporary -> Confirm(stringResource(R.string.confirm_temporary_title), stringResource(R.string.confirm_temporary_text),
            stringResource(R.string.confirm_temporary_end), insets, close, keep = stringResource(R.string.confirm_temporary_keep), onAct = yes)
        com.ferb.app.Ask.EndInsomnia -> Confirm(stringResource(R.string.confirm_insomnia_title), stringResource(R.string.confirm_insomnia_text),
            stringResource(R.string.confirm_insomnia_end), insets, close, keep = stringResource(R.string.confirm_insomnia_keep), onAct = yes)
    }
}

/** A grey field for typed words (the type-code sheet, a question's answer). */
@Composable
fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, keyboard: KeyboardOptions = KeyboardOptions.Default) {
    Box(modifier.fillMaxWidth().heightIn(min = Phone.secretBoxHeight).background(Ink.fill, RoundedCornerShape(Phone.secretBoxCorner)).padding(horizontal = 16.dp, vertical = 12.dp),
        contentAlignment = Alignment.CenterStart) {
        BasicTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint },
            textStyle = FerbType.style(16f, color = Ink.black), cursorBrush = SolidColor(Ink.black), keyboardOptions = keyboard, maxLines = 4)
        if (value.isEmpty()) PhoneText(hint, 16f, color = Ink.faint)
    }
}

/**
 * The code typed in (phonemore.sheet.pairing · Type the code, Typed, Pairing, Wrong code): a pairing's, or on the paired
 * app ([update]) Update fingerprint's (FerbViewModel.codeRead). The code in a fixed-width face once typed; Pair dimmed
 * until then, "Pairing" with the spinner once pressed; a wrong code in red under the field, the text kept, with an
 * error tap. The pairing's six digits close it.
 */
@Composable
private fun TypeCodeSheet(vm: FerbViewModel, ui: UiState, update: Boolean, insets: PhoneInsets, close: () -> Unit) {
    var code by remember { mutableStateOf("") }
    val working = "pair" in ui.busy
    val problem = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.CODE }?.note
    val haptics = com.ferb.design.components.rememberHaptics()
    androidx.compose.runtime.LaunchedEffect(problem) { if (problem != null) haptics.error() }
    androidx.compose.runtime.LaunchedEffect(ui.gate) { if (ui.gate == com.ferb.app.Gate.CODES) vm.show(null) }
    Plain(stringResource(R.string.type_code_title), stringResource(R.string.type_code_text), insets, if (working) null else close) {
        com.ferb.design.components.PaperField(code, { code = it }, stringResource(R.string.type_code_hint), mono = code.isNotEmpty(),
            problem = problem?.let { noteText(it) }, enabled = !working,
            keyboard = KeyboardOptions(KeyboardCapitalization.Characters, autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Done))
        Pill(stringResource(if (update) R.string.type_code_update else R.string.type_code_pair),
            Modifier.then(if (code.isBlank()) Modifier.alpha(0.35f) else Modifier),
            phase = if (working) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_pairing)) else com.ferb.design.components.ActionPhase.Idle,
            onClick = if (code.isBlank()) null else ({ vm.codeRead(code) }))
    }
}

/**
 * This phone (phonemore.android.stay · This phone, phonemore.android.cantnotify · In This phone; the switches of
 * PHN-835, PHN-420, PHN-421, PHN-422): what keeps FERB's questions from reaching this phone first, then the
 * connection, the keys row while the Mac doesn't know this fingerprint, the lock, Stay connected, the account, the two
 * privacy switches, the city, the pairing and Forget. Its title stays; the rows scroll under a soft fade. What a switch
 * did is said under it ([UiState.said]).
 */
@Composable
private fun Profile(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, host: Host, close: () -> Unit) {
    val s: PhoneSettings by vm.settings.collectAsState()
    // read again when the switches change and when he comes back from Android's settings (the app returns to front)
    val front by vm.front.collectAsState()
    val blocker = androidx.compose.runtime.remember(s, front) { vm.notifyBlocker() }
    // the Mac's own date for this phone's pairing (phone.list), else the day this phone first saw it paired
    val pairedAt = ui.mac?.pairedAt?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }
        ?: s.pairedSince.takeIf { it > 0 }
    val since = pairedAt?.let { DateFormat.getDateInstance(DateFormat.LONG).format(Date(it)) } ?: "—"
    val said = ui.said
    val mark = linkMark(ui.link, ui.linkLost)
    val keysDone = said?.at == com.ferb.app.SheetSaid.KEYS
    val rows = buildList<@Composable () -> Unit> {
        // kb PHN-765: what keeps FERB's questions from reaching this phone, first, its sentence whole, with its fix
        blocker?.let { b ->
            add { WrapRow(stringResource(R.string.cant_notify_title), detail = stringResource(b.words), icon = FerbIcons.bellSlash,
                onClick = { host.fixNotifications(b) }) }
        }
        // PHN-801: the connection's row (the top bar's badge); its sheet keeps Try again, the relay and the Mac tab
        add {
            WrapRow(linkStateWords(mark), Modifier.heightIn(min = 60.dp), detail = linkPathWords(mark), onClick = { vm.show(Sheet.Connection) },
                leading = { com.ferb.design.screens.LinkDisc(mark) })
        }
        // PHN-133: a fingerprint the Mac doesn't know yet, right under the connection; once registered the row stays with
        // "Done." under it while the sheet is open (phonemore.sheet.phone · Face ID changed)
        if (ui.newKeys || keysDone) add {
            Column {
                WrapRow(stringResource(R.string.keys_row), detail = stringResource(R.string.keys_row_detail), icon = FerbIcons.fingerprint,
                    onClick = if (keysDone || "keys" in ui.busy) null else ({ vm.registerKeys() }),
                    trailing = if (keysDone) null else ({ com.ferb.design.components.PaperOpens() }))
                if (keysDone) PaperSaved(noteText(said!!.note), Modifier.padding(start = 40.dp, bottom = 12.dp))
            }
        }
        // kb PHN-835, PHN-845: Fingerprint to open, on by default; turning it off takes the prompt, and what it did is said
        // under it in a grey chip
        add {
            Column {
                SwitchRow("Fingerprint to open", "Every time FERB opens", FerbIcons.fingerprint, s.lockOn,
                    if ("app-lock" in ui.busy) null else ({ on -> vm.setAppLock(on) }))
                if (said?.at == com.ferb.app.SheetSaid.LOCK_OFF) PaperChip(noteText(said.note), Modifier.padding(start = 40.dp, bottom = 12.dp))
            }
        }
        // kb PHN-847: locks at once, whatever the switch says; the sheet closes into the lock page
        add { WrapRow(stringResource(R.string.profile_lock_now), detail = stringResource(R.string.profile_lock_now_detail), icon = FerbIcons.lockFill,
            onClick = vm::lockNow, trailing = null) }
        add { SwitchRow("Stay connected", "Questions arrive while the app is closed", FerbIcons.antenna, s.stayConnected, host::stayConnected) }
        // kb PHN-827: FERB's account, its page on a tap (Sign out, Delete account)
        ui.account.account?.let { a ->
            add { WrapRow(stringResource(R.string.account_signed_in_as, a.email), detail = providerWords(a.providers), icon = FerbIcons.personCircle,
                onClick = { vm.show(Sheet.Account) }) }
        }
        add { SwitchRow(stringResource(R.string.profile_screenshots), stringResource(R.string.profile_screenshots_detail), FerbIcons.eyeSlash,
            s.blockScreenshots, { host.blockScreenshots(it); vm.refreshProfile() }) }
        add { SwitchRow(stringResource(R.string.profile_lock_screen), stringResource(R.string.profile_lock_screen_detail), FerbIcons.bellBadge,
            s.hideChecks, vm::hideChecks) }
        add {
            Column {
                SwitchRow(stringResource(R.string.profile_city), stringResource(R.string.profile_city_detail), FerbIcons.nearMe, s.shareCity, host::shareCity)
                if (said?.at == com.ferb.app.SheetSaid.CITY) {
                    PhoneText(noteText(said.note), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.red, Modifier.padding(start = 40.dp, bottom = 12.dp))
                }
            }
        }
        add { WrapRow("Paired with ${ui.mac?.name ?: stringResource(R.string.profile_mac_name)}", detail = "Since $since", icon = FerbIcons.laptop, trailing = null) }
        add { WrapRow("Forget this Mac", icon = FerbIcons.link, danger = true, onClick = { vm.show(Sheet.Forget) }, trailing = null) }
    }
    LongSheet("This phone", insets.bottom, insets.top + 72.dp, close) {
        RowStack(rows)
    }
}

/**
 * The review of what FERB learned (MEM-485: the day's note's Review; the Mac's Memory page → To check): the list with
 * Approve all and Decline all on top and a tick on every line, scrolling when long; "nothing to check" once all is
 * answered. Read from the Mac when it opens (the note's tap).
 */
@Composable
private fun ReviewSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val review by vm.review.collectAsState()
    val unticked by vm.unticked.collectAsState()
    val title = stringResource(R.string.review_sheet_title)
    val r = review
    when {
        // phonemore.sheet.review · Reading: the words with the spinner, and rows in the list's shape
        r == null -> com.ferb.design.components.PaperSheet(title, insets.bottom, close) {
            com.ferb.design.components.PaperLoader(stringResource(R.string.review_sheet_reading))
            com.ferb.design.components.PaperSkeletonRows(listOf(220, 180, 240, 160), circle = 22.dp, gap = 12.dp, rowGap = 14.dp)
        }
        // Nothing to check, with Done
        r.parts.isEmpty() -> Plain(title, stringResource(R.string.review_sheet_empty), insets, close) {
            Pill(stringResource(R.string.sheet_done), kind = PillKind.GREY, height = 48.dp, onClick = close)
        }
        else -> LongSheet(title, insets.bottom, insets.top + 72.dp, close) {
            MemoryReviewList(r, unticked, ui.busy, com.ferb.design.components.CardInk.white, sheet = true,
                onToggle = vm::toggleReview, onAll = { vm.answerReviewAll(it) })
        }
    }
}

/** Stop's words on both phones (strings.xml task_stop_*), for the short view and Watch live. */
@Composable
internal fun stopWords() = com.ferb.design.components.StopWords(
    stop = stringResource(R.string.live_stop), ask = stringResource(R.string.task_stop_ask), keepGoing = stringResource(R.string.task_keep_going),
    stopTask = stringResource(R.string.task_stop_yes), stopping = stringResource(R.string.task_stopping), stopped = stringResource(R.string.slip_stopped),
)

/** Where [taskId]'s Stop stands: stopped (a moment, then the sheet folds), at work, asking first, or at rest. */
@Composable
internal fun stopStage(vm: FerbViewModel, ui: UiState, taskId: String, asking: Boolean): com.ferb.design.components.StopStage {
    val stopped by vm.stoppedTask.collectAsState()
    return when {
        stopped == taskId -> com.ferb.design.components.StopStage.STOPPED
        "stop:$taskId" in ui.busy -> com.ferb.design.components.StopStage.STOPPING
        asking -> com.ferb.design.components.StopStage.ASKING
        else -> com.ferb.design.components.StopStage.IDLE
    }
}

/** "%1$d of %2$d" as a function for a count. */
@Composable
internal fun progressCount(): (Int, Int) -> String {
    val res = androidx.compose.ui.platform.LocalContext.current.resources
    return remember(res) { { a, b -> res.getString(R.string.progress, a, b) } }
}
