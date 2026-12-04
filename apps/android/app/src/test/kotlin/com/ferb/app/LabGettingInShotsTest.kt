package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.AccountUi
import com.ferb.app.model.FirstRun
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Provider
import com.ferb.app.model.SignInStep
import com.ferb.app.ui.Asks
import com.ferb.app.ui.CameraAccess
import com.ferb.app.ui.FailedPage
import com.ferb.app.ui.FirstRunUi
import com.ferb.app.ui.MacFirst
import com.ferb.app.ui.NoScreenLock
import com.ferb.app.ui.Pair
import com.ferb.app.ui.Removed
import com.ferb.app.ui.ScannerPage
import com.ferb.app.ui.SignIn
import com.ferb.design.components.ActionPhase
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.CodesPage
import com.ferb.design.screens.CodesStage
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.screens.UnlockPage
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The getting-in pages as the redesign lab draws them (APP-1192, T-1373), each state written under the lab's own name
 * into FERB_PARITY_DIR to be laid beside the lab's picture. Nothing is compared here; without the variable it draws
 * and writes nothing.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h915dp-port-mdpi")
class LabGettingInShotsTest {
    @get:Rule val compose = createComposeRule()

    private val vm by lazy {
        FerbViewModel(FakePhone(), Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-getting-in-shots").toFile()) { null }, account = signedOutAccount())
    }

    private fun shoot(name: String, page: @Composable () -> Unit) {
        if (!ParityPictures.on) return
        compose.setContent {
            Box(Modifier.fillMaxSize().testTag("phone")) {
                PhoneScreen(labMoment(12.5), insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) { page() }
            }
        }
        compose.mainClock.autoAdvance = false
        repeat(40) { compose.mainClock.advanceTimeByFrame() }
        ParityPictures.save(compose, name)
    }

    private val signedIn = AccountUi(known = true, account = INVENTED_ACCOUNT)
    private val ask = FirstRun.Ask.entries.toList()

    @Test fun unlock_resting() = shoot("phone.unlock--touch-id") { UnlockPage(PhoneInsets.Lab) }
    @Test fun unlock_cancelled() = shoot("phone.unlock--cancelled") { UnlockPage(PhoneInsets.Lab, cancelled = true) }
    @Test fun unlock_prompt() = shoot("phone.unlock--prompt-appears") { UnlockPage(PhoneInsets.Lab, phase = ActionPhase.Working("Unlocking")) }
    @Test fun unlock_unlocked() = shoot("phone.unlock--unlocked") { UnlockPage(PhoneInsets.Lab, phase = ActionPhase.Done("Unlocked")) }

    @Test fun gates_failed() = shoot("phone.gates--couldn’t-start") { FailedPage(PhoneInsets.Lab, false) {} }
    @Test fun gates_trying() = shoot("phone.gates--trying-again") { FailedPage(PhoneInsets.Lab, true) {} }
    @Test fun gates_no_lock() = shoot("phone.gates--set-a-passcode-first") { NoScreenLock(PhoneInsets.Lab) }

    @Test fun pair_resting() = shoot("phone.pair--resting") { Pair(vm, false, null, null, PhoneInsets.Lab) }
    @Test fun pair_reaching() = shoot("phone.pair--reaching-your-mac") { Pair(vm, true, null, null, PhoneInsets.Lab) }
    @Test fun pair_wrong_code() = shoot("phone.pair--wrong-code") { Pair(vm, false, null, stringResource(R.string.pair_wrong_code), PhoneInsets.Lab) }
    @Test fun pair_reason_removed() = shoot("phone.pair--reason:-removed") { Pair(vm, false, PairReason.REMOVED, null, PhoneInsets.Lab) }
    @Test fun pair_reason_keys() = shoot("phone.pair--reason:-passcode-changed") { Pair(vm, false, PairReason.KEYS, null, PhoneInsets.Lab) }
    @Test fun pair_another_account() = shoot("phone.pair--another-account") {
        Pair(vm, false, null, REFUSAL, PhoneInsets.Lab, other = true)
    }

    @Test fun codes_waiting() = shoot("phone.codes--waiting") { CodesPage("482719", PhoneInsets.Lab) }
    @Test fun codes_matched() = shoot("phone.codes--matched") { CodesPage("482719", PhoneInsets.Lab, stage = CodesStage.MATCHED) }
    @Test fun codes_said_no() = shoot("phone.codes--said-no") {
        CodesPage("482719", PhoneInsets.Lab, stage = CodesStage.REFUSED, refused = stringResource(R.string.pair_denied))
    }
    @Test fun codes_cancelling() = shoot("phone.codes--cancelling") { CodesPage("482719", PhoneInsets.Lab, stage = CodesStage.CANCELLING) }

    private fun scan(name: String, camera: CameraAccess, update: Boolean = false) =
        shoot("phone.scan--$name") { ScannerPage(PhoneInsets.Lab, camera, {}, {}, {}, update = update) {} }
    @Test fun scan_live() = scan("live-camera", CameraAccess.ALLOWED)
    @Test fun scan_read() = scan("code-read", CameraAccess.FOUND)
    @Test fun scan_not_asked() = scan("not-asked", CameraAccess.NOT_ASKED)
    @Test fun scan_asking() = scan("asking", CameraAccess.ASKING)
    @Test fun scan_off() = scan("camera-off", CameraAccess.DENIED)
    @Test fun scan_none() = scan("no-camera", CameraAccess.NONE)
    @Test fun scan_update() = scan("update-fingerprint", CameraAccess.ALLOWED, update = true)

    private fun signIn(name: String, account: AccountUi, busy: Boolean = false, signedIn: Boolean = false) = shoot("phone.signin--$name") {
        SignIn(vm, UiState(gate = Gate.SIGN_IN, account = account, busy = if (busy) setOf("signin") else emptySet()), PhoneInsets.Lab, signedIn)
    }
    @Test fun signin_resting() = signIn("resting", AccountUi(known = true))
    @Test fun signin_google() = signIn("google,-in-your-browser", AccountUi(known = true, step = SignInStep.BROWSER, provider = Provider.GOOGLE))
    @Test fun signin_apple() = signIn("apple,-finishing", AccountUi(known = true, step = SignInStep.BROWSER, provider = Provider.APPLE))
    @Test fun signin_signed_in() = signIn("signed-in", signedIn.copy(provider = Provider.GOOGLE), signedIn = true)
    @Test fun signin_cancelled() = signIn("cancelled", AccountUi(known = true, note = Note(R.string.signin_cancelled)))
    @Test fun signin_failed() = signIn("couldn’t-finish", AccountUi(known = true, note = Note(R.string.signin_failed)))
    @Test fun signin_no_email() = signIn("no-email-shared", AccountUi(known = true, note = Note(R.string.signin_no_email)))
    @Test fun signin_unheard() = signIn("signed-out,-not-heard", AccountUi(known = true, note = Note(R.string.signout_unreachable)))

    @Test fun macfirst_resting() = shoot("phone.macfirst--resting") { MacFirst(vm, UiState(gate = Gate.PAIR, account = signedIn), PhoneInsets.Lab) }
    @Test fun macfirst_signing_out() = shoot("phone.macfirst--signing-out") {
        MacFirst(vm, UiState(gate = Gate.PAIR, account = signedIn, busy = setOf("account")), PhoneInsets.Lab)
    }

    @Test fun removed_removed() = shoot("phone.removed--removed-from-your-mac") { Removed(vm, PairReason.REMOVED, null, PhoneInsets.Lab, false) }
    @Test fun removed_unknown() = shoot("phone.removed--not-known") { Removed(vm, PairReason.UNKNOWN, null, PhoneInsets.Lab, false) }
    @Test fun removed_account() = shoot("phone.removed--another-account-on-the-mac") { Removed(vm, PairReason.REMOVED, REFUSAL, PhoneInsets.Lab, false) }
    @Test fun removed_signing_out() = shoot("phone.removed--signing-out") { Removed(vm, PairReason.REMOVED, REFUSAL, PhoneInsets.Lab, true) }

    private fun firstRun(name: String, ui: FirstRunUi) = shoot("phone.firstrun--$name") { Asks(ui, PhoneInsets.Lab) }
    @Test fun firstrun_four() = firstRun("four-asks", FirstRunUi(ask, {}, {}))
    @Test fun firstrun_asking() = firstRun("asking", FirstRunUi(ask, {}, {}, asking = FirstRun.Ask.NOTIFICATIONS))
    @Test fun firstrun_next() = firstRun("the-next-ask", FirstRunUi(ask, {}, {}, asking = FirstRun.Ask.LOCATION,
        answers = mapOf(FirstRun.Ask.NOTIFICATIONS to true)))
    @Test fun firstrun_refused() = firstRun("one-refused", FirstRunUi(ask, {}, {}, allSet = true,
        answers = mapOf(FirstRun.Ask.NOTIFICATIONS to true, FirstRun.Ask.LOCATION to true, FirstRun.Ask.CAMERA to false, FirstRun.Ask.MICROPHONE to true)))

    private companion object {
        const val REFUSAL = "This phone is signed in as someone@example.com, but FERB on this Mac is signed in as other@example.com. Sign in with the same account on both."
    }
}
