package com.ferb.app.ui
import com.ferb.design.scrollbar

import android.view.HapticFeedbackConstants
import androidx.compose.ui.platform.LocalView
import com.ferb.design.components.MicState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.foundation.gestures.animateScrollBy
import com.ferb.design.components.replySwipe
import com.ferb.design.components.holdPull
import com.ferb.design.components.holdPullContent
import com.ferb.design.components.HoldPullMark
import androidx.compose.runtime.setValue
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.clip
import androidx.compose.animation.animateContentSize
import com.ferb.design.Tone
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.ferb.app.VoicePress
import com.ferb.app.FerbViewModel
import com.ferb.app.Note
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.UiState
import com.ferb.app.model.CardLine
import com.ferb.app.model.ChatRow
import com.ferb.app.model.Phase
import com.ferb.app.model.WorkItem
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.Phone
import com.ferb.design.MotionKind
import com.ferb.design.MotionSwitch
import com.ferb.design.components.TabBarHost
import com.ferb.design.motionItem
import com.ferb.design.components.ChatWaiting
import com.ferb.design.components.DayDivider
import com.ferb.design.components.ChatJump
import com.ferb.design.components.JumpPill
import com.ferb.design.components.StatusLine
import com.ferb.design.components.StatusTone
import com.ferb.design.components.StickyDay
import com.ferb.design.components.chatJump
import com.ferb.design.MotionShow
import com.ferb.design.components.RunningArc
import com.ferb.design.components.rememberChatFollow
import com.ferb.app.model.ChatModel
import com.ferb.app.model.Sending
import com.ferb.app.model.SendPhase
import com.ferb.design.components.AttachmentChip
import com.ferb.design.components.AttachmentRow
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import com.ferb.design.components.Card
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.FerbBubble
import com.ferb.design.components.FileIcon
import com.ferb.design.components.LinkKind
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.Mark
import com.ferb.design.components.MarkKind
import com.ferb.design.components.Opens
import com.ferb.design.components.OwnerBubble
import com.ferb.design.components.PhoneComposer
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.SkyLabel
import com.ferb.design.components.TaskCard
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.graphicsLayer
import com.ferb.design.components.Fold
import com.ferb.design.components.FerbRichBubble
import com.ferb.design.components.LocalCardsLive
import com.ferb.design.components.LocalChatViewport
import com.ferb.design.components.ResultCard
import com.ferb.design.components.RichWords
import com.ferb.design.components.SitesChip
import com.ferb.design.components.ActiveWorkRow
import com.ferb.design.components.WorkTask
import com.ferb.design.components.onBlack
import com.ferb.design.components.richText
import com.ferb.design.components.TopBar
import com.ferb.design.components.TypingDots
import com.ferb.design.components.pressable
import com.ferb.design.screens.HomePage
import com.ferb.design.screens.HomeTexts
import com.ferb.design.screens.MacPage
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom
import com.ferb.design.screens.TasksPage
import com.ferb.design.screens.WorkGroup
import com.ferb.design.screens.WorkRow
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.OlderState
import com.ferb.mobile.RelayStatus

/** A note's button (APP-1165): Android's own pages through the screen, every other fix by the model. */
internal fun runNoteAction(vm: FerbViewModel, host: Host, a: com.ferb.app.NoteAction) = when (a) {
    com.ferb.app.NoteAction.AppSettings -> { vm.note(null); host.openAppSettings() }
    is com.ferb.app.NoteAction.Notifications -> { vm.note(null); host.fixNotifications(a.blocker) }
    else -> vm.noteAction(a)
}

@Composable
fun noteText(n: Note): String = stringResource(n.res, n.inner?.let { noteText(it) } ?: n.words.orEmpty())

/** The chat tab's pages (kb PHN-696): today with nothing said yet, today's chat, the earlier days. */
private enum class ChatPage { HOME, TODAY, EARLIER }

/** The four tabs (Mobile.swift TopBar): chat (the home screen until a chat starts), tasks, files, the Mac. */
@Composable
fun Main(vm: FerbViewModel, ui: UiState, tab: PhoneTab, home: Boolean, insets: PhoneInsets, moment: SkyMoment, host: Host) {
    // what the phone reads of a thing it holds is read where the view model works (LocalReading)
    // where each thing he can open sits, so the chat's viewer grows out of the one he tapped (owner, 2026-12-05)
    val origins = remember { ViewerOrigins() }
    androidx.compose.runtime.CompositionLocalProvider(LocalReading provides vm.io, LocalViewerOrigins provides origins) {
        MainBody(vm, ui, tab, home, insets, moment, host)
    }
}

@Composable
private fun MainBody(vm: FerbViewModel, ui: UiState, tab: PhoneTab, home: Boolean, insets: PhoneInsets, moment: SkyMoment, host: Host) {
    val waiting = if (ui.questions.isNotEmpty() && tab != PhoneTab.TASKS) PhoneTab.TASKS else null
    val draft by vm.draft.collectAsState()
    val onTab: (PhoneTab) -> Unit = vm::choose
    val onProfile = { vm.show(Sheet.Profile) }
    Box(Modifier.fillMaxSize()) {
        // one tab bar whose pill slides; the page under it comes in from the side of its tab (kb PHN-622)
        TabBarHost(Modifier.fillMaxSize()) {
            // the chat tab is one of three pages (kb PHN-696): today's home page, today's chat, or the earlier days
            val earlier by vm.earlier.collectAsState()
            val page = when {
                tab != PhoneTab.CHAT -> ChatPage.TODAY
                // a temporary chat shows only itself (never the home page or the earlier days)
                ui.temporary != null -> ChatPage.TODAY
                earlier -> ChatPage.EARLIER
                home -> ChatPage.HOME
                else -> ChatPage.TODAY
            }
            val pageOf: @Composable (PhoneTab, ChatPage) -> Unit = { t, p ->
                when (t) {
                    PhoneTab.CHAT -> if (p == ChatPage.HOME) HomeDay(vm, ui, draft, insets, moment, onTab, onProfile, host)
                    else Chat(vm, ui, draft, insets, waiting, onTab, onProfile, host)
                    PhoneTab.TASKS -> Tasks(vm, ui, onTab, onProfile)
                    PhoneTab.FILES -> Files(vm, ui, insets, waiting, onTab, onProfile, host)
                    PhoneTab.MAC -> Mac(vm, ui, waiting, onTab, onProfile)
                }
            }
            // swipe left and right between the tabs (the owner, 2026-12-03); a swipe that landed switches at once (its
            // page is already in place), a tap on a tab still slides in from its side (kb PHN-622)
            var swiped by remember { mutableStateOf<PhoneTab?>(null) }
            @OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
            val typing = androidx.compose.foundation.layout.WindowInsets.isImeVisible
            com.ferb.design.TabSwipe(tab, enabled = !typing, onSwiped = { swiped = it; vm.choose(it) },
                neighbour = { t -> pageOf(t, if (t == PhoneTab.CHAT && home && ui.temporary == null && !earlier) ChatPage.HOME else ChatPage.TODAY) }) {
                MotionSwitch(tab to page, Modifier.fillMaxSize(), MotionKind.TAB, instant = { it.first == swiped },
                    direction = { a, b -> b.first.ordinal.compareTo(a.first.ordinal) }) { (t, p) -> pageOf(t, p) }
            }
            LaunchedEffect(tab) { if (swiped != tab) swiped = null }
        }
        val heldNote = remember { arrayOfNulls<Note>(1) }
        if (ui.note != null) heldNote[0] = ui.note
        val (noteIn, noteOut) = toastRise(com.ferb.design.rememberReducedMotion())
        androidx.compose.animation.AnimatedVisibility(ui.note != null, Modifier.align(Alignment.BottomCenter), noteIn, noteOut) {
          heldNote[0]?.let { n ->
            // one toast at the foot for what FERB says in passing (the redesign's phone.toast): FERB's dark toast over
            // the page's foot, its words and ×; without a button it goes by itself after six seconds, on ×, or on a tap
            val text = noteText(n)
            // its fix, when it has one (APP-1165): one button beside the words; Android's own pages are opened from here
            val action = n.action
            if (n.lapses) {
                LaunchedEffect(n) { kotlinx.coroutines.delay(Note.LAPSE_MS); vm.note(null) }
            } else if (action != null) {
                // with a button it stays until he presses it, closes it, or what it is about ends while it shows
                val ended = action.resolved(ui)
                var waited by remember(n) { mutableStateOf(false) }
                LaunchedEffect(n, ended) { if (!ended) waited = true else if (waited) vm.note(null) }
            }
            NoteToast(text, com.ferb.app.model.NoteKinds.of(n.res), { vm.note(null) },
                Modifier.paddingOverBottom(insets, if (tab == PhoneTab.CHAT) 76.dp else 16.dp, start = 16.dp, end = 16.dp),
                action = action?.let { stringResource(it.label) },
                onAction = action?.let { a -> {
                    runNoteAction(vm, host, a)
                } })
          }
        }
    }
}

/**
 * The composer every page shares: the owner's draft and send; + picks files that wait in the box as chips until he
 * sends (kb PHN-690: nothing leaves the phone before Send; the cross takes one out), with files already on the Mac
 * from the Files tab beside them; the microphone, held, puts the owner's spoken words in the box (PHN-603).
 */
@Composable
internal fun Composer(vm: FerbViewModel, draft: String, placeholder: String, modifier: Modifier, host: Host, running: com.ferb.app.model.RunningUi? = null,
                     alerts: UiState? = null, temporary: Boolean = false, questions: List<com.ferb.app.model.Question> = emptyList(),
                     docked: androidx.compose.runtime.MutableState<String?>? = null) {
    val origins = LocalViewerOrigins.current
    // FERB's question takes over the composer (the owner's redesign, kb APP-1161): one at a time, the one a notification
    // or the Tasks tab chose, else the first; the field under it takes his words for it
    val asked = if (questions.isEmpty()) null else docked?.value?.let { id -> questions.firstOrNull { it.approvalId == id } } ?: questions.first()
    // answered (the lab's phonechat.question.play · Answered): once the Mac has it the box lets go of the amber and keeps
    // the question and one line with what he said, so the choice stays in sight; it goes when he sends what he types
    // under it or another question docks (kb APP-1192, AC-G18)
    var answered by remember { mutableStateOf<AnsweredAsk?>(null) }
    val stillAsked = answered?.let { a -> questions.any { it.approvalId == a.id } } == true
    var hadDraft by remember { mutableStateOf(false) }
    LaunchedEffect(draft) {
        if (draft.isNotBlank()) hadDraft = true
        else if (hadDraft) { hadDraft = false; if (answered != null && !stillAsked) answered = null }
    }
    val chips by vm.outgoing.chips.collectAsState()
    val ready by vm.transfers.ready.collectAsState()
    val ink = LocalSkyInk.current
    val context = LocalContext.current
    // what he pasted that is held as a tile: a whole address, a long paste (the lab's re.phone.given)
    val pastes by vm.held.collectAsState()
    val links by vm.linkPages.collectAsState()
    val hasFiles = chips.isNotEmpty() || ready.isNotEmpty() || pastes.isNotEmpty()
    // the message he replies to (kb APP-1146): it shows only in the chat it was taken in (one of the kept chat waits
    // while the temporary chat is on)
    val held by vm.replyQuote.collectAsState()
    val heldTemporary by vm.quoteTemporary.collectAsState()
    val quote = held.takeIf { heldTemporary == temporary }
    // Esc (a keyboard's) drops the quote, as on FERB.app; without one it does what it did
    Column(modifier.onPreviewKeyEvent { e ->
        e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown && e.key == androidx.compose.ui.input.key.Key.Escape && quote != null && vm.dropReplyQuote()
    }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val listening by vm.listening.collectAsState()
        val mic by vm.mic.collectAsState()
        val level by vm.micLevel.collectAsState()
        val heard by vm.voiceSignal.collectAsState()
        // PHN-643: what the microphone is doing, in words above the box, and a tick when it starts and stops hearing
        val view = LocalView.current
        var was by remember { mutableStateOf(MicState.IDLE) }
        LaunchedEffect(mic) {
            if (mic == MicState.LISTENING && was != MicState.LISTENING) view.performHapticFeedback(HapticFeedbackConstants.GESTURE_START)
            if (was == MicState.LISTENING && mic != MicState.LISTENING) view.performHapticFeedback(HapticFeedbackConstants.GESTURE_END)
            was = mic
        }
        val micText = when (mic) {
            MicState.READYING -> stringResource(R.string.voice_getting_ready)
            MicState.LISTENING -> stringResource(R.string.voice_listening)
            MicState.FINISHING -> stringResource(R.string.voice_finishing)
            MicState.IDLE -> null
        }
        // what the microphone is doing is said inside the box (getting ready, listening, the last words with the spinner);
        // what it missed, on the lab's StatusChip above the box where he is looking (phonechat.voice)
        val missed by vm.voiceMissed.collectAsState()
        MotionShow(missed) { res -> com.ferb.design.components.StatusChip(stringResource(res), Modifier.testTag("voice-missed")) }
        // the home page has no chat to float over: the toast comes in above the box here (kb APP-1109)
        alerts?.let { AlertToast(vm, it) }
        running?.let { WorkRowFor(vm, it) }
        val onMacText = stringResource(R.string.attach_on_mac)
        val focus = remember { androidx.compose.ui.focus.FocusRequester() }
        // what a question feels like where it docks (the lab's phonechat.feel); Home feels its own Needs you
        if (alerts == null) {
            val now by vm.ui.collectAsState()
            FeelQuestions(questions, now.busy, now.note)
        }
        // after a reload the chat's record says it (AC-G18): the last answered question while its turn is the last
        val lastAnswered = if (alerts == null && !temporary) vm.ui.collectAsState().value.answeredLast else null
        val said = answered?.takeIf { !stillAsked && it.label.isNotEmpty() }
            ?: lastAnswered?.takeIf { a -> questions.none { it.approvalId == a.approvalId } }?.let { AnsweredAsk(it.approvalId, it.label, it.question) }
        if (said != null && asked == null) {
            com.ferb.design.components.AskDock(Modifier.testTag("ask-dock-answered"), answered = stringResource(R.string.question_answered, said.label),
                question = said.question, field = {
                    PhoneComposer(Modifier, placeholder = placeholder, typed = draft, onValueChange = vm::typed, onSend = { vm.send() },
                        onAttach = null, attach = false, surface = false)
                }) {}
            return@Column
        }
        if (asked != null) {
            val field = dockField(asked)
            val count = if (questions.size > 1) stringResource(R.string.question_count, questions.indexOf(asked) + 1, questions.size) else null
            com.ferb.design.components.AskDock(Modifier.testTag("ask-dock"), field = {
                Column {
                    Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(1.dp).background(androidx.compose.ui.graphics.Color.White.copy(alpha = 0.1f)))
                    PhoneComposer(
                        Modifier, placeholder = field.hint ?: stringResource(R.string.question_instead),
                        typed = draft, onValueChange = vm::typed,
                        onSend = {
                            val words = draft.trim()
                            when (field.sends) {
                                DockField.Sends.CORRECTION -> if (words.isNotEmpty()) { vm.answer(asked.approvalId, com.ferb.mobile.AnswerInput.Correct(words)); vm.typed("") }
                                DockField.Sends.ANSWER -> if (words.isNotEmpty()) { vm.answer(asked.approvalId, com.ferb.mobile.AnswerInput.Words(words)); vm.typed("") }
                                DockField.Sends.MESSAGE -> vm.send()
                            }
                        },
                        onAttach = null, attach = false, surface = false,
                        onMicDown = { if (vm.voicePress() == VoicePress.ASK_MICROPHONE) host.allowMicrophone(null) },
                        onMicUp = { vm.voiceRelease() },
                        listening = listening, listeningText = micText ?: stringResource(R.string.voice_listening), micLabel = stringResource(R.string.voice_speak),
                        mic = mic, micLevel = level, voice = heard, focus = focus,
                    )
                }
            }) {
                CompositionLocalProvider(LocalQuestions provides questions, LocalBusy provides (alerts?.busy ?: vm.ui.collectAsState().value.busy),
                    LocalAnswered provides { id, label, question -> answered = AnsweredAsk(id, label, question) }) {
                    QuestionBox(vm, asked.approvalId, asked.title, null, docked = true, count = count)
                }
            }
            return@Column
        }
        val focusAsk by vm.focusAsk.collectAsState()
        LaunchedEffect(focusAsk) {
            if (focusAsk) { androidx.compose.runtime.withFrameNanos { }; runCatching { focus.requestFocus() }; vm.focusTaken() }
        }
        PhoneComposer(
            // with things: "Say what to do with this…" / "…these…" (the lab's re.phone.given)
            Modifier, placeholder = if (hasFiles) pluralStringResource(R.plurals.chat_placeholder_things, chips.size + ready.size + pastes.size) else placeholder,
            typed = draft, onValueChange = vm::typedInBox, onSend = { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); vm.send() },
            attachments = if (!hasFiles) null else {
                {
                    AttachmentRow(Modifier.testTag("attachments")) {
                        // what he pasted first, then his files, as the lab draws the row (re.given.phone, re.phone.given) and the
                        // iPhone does
                        for (h in pastes) {
                            val t = if (h.link != null) linkThing(h.link, null, links[h.link]) else {
                                val n = com.ferb.app.model.HeldPastes.lines(h.text)
                                com.ferb.design.components.SentThing(h.text.trim(),
                                    if (n == 1) stringResource(R.string.given_pasted_line) else stringResource(R.string.given_pasted_lines, n), pasted = n)
                            }
                            // a tap opens it in the chat's viewer (owner, 2026-12-05): a link's page, a paste's whole words
                            val what = if (h.link != null) com.ferb.app.model.Viewing.Link(h.link, t.name.ifEmpty { h.link })
                                else com.ferb.app.model.Viewing.Pasted(h.text, t.detail)
                            val from = "box-paste:${h.id}"
                            AttachmentChip(t.name, t.detail, Modifier.viewerOrigin(origins, from, com.ferb.design.PhoneRadius.chip)
                                .pressable({ origins?.tap(from); vm.view(what) }, label = t.link ?: t.detail),
                                link = t.link, reading = t.reading, pasted = t.pasted,
                                removeLabel = stringResource(R.string.attach_remove, t.link ?: h.text.trim().take(40)), onRemove = { vm.unhold(h.id) })
                        }
                        for (c in chips) {
                            // the lab's PhoneGivenTile from the phone's own copy: a picture, a video's poster and length, a
                            // document's page count with its size
                            val look = rememberGivenLook(c.path, c.name)
                            val size = android.text.format.Formatter.formatShortFileSize(context, c.size)
                            AttachmentChip(c.name, look.pages?.let { n -> pluralStringResource(R.plurals.given_pages_size, n, n, size) } ?: size,
                                Modifier.viewerOrigin(origins, "box-file:${c.key}", com.ferb.design.PhoneRadius.chip)
                                    .pressable(if (c.arriving != null) null else ({ origins?.tap("box-file:${c.key}"); vm.view(com.ferb.app.model.Viewing.Held(c.path, c.name, c.size)) }), label = c.name),
                                thumbnail = look.picture, video = look.video, length = look.length, arriving = c.arriving,
                                removeLabel = stringResource(R.string.attach_remove, c.name), onRemove = { vm.unpick(c.key) })
                        }
                        for (a in ready) {
                            AttachmentChip(a.name, onMacText, removeLabel = stringResource(R.string.attach_remove, a.name), onRemove = { vm.transfers.unattach(a.uploadId) })
                        }
                    }
                }
            },
            onAttach = { host.pickFiles(true) },
            // hold to speak (PHN-603): the words land in the box while held and stay there; never sent by themselves
            onMicDown = { if (vm.voicePress() == VoicePress.ASK_MICROPHONE) host.allowMicrophone(null) },
            onMicUp = { vm.voiceRelease() },
            listening = listening, listeningText = micText ?: stringResource(R.string.voice_listening), micLabel = stringResource(R.string.voice_speak),
            mic = mic, micLevel = level, voice = heard, focus = focus,
            quote = quote?.let { q ->
                {
                    com.ferb.design.components.ComposerQuote(quoteText(q), Modifier.testTag("composer-quote"), description = quoteDescription(q),
                        onShow = { vm.showQuoted(q) }, onDrop = { vm.dropReplyQuote() }, dropLabel = stringResource(R.string.reply_drop))
                }
            },
            // while FERB works and nothing is typed, Stop holds the send button's place (the redesign's composer): it opens
            // the running task's short view, whose Stop asks first (several running: the Tasks tab)
            onStop = running?.takeIf { it.running }?.let { r ->
                {
                    val live = r.tasks.filter { !it.paused && it.taskId != null }
                    if (live.size == 1) vm.showTask(live[0].taskId) else vm.choose(PhoneTab.TASKS)
                }
            },
            stopLabel = stringResource(R.string.live_stop),
        )
    }
}

/** The fingerprints changed and the Mac can take a new key, or an update started here is under way. */
internal fun fingerprintCardShows(ui: UiState): Boolean = ui.keys?.updateFingerprint == true || ui.fingerprintUpdating

/**
 * Update fingerprint (PHN-133's new key without pairing again): what changed and where on the Mac to turn the checks
 * back on, with the scanner for the code it shows. While the Mac asks the owner, the six digits to compare; a failure
 * in the link's words. Done is said once as a note, and the card goes with the changed fingerprints.
 */
@Composable
internal fun FingerprintCard(vm: FerbViewModel, ui: UiState, modifier: Modifier = Modifier) {
    // while this update runs: the link's word, or reaching the Mac until it gives one (an earlier update's outcome isn't this one's)
    val update = if (!ui.fingerprintUpdating) null
        else ui.link?.fingerprintUpdate as? com.ferb.mobile.FingerprintUpdate.Waiting ?: com.ferb.mobile.FingerprintUpdate.Waiting(null)
    // the lab's phonechat.fingerprint: comparing the code is a plain FERB card (the words, the six digits, "Waiting for
    // your Mac" on the StatusChip with the spinner after it); otherwise the NeedCard, whose button is its own progress
    // while the phone reaches the Mac, and the update's problem inside it on a light wash in the card's white ink
    val code = update?.code
    if (update != null && code != null) {
        Column(modifier.fillMaxWidth().background(com.ferb.design.LocalFerb.current, RoundedCornerShape(com.ferb.design.PhoneRadius.card)).padding(16.dp)
            .testTag("fingerprint-card"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            PhoneText(stringResource(R.string.fingerprint_compare), com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onFerbDim)
            com.ferb.design.components.PairingCode(code, Modifier.padding(vertical = 6.dp), onFerb = true)
            com.ferb.design.components.StatusChip(stringResource(R.string.fingerprint_waiting), tone = com.ferb.design.components.ChipTone.WORKING)
        }
        return
    }
    val reaching = update != null || "fingerprint" in ui.busy
    com.ferb.design.components.NeedCard(
        stringResource(R.string.fingerprint_changed_title), stringResource(R.string.fingerprint_changed), stringResource(R.string.scan_title),
        modifier.testTag("fingerprint-card"), FerbIcons.qrScan,
        phase = if (reaching) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.pair_reaching).trimEnd('…')) else com.ferb.design.components.ActionPhase.Idle,
        onClick = if (reaching) null else ({ vm.scanForFingerprint() }),
    ) {
        ui.fingerprintNote?.let {
            PhoneText(noteText(it), com.ferb.design.PhoneInk.NOTE, Ink.white, Modifier.fillMaxWidth()
                .background(Ink.white.copy(alpha = 0.08f), RoundedCornerShape(com.ferb.design.PhoneRadius.chip)).padding(horizontal = 12.dp, vertical = 10.dp))
        }
    }
}

/**
 * FERB's alerts as a toast (kb APP-1105, APP-1109; FERB.app ChatBody.swift AlertToastView): the newest one rises in with
 * its words, and on their first line "N alerts" (when more wait) and ×. It leaves by itself after six seconds in front
 * of him (the view model puts it away on every device) unless the stack is open or his finger is on it. "N alerts"
 * opens the stack: every waiting alert, older ones above, each with its own ×; tapping it again closes it.
 */
@Composable
internal fun AlertToast(vm: FerbViewModel, ui: UiState, modifier: Modifier = Modifier) {
    val reduced = com.ferb.design.rememberReducedMotion()
    val (enter, exit) = toastRise(reduced)
    val held = remember { arrayOfNulls<List<com.ferb.mobile.StatusAlert>>(1) }
    if (ui.alerts.isNotEmpty()) held[0] = ui.alerts
    androidx.compose.animation.AnimatedVisibility(ui.alerts.isNotEmpty(), modifier, enter, exit) {
        val alerts = held[0].orEmpty()
        val open = ui.alertsOpen && alerts.size > 1
        // the redesign's alert toast: FERB's dark toast (a step lighter at night), the amber lamp, words, "N alerts" and ×
        Column(
            Modifier.fillMaxWidth().testTag("alert-toast")
                .shadow(16.dp, RoundedCornerShape(com.ferb.design.PhoneRadius.inner), clip = false)
                .background(toastSurface(), RoundedCornerShape(com.ferb.design.PhoneRadius.inner))
                .pointerInput(Unit) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        vm.alertHeld(true)
                        waitForUpOrCancellation()
                        vm.alertHeld(false)
                    }
                }
                .padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp)
                .animateContentSize(if (reduced) androidx.compose.animation.core.snap() else androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMediumLow)),
        ) {
            if (open) for (a in alerts.dropLast(1)) AlertRow(vm, a, count = 0, open = true)
            alerts.lastOrNull()?.let { AlertRow(vm, it, count = if (alerts.size > 1) alerts.size else 0, open = open) }
        }
    }
}

/**
 * How a toast comes and goes (the lab's phone.toast, Kit+Phone.swift `.rise`): 24 up and a fade in on the enter curve
 * (0.22 s ease-out), out with a fade (0.12 s linear); with reduced motion only the fades.
 */
@Composable
internal fun toastRise(reduced: Boolean): Pair<androidx.compose.animation.EnterTransition, androidx.compose.animation.ExitTransition> {
    val rise = with(androidx.compose.ui.platform.LocalDensity.current) { 24.dp.roundToPx() }
    val ease = androidx.compose.animation.core.CubicBezierEasing(0.22f, 1f, 0.36f, 1f)
    val enter = androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(220, easing = ease)) +
        (if (reduced) androidx.compose.animation.EnterTransition.None
        else androidx.compose.animation.slideInVertically(androidx.compose.animation.core.tween(220, easing = ease)) { rise })
    val exit = androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(120, easing = androidx.compose.animation.core.LinearEasing))
    return enter to exit
}

/** The toast's surface: FERB's black, lifted a step when the sky is dark (the lab's #2B2927 at dusk and night). */
@Composable
private fun toastSurface(): androidx.compose.ui.graphics.Color =
    if (com.ferb.design.LocalFerb.current == com.ferb.design.PhoneTone.ferbLifted) com.ferb.design.hexColor(0x2B2927) else Ink.black

/** One alert: the amber lamp, its words, and on their line the count (on the newest, with more waiting) and ×. */
@Composable
private fun AlertRow(vm: FerbViewModel, alert: com.ferb.mobile.StatusAlert, count: Int, open: Boolean) {
    val dismiss = stringResource(R.string.alert_dismiss)
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).testTag("alert-row"), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        com.ferb.design.components.LampDot(Ink.amber, 7.dp)
        PhoneText(alert.text, com.ferb.design.PhoneInk.NOTE, Ink.white, Modifier.weight(1f), maxLines = if (open) 4 else 2)
        if (count > 1) {
            val label = if (open) stringResource(R.string.alerts_fewer) else stringResource(R.string.alerts_all, count)
            Row(
                Modifier.heightIn(min = 28.dp).background(com.ferb.design.PhoneTone.ferbFill, CircleShape).clickable(onClickLabel = label) { vm.toggleAlerts() }
                    .semantics(mergeDescendants = true) { contentDescription = label }.padding(horizontal = 10.dp).testTag("alert-count"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                PhoneText(stringResource(R.string.alerts_count, count), com.ferb.design.PhoneInk.CAPTION, Ink.white, maxLines = 1)
                FerbIcon(if (open) FerbIcons.chevronDown else FerbIcons.chevronUp, 12f, Ink.white)
            }
        }
        Box(Modifier.size(44.dp).clickable(onClickLabel = dismiss) { vm.dismissAlert(alert.id) }.semantics { contentDescription = dismiss }
            .testTag("alert-dismiss"), contentAlignment = Alignment.Center) { FerbIcon(FerbIcons.close, 13f, com.ferb.design.PhoneTone.onFerbDim) }
    }
}

/**
 * A note as the one toast at the foot (the redesign's PhoneToast): its mark (a green tick when something is done, a red
 * dot for a problem, none for plain information: [com.ferb.app.model.NoteKinds]), its words and ×.
 */
@Composable
internal fun NoteToast(text: String, kind: com.ferb.app.model.NoteKind, onDismiss: () -> Unit, modifier: Modifier,
                       action: String? = null, onAction: (() -> Unit)? = null) {
    val dismiss = stringResource(R.string.alert_dismiss)
    Row(
        modifier.fillMaxWidth().shadow(16.dp, RoundedCornerShape(com.ferb.design.PhoneRadius.inner), clip = false)
            .background(toastSurface(), RoundedCornerShape(com.ferb.design.PhoneRadius.inner)).pressable(onDismiss)
            .padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp).testTag("note-toast"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        when (kind) {
            com.ferb.app.model.NoteKind.DONE -> com.ferb.design.components.Tick(13.dp, com.ferb.design.Lamp.green, Modifier.testTag("note-done"))
            com.ferb.app.model.NoteKind.PROBLEM -> Box(Modifier.size(7.dp).background(com.ferb.design.Lamp.red, CircleShape).testTag("note-problem"))
            com.ferb.app.model.NoteKind.PLAIN -> Unit
        }
        PhoneText(text, com.ferb.design.PhoneInk.NOTE, Ink.white, Modifier.weight(1f).padding(vertical = 10.dp).semantics { liveRegion = LiveRegionMode.Polite },
            maxLines = 3)
        // the fix beside the words (APP-1165): one button, white on the toast's dark
        if (action != null && onAction != null) {
            com.ferb.design.components.MiniPill(action, Modifier.testTag("note-action"), primary = true, onClick = onAction)
        }
        Box(Modifier.size(44.dp).clickable(onClickLabel = dismiss) { onDismiss() }.semantics { contentDescription = dismiss }, contentAlignment = Alignment.Center) {
            FerbIcon(FerbIcons.close, 13f, com.ferb.design.PhoneTone.onFerbDim)
        }
    }
}

/**
 * The work row above the message box (kb PHN-725; FERB.app ChatBody.swift WorkRowView): "1 active task · 0:42", the
 * round live pictures of the first two tasks, "+N" and "View tasks". A picture opens the task's short view; "+N" and
 * "View tasks" the Tasks tab. Its pictures are asked for only while it is on screen (the view model adds the rest of
 * the rules: unlocked, in front, not on the shared relay).
 */
@Composable
private fun WorkRowFor(vm: FerbViewModel, r: com.ferb.app.model.RunningUi) {
    val pictures by vm.thumbnails.pictures.collectAsState()
    // a task whose card rows show their own pictures has no circle here (APP-891: a picture shows once)
    val taken by vm.tasksWithRowPictures.collectAsState()
    val shown = remember(r.tasks, taken) { r.tasks.filter { t -> t.taskId == null || t.taskId !in taken } }
    val ids = remember(shown) { shown.mapNotNull { it.taskId }.take(2) }
    DisposableEffect(ids) {
        vm.workRowShown(ids)
        onDispose { vm.workRowShown(emptyList()) }
    }
    // the row sits above the composer while anything runs, as FERB.app's does: a task whose parts show their pictures
    // keeps its words there without its circle
    if (r.tasks.isEmpty()) return
    ActiveWorkRow(
        r.words, r.running,
        shown.map { t -> WorkTask(t.entry, t.title, t.line, t.waiting, t.paused, t.taskId?.let { pictures[it] }) },
        onPicture = { w -> vm.showTask(r.tasks.firstOrNull { it.entry == w.key }?.taskId) },
        onMore = { vm.choose(PhoneTab.TASKS) },
        onViewTasks = { vm.choose(PhoneTab.TASKS) },
        modifier = Modifier.padding(horizontal = 6.dp).testTag("work-row"),
        viewTasks = stringResource(R.string.work_view_tasks),
    )
}

private fun open(vm: FerbViewModel, item: WorkItem) {
    if (item.approvalId != null) vm.goToQuestion(item.approvalId) else vm.openChat()
}

/** The temporary chat's dashed bubble for the chat tab's top bar: the same tap turns it on and off. */
@Composable
internal fun temporaryToggle(vm: FerbViewModel, ui: UiState): com.ferb.design.components.TemporaryToggle {
    val on = ui.temporary != null
    return com.ferb.design.components.TemporaryToggle(
        on, stringResource(if (on) R.string.temporary_chat_end else R.string.temporary_chat), busy = "temporary" in ui.busy,
        more = stringResource(R.string.top_bar_more),
        // the folded menu says what it does, or that it is on (the redesign's BarMenu)
        detail = stringResource(if (on) R.string.temporary_chat_on_detail else R.string.temporary_chat_detail),
    ) { if (on) vm.ask(com.ferb.app.Ask.EndTemporary) else vm.toggleTemporary() }
}

/**
 * The chat tab's chat. The temporary chat (the owner, 2026-11-23) is this same chat with another data source (the owner,
 * APP-1126: "i told you to match normal chat and temp chat UI, why are they even diff???"): its own turns, open
 * questions and work row, with its banner above them and one quiet line while empty; no days (it is drawn whole, as on
 * FERB.app), no earlier days, no memory import card. Everything else (the list, its arrivals, following the end and
 * the way back to it, the rows, the toast, the message box) is one path for both. Each chat keeps its own place.
 */
@Composable
private fun Chat(vm: FerbViewModel, ui: UiState, draft: String, insets: PhoneInsets, waiting: PhoneTab?, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit, host: Host) {
    val temporary = ui.temporary
    androidx.compose.runtime.key(temporary != null) { ChatOf(vm, ui, temporary, draft, insets, waiting, onTab, onProfile, host) }
}

@Composable
private fun ChatOf(vm: FerbViewModel, ui: UiState, temporary: com.ferb.app.TemporaryUi?, draft: String, insets: PhoneInsets, waiting: PhoneTab?,
                   onTab: (PhoneTab) -> Unit, onProfile: () -> Unit, host: Host) {
    val list = rememberLazyListState()
    // two places, as FERB.app separates days (kb PHN-696): today's chat (only today's rows, the way to earlier days a
    // pull and hold at its top) or the earlier days (one continuous chat with a day's start between days, PHN-627), never both; a
    // temporary chat shows only itself
    val earlier = vm.earlier.collectAsState().value && temporary == null
    val today = chatDayOf(ui)
    // the chat's data: the kept chat's, or the temporary chat's (its rows, its questions, its tasks)
    val chatRows = temporary?.rows ?: ui.rows
    val questions = temporary?.questions ?: ui.questions
    val running = if (temporary != null) temporary.running else ui.running
    // messages he sent with files go at the end, after the outbox, until their files are on the Mac (kb PHN-691): each
    // in the chat it was sent in (the temporary chat sends files as the chat does, ORCH-715)
    val allWithFiles by vm.outgoing.messages.collectAsState()
    val withFiles = remember(allWithFiles, temporary != null) { allWithFiles.filter { it.temporary == (temporary != null) } }
    val places = remember(chatRows, ui.days, today, withFiles, temporary != null) {
        val sending = withFiles.map { ChatRow.WithFiles("send:${it.id}", it) }
        if (temporary != null) ChatModel.Places(chatRows + sending, emptyList())
        else ChatModel.split(ChatModel.withDays(chatRows + sending, ui.days, today), today)
    }
    // a question the chat doesn't hold yet (the Mac's status brought it first) is a box at the end of today's chat, as
    // FERB.app draws its open questions (ConversationTranscript.swift:205-208; kb PHN-770)
    val loose = remember(questions, chatRows) {
        val placed = chatRows.mapNotNullTo(HashSet()) { (it as? ChatRow.Asking)?.approvalId }
        questions.filter { it.approvalId !in placed }.map { ChatRow.Asking("q:${it.approvalId}", it.approvalId, it.title, null, it.hidden) }
    }
    // the memory import's live card, last in today's chat while the Mac's status has one (kb MEM-456)
    val memoryImport = ui.status?.memoryImport?.takeIf { temporary == null }
    val importCard = remember(memoryImport) { ChatModel.importRow(memoryImport) }
    // today's chat or the earlier days (kb PHN-696, PHN-698). The way from today to the earlier days, when there are
    // any, is a pull past its top held until the ring fills (the owner, 2026-12-04: "scroll down and hold for 1-2
    // seconds to go back"); a screen reader, which can't feel for a pull, keeps it as the row at today's top.
    val screenReader = com.ferb.design.components.rememberScreenReader()
    val shownRows = remember(places, earlier, loose, importCard, screenReader) { ChatModel.shown(places, earlier, loose, importCard, link = screenReader) }
    val pull = com.ferb.design.components.rememberHoldPull(enabled = !earlier && temporary == null && ChatModel.hasEarlier(places)) { vm.openChat() }
    // a request as one slip under his words, and FERB's questions out of the scroll: they are answered on the composer
    // (the owner's redesign, kb APP-1161)
    val requests = temporary?.requests ?: ui.requests
    val rows = remember(shownRows, requests) { com.ferb.app.model.Requests.group(shownRows, requests) }
    // its end followed while he is at it: a new row, a reply growing as it streams, the keyboard; his own message
    // always; a pill when he scrolled up (kb PHN-628). Before, only a change in the number of rows scrolled, to the
    // top of the last row: a reply that replaced "typing" or grew never moved the list.
    val last = rows.lastOrNull()
    val follow = rememberChatFollow(list, last?.key, last, mine = last is ChatRow.Outbox || last is ChatRow.WithFiles)
    // the rows new to the chat since it last drew (none on its first draw): only they fade in (kb PHN-624, PHN-670)
    val drawn = remember { arrayOfNulls<Set<String>>(1) }
    val keys = remember(rows) { rows.mapTo(HashSet()) { it.key } }
    // the same empty set while nothing arrives: the rows' content is the same and nothing on screen recomposes (kb PHN-714)
    val arriving = drawn[0]?.let { before -> (keys - before).ifEmpty { emptySet() } }.orEmpty()
    SideEffect { drawn[0] = keys }
    // when the chat first draws entries, and how many (`ferb-app`, kb PHN-629)
    LaunchedEffect(rows.isNotEmpty()) { com.ferb.app.AppLog.i(if (rows.isEmpty()) "chat opened, nothing to draw yet" else "chat drew ${rows.size} rows") }
    // reaching the top of the earlier days asks for the page before it (today's chat never loads older pages)
    val atTop by remember { derivedStateOf { list.firstVisibleItemIndex == 0 } }
    LaunchedEffect(atTop, ui.older, earlier) { if (earlier && atTop && ui.older is OlderState.Available) vm.loadOlder() }
    // the Chat tab tapped on today's chat: to its end (kb PHN-662; in the earlier days it goes back to today, PHN-698)
    LaunchedEffect(follow) { vm.chatToEnd.collect { follow.toEnd(animate = true) } }
    // a notification's tap or the Tasks tab's row: that question on the composer, and the chat at its end (kb PHN-770,
    // APP-1161: the question is answered where he types)
    val docked = androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(list) {
        vm.toQuestion.collect { id ->
            docked.value = id
            androidx.compose.runtime.withFrameNanos { }
            follow.toEnd(animate = true)
        }
    }
    // a tapped quote (kb APP-1146): its message into view, a little below the top, then it lights up; this chat may be
    // the page the tap opened, so the quote waits for it (the view model lets it go if no chat finds it)
    val quoted by vm.quoted.collectAsState()
    LaunchedEffect(quoted, rows) {
        val q = quoted ?: return@LaunchedEffect
        val at = ChatModel.quotedRow(rows, q.item, q.entryId)
        if (at < 0) return@LaunchedEffect
        androidx.compose.runtime.withFrameNanos { }
        list.animateScrollToItem(at)
        list.animateScrollBy(-list.layoutInfo.viewportSize.height / 5f)
        vm.quotedReached(q)
    }
    val lit = vm.quoteLit.collectAsState()
    // what he feels (the lab's phonechat.feel): a request that finishes, a message that wasn't sent
    val feel = LocalView.current
    val ended = remember(requests) { requests.filterValues { it.live == null }.keys }
    val failedOut = remember(chatRows) { chatRows.mapNotNullTo(HashSet()) { (it as? ChatRow.Outbox)?.item?.takeIf { o -> o.state == "failed" }?.id } }
    val feltEnded = remember { arrayOfNulls<Set<String>>(1) }
    val feltFailed = remember { arrayOfNulls<Set<String>>(1) }
    LaunchedEffect(ended) {
        feltEnded[0]?.let { before -> if ((ended - before).isNotEmpty()) feel.performHapticFeedback(HapticFeedbackConstants.CONFIRM) }
        feltEnded[0] = ended
    }
    LaunchedEffect(failedOut) {
        feltFailed[0]?.let { before -> if ((failedOut - before).isNotEmpty()) feel.performHapticFeedback(HapticFeedbackConstants.REJECT) }
        feltFailed[0] = failedOut
    }
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.CHAT, waiting = waiting, onTab = onTab, onProfile = onProfile, temporary = temporaryToggle(vm, ui))
        // the temporary chat says what it is above everything in it
        if (temporary != null) {
            com.ferb.design.components.TemporaryBanner(stringResource(R.string.temporary_banner), Modifier.padding(top = 10.dp).testTag("temporary-banner"))
        } else if ("temporary" in ui.busy) {
            // turning it on answers at once (the lab's phonechat.temporary · Starting): the line in the banner's place
            com.ferb.design.components.StatusChip(stringResource(R.string.temporary_starting),
                Modifier.padding(start = 16.dp, top = 10.dp).testTag("temporary-starting"), tone = com.ferb.design.components.ChipTone.WORKING)
        }
        // the Mac asleep in a brief Power Nap wake says so in its own words first (kb SENSE-430)
        val status = com.ferb.app.model.MacAsleep.line(ui.status, ui.link)?.let { it to StatusTone.INFO }
            ?: statusLine(ui)?.let { (text, tone) -> stringResource(text) to tone }
        MotionShow(status, push = true) { (text, tone) ->
            StatusLine(text, tone, Modifier.padding(top = 10.dp).testTag("status-line"))
        }
        ui.macNeed?.let { need -> MacNeedCard(need, ui.macLine != null) { vm.unlockMac() } }
        if (fingerprintCardShows(ui)) FingerprintCard(vm, ui, Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp))
        // the chat's height as answers fold to it (FERB.app's CollapsePolicy): the tallest it has been, so the keyboard
        // coming up never folds or unfolds what is on screen
        var tallest by remember { mutableIntStateOf(0) }
        val density = androidx.compose.ui.platform.LocalDensity.current
        // an alert's toast takes room of its own at the chat's end (kb APP-1152): its height while one shows, eased in
        // and out; at the end the chat rises above it and comes back down as it goes (ChatFollow keeps the end)
        var toastHeight by remember { mutableIntStateOf(0) }
        val reducedRoom = com.ferb.design.rememberReducedMotion()
        val room by androidx.compose.animation.core.animateDpAsState(
            with(density) { (if (ui.alerts.isNotEmpty()) toastHeight else 0).toDp() },
            if (reducedRoom) androidx.compose.animation.core.snap()
            else androidx.compose.animation.core.spring(stiffness = androidx.compose.animation.core.Spring.StiffnessMediumLow),
            label = "toast room",
        )
        Box(Modifier.weight(1f).fillMaxWidth().onSizeChanged { if (it.height > tallest) tallest = it.height }) {
          CompositionLocalProvider(LocalChatViewport provides with(density) { tallest.toDp() }, LocalCardsLive provides !earlier,
              LocalQuestions provides questions, LocalBusy provides ui.busy, LocalQuoteLit provides lit) {
            if (temporary != null) {
                // an empty temporary chat: how it ends, where its conversation will be
                if (rows.isEmpty()) com.ferb.design.components.TemporaryEmpty(stringResource(R.string.temporary_empty), Modifier.align(Alignment.Center).testTag("temporary-empty"))
            } else if (rows.isEmpty() && ui.conversation == null && ui.link?.phase == LinkPhase.ONLINE) {
                // nothing stored yet and the first page on its way: the waiting look, never a blank screen (kb PHN-628)
                ChatWaiting(stringResource(R.string.chat_loading))
            }
            // the list's scroll bar, drawn as its own layer over the list's place (APP-1175)
            androidx.compose.foundation.layout.Spacer(Modifier.fillMaxSize().scrollbar(list))
            // today's top pulled down and held opens the earlier days: its mark in the room the rows leave, above the
            // first row where it rests (under the sun's strip in a full chat, just above the rows of a short one)
            HoldPullMark(pull, stringResource(R.string.older_available), holding = stringResource(R.string.older_hold),
                letGo = stringResource(R.string.older_let_go), firstRow = {
                val info = list.layoutInfo
                info.visibleItemsInfo.firstOrNull()?.takeIf { it.index == 0 }?.let { (it.offset - info.viewportStartOffset).toFloat() }
                    ?: with(density) { 56.dp.toPx() }
            })
            LazyColumn(
                // the rows come down under the strip's fade, which stays where it is
                Modifier.fillMaxSize().holdPull(pull).skyStripFade().holdPullContent(pull).testTag("chat-list"),
                state = list,
                // with the way to today always there, the end keeps room for it (kb PHN-698); a short chat starts at the
                // top as before the redesign (the owner, 2026-12-04: "why not just normal like before", PHN-866), and
                // keeps the sun's strip under the tab bar clear (40 above its first row, the rows fading into it)
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 40.dp + 16.dp, bottom = (if (earlier) 64.dp else 12.dp) + room),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // a row that arrives fades in where it lands, the others glide (kb PHN-624); a row that was there already
                // is drawn at once, whatever the list does (kb PHN-670)
                // each row gets only what it draws, never the whole state: a streamed word recomposes its own row (kb PHN-714)
                val olderLoading = "older" in ui.busy
                // a row of a kind reuses the composition of one of its kind that scrolled away (kb PHN-716)
                items(rows, key = { it.key }, contentType = { it::class }) { row -> Box(motionItem(arriving = row.key in arriving)) { ChatRowView(vm, today, olderLoading, row, host) } }
            }
            ChatOverlays(vm, list, rows, follow, earlier, today)
            // FERB's alerts float over the chat's foot as a toast (kb APP-1109), with room of their own (kb APP-1152)
            AlertToast(vm, ui, Modifier.align(Alignment.BottomCenter).padding(start = 16.dp, end = 16.dp, bottom = 8.dp)
                .onSizeChanged { if (it.height > 0) toastHeight = it.height })
            // a thing he tapped, open in the chat's own box over the chat (owner, 2026-12-05)
            ChatViewer(vm, host)
          }
        }
        // an empty temporary chat's composer says "Ask anything…" (the lab's phonechat.temporary · Empty)
        Composer(vm, draft, stringResource(if (temporary != null && rows.isEmpty()) R.string.chat_placeholder_empty else R.string.chat_placeholder),
            Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp), host, running,
            temporary = temporary != null, questions = questions, docked = docked)
    }
}

/**
 * Over the chat: the day he is in, held at the top while he looks through it (kb PHN-663), and the way back to the
 * latest messages whenever he is not at the end (kb PHN-662). A composable of its own: it reads where the list is, which
 * changes as rows pass its top on every fling; only this recomposes then, never the chat or the message box (kb PHN-716).
 */
@Composable
private fun androidx.compose.foundation.layout.BoxScope.ChatOverlays(
    vm: FerbViewModel, list: androidx.compose.foundation.lazy.LazyListState, rows: List<ChatRow>,
    follow: com.ferb.design.components.ChatFollow, earlier: Boolean, today: Long,
) {
    val scope = rememberCoroutineScope()
    // the day he is looking at and the latest messages' day: the sticky label and the way back (kb PHN-662, PHN-663)
    val first by remember { derivedStateOf { list.firstVisibleItemIndex } }
    val firstHidden by remember { derivedStateOf { list.firstVisibleItemScrollOffset > 0 } }
    val shownDay = ChatModel.dayAt(rows, first)
    val endDay = ChatModel.dayAt(rows, rows.lastIndex)
    val jump = chatJump(follow.following, follow.unseen, shownDay, endDay, earlier)
    val sticky = shownDay?.takeIf { earlier && !follow.following && (rows.getOrNull(first) !is ChatRow.Day || firstHidden) }
    MotionShow(sticky?.let { dayLabel(it, today) }, Modifier.align(Alignment.TopCenter).padding(top = 8.dp)) { StickyDay(it, Modifier.testTag("sticky-day")) }
    val toLatest = stringResource(R.string.chat_to_latest)
    val toToday = stringResource(R.string.chat_to_today)
    val jumpText = when (jump) {
        ChatJump.NEW_MESSAGE -> stringResource(R.string.chat_new_message)
        ChatJump.DAY -> endDay?.let { dayLabel(it, today) }
        ChatJump.TODAY -> stringResource(R.string.day_today)
        else -> null
    }
    MotionShow(jump.takeIf { it != ChatJump.NONE }?.let { it to (jumpText ?: "") }, Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp)) { (kind, text) ->
        JumpPill(text.ifEmpty { null }, if (kind == ChatJump.TODAY) toToday else toLatest, Modifier.testTag("chat-jump")) {
            if (kind == ChatJump.TODAY) vm.backToToday() else scope.launch { follow.toEnd(animate = true) }
        }
    }
}

/** The chat's "today" as the view model holds it (kb PHN-697); ChatModel.chatDay itself where none is held yet. */
private fun chatDayOf(ui: UiState): Long =
    ui.chatDay.takeIf { it > 0 } ?: ChatModel.chatDay(System.currentTimeMillis(), java.time.ZoneId.systemDefault())

/** A day's start as words: "Today", "Yesterday", else the weekday and date in the phone's language (kb PHN-627). */
@Composable
internal fun dayLabel(day: Long, today: Long = ChatModel.chatDay(System.currentTimeMillis(), java.time.ZoneId.systemDefault())): String {
    return when (day) {
        today -> stringResource(R.string.day_today)
        today - 1 -> stringResource(R.string.day_yesterday)
        else -> {
            val locale = java.util.Locale.getDefault()
            val pattern = android.text.format.DateFormat.getBestDateTimePattern(locale, if (today - day < 300) "EEEEdMMMM" else "EEEEdMMMMy")
            java.time.LocalDate.ofEpochDay(day).format(java.time.format.DateTimeFormatter.ofPattern(pattern, locale))
        }
    }
}

/**
 * The line under the tabs: only what the top bar's connection control cannot say (kb PHN-756). The link's state
 * (connecting, connected, its path, can't reach) is the control's (PHN-751), and each message that waits says so in its
 * own row ("Waiting for your Mac"), so the line never speaks of the link. Left here: the Mac's unlock on its way or
 * slow once connected (PHN-641), and FERB may use the Mac's screen until he is back (PHN-611; "Ask me again" is on the
 * Mac tab).
 */
private fun statusLine(ui: UiState): Pair<Int, StatusTone>? = when {
    // the one thing about the link the control can't say: insomnia mode was on, so the Mac may be asleep (APP-981)
    com.ferb.app.model.MacAsleep.shown(ui.status, ui.link, ui.linkLost) -> R.string.mac_asleep to StatusTone.INFO
    // not connected: the control in the top bar says it, the waiting rows say they wait
    ui.link?.phase != LinkPhase.ONLINE -> null
    // PHN-641: the Mac's side after the app opened: words only, it clears by itself
    ui.macLine == com.ferb.app.MacLine.OPENING -> R.string.mac_opening to StatusTone.WORKING
    ui.macLine == com.ferb.app.MacLine.SLOW -> R.string.mac_slow to StatusTone.WORKING
    ui.status?.screenUse?.active == true -> R.string.screen_use_active to StatusTone.INFO
    else -> null
}

/**
 * The Mac's side needs the owner's fingerprint once (kb PHN-649): the lab's white card with what happened in plain
 * words and one button, never a line to find. Only for what truly needs it: 12 hours, FERB restarted on the Mac, a
 * prompt he closed, or a link that came back too late for the opening prompt's unlock.
 */
@Composable
private fun MacNeedCard(need: com.ferb.app.MacNeed, busy: Boolean, onUnlock: () -> Unit) {
    // the redesign's NeedCard: the deep amber card with white words and one white button that becomes its own progress
    com.ferb.design.components.NeedCard(
        stringResource(R.string.mac_needs_title),
        stringResource(when (need) {
            com.ferb.app.MacNeed.LAPSED -> R.string.mac_needs_lapsed
            com.ferb.app.MacNeed.CANCELLED -> R.string.mac_needs_cancelled
            com.ferb.app.MacNeed.OLD -> R.string.mac_needs_old
        }),
        stringResource(R.string.mac_needs_unlock), Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp), FerbIcons.fingerprint,
        phase = if (busy) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.pair_reaching).trimEnd('…')) else com.ferb.design.components.ActionPhase.Idle,
        onClick = if (busy) null else onUnlock,
    )
}

@Composable
private fun ChatRowView(vm: FerbViewModel, today: Long, olderLoading: Boolean, row: ChatRow, host: Host) {
    // whatever FERB says or did sits on FERB's dark surface; the owner's own messages stay white (kb PHN-734)
    val fromFerb = row !is ChatRow.Owner && row !is ChatRow.Outbox && row !is ChatRow.WithFiles && row !is ChatRow.Day &&
        row !is ChatRow.EarlierLink && row !is ChatRow.Older
    androidx.compose.runtime.CompositionLocalProvider(com.ferb.design.components.LocalOnFerb provides fromFerb) {
        ChatRowContent(vm, today, olderLoading, row, host)
    }
}

/**
 * A card of parts (FERB.app's TurnCardView): each part's answer, its own live picture while its step works (kb PHN-726,
 * asked for while the card is on screen), Watch live and Stop. A picture that arrives changes only this card.
 */
@Composable
private fun TaskRow(vm: FerbViewModel, row: ChatRow.Task) {
    val keys = remember(row.taskId, row.watch) {
        row.watch.map { step -> if (step != null && row.taskId != null) com.ferb.app.model.Thumbnails.key(row.taskId, step) else null }
    }
    // a nested step's own picture (FERB.app's feeder lines)
    val subKeys = remember(row.taskId, row.subWatch) {
        row.subWatch.map { steps -> steps.map { step -> if (step != null && row.taskId != null) com.ferb.app.model.Thumbnails.key(row.taskId, step) else null } }
    }
    val wanted = remember(keys, subKeys) { (keys + subKeys.flatten()).filterNotNull().distinct() }
    DisposableEffect(row.key, wanted) {
        vm.rowPictures(row.key, wanted)
        onDispose { vm.rowPictures(row.key, emptyList()) }
    }
    // only this card's pictures are read: another task's picture arriving never recomposes it
    val all = vm.thumbnails.pictures.collectAsState()
    val pictures by remember(keys) { androidx.compose.runtime.derivedStateOf { keys.map { k -> k?.let { all.value[it] } } } }
    val subPictures by remember(subKeys) { androidx.compose.runtime.derivedStateOf { subKeys.map { ks -> ks.map { k -> k?.let { all.value[it] } } } } }
    // FERB.app's card (kb PHN-737): no buttons in it; a part's picture opens its short view, a running part with no
    // picture its task's (Watch live and Stop are there), and View tasks is under the chat
    com.ferb.design.components.PartsCard(
        row.headline, stringResource(R.string.progress, row.done, row.total), row.parts,
        tint = row.tint, status = row.status, footer = row.footer, footerLines = row.footerLines,
        watching = keys.map { it != null }, pictures = pictures,
        onPicture = { i -> vm.showTask(row.taskId, row.watch.getOrNull(i)) },
        onPart = { vm.showTask(row.taskId) },
        subWatching = subKeys.map { ks -> ks.map { it != null } }, subPictures = subPictures,
        onSubPicture = { i, j -> vm.showTask(row.taskId, row.subWatch.getOrNull(i)?.getOrNull(j)) },
        more = stringResource(R.string.show_more), less = stringResource(R.string.show_less),
    )
}

/**
 * His message with what he gave, as the things they are (APP-1189, the redesign's PhoneThingBubble): what each file is
 * comes from the Mac (`phone.things`), a picture's own small picture too where the path allows it; till then each shows
 * its name.
 */
@Composable
private fun SentMessage(vm: FerbViewModel, row: ChatRow.Owner, bubble: Modifier) {
    val given by vm.given.collectAsState()
    val pictures by vm.givenPictures.collectAsState()
    val links by vm.linkPages.collectAsState()
    LaunchedEffect(row.paths) { vm.askGiven(row.paths) }
    val context = androidx.compose.ui.platform.LocalContext.current
    // what the Mac says each file is when it gave it with the message (e3 §10d), till `phone.things` answers
    val sent = remember(row.given) { row.given.filter { it.kind == "file" && it.path != null }.associateBy { it.path!! } }
    val files = row.files.mapIndexed { i, name ->
        val path = row.paths.getOrNull(i)
        val t = path?.let { given[it] }
        val g = path?.let { sent[it] }
        val gone = t?.gone ?: g?.gone ?: false
        val kind = t?.kind?.takeIf { it.isNotEmpty() } ?: g?.fileKind?.takeIf { it.isNotEmpty() } ?: when (com.ferb.design.components.FileKind.of(name)) {
            com.ferb.design.components.FileKind.IMAGE -> "picture"
            com.ferb.design.components.FileKind.VIDEO -> "video"
            else -> "document"
        }
        com.ferb.design.components.SentThing(
            name = name,
            detail = if (t != null || g == null) givenDetail(context, t) else givenDetail(context, g),
            picture = kind == "picture" && !gone && t?.closed != true,
            video = kind == "video" && !gone && t?.closed != true,
            image = path?.let { pictures[it] },
        )
    }
    // each paste and address he gave, as its own tile (e3 §10d-e): a link's page from the Mac, read once per address
    val pasted = row.given.filter { it.kind == "paste" || it.kind == "link" }.mapNotNull { g ->
        val words = com.ferb.app.model.GivenWords.pasted(g, row.text) ?: return@mapNotNull null
        if (g.kind == "paste") {
            val n = com.ferb.app.model.GivenWords.lines(g, words)
            com.ferb.design.components.SentThing(words.trim(),
                if (n == 1) stringResource(R.string.given_pasted_line) else stringResource(R.string.given_pasted_lines, n), pasted = n)
        }
        else {
            val url = g.url ?: words.trim()
            LaunchedEffect(url) { vm.askLinkPage(url) }
            linkThing(url, g.site, links[url])
        }
    }
    val text = remember(row.text, row.given) { com.ferb.app.model.GivenWords.rest(row.text, row.given) }
    // a tap on any of them opens it in the chat's viewer (owner, 2026-12-05): a file by its path on the Mac (a folder
    // doesn't open), a paste's whole words, a link's page
    val opens = row.files.mapIndexed { i, name ->
        val path = row.paths.getOrNull(i)
        val t = path?.let { given[it] }
        val g = path?.let { sent[it] }
        if (path == null || t?.kind == "folder" || g?.fileKind == "folder") null
        else com.ferb.app.model.Viewing.MacFile(path, name, size = t?.size?.toLong() ?: g?.size ?: 0, pages = t?.pages?.toInt(),
            closed = t?.closed == true, gone = t?.gone ?: g?.gone ?: false)
    } + row.given.filter { it.kind == "paste" || it.kind == "link" }.mapNotNull { g ->
        val words = com.ferb.app.model.GivenWords.pasted(g, row.text) ?: return@mapNotNull null
        if (g.kind == "paste") com.ferb.app.model.GivenWords.lines(g, words).let { n ->
            com.ferb.app.model.Viewing.Pasted(words.trim(),
                if (n == 1) stringResource(R.string.given_pasted_line) else stringResource(R.string.given_pasted_lines, n))
        }
        else (g.url ?: words.trim()).let { url -> com.ferb.app.model.Viewing.Link(url, links[url]?.page?.title ?: shortAddress(url)) }
    }
    val origins = LocalViewerOrigins.current
    com.ferb.design.components.SentThingsBubble(text, files + pasted, bubble = bubble,
        onThing = { i -> opens.getOrNull(i)?.let { origins?.tap("sent:${row.key}:$i"); vm.view(it) } },
        thing = { i -> Modifier.viewerOrigin(origins, "sent:${row.key}:$i", com.ferb.design.PhoneRadius.chip) })
}

/**
 * A pasted address as its tile shows it, in the box and in his message: reading while the Mac is asked; the page's
 * title over its site once read; the site over its address when the Mac didn't open it (GATE-645: every pasted link); the address without its
 * scheme over the site when the Mac couldn't be asked (locked, offline).
 */
@Composable
internal fun linkThing(url: String, site: String?, tile: FerbViewModel.LinkTile?): com.ferb.design.components.SentThing {
    val host = site ?: runCatching { java.net.URI(url).host }.getOrNull()?.lowercase()?.removePrefix("www.") ?: url
    val page = tile?.page
    return when {
        tile == null -> com.ferb.design.components.SentThing("", host, link = host, reading = true)
        page == null -> com.ferb.design.components.SentThing(url.substringAfter("://"), host, link = host)
        !page.read -> com.ferb.design.components.SentThing(page.site ?: host, shortAddress(url), link = page.site ?: host)
        else -> com.ferb.design.components.SentThing(page.title ?: page.site ?: host, page.site ?: host, link = page.site ?: host)
    }
}

/** An address as a link's tile writes it under its site: without its scheme, "www." and a lone trailing slash. */
internal fun shortAddress(url: String): String =
    url.trim().substringAfter("://").removePrefix("www.").removeSuffix("/")

/** A thing's second line from what the Mac sent with the message (e3 §10d): its size, "Folder", or that it is gone. */
internal fun givenDetail(context: android.content.Context, g: com.ferb.mobile.GivenItem): String = when {
    g.gone -> context.getString(R.string.given_gone)
    g.fileKind == "folder" -> context.getString(R.string.given_folder)
    else -> g.size?.let { android.text.format.Formatter.formatShortFileSize(context, it) }.orEmpty()
}

/** A thing's second line, as FERB.app's tile says it: "12 pages · 2.1 MB", its size, "Folder", or that it is gone. */
internal fun givenDetail(context: android.content.Context, t: com.ferb.mobile.GivenThing?): String = when {
    t == null -> ""
    t.gone -> context.getString(R.string.given_gone)
    t.closed -> context.getString(R.string.attach_on_mac)
    t.kind == "folder" -> context.getString(R.string.given_folder)
    else -> listOfNotNull(
        t.pages?.let { context.resources.getQuantityString(R.plurals.given_pages, it.toInt(), it.toInt()) },
        android.text.format.Formatter.formatShortFileSize(context, t.size.toLong()),
    ).joinToString(" · ")
}

@Composable
internal fun ChatRowContent(vm: FerbViewModel, today: Long, olderLoading: Boolean, row: ChatRow, host: Host) {
    val ink = LocalSkyInk.current
    val context = LocalContext.current
    when (row) {
        is ChatRow.Owner -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            // what his message quotes, inside it above his words; a tap shows the quoted message (kb APP-1146, the lab's
            // OwnerMessage); with things, above the bubble
            val bubble = Modifier.replyOn(vm, row.quote, com.ferb.design.components.OwnerBubbleShape, owner = true)
            // the words FERB kept from it stay marked until they are undone (re.phone.memory)
            val keptUndone = row.kept?.undo?.let { t -> (vm.undos.collectAsState().value[t.id]?.state ?: t.state) == "undone" } == true
            if (row.files.isEmpty() && row.given.none { it.kind == "paste" || it.kind == "link" }) OwnerBubble(row.text, bubble = bubble,
                quote = row.replyTo?.let { q -> { SentQuoteFor(vm, q) } }, mark = row.kept?.words?.takeUnless { keptUndone })
            else {
                row.replyTo?.let { q -> SentQuoteFor(vm, q) }
                SentMessage(vm, row, bubble)
            }
            row.kept?.let { KeptCapsule(vm, it) }
            // a note under it on the lab's StatusChip
            row.note?.let { com.ferb.design.components.StatusChip(it) }
        }
        is ChatRow.Ferb -> FerbBubble(row.text)
        // "Answered below" (APP-580): one quiet grey line straight on the sky, as before the redesign and as FERB.app's
        // faint caption; never on a capsule (the owner, 2026-12-05)
        is ChatRow.Line -> if (row.key.endsWith(":below")) {
            PhoneText(row.text, 14.5f, FerbType.Medium, ink.low, Modifier.fillMaxWidth().padding(horizontal = 6.dp))
        } else Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            // every line on the lab's StatusChip (phonechat.lines): the live line in code's words (its new words rise in;
            // no spinner after them, APP-1186), the small grey words, "Delivered, with parts not done" amber with its lamp
            com.ferb.design.components.StatusChip(row.text, tone = if (row.small && row.amber) com.ferb.design.components.ChipTone.AMBER
                else com.ferb.design.components.ChipTone.PLAIN)
            for (q in row.quotes) com.ferb.design.components.StatusChip(q)
        }
        is ChatRow.Task -> TaskRow(vm, row)
        // while FERB brings in what he said in other assistants: the Mac's words, its bars (kb MEM-456)
        is ChatRow.ImportProgress -> com.ferb.design.components.ImportCard(row.title, row.rows, Modifier.testTag("memory-import"))
        is ChatRow.Rich -> FerbRichBubble(copy = row.copy, bubble = Modifier.replyOn(vm, row.quote, com.ferb.design.components.RoundedFerb)) {
            val tail = remember(row.tail) { row.tail.map { it to false } }
            com.ferb.design.components.RichBlocks(row.blocks, onBlack, row.key, row.fold, more = stringResource(R.string.show_all),
                less = stringResource(R.string.show_less), tail = tail)
        }
        is ChatRow.Answer -> AnswerRow(vm, row, host)
        is ChatRow.Notice -> NoticeRow(vm, row)
        is ChatRow.Results -> Column(Modifier.fillMaxWidth().padding(end = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (c in row.cards) ResultCard(c)
        }
        is ChatRow.Cards -> Card {
            row.cards.forEachIndexed { i, c ->
                if (i > 0) Divide()
                if (c.taskId != null && c.index != null) TaskFileRow(vm, c, host)
                else CardRow(c.title, c.detail, leading = { if (c.file) FileIcon(c.title, 26.dp) else RowIcon(FerbIcons.doc) })
            }
        }
        // FERB has his message and is on it: never a silent screen (kb PHN-628); no words under the dots (kb APP-1156)
        is ChatRow.Typing -> TypingDots()
        is ChatRow.Day -> DayDivider(dayLabel(row.day, today))
        // FERB.app's inline question leads with its title (else "FERB needs your answer") and the question under it;
        // the phone opens the answer sheet, since some answers need the fingerprint (kb PHN-729)
        // FERB.app's question card in the chat, answered in place (kb PHN-770)
        is ChatRow.Asking -> QuestionBox(vm, row.approvalId, row.title, row.reason)
        // a request as one slip (the owner's redesign, kb APP-1161)
        is ChatRow.Slip -> SlipView(vm, today, olderLoading, row, host)
        is ChatRow.Outbox -> OutboxRow(vm, row)
        is ChatRow.WithFiles -> WithFilesRow(vm, row.item)
        is ChatRow.EarlierLink -> com.ferb.design.components.EarlierLink(stringResource(R.string.older_available), Modifier.testTag("earlier-link")) { vm.openChat() }
        is ChatRow.Older -> when (row.state) {
            is OlderState.NeedsBetterPath -> PhoneText(stringResource(R.string.older_needs_better_path), 14f, FerbType.Medium, ink.low,
                Modifier.fillMaxWidth().padding(horizontal = 6.dp))
            // earlier messages on their way: a small turning mark at the top (kb PHN-628)
            // the lab's OlderLoading: a small loader, no button (APP-806); the top reached asks for them by itself
            else -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (olderLoading) com.ferb.design.components.StatusChip(stringResource(R.string.chat_older_loading), tone = com.ferb.design.components.ChipTone.WORKING)
            }
        }
    }
}

/**
 * Under his bubble, what FERB kept from it (re.phone.memory "Marked", "In FERB's words", "Undone"): "Kept for next time"
 * or "Kept: …" with the Mac's Undo (the fingerprint first, e3 §12a); once undone, the Mac's words for it with no verb, as
 * the lab's capsule draws it; when it can't be undone any more, no verb and the Mac's line why.
 */
@Composable
private fun KeptCapsule(vm: FerbViewModel, kept: com.ferb.app.model.KeptMark) {
    val t = kept.undo
    if (t != null) LaunchedEffect(t.id) { vm.askUndo(t.id) }
    val now = t?.let { vm.undos.collectAsState().value[it.id] }
    val state = now?.state ?: t?.state
    val busy = t != null && "undo:${t.id}" in vm.ui.collectAsState().value.busy
    val words = kept.note?.let { stringResource(R.string.kept_words, it) } ?: stringResource(R.string.kept_next_time)
    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        when {
            t == null -> com.ferb.design.components.StatusCapsule(words)
            state == "undone" -> com.ferb.design.components.StatusCapsule(now?.words?.takeIf { it.isNotBlank() } ?: stringResource(R.string.undo_not_kept))
            state == "can" -> com.ferb.design.components.StatusCapsule(words, Modifier.testTag("undo:${t.id}"),
                action = stringResource(if (busy) R.string.undo_working else R.string.undo), actionIcon = if (t.signed) FerbIcons.fingerprint else null,
                onAction = if (busy) null else ({ vm.undo(t.id, signed = t.signed) }))
            else -> {
                com.ferb.design.components.StatusCapsule(words)
                now?.why?.takeIf { it.isNotBlank() }?.let { com.ferb.design.components.StatusChip(it) }
            }
        }
    }
}

/**
 * Under an answer, what it relied on from memory (ORCH-831), kept to one small line (the owner, 2026-12-05: "keep it an
 * expandable line so we're not flooded with the memory list"). One: its capsule (re.phone.memory "Used"). More: one quiet
 * "Used N memories" capsule with its chevron, which opens each in place as its own capsule with Change and closes again;
 * open or closed is kept per answer. One he forgot here is left out; one he changed says his new words. None: nothing.
 */
@Composable
private fun UsedCapsules(vm: FerbViewModel, key: String, used: List<com.ferb.app.model.UsedShown>) {
    val m = vm.memories.collectAsState().value
    val shown = used.filter { it.id !in m.forgotten }
    if (shown.isEmpty()) return
    if (shown.size == 1) return UsedCapsule(vm, shown[0], m.words[shown[0].id])
    val open = key in m.open
    val words = stringResource(R.string.memory_used_n, shown.size)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.padding(end = 16.dp).background(com.ferb.design.LocalFerb.current, RoundedCornerShape(17.dp))
                .pressable({ vm.toggleMemories(key) }, label = words).testTag("memory-used:$key")
                .padding(horizontal = 14.dp, vertical = 9.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(words, com.ferb.design.PhoneInk.STATUS, com.ferb.design.PhoneTone.onFerbDim, maxLines = 1)
            FerbIcon(if (open) FerbIcons.chevronUp else FerbIcons.chevronDown, 13f, com.ferb.design.PhoneTone.onFerbDim)
        }
        if (open) shown.forEach { u -> UsedCapsule(vm, u, m.words[u.id]) }
    }
}

/**
 * A memory under an answer (re.phone.memory "Used"): "Because you said “…”" for his own words, "Because FERB noticed “…”"
 * for anything else, cut to one line (a tap on it shows it whole), with Change, which opens it as the "What FERB keeps"
 * sheet; [changed] his words saved in place of FERB's.
 */
@Composable
private fun UsedCapsule(vm: FerbViewModel, u: com.ferb.app.model.UsedShown, changed: String?, startWhole: Boolean = false) {
    var whole by remember(u.id) { mutableStateOf(startWhole) }
    val lead = stringResource(if (u.saidByOwner) R.string.because_you_said else R.string.because_ferb_noticed)
    com.ferb.design.components.StatusCapsule("\u201C${changed ?: u.words}\u201D",
        Modifier.padding(end = 16.dp).pressable({ whole = !whole }).testTag("memory:${u.id}"),
        lead = lead, action = stringResource(R.string.memory_change), maxLines = if (whole) Int.MAX_VALUE else 1,
        onAction = { vm.showMemory(u) })
}

/**
 * A result with the Mac's Undo (e3 §12a, PHN-890; the lab's re.phone.results "A reminder" and re.thing.undo): where it
 * stands is asked each time the card is drawn. `can`: the card, then Undo (the fingerprint's mark when it is signed), its own
 * progress while it runs. `undone`: the thing's place says the Mac's words with Put it back. `gone`: the card, no verb,
 * and the Mac's one line why when it gave one. A card with no Undo is the card alone.
 */
@Composable
private fun UndoableCard(vm: FerbViewModel, c: com.ferb.design.components.ResultShown, t: com.ferb.app.model.UndoTarget?) {
    if (t == null) return ResultCard(c)
    LaunchedEffect(t.id) { vm.askUndo(t.id) }
    val now = vm.undos.collectAsState().value[t.id]
    val state = now?.state ?: t.state
    val busy = "undo:${t.id}" in vm.ui.collectAsState().value.busy
    @Composable fun verb(title: String, working: String, look: com.ferb.design.components.VerbLook, back: Boolean) =
        com.ferb.design.components.VerbPill(title, Modifier.testTag("undo:${t.id}"), look = look, icon = if (t.signed) FerbIcons.fingerprint else null,
            phase = if (busy) com.ferb.design.components.ActionPhase.Working(working) else com.ferb.design.components.ActionPhase.Idle) { vm.undo(t.id, back, t.signed) }
    val words = now?.words?.takeIf { it.isNotBlank() }
    when {
        state == "undone" && words != null -> com.ferb.design.components.UndoneThing(words) {
            verb(stringResource(R.string.undo_put_back), stringResource(R.string.put_back_working), com.ferb.design.components.VerbLook.MAIN, back = true)
        }
        // undone with no words from the Mac: the card stays and Put it back is under it (no words of the app's own)
        state == "undone" -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ResultCard(c)
            verb(stringResource(R.string.undo_put_back), stringResource(R.string.put_back_working), com.ferb.design.components.VerbLook.MAIN, back = true)
        }
        state == "can" -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ResultCard(c)
            verb(stringResource(R.string.undo), stringResource(R.string.undo_working), com.ferb.design.components.VerbLook.QUIET, back = false)
        }
        else -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ResultCard(c)
            now?.why?.takeIf { it.isNotBlank() }?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.components.CardInk.current().secondary) }
        }
    }
}

/**
 * A turn's answer as FERB.app draws it (kb PHN-723, PHN-724; ConversationTranscript.swift AnswerView): a reminder that
 * came due above, the bubble with FERB's words (Markdown, folded past the chat's height with "Show all") and code's
 * own lines under them, "Details" with the whole answer when FERB shortened it, the cards by kind, the sites row, the
 * page buttons and the files, each once.
 */
@Composable
private fun AnswerRow(vm: FerbViewModel, row: ChatRow.Answer, host: Host) {
    val a = row.ui
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        a.above.forEachIndexed { i, c ->
            Column(Modifier.padding(end = 28.dp)) { UndoableCard(vm, c, a.aboveUndo.getOrNull(i)) }
        }
        if (a.bubble || a.pictures.isNotEmpty()) FerbRichBubble(copy = a.copy, bubble = Modifier.replyOn(vm, row.quote, com.ferb.design.components.RoundedFerb)) {
            val tail = remember(a.gaps, a.note, a.lines) {
                a.gaps.map { "${com.ferb.app.model.GapLines.LABEL} $it" to true } +
                    listOfNotNull(a.note?.let { "Couldn't confirm: $it" to true }) + a.lines.map { it to false }
            }
            com.ferb.design.components.RichBlocks(a.blocks, onBlack, row.key, Fold.ANSWER, more = stringResource(R.string.show_all),
                less = stringResource(R.string.show_less), tail = tail)
            if (a.details.isNotEmpty()) {
                var open by androidx.compose.runtime.saveable.rememberSaveable(row.key + ":details") { mutableStateOf(false) }
                PhoneText(stringResource(R.string.answer_details), 14.5f, FerbType.Semibold, onBlack.link,
                    Modifier.pressable({ open = !open }).padding(vertical = 4.dp))
                if (open) {
                    com.ferb.design.components.RichBlocks(a.details, onBlack, row.key + ":full")
                }
            }
            // the pictures FERB shows, under its words (re.given.phone "In FERB's answer"); a one-time one the Mac no
            // longer has is its empty place with FERB.app's line (ORCH-832), one it can't give here (the shared relay)
            // is not drawn
            for (p in a.pictures) AnswerPicture(vm, p)
        }
        if (a.below.isNotEmpty()) Column(Modifier.padding(end = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            a.below.forEachIndexed { i, c ->
                if (c is com.ferb.design.components.ResultShown.Secret) SecretRow(vm, c)
                else UndoableCard(vm, c, a.belowUndo.getOrNull(i))
            }
        }
        // what the answer relied on from memory (ORCH-831, re.phone.memory "Used"): one capsule, the rest behind "and N more"
        if (a.used.isNotEmpty()) UsedCapsules(vm, row.key, a.used)
        // inside a request's slip the sites are at the slip's foot
        if (a.sites.isNotEmpty() && !com.ferb.design.components.LocalInSlip.current) SitesChip(a.sites, onOpen = { h -> com.ferb.app.model.Present.siteLink(h)?.let { runCatching { uri.openUri(it) } } },
            onAll = { vm.show(Sheet.Sites(row.key)) })
        // FERB.app's page buttons (Memory, Settings → Phone) open pages the phone doesn't have: not drawn, never a
        // control that does nothing (kb PHN-656)
        if (a.files.isNotEmpty()) Card(Modifier.padding(end = 28.dp)) {
            a.files.forEachIndexed { i, c ->
                if (i > 0) Divide()
                TaskFileRow(vm, c, host)
            }
        }
        // what FERB offers to fix it (APP-1165), whatever the answer's status: buttons, never only words
        val fix = remember(a.fix, row.again) { com.ferb.app.model.Fixes.of(a.fix, row.again != null) }
        if (fix != null) FixButtons(vm, row.key, fix, row.again, Modifier.padding(end = 28.dp))
    }
}

/**
 * A picture in FERB's answer: the bubble's width, 170 high, cropped, the chip's corners; nothing till its bytes come
 * (or while the Mac can't be asked). One the Mac no longer holds (ORCH-807: in its memory only, gone with a restart) is
 * its empty place with FERB.app's line under it (ShownPictures.goneLine).
 */
@Composable
private fun AnswerPicture(vm: FerbViewModel, p: com.ferb.app.model.PictureShown) {
    val pictures by vm.shownPictures.collectAsState()
    val oneTime by vm.oneTimePictures.collectAsState()
    val keeping by vm.keepingPictures.collectAsState()
    val gone by vm.picturesGone.collectAsState()
    LaunchedEffect(p.id) { vm.askPicture(p.id) }
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(com.ferb.design.PhoneRadius.chip)
    val image = pictures[p.id] ?: run {
        if (p.id in gone) Column(Modifier.fillMaxWidth().testTag("picture-gone:${p.id}"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.fillMaxWidth().height(170.dp).background(com.ferb.design.PhoneTone.ferbFill.copy(alpha = 0.6f), shape))
            PhoneText(stringResource(R.string.picture_gone), com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onFerbDim)
        }
        return
    }
    // a tap opens it whole in the chat's viewer (owner, 2026-12-05), which grows out of it
    val origins = LocalViewerOrigins.current
    val key = "answer-picture:${p.id}"
    androidx.compose.foundation.Image(image, p.label.ifEmpty { null },
        Modifier.fillMaxWidth().height(170.dp).viewerOrigin(origins, key, com.ferb.design.PhoneRadius.chip)
            .pressable({ origins?.tap(key); vm.view(com.ferb.app.model.Viewing.Picture(p.id, p.label)) }, label = p.label.ifEmpty { null })
            .clip(shape),
        contentScale = androidx.compose.ui.layout.ContentScale.Crop)
    // ORCH-832: one-time (the Mac holds it only for now) until he keeps it; once kept the mark goes
    if (p.id in oneTime) Row(Modifier.fillMaxWidth().testTag("picture-one-time:${p.id}"), verticalAlignment = Alignment.CenterVertically) {
        PhoneText(stringResource(R.string.picture_one_time), com.ferb.design.PhoneInk.CAPTION, Ink.onDark, Modifier.weight(1f), maxLines = 1)
        val keep = stringResource(R.string.picture_keep)
        com.ferb.design.components.MiniPill(keep, Modifier.testTag("picture-keep:${p.id}"),
            phase = if (p.id in keeping) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.picture_keeping))
            else com.ferb.design.components.ActionPhase.Idle,
            onClick = { vm.keepPicture(p.id) })
    }
}

/**
 * FERB's own message (FERB.app's NoticeView): a reminder's or timer's arrival is its one box (its own words inside it),
 * else the words in FERB's bubble with the facts FERB remembered, the quotes with where they came from, and the page
 * buttons.
 */
@Composable
private fun NoticeRow(vm: FerbViewModel, row: ChatRow.Notice) {
    val ink = LocalSkyInk.current
    // a reminder's or timer's arrival is its box: the box is what a reply quotes then (kb APP-1146)
    val boxReply = if (row.ui.boxSays) Modifier.replyOn(vm, row.quote, androidx.compose.foundation.shape.RoundedCornerShape(16.dp)) else Modifier
    Column(Modifier.fillMaxWidth().then(boxReply), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (c in row.ui.above) ResultCard(c, Modifier.padding(end = 28.dp))
        if (!row.ui.boxSays) FerbRichBubble(copy = row.text, bubble = Modifier.replyOn(vm, row.quote, com.ferb.design.components.RoundedFerb)) {
            val text = remember(row.text) { richText(com.ferb.design.components.plainBlocks(row.text), onBlack) }
            RichWords(text, onBlack, row.key)
            for (c in row.ui.notes) ResultCard(c)
            // MEM-485: the day's note opens the review (the phone's page for it is a sheet); other page buttons are
            // FERB.app's pages, which the phone doesn't have (kb PHN-656)
            row.ui.review?.let { label ->
                // the day's memory note opens the review (the redesign: its one white verb)
                com.ferb.design.components.VerbPill(label, Modifier.padding(top = 4.dp).testTag("review:open"),
                    look = com.ferb.design.components.VerbLook.MAIN, onClick = { vm.openReview() })
            }
            for ((quote, origin) in row.quotes) {
                Column(Modifier.drawBehind { drawRect(Ink.onDark, size = androidx.compose.ui.geometry.Size(2.dp.toPx(), size.height)) }.padding(start = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    PhoneText(quote, 14.5f, color = Ink.white, lineSpacing = 2f)
                    if (origin.isNotEmpty()) PhoneText(origin, 13f, color = Ink.onDark)
                }
            }
        }
        if (row.ui.boxSays && row.quotes.isNotEmpty()) for ((q, o) in row.quotes) PhoneText("“$q” ($o)", 14f, color = ink.low)
    }
}

/**
 * A file a finished task made, on its result card (kb PHN-535): a tap fetches it from the Mac (by the task and its
 * place, never by a path read in the chat), the row says how far it got, and once here a tap opens it in the app the
 * owner picks. It is a fetched file like any other: gone when FERB locks.
 */
@Composable
private fun TaskFileRow(vm: FerbViewModel, c: CardLine, host: Host) {
    if (c.taskId == null || c.index == null) {
        CardRow(c.title, c.detail, leading = { FileIcon(c.title, 26.dp) })
        return
    }
    val moving by vm.transfers.list.collectAsState()
    val t = moving.firstOrNull { it.task?.taskId == c.taskId && it.task?.index == c.index!!.toLong() }
    val context = LocalContext.current
    fun size(n: Long) = android.text.format.Formatter.formatShortFileSize(context, n)
    val fraction = t?.let { if (it.total > 0) it.done.toFloat() / it.total else 0f } ?: 0f
    // the lab's TaskFileRow: where the file stands, a measured bar while it comes and while it is paused
    val state = when {
        t == null -> com.ferb.design.components.FileState.OnMac(c.detail.orEmpty())
        t.phase == Phase.DONE -> com.ferb.design.components.FileState.Here(stringResource(R.string.tr_card_ready))
        t.problem != null -> com.ferb.design.components.FileState.Problem(noteText(t.problem))
        t.phase == Phase.RUNNING -> com.ferb.design.components.FileState.Getting(fraction, stringResource(R.string.tr_card_amount, size(t.done), size(t.total)))
        else -> com.ferb.design.components.FileState.Paused(fraction, stringResource(R.string.tr_card_paused_word), stringResource(R.string.tr_card_paused_rest))
    }
    // a tap opens it in the chat's viewer, which brings it from the Mac (owner, 2026-12-05); the row says how far it got
    val origins = LocalViewerOrigins.current
    val from = "task-file:${c.taskId}:${c.index}"
    com.ferb.design.components.TaskFileLine(c.title, state, Modifier.viewerOrigin(origins, from, com.ferb.design.PhoneRadius.chip)
        .padding(horizontal = 16.dp).testTag(from), onClick = {
        origins?.tap(from)
        vm.view(com.ferb.app.model.Viewing.TaskFile(c.taskId!!, c.index!!, c.title, c.detail))
    })
}

/**
 * A message in the outbox (PHN-401): the owner's bubble at full colour at once, with nothing under it while it goes
 * (the owner, 2026-12-05: no sending line, no spinner, no dimming). A wait he should know of says so on one quiet line
 * with Cancel: the phone's unlock, the Mac asleep or out of reach for the can't-reach time (MacAsleep.waitShown).
 * Not sent: "Not sent" with Remove and Try again.
 */
@Composable
private fun OutboxRow(vm: FerbViewModel, row: ChatRow.Outbox) {
    val o = row.item
    val failed = o.state == "failed"
    val ui by vm.ui.collectAsState()
    // the Mac's or the link's own reason is raw text: the log has it, once per message, the row doesn't (ORCH-789)
    if (failed) LaunchedEffect(o.id, o.reason) { com.ferb.app.AppLog.i("not sent ${o.id}: ${o.reason.orEmpty().take(200)}") }
    val asleep = com.ferb.app.model.MacAsleep.waiting(ui.status, ui.link, ui.linkLost)
    val waits = com.ferb.app.model.MacAsleep.waitShown(o.state, o.waitingFor, asleep, ui.linkLost)
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // on its way it says so to TalkBack only; nothing is drawn for it
        val going = stringResource(R.string.outbox_sending)
        OwnerBubble(o.text, Modifier.testTag("outbox-bubble").then(if (!failed && !waits) Modifier.semantics(mergeDescendants = true) { stateDescription = going } else Modifier),
            quote = o.replyTo?.let { q -> { SentQuoteFor(vm, q) } })
        // the lab's OwnerJourney: its words on the StatusChip (no spinner) and the small things he can do (MiniPills)
        val chip: @Composable (String) -> Unit = { words ->
            com.ferb.design.components.StatusChip(words, Modifier.widthIn(max = 300.dp).testTag("outbox-status").semantics { liveRegion = LiveRegionMode.Polite },
                tone = if (failed) com.ferb.design.components.ChipTone.RED else com.ferb.design.components.ChipTone.PLAIN)
        }
        val remove: @Composable () -> Unit = {
            com.ferb.design.components.MiniPill(stringResource(if (failed) R.string.outbox_remove else R.string.outbox_cancel),
                onClick = { vm.ask(com.ferb.app.Ask.RemoveUnsent(o.id)) })
        }
        when {
            failed -> {
                // Try again is beside it (APP-1165)
                chip(stringResource(R.string.outbox_not_sent))
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    remove()
                    // what the Mac didn't take goes again as a new message (APP-1165); its working state while it goes
                    val again = stringResource(R.string.try_again)
                    com.ferb.design.components.MiniPill(again, Modifier.testTag("outbox-retry"), primary = true,
                        phase = if ("cancel:${o.id}" in ui.busy) com.ferb.design.components.ActionPhase.Working(again) else com.ferb.design.components.ActionPhase.Idle,
                        onClick = { vm.retryOutbox(o) })
                }
            }
            // the Mac asleep (insomnia mode was on, APP-981, or it said so, SENSE-430) says so, its longer words above
            // Cancel; else what it waits for, Cancel beside it
            waits -> {
                val words = stringResource(com.ferb.app.model.MacAsleep.waitingLine(o.waitingFor, asleep))
                if (asleep && o.waitingFor != "unlock") { chip(words); remove() }
                else Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { chip(words); remove() }
            }
        }
    }
}

/**
 * A message he sent with files (kb PHN-691): its files and words, as his message, and how it stands, with what he can
 * do: stop it while its files go; try again, send the words alone (when files can't go on this path) or remove it.
 */
@Composable
private fun WithFilesRow(vm: FerbViewModel, m: Sending) {
    val context = LocalContext.current
    val origins = LocalViewerOrigins.current
    // not sent: amber with its lamp (the lab's PhoneSendingBubble; "you stopped it" too)
    val bad = m.phase == SendPhase.FAILED || m.phase == SendPhase.CLOSED || m.phase == SendPhase.STOPPED
    val ui by vm.ui.collectAsState()
    val asleep = com.ferb.app.model.MacAsleep.waiting(ui.status, ui.link, ui.linkLost)
    // while it simply goes (its files uploading, then the message itself, or the link still connecting) nothing is said
    // under it: each file going carries its own ring (the owner, 2026-12-05); only a problem has a line
    val status = when (m.phase) {
        SendPhase.UPLOADING, SendPhase.SENDING -> null
        SendPhase.WAITING_LINK -> if (asleep || ui.linkLost) stringResource(com.ferb.app.model.MacAsleep.waitingLine(null, asleep)) else null
        SendPhase.WAITING_PATH -> m.note?.let { noteText(it) } ?: stringResource(R.string.send_waiting_path)
        SendPhase.STOPPED -> stringResource(R.string.send_stopped)
        SendPhase.LOCKED -> stringResource(R.string.send_locked)
        SendPhase.CLOSED -> stringResource(R.string.send_closed)
        SendPhase.FAILED -> stringResource(R.string.outbox_failed, m.note?.let { noteText(it) }.orEmpty())
    }
    val actions = if (status == null) emptyList() else buildList {
        when (m.phase) {
            SendPhase.UPLOADING, SendPhase.SENDING -> Unit
            SendPhase.WAITING_PATH -> {
                if (m.text.isNotBlank()) add(R.string.send_text_only to { vm.sendTextOnly(m.id) })
                add(R.string.outbox_remove to { vm.ask(com.ferb.app.Ask.RemoveSending(m.id)) })
            }
            SendPhase.STOPPED, SendPhase.CLOSED -> {
                add(R.string.send_try_again to { vm.retrySending(m.id) })
                add(R.string.outbox_remove to { vm.ask(com.ferb.app.Ask.RemoveSending(m.id)) })
            }
            SendPhase.FAILED -> {
                if (m.note?.res != R.string.send_files_gone) add(R.string.send_try_again to { vm.retrySending(m.id) })
                add(R.string.outbox_remove to { vm.ask(com.ferb.app.Ask.RemoveSending(m.id)) })
            }
            SendPhase.WAITING_LINK, SendPhase.LOCKED -> add(R.string.outbox_remove to { vm.ask(com.ferb.app.Ask.RemoveSending(m.id)) })
        }
    }
    Column(Modifier.fillMaxWidth().testTag("sending"), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        m.replyTo?.let { q -> SentQuoteFor(vm, q) }
        // a file still going: its ring on its own tile, how far its own bytes are (the whole message's share before its
        // transfer is listed); a tap stops the message. One already on the Mac has none.
        val moving by vm.transfers.list.collectAsState()
        val going = stringResource(R.string.outbox_sending)
        val stop = stringResource(R.string.outbox_cancel)
        val ring: @Composable androidx.compose.foundation.layout.BoxScope.(com.ferb.app.model.Chip, Boolean) -> Unit = { c, picture ->
            if (m.phase == SendPhase.UPLOADING && !c.onMac) {
                val f = moving.firstOrNull { it.key == "${m.id}.${c.key}" }?.fraction ?: m.fraction
                com.ferb.design.components.UploadRing(f, stringResource(R.string.send_progress, (f * 100).toInt()), stop, { vm.stopSending(m.id) },
                    if (picture) Modifier.matchParentSize().testTag("upload-ring") else Modifier.align(Alignment.CenterEnd).padding(end = 12.dp).testTag("upload-ring"),
                    onPicture = picture)
            }
        }
        // his message with its things (the redesign's PhoneGivenBubble): one white bubble, the pictures in a row, a document
        // a line each, his words under them; at full colour from the start (the owner, 2026-12-05: no dimming)
        Box(Modifier.fillMaxWidth().padding(start = 40.dp), contentAlignment = Alignment.CenterEnd) {
            Column(
                Modifier.background(Ink.white, com.ferb.design.components.OwnerBubbleShape).padding(8.dp)
                    .then(if (status == null) Modifier.semantics(mergeDescendants = true) { stateDescription = going } else Modifier),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val shown = m.chips
                // a picture is drawn as one once its small picture is read; till then (or if it can't be) it is a page on
                // its own line like a document, never a full-width tile in the pictures' row that hides the next
                val thumbs = shown.map { c -> if (isPicture(c.name)) rememberThumbnail(c.path, c.name) else null }
                val pictures = shown.filterIndexed { i, _ -> thumbs[i] != null }
                for (c in shown - pictures.toSet()) {
                    // what the box said of it: a document's pages with its size (the phone's own copy)
                    val look = rememberGivenLook(c.path, c.name)
                    val size = android.text.format.Formatter.formatShortFileSize(context, c.size)
                    // a tap opens the phone's own copy in the chat's viewer (owner, 2026-12-05); its ring stops it
                    Box {
                        AttachmentChip(c.name, look.pages?.let { n -> pluralStringResource(R.plurals.given_pages_size, n, n, size) } ?: size,
                            Modifier.viewerOrigin(origins, "sending:${m.id}:${c.path}", com.ferb.design.PhoneRadius.chip)
                                .pressable({ origins?.tap("sending:${m.id}:${c.path}"); vm.view(com.ferb.app.model.Viewing.Held(c.path, c.name, c.size)) }, label = c.name), onPaper = true)
                        ring(c, false)
                    }
                }
                if (pictures.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (c in pictures) Box {
                        AttachmentChip(c.name, android.text.format.Formatter.formatShortFileSize(context, c.size),
                            Modifier.viewerOrigin(origins, "sending:${m.id}:${c.path}", com.ferb.design.PhoneRadius.chip)
                                .pressable({ origins?.tap("sending:${m.id}:${c.path}"); vm.view(com.ferb.app.model.Viewing.Held(c.path, c.name, c.size)) }, label = c.name),
                            thumbnail = thumbs[shown.indexOf(c)], onPaper = true)
                        ring(c, true)
                    }
                }
                if (m.text.isNotBlank()) PhoneText(m.text, com.ferb.design.PhoneInk.BODY, Ink.black, Modifier.padding(start = 8.dp, end = 8.dp, top = 2.dp, bottom = 4.dp),
                    lineSpacing = 2f)
            }
        }
        // a problem: its words on the status capsule, and what he can do under it, the one way on in white
        if (status != null) com.ferb.design.components.PhoneStatus(status, Modifier.padding(start = 40.dp).testTag("sending-status"),
            mark = if (bad) com.ferb.design.components.StatusMark.ATTENTION else com.ferb.design.components.StatusMark.NONE)
        if (actions.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for ((label, act) in actions) {
                val quiet = label == R.string.outbox_remove || label == R.string.outbox_cancel
                com.ferb.design.components.VerbPill(stringResource(label),
                    look = if (quiet) com.ferb.design.components.VerbLook.QUIET else com.ferb.design.components.VerbLook.MAIN, onClick = act)
            }
        }
    }
}

/** The entry of the quoted message lit up now (kb APP-1146): read only where a bubble asks whether it is the one. */
internal val LocalQuoteLit = androidx.compose.runtime.staticCompositionLocalOf<androidx.compose.runtime.State<String?>> { mutableStateOf(null) }

/** "You: …" or "FERB: …" (FERB.app's quote line). */
@Composable
private fun quoteText(q: com.ferb.mobile.ReplyQuote): String =
    com.ferb.design.components.quoteLine(q.byOwner, q.excerpt, stringResource(R.string.reply_you), stringResource(R.string.reply_ferb))

/** What TalkBack says of a quote (FERB.app's "Replying to your message: …" / "Replying to FERB: …"). */
@Composable
private fun quoteDescription(q: com.ferb.mobile.ReplyQuote): String =
    stringResource(if (q.byOwner) R.string.reply_to_yours else R.string.reply_to_ferb, q.excerpt)

/** The quote above a sent (or waiting) message of his; a tap shows the quoted message (kb APP-1146). */
@Composable
private fun SentQuoteFor(vm: FerbViewModel, q: com.ferb.mobile.ReplyQuote) {
    com.ferb.design.components.SentQuote(quoteText(q), Modifier.testTag("sent-quote"), description = quoteDescription(q), onShow = { vm.showQuoted(q) })
}

/**
 * A bubble that can be replied to (kb APP-1146): swiped right (or TalkBack's Reply) its [quote] goes above the message
 * box; it lights up when a quote of it was tapped. No quote: it offers no reply (a legacy row).
 * Only the one bubble whose lit state changes is drawn again.
 */
@Composable
private fun Modifier.replyOn(vm: FerbViewModel, quote: com.ferb.mobile.ReplyQuote?, shape: androidx.compose.ui.graphics.Shape, owner: Boolean = false): Modifier {
    val litNow = LocalQuoteLit.current
    val id = quote?.entryId
    val lit by remember(litNow, id) { derivedStateOf { id != null && litNow.value == id } }
    return replySwipe(quote?.let { q -> { vm.reply(q) } }, stringResource(R.string.reply_action), shape, lit,
        litTint = if (owner) androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.06f) else androidx.compose.ui.graphics.Color.White.copy(alpha = 0.16f))
}

/** A photo by its name (the sent message lays pictures in a row). */
private fun isPicture(name: String): Boolean = name.substringAfterLast('.', "").lowercase() in setOf("jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp")

/** Where a held thing's look is read: the view model's working threads (the phone's IO threads). A test's view model works on
 *  the test's own thread, and so do these readers: Robolectric's native decoder uses the JNI environment of the thread
 *  that loaded it, and called from another it aborts the test JVM at random ("Class not found: java/nio/…"). */
internal val LocalReading = androidx.compose.runtime.staticCompositionLocalOf<kotlinx.coroutines.CoroutineDispatcher> { kotlinx.coroutines.Dispatchers.IO }
/** What the phone reads of a thing it holds before it goes: a video's poster and length, a PDF's page count. */
private class GivenLook(val picture: androidx.compose.ui.graphics.ImageBitmap? = null, val video: Boolean = false, val length: String? = null, val pages: Int? = null)

@Composable
private fun rememberGivenLook(path: String, name: String): GivenLook {
    val ext = remember(name) { name.substringAfterLast('.', "").lowercase() }
    val picture = rememberThumbnail(path, name)
    val reading = LocalReading.current
    val read by androidx.compose.runtime.produceState(GivenLook(), path, ext) {
        value = kotlinx.coroutines.withContext(reading) {
            runCatching {
                when (ext) {
                    in setOf("mp4", "mov", "m4v", "3gp", "webm", "mkv") -> {
                        val r = android.media.MediaMetadataRetriever()
                        try {
                            r.setDataSource(path)
                            val ms = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                            val frame = r.getScaledFrameAtTime(0, android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 208, 128)
                            GivenLook(frame?.asImageBitmap(), video = frame != null,
                                length = ms?.let { val sec = it / 1000; if (sec >= 3600) "%d:%02d:%02d".format(sec / 3600, sec / 60 % 60, sec % 60) else "%d:%02d".format(sec / 60, sec % 60) })
                        } finally { r.release() }
                    }
                    "pdf" -> android.os.ParcelFileDescriptor.open(java.io.File(path), android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                        android.graphics.pdf.PdfRenderer(fd).use { GivenLook(pages = it.pageCount) }
                    }
                    else -> GivenLook()
                }
            }.getOrDefault(GivenLook())
        }
    }
    return if (picture != null) GivenLook(picture) else read
}

/** A small picture of a photo in the phone's own copy, made off the main thread; null for other files. */
@Composable
private fun rememberThumbnail(path: String, name: String): androidx.compose.ui.graphics.ImageBitmap? {
    val image = remember(name) { name.substringAfterLast('.', "").lowercase() in setOf("jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp") }
    val reading = LocalReading.current
    val bitmap by androidx.compose.runtime.produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, path, image) {
        if (!image) return@produceState
        value = kotlinx.coroutines.withContext(reading) {
            runCatching {
                val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                android.graphics.BitmapFactory.decodeFile(path, bounds)
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= 96 && bounds.outHeight / (sample * 2) >= 96) sample *= 2
                android.graphics.BitmapFactory.decodeFile(path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
            }.getOrNull()
        }
    }
    return bitmap
}

@Composable
private fun Tasks(vm: FerbViewModel, ui: UiState, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit) {
    val w = ui.work
    val asking = stringResource(R.string.question_default_title)
    val groups = listOf(
        stringResource(R.string.tasks_waiting) to w.waiting,
        stringResource(R.string.tasks_running) to w.running,
        stringResource(R.string.tasks_earlier) to w.earlier.take(30),
    ).filter { it.second.isNotEmpty() }
    val ink = LocalSkyInk.current
    TasksPage(
        groups.map { (label, items) ->
            // the count names the step under way ("2 of 3" with one done), as the lab's TaskRow
            WorkGroup(label, items.map { WorkRow(it.kind, it.title.ifEmpty { asking }, it.detail, it.progress?.let { (d, t) -> stringResource(R.string.progress, minOf(d + 1, t), t) },
                progress = it.progress, paused = it.paused, pausedWord = stringResource(R.string.tr_paused)) })
        },
        waiting = null, onTab = onTab, onProfile = onProfile,
        onRow = { g, r -> groups.getOrNull(g)?.second?.getOrNull(r)?.let { open(vm, it) } },
        empty = { com.ferb.design.components.EmptySky(stringResource(R.string.tasks_empty)) },
        // before the Mac's first word, rows in the shape of tasks; never "Nothing yet" while it is being reached
        loading = w.isEmpty && ui.status == null && ui.link?.phase != LinkPhase.ONLINE && !ui.linkLost,
        note = if (ui.linkLost && !w.isEmpty) stringResource(R.string.tasks_last_heard) else null,
    )
}

@Composable
private fun Mac(vm: FerbViewModel, ui: UiState, waiting: PhoneTab?, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit) {
    val l = ui.link
    val online = l?.phase == LinkPhase.ONLINE
    val kind = when {
        // connecting travels a light along the way; out of reach keeps the Mac he paired, dimmed (the redesign's phonemore.mac)
        l?.phase == LinkPhase.CONNECTING -> LinkKind.CONNECTING
        !online -> LinkKind.OFFLINE
        l?.path == LinkPath.DIRECT -> LinkKind.DIRECT
        // his own relay: the server in the way, not the shared relay's cloud (the redesign's phonemore.mac)
        l?.path == LinkPath.OWN_RELAY -> LinkKind.OWN_RELAY
        else -> LinkKind.RELAY
    }
    // the Mac's own name once it told it (phone.list, kept by the library), else the lab's "Your Mac"
    val name = ui.mac?.name ?: stringResource(R.string.mac_name)
    val status = when {
        online -> null // the lab's own words: "Connected directly", "Through the shared relay"
        l?.phase == LinkPhase.CONNECTING -> stringResource(R.string.mac_connecting)
        // between tries no countdown (the redesign; APP-1156: no timers)
        l?.retryInS != null -> stringResource(R.string.mac_retry_soon)
        else -> stringResource(R.string.mac_offline)
    }
    val note = when {
        ui.status?.stopped == true -> stringResource(R.string.mac_stopped)
        // the phone's own words: the link's carry its raw reason in brackets (ORCH-789)
        l?.relay is RelayStatus.OwnFallback -> stringResource(R.string.mac_own_fallback)
        l?.macOlder == true -> stringResource(R.string.mac_mac_older)
        l?.macNewer == true -> stringResource(R.string.mac_mac_newer)
        // out of reach and not between tries: the lab's plain note, nothing to press (phonemore.mac "Can't be reached")
        !online && l?.phase != LinkPhase.CONNECTING && l?.retryInS == null -> stringResource(R.string.mac_no_answer)
        else -> null
    }
    // Terminal (kb HAND-730, PHN-857): while this build and the Mac's FERB have it
    val terminal by vm.terminal.available.collectAsState()
    val stopped = ui.status?.stopped == true
    MacPage(
        kind, macName = name, ownRelay = l?.ownRelayUrl?.let(::host), status = status,
        // FERB stopped is said by the stop row itself (the redesign); the other notes on FERB's dark surface
        note = note.takeUnless { stopped && it == stringResource(R.string.mac_stopped) }, name = if (!online) name else null,
        waiting = waiting, onTab = onTab, onProfile = onProfile,
        onLink = { if (online && l?.path == LinkPath.PUBLIC_RELAY) vm.show(Sheet.Relay) },
        onOwnRelay = { vm.show(Sheet.OwnRelay) },
        onSettings = { vm.openSettings() },
        onStopAll = { vm.show(Sheet.StopAll) },
        notice = macNotices(vm, ui),
        more = if (terminal) ({
            val term by vm.terminal.view.collectAsState()
            TerminalRow(opening = com.ferb.app.terminal.TerminalModel.opening(term), onClick = vm::openTerminal)
        }) else null,
        relayRow = if (online && l?.path == LinkPath.PUBLIC_RELAY) stringResource(R.string.conn_shared) to stringResource(R.string.mac_relay_row) else null,
        // FERB stopped: the row says so in grey, the stop lifted on the Mac (the redesign's phonemore.mac; nothing to press)
        stopped = if (stopped) stringResource(R.string.mac_stopped_title) to stringResource(R.string.mac_stopped_line) else null,
        unreachable = if (!online) stringResource(R.string.mac_stop_needs_mac) else null,
        working = l?.phase == LinkPhase.CONNECTING,
        // the note is plain words; the amber dot only for one to act on (the relay down, a version too old or new)
        noteAttention = note != null && !(!online && l?.relay !is RelayStatus.OwnFallback && l?.macOlder != true && l?.macNewer != true),
    )
}

/** The cards above the Mac tab's rows: "until I'm back" (PHN-611) and "Keep my Mac working" (APP-980). */
private fun macNotices(vm: FerbViewModel, ui: UiState): (@Composable () -> Unit)? {
    val screenUse = ui.status?.screenUse?.active == true
    val insomnia = ui.status?.insomnia
    if (!screenUse && insomnia == null) return null
    return {
        Column {
            if (screenUse) ScreenUseCard(vm, ui)
            if (insomnia != null) InsomniaCard(vm, ui, insomnia)
        }
    }
}

/** FERB may use the Mac's screen until the owner is back (PHN-611): the line and "Ask me again". */
@Composable
private fun ScreenUseCard(vm: FerbViewModel, ui: UiState) {
    // the redesign's phonemore.mac.cards "Screen use": a white card, its line in strong black, a grey Ask me again that
    // says Saving while the Mac records it
    val saving = "screen-use" in ui.busy
    Card(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp), padding = 18.dp) {
        PhoneText(stringResource(R.string.screen_use_active), com.ferb.design.PhoneInk.STRONG, Ink.black,
            Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite })
        Pill(stringResource(R.string.screen_use_end), Modifier.padding(top = 12.dp), PillKind.GREY, height = 44.dp,
            phase = if (saving) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.screen_use_saving)) else com.ferb.design.components.ActionPhase.Idle,
            onClick = if (saving) null else ({ vm.endScreenUse() }))
    }
}

/** A relay's address as the row shows it: its host. */
fun host(url: String): String = url.substringAfter("://").substringBefore('/').substringBefore('?')

/**
 * A saved secret the owner asked to see (kb GATE-634; FERB.app's SecretCardLive): Show asks the phone's own prompt, then
 * the Mac's signed `secrets.show`; the value shows 30 s in the draining ring with Copy and Hide, held only here and
 * dropped when it hides or the card leaves the screen. Copy marks the clip sensitive and takes it off after 30 s if it is
 * still there.
 */
@Composable
internal fun SecretRow(vm: FerbViewModel, card: com.ferb.design.components.ResultShown.Secret) {
    var phase by remember { mutableStateOf<com.ferb.design.components.SecretPhase>(com.ferb.design.components.SecretPhase.Kept) }
    var copied by remember { mutableStateOf(false) }
    var now by remember { androidx.compose.runtime.mutableLongStateOf(System.currentTimeMillis()) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val feel = LocalView.current
    val shown = phase as? com.ferb.design.components.SecretPhase.Shown
    LaunchedEffect(shown) {
        val until = shown?.untilMs ?: return@LaunchedEffect
        while (System.currentTimeMillis() < until) {
            now = System.currentTimeMillis()
            kotlinx.coroutines.delay(250)
        }
        phase = com.ferb.design.components.SecretPhase.Kept
        copied = false
    }
    com.ferb.design.components.SecretCard(
        card.name, card.shownPlace, phase, now, copied,
        onShow = {
            vm.showSecret(card.place, card.name,
                shown = { value ->
                    copied = false
                    now = System.currentTimeMillis()
                    phase = com.ferb.design.components.SecretPhase.Shown(value, now + com.ferb.design.components.SECRET_SHOW_MS)
                },
                failed = { why -> if (why.isNotEmpty()) phase = com.ferb.design.components.SecretPhase.Failed(why) })
        },
        onCopy = {
            (phase as? com.ferb.design.components.SecretPhase.Shown)?.let { copySecret(context, it.value); feel.performHapticFeedback(HapticFeedbackConstants.CONFIRM) }
            copied = true
        },
        onHide = {
            phase = com.ferb.design.components.SecretPhase.Kept
            copied = false
        },
        // while the phone asks for his fingerprint to show it (the lab's phonechat.secret "Asking for Face ID")
        asking = "secret:${card.place}/${card.name}" in vm.ui.collectAsState().value.busy,
        askingWords = stringResource(R.string.secret_asking),
    )
}

/** A shown secret on the clipboard: marked sensitive (kept out of the clipboard's preview) and taken off after 30 s if it is still there. */
private fun copySecret(context: android.content.Context, value: String) {
    val board = context.getSystemService(android.content.ClipboardManager::class.java) ?: return
    val clip = android.content.ClipData.newPlainText("FERB", value)
    clip.description.extras = android.os.PersistableBundle().apply {
        putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true)
    }
    board.setPrimaryClip(clip)
    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
        val still = board.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString() == value
        if (still) board.clearPrimaryClip()
    }, 30_000)
}

/**
 * The chat keeps the sun's strip under the tab bar clear (the redesign's chat page): nothing of the conversation shows in
 * its first 40, and the rows fade in over the 24 under it as they scroll up into it.
 */
private fun Modifier.skyStripFade(): Modifier = this
    .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
    .drawWithContent {
        drawContent()
        val strip = 40.dp.toPx()
        val fade = 24.dp.toPx()
        drawRect(
            androidx.compose.ui.graphics.Brush.verticalGradient(
                0f to androidx.compose.ui.graphics.Color.Transparent,
                strip / size.height to androidx.compose.ui.graphics.Color.Transparent,
                (strip + fade) / size.height to androidx.compose.ui.graphics.Color.Black,
                1f to androidx.compose.ui.graphics.Color.Black,
            ),
            blendMode = androidx.compose.ui.graphics.BlendMode.DstIn,
        )
    }
