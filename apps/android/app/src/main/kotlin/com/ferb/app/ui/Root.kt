package com.ferb.app.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import com.ferb.app.FerbApplication
import com.ferb.app.FerbViewModel
import com.ferb.app.Gate
import com.ferb.app.MainActivity
import com.ferb.app.PairReason
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.StayConnectedService
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.LaunchOverlay
import com.ferb.design.LaunchState
import com.ferb.design.LocalLaunch
import com.ferb.design.MotionKind
import com.ferb.design.reducedMotion
import com.ferb.design.MotionSwitch
import com.ferb.design.heldWhileLeaving
import com.ferb.design.components.Card
import com.ferb.design.components.FerbMark
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.screens.CodesPage
import com.ferb.design.screens.PairPage
import com.ferb.design.screens.AskRow
import com.ferb.design.screens.AskState
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.PhotoCamera
import com.ferb.design.screens.PermissionsPage
import com.ferb.design.FerbIcons
import com.ferb.app.model.FirstRun
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom
import com.ferb.design.screens.PhoneScreen
import com.ferb.design.screens.UnlockPage
import com.ferb.design.screens.GatePage
import com.ferb.design.screens.SkyHero
import com.ferb.design.screens.unavailable
import com.ferb.design.components.ActionPhase
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneTone
import com.ferb.design.Lamp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import com.ferb.design.sky.rememberSkyNow
import kotlinx.coroutines.launch

/**
 * Everything on screen: the live sky behind every page (PHN-420/PHN-450: the phone's coarse place while the owner
 * shares the city, else the time zone's), the page the gate allows, and a sheet over it. Nothing of FERB's is drawn
 * before the gate is MAIN (PHN-835).
 */
@Composable
fun FerbRoot(vm: FerbViewModel, activity: MainActivity) {
    // The whole state is read only inside the page and the sheet that draw it; here only the gate and the pairing flag,
    // so a streamed word or a link's status recomposes the page, never the root, the sky or the hosts (kb PHN-711).
    val uiState = vm.ui.collectAsState()
    val gate by remember { derivedStateOf { uiState.value.gate } }
    val pairing by remember { derivedStateOf { uiState.value.pairing } }
    val pairReason by remember { derivedStateOf { uiState.value.pairReason } }
    val pairNow by vm.pairNow.collectAsState()
    val tab by vm.tab.collectAsState()
    val home by vm.home.collectAsState()
    val sheet by vm.sheet.collectAsState()
    val fix by vm.skyFix.collectAsState()
    val place = remember(fix) { vm.skyPlace() }
    val moment = rememberSkyNow(place)
    val density = LocalDensity.current
    val top = with(density) { WindowInsets.statusBars.getTop(this).toDp() }
    // the bottom (the gesture bar, or the keyboard over it) is read where it is used, never here: the keyboard's slide
    // changes it on every frame, and read here it recomposed the whole app on each of them (kb PHN-712)
    val navBars = WindowInsets.navigationBars
    val keyboard = WindowInsets.ime
    val insets = remember(top, density, navBars, keyboard) {
        PhoneInsets.live(top) { with(density) { max(navBars.getBottom(this).toDp(), keyboard.getBottom(this).toDp()) } }
    }
    // a page of FERB's black over the sky (Watch live, the Mac's camera, Terminal) keeps the system bars' icons light,
    // whatever the sky behind it: dark icons on that black could not be read
    val black = sheet is Sheet.Live || sheet == Sheet.Camera || sheet == Sheet.Terminal
    val light = moment.ink.topIsDark && !black
    SideEffect { activity.lightBars(light) }
    val stay = rememberStayConnected(activity, vm)
    val askNotifications = rememberNotificationAsk(activity, vm)
    // the system's picker: no storage permission, only the files the owner picks (PHN-115)
    var pickForChat by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        vm.sendFiles(uris.map { it.toString() }, pickForChat)
    }
    // a whole folder: the system's folder picker, which grants this one folder and nothing else
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        uri?.let { vm.sendFolder(it.toString(), pickForChat) }
    }
    val city = rememberCity(activity, vm)
    val exact = rememberExact(activity, vm)
    val microphone = rememberMicrophone(activity, vm)
    val asks = rememberFirstRun(activity, vm)
    val host = remember(activity) {
        object : Host {
            override fun stayConnected(on: Boolean) = stay(on)
            override fun blockScreenshots(on: Boolean) = activity.setBlockScreenshots(on)
            override fun askNotifications() = askNotifications()
            // kb PHN-765: Stay connected is the app's own switch; the rest are Android's pages
            override fun fixNotifications(b: com.ferb.app.NotifyBlocker) {
                if (b == com.ferb.app.NotifyBlocker.STAY_CONNECTED_OFF) stay(true)
                else com.ferb.app.NotifyHealth.settings(activity, b)?.let { runCatching { activity.startActivity(it) } }
            }
            override fun openAppSettings() {
                runCatching {
                    activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)))
                }
            }
            override fun pickFiles(forChat: Boolean) {
                pickForChat = forChat
                runCatching { picker.launch(arrayOf("*/*")) }
            }
            override fun handOut(key: String, file: java.io.File, name: String, share: Boolean) = activity.handOut(key, file, name, share)
            override fun pickFolder(forChat: Boolean) {
                pickForChat = forChat
                runCatching { folderPicker.launch(null) }
            }
            override fun shareMany(files: List<java.io.File>) = activity.shareMany(files)
            override fun shareCity(on: Boolean) = city(on)
            override fun shareExact(requestId: String) = exact(requestId)
            override fun microphoneAllowed() =
                activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
            override fun allowMicrophone(kind: com.ferb.app.model.SpeechKind?) = microphone(kind)
        }
    }

    // the scanner's read code (its moment lasts while the pairing it started reaches the Mac), the codes page's last
    // code, and what just finished held a moment (APP-1192)
    val scan = remember { ScanFound() }
    val lastCode = remember { mutableStateOf("") }
    val holds = remember { Holds() }

    // the launch (kb PHN-631..634): FERB's mark from the first frame over everything, settling into the lock page's
    // mark as soon as the gate allows a page; the page's mark is hidden until then (LocalLaunch, launchTarget)
    val launch = activity.launch
    // the sites' own icons where the Mac has them (contract e3 §1): a host drawn asks once; the letter tile meanwhile
    val siteIcons by vm.siteIcons.collectAsState()
    val siteIcon = remember(siteIcons) { { host: String -> siteIcons[host] ?: run { vm.wantSiteIcon(host); null } } }
    CompositionLocalProvider(LocalLaunch provides launch, com.ferb.design.components.LocalSiteIcon provides siteIcon,
        com.ferb.design.components.LocalCardWords provides com.ferb.design.components.CardWords(
            stringResource(R.string.result_directions), stringResource(R.string.result_their_email), stringResource(R.string.result_copy))) {
        PhoneScreen(
            moment,
            insets = insets,
            season = gate == Gate.MAIN && tab == PhoneTab.CHAT && home,
            // one sheet at a time, up from below and back down; a going one shows what it showed (kb PHN-623). Gone at
            // once with its gate (the lock: PHN-835).
            sheet = {
                if (gate == Gate.MAIN || gate == Gate.PAIR) {
                    MotionSwitch(sheet.takeIf { it != Sheet.Scan }, Modifier.fillMaxSize(), MotionKind.SHEET) { s ->
                        Sheets(vm, heldWhileLeaving(uiState.value), s, insets, host)
                    }
                }
            },
        ) {
            // the gate's pages change with a rise and a fade; the lock (and the start) replace everything at once
            // (PHN-835)
            // the first run's asks come once, after the first unlock, before pairing or the app (kb PHN-636)
            val pairErrorCode by remember { derivedStateOf { uiState.value.pairErrorCode } }
            val fingerprinting by remember { derivedStateOf { "fingerprint" in uiState.value.busy } }
            val screen: Any = when {
                asks.pending.isNotEmpty() && (gate == Gate.PAIR || gate == Gate.MAIN) -> AsksScreen
                // a code just read: the scanner shows the moment and "Got it. Reaching your Mac" while it pairs
                // (the redesign's phone.scan, APP-1192); a code typed goes on from the pair page as before
                gate == Gate.PAIR && scan.found && pairing -> ScanScreen
                gate == Gate.PAIR && sheet == Sheet.Scan && !pairing -> ScanScreen
                // Update fingerprint's code, over the paired app (never the pairing pages); held while it starts
                gate == Gate.MAIN && (sheet == Sheet.Scan || scan.found && fingerprinting) -> ScanScreen
                // the Mac said no to this phone: the codes page says so in red with Pair again (phone.codes)
                gate == Gate.PAIR && pairErrorCode == FerbViewModel.PAIR_DENIED -> Gate.CODES
                // kb PHN-829: signed in with no Mac yet, the phone-first page; "pair now" goes on to the pairing page
                // (a phone that was paired before, or a pairing under way, goes straight there)
                gate == Gate.PAIR && !pairNow && pairReason == null && !pairing -> MacFirstScreen
                else -> gate
            }
            // a read code's moment ends with the pairing it started
            LaunchedEffect(pairing, fingerprinting) { if (!pairing && !fingerprinting) scan.found = false }
            // what just finished stays a moment in its own place before the next page comes (the redesign's
            // phone.unlock "Unlocked", phone.codes "Paired", phone.signin "Signed in"; APP-1192)
            val held = holds.next(screen)
            var released by remember { mutableStateOf<Held?>(null) }
            LaunchedEffect(held) { if (held != null) { kotlinx.coroutines.delay(held.ms); released = held } }
            val holding = held != null && released !== held && screen != Gate.LOCKED
            val shown: Any = if (holding) held!!.page else screen
            // back from the pairing page to the phone-first one
            androidx.activity.compose.BackHandler(enabled = screen == Gate.PAIR && pairNow && pairReason == null && sheet == null) { vm.pairNow(false) }
            MotionSwitch(shown, Modifier.fillMaxSize(), instant = { it == Gate.LOCKED || it == Gate.STARTING }) { s ->
                val ui = uiState.value
                when (s) {
                    // after the launch (unlocked before the phone opened): the mark breathes where the launch left it
                    Gate.STARTING -> if (launch == null || launch.done) StartingMark()
                    Gate.FAILED -> Failed(insets)
                    Gate.NO_SCREEN_LOCK -> NoScreenLock(insets)
                    Gate.LOCKED -> UnlockPage(insets, onUnlock = { vm.unlockApp() }, cancelled = ui.unlockCancelled,
                        // the page keeps its "Unlocked" while it goes
                        phase = when {
                            heldWhileLeaving(holding) -> ActionPhase.Done("Unlocked")
                            "unlock" in ui.busy -> ActionPhase.Working("Unlocking")
                            else -> ActionPhase.Idle
                        })
                    // kb PHN-827: signed out of FERB's account: only the sign-in page, no sheet, nothing else
                    Gate.SIGN_IN -> SignIn(vm, ui, insets, signedIn = heldWhileLeaving(holding))
                    MacFirstScreen -> MacFirst(vm, ui, insets)
                    ScanScreen -> Scanner(vm, insets, found = scan.found, update = gate == Gate.MAIN, onFound = { scan.found = true }) { vm.show(null) }
                    AsksScreen -> Asks(asks, insets)
                    Gate.PAIR -> Pair(vm, ui.pairing, ui.pairReason, ui.pairError?.let { noteText(it) }, insets,
                        other = ui.pairAccountRefused && !ui.pairing, signingOut = ui.signingOut)
                    Gate.CODES -> {
                        val matched = heldWhileLeaving(holding)
                        // the code is kept from the wait: the matched page shows it faded after the link moved on
                        val code = ui.link?.pairingCode?.takeIf { it.isNotEmpty() }?.also { lastCode.value = it } ?: lastCode.value
                        CodesPage(code, insets, onCancel = { vm.cancelPairing() }, onPairAgain = { vm.clearPairError() },
                            stage = when {
                                matched -> com.ferb.design.screens.CodesStage.MATCHED
                                ui.pairErrorCode == FerbViewModel.PAIR_DENIED && ui.gate == Gate.PAIR -> com.ferb.design.screens.CodesStage.REFUSED
                                "pair" in ui.busy -> com.ferb.design.screens.CodesStage.CANCELLING
                                else -> com.ferb.design.screens.CodesStage.WAITING
                            },
                            refused = stringResource(R.string.pair_denied))
                    }
                    Gate.REMOVED -> Removed(vm, ui.pairReason, ui.removedNote?.let { noteText(it) }, insets, ui.signingOut)
                    // the connection control in every page's top bar (kb PHN-751)
                    Gate.MAIN -> androidx.compose.runtime.CompositionLocalProvider(com.ferb.design.components.LocalConnection provides rememberConnection(vm, ui)) {
                        Main(vm, ui, tab, home, insets, moment, host)
                    }
                }
            }
        }
        if (launch != null) LaunchOverlay(launch, ready = gate != Gate.STARTING)
    }
}

/** The phone still opening after the launch ended: the launch's mark, breathing over the sky (no ink0 ground). */
@Composable
private fun StartingMark() {
    val context = LocalContext.current
    val state = remember { LaunchState(reducedMotion(context)) }
    LaunchOverlay(state, ready = false, ground = false)
}

/** A code was read by the scanner and the pairing (or fingerprint update) it started is under way. */
private class ScanFound { var found by mutableStateOf(false) }

/** A finished page shown a moment longer: [page] (its MotionSwitch key) for [ms]. Each hold is its own instance. */
private class Held(val page: Any, val ms: Long)

/**
 * What a change of screen holds back (the redesign's gate pages answer in their own place before the next page rises):
 * the lock page's "Unlocked" 0.4 s (phone.unlock's play), the codes page's "Paired" 1.4 s (phone.codes' play), the
 * sign-in page's "Signed in" 1.4 s. A hold that hasn't ended carries over further changes; the lock always wins.
 */
private class Holds {
    private var last: Any? = null
    private var held: Held? = null
    fun next(screen: Any): Held? {
        val from = last
        if (from != null && from != screen) {
            val h = when {
                from == Gate.LOCKED && screen != Gate.FAILED && screen != Gate.NO_SCREEN_LOCK -> Held(Gate.LOCKED, 400)
                from == Gate.CODES && screen == Gate.MAIN -> Held(Gate.CODES, 1400)
                from == Gate.SIGN_IN && screen != Gate.LOCKED && screen != Gate.FAILED && screen != Gate.NO_SCREEN_LOCK -> Held(Gate.SIGN_IN, 1400)
                else -> null
            }
            if (h != null || screen == Gate.LOCKED || held?.page == screen) held = h
        }
        last = screen
        return held
    }
}

/** The scanner's page, a screen of the pairing gate of its own (MotionSwitch's key). */
private object ScanScreen

/** The first run's asks, a page of its own before pairing or the app (MotionSwitch's key). */
private object AsksScreen

/** The phone-first page (kb PHN-829), a screen of the pairing gate of its own (MotionSwitch's key). */
private object MacFirstScreen

/**
 * What the first run's page needs: the asks still to make, Continue and Not now (kb PHN-636); while Continue's asks go
 * by, the one being asked ([asking]), the answers so far ([answers]) and, after the last, [allSet] for a moment.
 */
class FirstRunUi(
    val pending: List<FirstRun.Ask>,
    val onContinue: () -> Unit,
    val onNotNow: () -> Unit,
    val asking: FirstRun.Ask? = null,
    val answers: Map<FirstRun.Ask, Boolean> = emptyMap(),
    val allSet: Boolean = false,
)

@Composable
internal fun Asks(asks: FirstRunUi, insets: PhoneInsets) {
    fun state(a: FirstRun.Ask) = when {
        asks.asking == a -> AskState.ASKING
        asks.answers[a] == true -> AskState.ALLOWED
        asks.answers[a] == false -> AskState.REFUSED
        else -> AskState.PENDING
    }
    val rows = asks.pending.map { a ->
        when (a) {
            FirstRun.Ask.NOTIFICATIONS -> AskRow(Icons.Rounded.Notifications, stringResource(R.string.first_run_notifications), stringResource(R.string.first_run_notifications_why), state(a))
            FirstRun.Ask.LOCATION -> AskRow(FerbIcons.nearMeFill, stringResource(R.string.first_run_location), stringResource(R.string.first_run_location_why), state(a))
            FirstRun.Ask.CAMERA -> AskRow(Icons.Rounded.PhotoCamera, stringResource(R.string.first_run_camera), stringResource(R.string.first_run_camera_why), state(a))
            FirstRun.Ask.MICROPHONE -> AskRow(Icons.Rounded.Mic, stringResource(R.string.first_run_microphone), stringResource(R.string.first_run_microphone_why), state(a))
        }
    }
    val phase = when (asks.asking) {
        FirstRun.Ask.NOTIFICATIONS -> ActionPhase.Working(stringResource(R.string.first_run_asking_notifications))
        FirstRun.Ask.LOCATION -> ActionPhase.Working(stringResource(R.string.first_run_asking_location))
        FirstRun.Ask.CAMERA -> ActionPhase.Working(stringResource(R.string.first_run_asking_camera))
        FirstRun.Ask.MICROPHONE -> ActionPhase.Working(stringResource(R.string.first_run_asking_microphone))
        null -> if (asks.allSet) ActionPhase.Done(stringResource(R.string.first_run_all_set)) else ActionPhase.Idle
    }
    PermissionsPage(stringResource(R.string.first_run_title), stringResource(R.string.first_run_intro), rows,
        stringResource(R.string.first_run_continue), stringResource(R.string.first_run_not_now), insets, phase = phase,
        onContinue = asks.onContinue, onNotNow = asks.onNotNow)
}

/**
 * The first run's asks (owner kb PHN-635; PHN-636..639): Continue brings Android's own questions one after another;
 * each answer, yes or no, is kept so it is never asked again; the city's Yes turns on sharing the city (what he is
 * granting). Coarse location only, never in the background; the exact spot is still asked per task (GATE-613). The page
 * shows them going by (the redesign's phone.firstrun): the row asked, then its tick or "Off"; "All set" a moment.
 */
@Composable
fun rememberFirstRun(activity: MainActivity, vm: FerbViewModel): FirstRunUi {
    val app = activity.application as FerbApplication
    val run = remember(activity) {
        FirstRun(FirstRun.asksFor(android.os.Build.VERSION.SDK_INT), { a -> activity.checkSelfPermission(permissionOf(a)) == PackageManager.PERMISSION_GRANTED },
            { app.prefs.firstRunAsked }, { app.prefs.firstRunAsked = it }) {
            // owner kb PHN-771: his Yes to notifications here keeps FERB connected, so questions reach him with it closed
            app.prefs.notificationsExplained = true
            app.prefs.stayConnected = true
            StayConnectedService.set(activity, true)
            vm.refreshProfile()
        }
    }
    var pending by remember(run) { mutableStateOf(run.pending()) }
    var asking by remember { mutableStateOf<FirstRun.Ask?>(null) }
    var answers by remember { mutableStateOf(emptyMap<FirstRun.Ask, Boolean>()) }
    var allSet by remember { mutableStateOf(false) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val next = remember { arrayOf<() -> Unit>({}) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val a = asking ?: return@rememberLauncherForActivityResult
        asking = null
        answers = answers + (a to granted)
        run.answered(a, granted)
        if (a == FirstRun.Ask.LOCATION && granted) {
            app.prefs.shareCity = true
            app.sensors.city()
            vm.refreshProfile()
        }
        next[0]()
    }
    next[0] = {
        val a = run.pending().firstOrNull()
        if (a == null) {
            // the last answer: "All set" with its tick a moment, then the page rises away
            if (answers.isEmpty()) pending = emptyList()
            else {
                allSet = true
                scope.launch { kotlinx.coroutines.delay(ALL_SET_MS); pending = emptyList() }
            }
        } else {
            asking = a
            runCatching { launcher.launch(permissionOf(a)) }.onFailure { asking = null; run.answered(a); next[0]() }
        }
    }
    return FirstRunUi(pending, onContinue = { if (asking == null && !allSet) next[0]() }, onNotNow = { run.notNow(); pending = emptyList() },
        asking = asking, answers = answers, allSet = allSet)
}

/** How long "All set" stays on Continue before the first run's page goes (an agent's choice, APP-1192). */
private const val ALL_SET_MS = 700L

private fun permissionOf(a: FirstRun.Ask): String = when (a) {
    FirstRun.Ask.NOTIFICATIONS -> Manifest.permission.POST_NOTIFICATIONS
    FirstRun.Ask.LOCATION -> Manifest.permission.ACCESS_COARSE_LOCATION
    FirstRun.Ask.CAMERA -> Manifest.permission.CAMERA
    FirstRun.Ask.MICROPHONE -> Manifest.permission.RECORD_AUDIO
}

/**
 * The pairing page (the redesign's phone.pair): why it shows (a reason in grey under the heading, which then says
 * "Pair this phone again"), what went wrong (in red above Scan the code), and while the code reaches the Mac, Scan the
 * code says so with its spinner and the light travels while the small ways out fade. [other]: the Mac refused this
 * phone's account (kb PHN-828): "Use another account" under its words signs out at once (owner kb PHN-842).
 */
@Composable
internal fun Pair(vm: FerbViewModel, pairing: Boolean, reason: PairReason?, error: String?, insets: PhoneInsets,
                  other: Boolean = false, signingOut: Boolean = false) {
    val context = LocalContext.current
    val url = stringResource(R.string.mac_app_url)
    PairPage(
        insets,
        onScan = { vm.clearPairError(); vm.show(Sheet.Scan) },
        onTypeCode = { vm.clearPairError(); vm.show(Sheet.TypeCode) },
        onGetMacApp = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) },
        onHelp = { vm.show(Sheet.Help) },
        reason = when (reason) {
            PairReason.WIPED -> stringResource(R.string.pair_reason_wiped)
            PairReason.REMOVED -> stringResource(R.string.pair_reason_removed)
            PairReason.KEYS -> stringResource(R.string.pair_reason_keys)
            else -> null
        },
        problem = error.takeIf { !pairing },
        account = other,
        reaching = pairing,
        under = if (other) ({ OtherAccountPill(vm, signingOut) }) else null,
    )
}

/** "Use another account" (kb PHN-842): a grey pill that becomes "Signing out" with its spinner while it works. */
@Composable
private fun OtherAccountPill(vm: FerbViewModel, signingOut: Boolean, modifier: Modifier = Modifier) {
    Pill(stringResource(R.string.account_other), modifier, PillKind.GREY, height = 44.dp,
        phase = if (signingOut) ActionPhase.Working(stringResource(R.string.account_signing_out_short)) else ActionPhase.Idle,
        onClick = if (signingOut) null else ({ vm.signOut() }))
}

/**
 * The Mac no longer knows this phone (the redesign's phone.removed): its reason in the card with Pair again; removed
 * over its account (the Mac's own words, kb PHN-828) the title says what to do, "Use the same account", and "Use
 * another account" is the other way on (kb PHN-842), Pair again fading while it signs out.
 */
@Composable
internal fun Removed(vm: FerbViewModel, reason: PairReason?, words: String?, insets: PhoneInsets, signingOut: Boolean) {
    val account = words != null
    GatePage(insets, hero = { SkyHero(stringResource(if (account) R.string.removed_title_account else R.string.removed_title)) }) {
        PhoneText(words ?: stringResource(when (reason) {
            PairReason.KEYS -> R.string.pair_reason_keys
            PairReason.UNKNOWN -> R.string.pair_reason_unknown
            else -> R.string.pair_reason_removed
        }), PhoneInk.BODY, PhoneTone.onPaperDim)
        Pill(stringResource(R.string.pair_again), Modifier.unavailable(signingOut), onClick = if (signingOut) null else ({ vm.forget() }))
        if (account) OtherAccountPill(vm, signingOut)
    }
}

/** FERB couldn't start (the redesign's phone.gates): the red dot, and Try again answers with "Trying again". */
@Composable
internal fun Failed(insets: PhoneInsets) {
    val app = LocalContext.current.applicationContext as FerbApplication
    var trying by remember { mutableStateOf(false) }
    FailedPage(insets, trying) {
        trying = true
        app.scope.launch { try { app.phone.start() } finally { trying = false } }
    }
}

@Composable
internal fun FailedPage(insets: PhoneInsets, trying: Boolean, onTryAgain: () -> Unit) {
    GatePage(insets, hero = { SkyHero(stringResource(R.string.failed_title), dot = Lamp.red) }) {
        PhoneText(stringResource(R.string.failed_text), PhoneInk.BODY, PhoneTone.onPaperDim)
        Pill(stringResource(R.string.try_again),
            phase = if (trying) ActionPhase.Working(stringResource(R.string.failed_trying)) else ActionPhase.Idle,
            onClick = if (trying) null else onTryAgain)
    }
}

/** No screen lock (the redesign's phone.gates "Set a passcode first"; Android's words): Android's security settings. */
@Composable
internal fun NoScreenLock(insets: PhoneInsets) {
    val context = LocalContext.current
    GatePage(insets, hero = { SkyHero(stringResource(R.string.no_lock_title)) }) {
        PhoneText(stringResource(R.string.no_lock_text), PhoneInk.BODY, PhoneTone.onPaperDim)
        Pill(stringResource(R.string.no_lock_open_settings), icon = Icons.AutoMirrored.Rounded.OpenInNew) {
            context.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
        }
    }
}

/** The notification question, in context first (Android 13+ asks once): turning Stay connected on asks it. */
@Composable
fun rememberStayConnected(activity: MainActivity, vm: FerbViewModel): (Boolean) -> Unit {
    val app = activity.application as FerbApplication
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        // refused: the sheet that says what that means, with its fix and Not now (phonemore.sheet.notifications · Notifications are off)
        if (!granted) vm.show(Sheet.CantNotify(com.ferb.app.NotifyBlocker.NOTIFICATIONS_OFF))
        app.prefs.stayConnected = true
        StayConnectedService.set(activity, true)
        vm.refreshProfile()
    }
    return { on ->
        if (!on) {
            app.prefs.stayConnected = false
            StayConnectedService.set(activity, false)
            vm.refreshProfile()
        } else if (activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            app.prefs.stayConnected = true
            StayConnectedService.set(activity, true)
            vm.refreshProfile()
        } else if (!app.prefs.notificationsExplained) {
            vm.show(Sheet.Notifications)
        } else {
            ask.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

/**
 * The owner's switch for sharing this phone's city (SENSE-420, kb PHN-638): off at once; on asks Android's coarse
 * location question in context, after FERB's own words (Sheet.City), and only the city then goes to the Mac.
 */
@Composable
fun rememberCity(activity: MainActivity, vm: FerbViewModel): (Boolean) -> Unit {
    val app = activity.application as FerbApplication
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        app.prefs.shareCity = granted
        app.sensors.city()
        vm.show(Sheet.Profile)
        vm.cityChanged(granted)
    }
    return { on ->
        when {
            !on -> { app.prefs.shareCity = false; app.sensors.city(); vm.refreshProfile() }
            activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED -> {
                app.prefs.shareCity = true; app.sensors.city(); vm.refreshProfile()
            }
            vm.sheet.value != Sheet.City -> vm.show(Sheet.City)
            else -> ask.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
    }
}

/**
 * The owner said yes to the Mac's request for this phone's exact location (GATE-613, kb PHN-537): Android's own
 * question for the precise location only now, and only if it isn't given yet; then one fix, or why there is none.
 */
@Composable
fun rememberExact(activity: MainActivity, vm: FerbViewModel): (String) -> Unit {
    var asking by remember { mutableStateOf<String?>(null) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        val id = asking ?: return@rememberLauncherForActivityResult
        asking = null
        // the owner may allow only the approximate location: a fix still goes, with its (coarse) accuracy
        vm.shareLocation(id, result.values.any { it })
    }
    return { id ->
        if (activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
            vm.shareLocation(id, true)
        } else {
            asking = id
            ask.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }
}

/**
 * Speaking to FERB (PHN-604): the owner read FERB's words for this phone's kind of recognition ([kind]; null when he
 * had already); Android's microphone question follows only if it isn't answered. Listening starts at his next hold,
 * never by itself after the question.
 */
@Composable
fun rememberMicrophone(activity: MainActivity, vm: FerbViewModel): (com.ferb.app.model.SpeechKind?) -> Unit {
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted -> vm.microphoneAnswered(granted) }
    return { kind ->
        kind?.let(vm::voiceTold)
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            if (kind != null) vm.microphoneAnswered(true)
        } else {
            ask.launch(Manifest.permission.RECORD_AUDIO)
        }
    }
}

/** The launcher for Android's own notification question, after the app's words (Sheet.Notifications). */
@Composable
fun rememberNotificationAsk(activity: MainActivity, vm: FerbViewModel): () -> Unit {
    val app = activity.application as FerbApplication
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        // refused: the sheet that says what that means, with its fix and Not now (phonemore.sheet.notifications · Notifications are off)
        if (!granted) vm.show(Sheet.CantNotify(com.ferb.app.NotifyBlocker.NOTIFICATIONS_OFF))
        app.prefs.stayConnected = true
        StayConnectedService.set(activity, true)
        vm.refreshProfile()
    }
    return {
        app.prefs.notificationsExplained = true
        vm.show(Sheet.Profile)
        ask.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}
