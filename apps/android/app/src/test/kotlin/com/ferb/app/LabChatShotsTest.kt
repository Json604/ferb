package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.AnswerUi
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Question
import com.ferb.app.model.Request
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PartNote
import com.ferb.design.components.PartTone
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PlanPart
import com.ferb.design.components.plainBlocks
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.sky.SkyMoment
import com.ferb.mobile.QuestionNeeds
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The chat's states of the lab audit (APP-1192, T-1373) as the real app draws them, each written under the lab's own
 * name (`<screen-id>--<state>.png`) into FERB_PARITY_DIR to be laid beside the lab's picture. No goldens: without the
 * variable nothing is written.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class LabChatShotsTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-lab").toFile()) { null }, account = testAccount(), terminals = FakeTerminals())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK))
    private val options = RoborazziOptions(compareOptions = RoborazziOptions.CompareOptions(changeThreshold = 0.001f))

    @Composable
    private fun Frame(moment: SkyMoment, ui: UiState, tab: PhoneTab = PhoneTab.CHAT, sheet: Sheet? = null, home: Boolean = false) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            // the season still (its own clock would never let the test go idle)
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, season = home, seasonTime = 4.0, sheet = {
                Sheets(vm, ui, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, tab, home = home, PhoneInsets.Lab, moment, host) }
        }
    }

    private fun shoot(name: String) {
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeBy(400)
        ParityPictures.save(compose, name)
    }

    private val noon = labMoment(12.5)
    private val night = labMoment(22.5)
    private val weather = listOf(ChatRow.Owner("w1", "What’s the weather like on Saturday?", emptyList(), null),
        ChatRow.Ferb("w2", "Dry and bright, 14° at noon. A light wind from the west after 3."))
    private fun outbox(state: String, reason: String? = null, text: String = "Then book the 10 am tennis court at the park for Saturday") =
        ChatRow.Outbox("o:1", com.ferb.mobile.OutboxItem("1", text, "2026-01-02T10:00:00+00:00", state, if (state == "waiting") "link" else null, reason, false, emptyList()))

    // decision: APP-1192, APP-1156
    @Test fun dots() {
        // the dots move for ever: the clock is held before they are drawn
        compose.mainClock.autoAdvance = false
        compose.setContent { Frame(noon, base.copy(rows = listOf(ChatRow.Owner("p1", "Is the pharmacy on Elm Street open now?", emptyList(), null), ChatRow.Typing("t")), conversation = "c1")) }
        shoot("phonechat.lines--dots")
    }

    // decision: APP-1192, APP-1186
    @Test fun live_line() {
        compose.setContent { Frame(noon, base.copy(rows = listOf(ChatRow.Owner("v1", "Find a venue for the offsite: twelve people, within an hour of London, on the 14th", emptyList(), null),
            ChatRow.Line("v1:line", "Choosing what to check first", live = true)), conversation = "c1")) }
        shoot("phonechat.lines--live-line")
    }

    // decision: APP-1192, PHN-773
    @Test fun small_words() {
        compose.setContent { Frame(noon, base.copy(rows = listOf(ChatRow.Owner("g1", "Cancel my gym membership and the magazine subscription", emptyList(), null),
            ChatRow.Ferb("g2", "The magazine is cancelled from next month."),
            ChatRow.Line("g2:s", "Delivered, with parts not done", small = true, amber = true)), conversation = "c1")) }
        shoot("phonechat.lines--small-words")
    }

    // decision: APP-1192, PHN-401
    @Test fun not_sent() {
        compose.setContent { Frame(noon, base.copy(rows = weather + outbox("failed", "refused"), conversation = "c1")) }
        shoot("phonechat.owner--not-sent")
    }

    // decision: APP-1192, PHN-401
    @Test fun on_its_way() {
        compose.setContent { Frame(night, base.copy(rows = weather + outbox("waiting"), conversation = "c1")) }
        shoot("phonechat.owner--on-its-way")
    }

    // decision: APP-1192, APP-1146
    @Test fun with_a_quote_or_a_note() {
        val q = com.ferb.mobile.ReplyQuote("w2", "message", false, "Dry and bright, 14° at noon.")
        compose.setContent { Frame(noon, base.copy(rows = weather + ChatRow.Owner("w3", "And on Sunday?", emptyList(), "Read together with your message above", replyTo = q), conversation = "c1")) }
        shoot("phonechat.owner--with-a-quote-or-a-note")
    }

    // decision: APP-1192
    @Test fun temporary_starting() {
        compose.setContent { Frame(noon, base.copy(rows = listOf(ChatRow.Owner("s1", "Remind me to call Sam at 6", emptyList(), null)), conversation = "c1", busy = setOf("temporary"))) }
        shoot("phonechat.temporary--starting")
    }

    // decision: APP-1192, APP-1165
    @Test fun toast_with_its_button() {
        compose.setContent { Frame(noon, base.copy(rows = weather, conversation = "c1", note = Note(R.string.temporary_start_failed, action = NoteAction.Reconnect))) }
        shoot("phonechat.temporary--couldn’t-start")
    }

    // decision: APP-1192, PHN-645
    @Test fun fingerprint_compare() {
        compose.setContent { Frame(noon, base.copy(rows = weather, conversation = "c1", keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.GONE, true), fingerprintUpdating = true,
            link = FakePhone.status().copy(fingerprintUpdate = com.ferb.mobile.FingerprintUpdate.Waiting("123 456")))) }
        shoot("phonechat.fingerprint--compare-the-code")
    }

    // decision: APP-1192, PHN-645
    @Test fun fingerprint_not_approved() {
        compose.setContent { Frame(night, base.copy(rows = weather, conversation = "c1", keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.GONE, true),
            fingerprintNote = Note(R.string.err_mac_said, "The fingerprint update was not approved on the Mac."))) }
        shoot("phonechat.fingerprint--not-approved")
    }
}
