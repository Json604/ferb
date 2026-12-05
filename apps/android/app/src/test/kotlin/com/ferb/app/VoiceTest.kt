package com.ferb.app

import android.app.Application
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import android.speech.SpeechRecognizer
import com.ferb.app.model.LocalFiles
import com.ferb.design.components.MicState
import com.ferb.app.model.RecognizedSpeech
import com.ferb.app.model.SpeechKind
import com.ferb.app.model.VoiceEvent
import com.ferb.app.model.VoiceInput
import com.ferb.app.model.Why
import com.ferb.core.KeyKind
import java.nio.file.Files
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestCoroutineScheduler
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** A recogniser driven by the test: what it was asked, and the events it gives. */
class FakeVoice(var offers: SpeechKind = SpeechKind.ON_DEVICE) : VoiceInput {
    val tasks = ArrayList<Pair<SpeechKind, Int>>()
    var events: ((VoiceEvent) -> Unit)? = null
    var finished = 0
    var stopped = 0
    override fun kind() = offers
    override fun startTask(kind: SpeechKind, task: Int, events: (VoiceEvent) -> Unit) { tasks += kind to task; this.events = events }
    override fun finishAudio() { finished++ }
    override fun stop() { stopped++; events = null }
    fun heard(text: String, final: Boolean = false) = heardOn(tasks.last().second, text, final)
    /** An answer of an earlier task (the recogniser's late one). */
    fun heardOn(task: Int, text: String, final: Boolean = false) = events!!(VoiceEvent.Heard(task, RecognizedSpeech(text, isFinal = final)))
    fun failed(noSpeech: Boolean = false, languageMissing: Boolean = false, code: Int = 0) =
        events!!(VoiceEvent.Failed(tasks.last().second, noSpeech, languageMissing, code))
    fun ready() = events!!(VoiceEvent.Ready(tasks.last().second))
    fun level(l: Float) = events!!(VoiceEvent.Level(tasks.last().second, l))
}

/** Speaking to FERB from the phone (kb PHN-899, PHN-604, PHN-605): told first, asked in context, tap to talk, never sent by itself. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class VoiceTest {
    private val phone = FakePhone()
    private val voice = FakeVoice()
    private var t = 0L
    private var mic = false
    private val scheduler = TestCoroutineScheduler()
    private lateinit var session: Session
    private val root = Files.createTempDirectory("ferb-voice").toFile()
    private lateinit var prefs: Prefs

    @Before
    fun setUp() {
        Dispatchers.setMain(StandardTestDispatcher(scheduler))
        session = Session { t }
        session.unlocked()
        session.foreground(true)
        prefs = Prefs(ApplicationProvider.getApplicationContext())
        prefs.voiceTold = emptySet()
    }

    @After
    fun tearDown() { Dispatchers.resetMain(); root.deleteRecursively() }

    private fun vm(input: VoiceInput? = voice) = FerbViewModel(phone, session, prefs, { true }, null, SavedStateHandle(), LocalFiles(root) { null },
        now = { t }, voice = input, micAllowed = { mic }, account = testAccount()).also {
        it.prompts = object : Prompts {
            override fun signer(kind: KeyKind, why: Why) = FakeSigner(kind, false)
            override suspend fun local() = true
        }
        scheduler.advanceUntilIdle()
    }

    // decision: PHN-899, PHN-604
    @Test
    fun the_first_tap_says_what_happens_to_the_voice_then_android_asks_then_it_listens() {
        val vm = vm()
        assertEquals(Gate.MAIN, vm.ui.value.gate)
        assertEquals(VoicePress.DONE, vm.voiceTap())
        assertEquals(Sheet.Voice(SpeechKind.ON_DEVICE), vm.sheet.value)
        assertTrue("nothing listens before the owner has read it", voice.tasks.isEmpty())
        vm.voiceTold(SpeechKind.ON_DEVICE)
        assertEquals(null, vm.sheet.value)
        assertEquals("Android's question comes next", VoicePress.ASK_MICROPHONE, vm.voiceTap())
        assertTrue(voice.tasks.isEmpty())
        mic = true
        vm.microphoneAnswered(true)
        assertEquals(VoicePress.DONE, vm.voiceTap())
        assertEquals(listOf(SpeechKind.ON_DEVICE to 0), voice.tasks)
        assertTrue(vm.listening.value)
    }

    // decision: PHN-899, PHN-605, APP-675
    @Test
    fun a_tap_starts_and_the_cross_stops_and_the_words_stay_after_the_draft_and_nothing_is_sent() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.typed("Remind me")
        vm.voiceTap()
        voice.ready()
        assertEquals("the button is the cross while it listens", MicState.LISTENING, vm.mic.value)
        voice.heard("to water")
        assertEquals("Remind me to water", vm.draft.value)
        voice.heard("to water the plants.", final = true)                 // the recogniser ended a sentence by itself
        assertEquals("a new task takes the microphone", 2, voice.tasks.size)
        assertTrue("still listening", vm.listening.value)
        t += 4_000
        voice.heard("At six")
        vm.voiceTap()                                                     // the cross
        assertEquals(1, voice.finished)
        assertEquals("the cross never starts another", 2, voice.tasks.size)
        assertEquals(MicState.FINISHING, vm.mic.value)
        assertTrue("still waiting for the last words", vm.listening.value)
        voice.heard("At six.", final = true)
        assertFalse(vm.listening.value)
        assertEquals("Remind me to water the plants. At six.", vm.draft.value)
        scheduler.advanceTimeBy(com.ferb.app.model.Dictation.LIMIT_MS + 1); scheduler.runCurrent()
        assertEquals("the minute's timer went with it", null, vm.voiceMissed.value)
        assertTrue("never sent by itself", phone.calls.none { it.startsWith("send") })
    }

    // decision: PHN-899, PHN-605
    @Test
    fun without_a_last_answer_what_was_said_stays_after_the_grace() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.ready()
        voice.heard("Book the train")
        t += 2_000
        vm.voiceTap()
        assertTrue(vm.listening.value)
        scheduler.advanceTimeBy(2_001); scheduler.runCurrent()
        assertFalse(vm.listening.value)
        assertEquals("Book the train", vm.draft.value)
        assertTrue(voice.stopped >= 1)
    }

    // decision: PHN-899
    @Test
    fun listening_stops_by_itself_after_a_minute_and_keeps_the_words() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.ready()
        voice.heard("Plan the trip to the coast")
        scheduler.advanceTimeBy(com.ferb.app.model.Dictation.LIMIT_MS - 1); scheduler.runCurrent()
        assertEquals("still listening just before the minute", MicState.LISTENING, vm.mic.value)
        assertEquals(0, voice.finished)
        scheduler.advanceTimeBy(2); scheduler.runCurrent()
        assertEquals("the minute: the last words are asked for, as after the cross", 1, voice.finished)
        assertEquals(MicState.FINISHING, vm.mic.value)
        voice.heard("Plan the trip to the coast.", final = true)
        assertFalse(vm.listening.value)
        assertEquals("Plan the trip to the coast.", vm.draft.value)
        assertEquals(Note(R.string.voice_limit), said(vm))
        assertEquals("no new task after the minute", 1, voice.tasks.size)
    }

    // decision: PHN-899, APP-675
    @Test
    fun a_pause_that_ends_the_recognisers_task_listens_on_without_losing_or_repeating_words() {
        prefs.voiceTold = setOf(SpeechKind.SERVICE.name); mic = true
        voice.offers = SpeechKind.SERVICE
        val vm = vm()
        vm.voiceTap()
        voice.ready()
        voice.heard("Buy milk")
        voice.heard("Buy milk", final = true)                             // Google's service ends its task at a pause
        assertEquals(2, voice.tasks.size)
        voice.failed(noSpeech = true)                                     // and the next one hears nothing for a while
        assertEquals(3, voice.tasks.size)
        assertTrue(vm.listening.value)
        voice.heardOn(0, "Buy milk", final = true)                        // a late answer of the first task
        voice.ready()
        voice.heard("and eggs")
        assertEquals("Buy milk and eggs", vm.draft.value)
        vm.voiceTap()
        voice.heard("and eggs", final = true)
        assertEquals("every word once, in order", "Buy milk and eggs", vm.draft.value)
        assertFalse(vm.listening.value)
    }

    // decision: PHN-899, PHN-605
    @Test
    fun the_cross_before_it_is_ready_just_stops_and_a_failure_leaves_the_draft() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.typed("Hi")
        vm.voiceTap()
        assertEquals(MicState.READYING, vm.mic.value)
        vm.voiceTap()
        assertEquals("nothing to say: he stopped it", null, said(vm))
        assertFalse(vm.listening.value)
        assertEquals("Hi", vm.draft.value)
        vm.voiceTap()
        voice.failed()                                                   // a fresh task fails before hearing anything
        assertFalse(vm.listening.value)
        assertEquals("Hi", vm.draft.value)
        assertEquals(Note(R.string.voice_failed), said(vm))
    }

    // decision: PHN-642, PHN-643
    @Test
    fun the_microphone_shows_getting_ready_listening_with_its_level_then_finishing() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        assertEquals("until the recogniser is ready", MicState.READYING, vm.mic.value)
        voice.level(0.8f)
        assertEquals("no level before it listens", 0f, vm.micLevel.value)
        voice.ready()
        assertEquals(MicState.LISTENING, vm.mic.value)
        voice.level(0.6f)
        assertEquals(0.6f, vm.micLevel.value)
        voice.heard("water the plants")
        t += 2_000
        vm.voiceTap()
        assertEquals(MicState.FINISHING, vm.mic.value)
        voice.heard("water the plants.", final = true)
        assertEquals(MicState.IDLE, vm.mic.value)
        assertEquals(0f, vm.micLevel.value)
    }

    // decision: PHN-642, PHN-643
    @Test
    fun a_tap_while_the_last_words_are_coming_keeps_them_and_listens_again() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.ready()
        voice.heard("Buy milk")
        t += 2_000
        vm.voiceTap()
        assertEquals(MicState.FINISHING, vm.mic.value)
        vm.voiceTap() // never a silent no-op
        assertEquals("a new recognition", 2, voice.tasks.size)
        assertEquals(MicState.READYING, vm.mic.value)
        assertEquals("Buy milk", vm.draft.value)
    }

    // decision: PHN-642, PHN-643
    @Test
    fun each_recogniser_failure_is_said_in_plain_words() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.ready()
        voice.failed(noSpeech = true)                                    // a pause while listening: a new task listens on
        assertEquals(2, voice.tasks.size)
        voice.ready()
        t += 2_000
        vm.voiceTap()
        voice.heard("", final = true)                                    // stopped, and nothing was heard
        assertEquals(Note(R.string.voice_no_speech), said(vm))
        for ((code, words) in listOf(
            SpeechRecognizer.ERROR_NO_MATCH to R.string.voice_no_speech,
            SpeechRecognizer.ERROR_NETWORK to R.string.voice_network,
            SpeechRecognizer.ERROR_AUDIO to R.string.voice_mic_busy,
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY to R.string.voice_busy,
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS to R.string.voice_denied,
        )) {
            vm.voiceTap()
            voice.failed(code = code)
            assertEquals("code $code", Note(words), said(vm))
            assertEquals(MicState.IDLE, vm.mic.value)
        }
    }

    // decision: PHN-604
    @Test
    fun no_on_device_speech_for_the_language_tells_the_owner_before_the_phones_service_is_used() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.offers = SpeechKind.SERVICE                                 // AndroidSpeech switches after this error
        voice.failed(languageMissing = true)
        assertEquals(Sheet.Voice(SpeechKind.SERVICE), vm.sheet.value)
        vm.voiceTold(SpeechKind.SERVICE)
        vm.voiceTap()
        assertEquals(SpeechKind.SERVICE, voice.tasks.last().first)
    }

    // decision: PHN-899, PHN-605, PHN-15
    @Test
    fun leaving_the_app_or_the_lock_stops_the_microphone_and_keeps_the_words() {
        prefs.voiceTold = setOf(SpeechKind.ON_DEVICE.name); mic = true
        val vm = vm()
        vm.voiceTap()
        voice.heard("Call the bank")
        session.foreground(false)
        scheduler.advanceUntilIdle()
        assertFalse(vm.listening.value)
        assertTrue(voice.stopped >= 1)
        assertEquals("Call the bank", vm.draft.value)
    }

    // decision: PHN-899, PHN-605
    @Test
    fun a_phone_without_speech_recognition_says_so() {
        val vm = vm(FakeVoice(SpeechKind.NONE))
        vm.voiceTap()
        assertEquals(Note(R.string.voice_unavailable), said(vm))
        assertEquals(null, vm.sheet.value)
    }

    /**
     * The phone's own speech service comes first; the on-device recogniser only where the phone has none (the owner,
     * 2026-12-05: Google's on-device engine on his moto heard nothing in most tries).
     */
    // decision: PHN-898
    @Test
    fun dictation_uses_the_phones_speech_service_first() {
        val context = ApplicationProvider.getApplicationContext<Application>()
        org.robolectric.shadows.ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        val speech = AndroidSpeech(context)
        assertEquals("no service: the on-device recogniser", SpeechKind.ON_DEVICE, speech.kind())
        org.robolectric.Shadows.shadowOf(context.packageManager).addResolveInfoForIntent(
            android.content.Intent(android.speech.RecognitionService.SERVICE_INTERFACE),
            android.content.pm.ResolveInfo().apply {
                serviceInfo = android.content.pm.ServiceInfo().apply { packageName = "com.example.speech"; name = "com.example.speech.Service" }
            })
        assertEquals("a service: it comes first", SpeechKind.SERVICE, speech.kind())
        org.robolectric.shadows.ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(false)
        assertEquals(SpeechKind.SERVICE, speech.kind())
    }

    /** What the app said: a miss on the chip above the box (the lab's phonechat.voice), else the toast (a fix: Settings). */
    private fun said(vm: FerbViewModel): Note? = vm.voiceMissed.value?.let { Note(it) } ?: vm.ui.value.note
}
