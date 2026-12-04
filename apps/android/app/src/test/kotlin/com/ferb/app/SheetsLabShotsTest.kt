package com.ferb.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatModel
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.MacSettings
import com.ferb.app.ui.Host
import com.ferb.app.ui.Main
import com.ferb.app.ui.Sheets
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.PhoneTab
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.MacInfo
import com.ferb.mobile.SettingValue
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
 * Every sheet state of the lab (phonemore.sheet.*, phonemore.android.*) as the app draws it from its own state
 * (APP-1192): the real [Sheets] over the real tabs, each state reached through [UiState] the view model sets (busy keys,
 * [SheetSaid], the link, the Mac's settings). Goldens in src/test/screenshots/sheets, named by the lab's id and state;
 * with FERB_PARITY_DIR set each is also written there under the lab's own name, to lay beside the lab's picture.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w412dp-h1000dp-port-mdpi")
class SheetsLabShotsTest {
    private companion object {
        const val PHONE = "phone"
        val options = RoborazziOptions(compareOptions = RoborazziOptions.CompareOptions(changeThreshold = 0.001f))
    }

    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone().also { it.memoryReview = ReviewData.review }
    private val vm by lazy {
        FerbViewModel(phone, Session { 0L }, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(java.nio.file.Files.createTempDirectory("ferb-sheet-shots").toFile()) { null }, account = testAccount())
    }
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) {}
    }
    private val mac = MacInfo("Studio Mac", "2026-11-10T09:00:00+05:30", "Pixel", null, null)
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), mac = mac, keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK),
        account = com.ferb.app.model.AccountUi(known = true, account = com.ferb.app.model.AccountInfo("acct-0001", "sam@example.com", "Sam", listOf("google", "apple"))))
    private val values = listOf(
        SettingValue("sense.window_titles", "true"), SettingValue("privacy.exclude_apps", """["Password manager","Banking"]"""),
        SettingValue("privacy.exclude_domains", "[]"), SettingValue("sense.trail_retention_days", "7"), SettingValue("retention.trace_days", "30"),
        SettingValue("retention.decision_days", "30"), SettingValue("retention.evidence_days", "7"), SettingValue("retention.recovery_days", "7"),
        SettingValue("retention.resource_days", "30"), SettingValue("retention.operational_days", "90"),
    )

    @Composable
    private fun Frame(ui: UiState, sheet: Sheet, tab: PhoneTab = PhoneTab.MAC) {
        val moment = labMoment(12.5)
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag(PHONE)) {
            PhoneScreen(moment, insets = PhoneInsets.Lab, glide = false, sheet = {
                Sheets(vm, ui, sheet, PhoneInsets.Lab, host)
                LabAndroidChrome()
            }) { Main(vm, ui, tab, home = false, PhoneInsets.Lab, moment, host) }
        }
    }

    private fun shot(lab: String, ui: UiState, sheet: Sheet, tab: PhoneTab = PhoneTab.MAC) {
        compose.setContent { Frame(ui, sheet, tab) }
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeBy(1_000)
        compose.onNodeWithTag(PHONE).captureRoboImage("src/test/screenshots/sheets/$lab.png", roborazziOptions = options)
        ParityPictures.save(compose, lab, PHONE)
    }

    private fun said(at: String, words: String) = SheetSaid(at, Note(R.string.err_mac_said, words))

    // connection (PS-G10..G13)
    @Test fun connection_direct() = shot("phonemore.sheet.connection--connected-directly", base, Sheet.Connection, PhoneTab.CHAT)
    @Test fun connection_shared() = shot("phonemore.sheet.connection--shared-relay", base.copy(link = FakePhone.status(path = LinkPath.PUBLIC_RELAY)), Sheet.Connection, PhoneTab.CHAT)
    @Test fun connection_connecting() = shot("phonemore.sheet.connection--connecting", base.copy(link = FakePhone.status(LinkPhase.CONNECTING)), Sheet.Connection, PhoneTab.CHAT)
    private val lost = base.copy(link = FakePhone.status(LinkPhase.WAITING,
        problem = com.ferb.mobile.LinkProblem("mac_unreachable", "Your Mac didn't answer.", null)), linkLost = true)
    @Test fun connection_unreachable() = shot("phonemore.sheet.connection--can’t-reach", lost, Sheet.Connection, PhoneTab.CHAT)
    @Test fun connection_trying() = shot("phonemore.sheet.connection--trying-again", lost.copy(busy = setOf("retry-link")), Sheet.Connection, PhoneTab.CHAT)

    // relay (PS-G14, G15, G47)
    @Test fun relay_shared() = shot("phonemore.sheet.relay--trying-for-direct", base.copy(link = FakePhone.status(path = LinkPath.PUBLIC_RELAY)), Sheet.Relay)
    @Test fun relay_direct_again() = shot("phonemore.sheet.relay--direct-again", base, Sheet.Relay)
    @Test fun relay_none_of_your_own() = shot("phonemore.sheet.relay--no-relay-of-your-own", base, Sheet.OwnRelay)

    // this phone, account (PS-G1, G3, G5..G9)
    @Test fun phone_top() = shot("phonemore.sheet.phone--top", base, Sheet.Profile, PhoneTab.CHAT)
    @Test fun phone_lock_off() = shot("phonemore.sheet.phone--face-id-to-open-turned-off",
        base.copy(said = said(SheetSaid.LOCK_OFF, "Fingerprint to open is off.")), Sheet.Profile, PhoneTab.CHAT)
    @Test fun account() = shot("phonemore.sheet.account--your-account", base, Sheet.Account)
    @Test fun sign_out() = shot("phonemore.sheet.account--sign-out?", base, Sheet.SignOut)
    @Test fun signing_out() = shot("phonemore.sheet.account--signing-out", base.copy(busy = setOf("account")), Sheet.SignOut)
    @Test fun delete_account() = shot("phonemore.sheet.account--delete-account?", base, Sheet.DeleteAccount)
    @Test fun delete_failed() = shot("phonemore.sheet.account--couldn’t-delete",
        base.copy(said = said(SheetSaid.DELETE, "FERB couldn’t delete your account. Try again in a moment.")), Sheet.DeleteAccount)

    // settings (PS-G17..G20)
    @Test fun settings_loading() = shot("phonemore.sheet.settings--loading", base, Sheet.Settings)
    @Test fun settings_unread() = shot("phonemore.sheet.settings--couldn’t-read",
        base.copy(said = SheetSaid(SheetSaid.SETTINGS, Note(R.string.sheet_settings_unreachable))), Sheet.Settings)
    @Test fun settings() = shot("phonemore.sheet.settings--settings", base.copy(settings = MacSettings.rows(values)), Sheet.Settings)
    @Test fun settings_saving() = shot("phonemore.sheet.settings--saving-a-switch",
        base.copy(settings = MacSettings.rows(values), busy = setOf("setting:sense.window_titles")), Sheet.Settings)
    @Test fun settings_saved() = shot("phonemore.sheet.settings--saved",
        base.copy(settings = MacSettings.rows(values), said = SheetSaid(SheetSaid.SAVED + "sense.window_titles", Note(R.string.sheet_saved))), Sheet.Settings)
    @Test fun days() = shot("phonemore.sheet.settings--days", base.copy(settings = MacSettings.rows(values)), Sheet.Days("retention.trace_days"))
    @Test fun days_saving() = shot("phonemore.sheet.settings--days:-saving",
        base.copy(settings = MacSettings.rows(values), busy = setOf("setting:retention.trace_days")), Sheet.Days("retention.trace_days"))
    @Test fun days_wrong() = shot("phonemore.sheet.settings--days:-not-a-number",
        base.copy(settings = MacSettings.rows(values), said = said(SheetSaid.DAYS, "Type a number of days from 1 to 3650.")), Sheet.Days("retention.trace_days"))

    // stop, forget (PS-G21, G22)
    @Test fun stop_ask() = shot("phonemore.sheet.stop--are-you-sure", base, Sheet.StopAll)
    @Test fun stopping() = shot("phonemore.sheet.stop--stopping", base.copy(busy = setOf("stop-all")), Sheet.StopAll)
    @Test fun stopped() = shot("phonemore.sheet.stop--stopped", base.copy(said = SheetSaid(SheetSaid.STOPPED, Note(R.string.sheet_stopped))), Sheet.StopAll)
    @Test fun forget_ask() = shot("phonemore.sheet.forget--are-you-sure", base, Sheet.Forget, PhoneTab.CHAT)
    @Test fun forgetting() = shot("phonemore.sheet.forget--forgetting", base.copy(busy = setOf("forget")), Sheet.Forget, PhoneTab.CHAT)
    @Test fun forget_out_of_reach() = shot("phonemore.sheet.forget--mac-out-of-reach",
        base.copy(said = SheetSaid(SheetSaid.FORGOT, Note(R.string.forget_mac_kept))), Sheet.Forget, PhoneTab.CHAT)

    // notifications (PS-G23, G43)
    @Test fun notifications_off() = shot("phonemore.android.cantnotify--notifications-off", base, Sheet.CantNotify(NotifyBlocker.NOTIFICATIONS_OFF), PhoneTab.CHAT)
    @Test fun stay_off() = shot("phonemore.android.cantnotify--stay-connected-off", base, Sheet.CantNotify(NotifyBlocker.STAY_CONNECTED_OFF), PhoneTab.CHAT)
    @Test fun notifications_ask() = shot("phonemore.sheet.notifications--while-ferb-is-closed", base, Sheet.Notifications, PhoneTab.CHAT)

    // location (PS-G27)
    @Test fun location() = shot("phonemore.sheet.location--exact-location", base, Sheet.Location("loc-1"), PhoneTab.CHAT)
    @Test fun location_finding() = shot("phonemore.sheet.location--finding-it", base.copy(busy = setOf("location")), Sheet.Location("loc-1"), PhoneTab.CHAT)
    @Test fun location_sent() = shot("phonemore.sheet.location--sent",
        base.copy(said = SheetSaid(SheetSaid.LOCATION_SENT, Note(R.string.sheet_exact_sent))), Sheet.Location("loc-1"), PhoneTab.CHAT)
    @Test fun location_none() = shot("phonemore.sheet.location--not-shared",
        base.copy(said = SheetSaid(SheetSaid.LOCATION_NONE, Note(R.string.sheet_exact_not_shared))), Sheet.Location("loc-1"), PhoneTab.CHAT)
    @Test fun city() = shot("phonemore.sheet.location--share-your-city", base, Sheet.City, PhoneTab.CHAT)

    // pairing (PS-G28, G29)
    @Test fun pairing_help() = shot("phonemore.sheet.pairing--pairing-help", base, Sheet.Help, PhoneTab.CHAT)
    @Test fun type_code() = shot("phonemore.sheet.pairing--update-fingerprint", base, Sheet.TypeCode, PhoneTab.CHAT)
    @Test fun pairing() = shot("phonemore.sheet.pairing--pairing", base.copy(busy = setOf("pair")), Sheet.TypeCode, PhoneTab.CHAT)
    @Test fun wrong_code() = shot("phonemore.sheet.pairing--wrong-code",
        base.copy(said = said(SheetSaid.CODE, "That code didn’t match. Check it on your Mac and type it again.")), Sheet.TypeCode, PhoneTab.CHAT)

    // sites (PS-G30)
    @Test fun sites() {
        val rows = ChatModel.rows(Parity.research())
        shot("phonemore.sheet.sites--a-few-sites", base.copy(rows = rows), Sheet.Sites(rows.first { it is ChatRow.Answer }.key), PhoneTab.CHAT)
    }

    // the trail (re.phone.request · The trail, as a sheet; e3 §9b): the lab's four sites, the last one chosen
    @Test fun trail() {
        fun site(host: String, took: String, chosen: Boolean = false) = com.ferb.mobile.TrailSite(host, null, took, chosen, emptyList())
        fun step(id: String, host: String) = com.ferb.mobile.TrailStep(id, "Looked", "done", host, listOf(host), null, null, null)
        val hosts = listOf("tablemap.example", "cityeats.example", "reviews.example", "lanternkitchen.example")
        phone.requestPage = com.ferb.mobile.RequestPage(
            com.ferb.mobile.TaskRow("t-trail", "Table for four on Thursday", "", "done", null, null, "", null, null),
            "Book a table for four on Thursday", emptyList(), emptyList(), null, null, null,
            hosts.mapIndexed { i, h -> step("s$i", h) },
            listOf(site(hosts[0], "Found eleven places within ten minutes of the office"), site(hosts[1], "Three had a table for four at 8"),
                site(hosts[2], "Lantern Kitchen was rated best for groups"), site(hosts[3], "Booked here, under your name", chosen = true)),
            hosts)
        vm.showTrail("t-trail")
        shot("re.phone.request--the-trail", base, Sheet.Trail("t-trail"), PhoneTab.CHAT)
    }

    // review (PS-G31..G34)
    @Test fun review_reading() = shot("phonemore.sheet.review--reading", base, Sheet.Review, PhoneTab.CHAT)
    @Test fun review_list() { vm.openReview(); shot("phonemore.sheet.review--list", base, Sheet.Review, PhoneTab.CHAT) }
    @Test fun review_approving() { vm.openReview(); shot("phonemore.sheet.review--approving", base.copy(busy = setOf(com.ferb.app.model.Review.ALL)), Sheet.Review, PhoneTab.CHAT) }

    // insomnia (PS-G35..G37)
    @Test fun insomnia() = shot("phonemore.sheet.insomnia--cover-the-screen", base, Sheet.Insomnia)
    @Test fun insomnia_starting() = shot("phonemore.sheet.insomnia--starting", base.copy(busy = setOf("insomnia")), Sheet.Insomnia)
    @Test fun insomnia_already_on() = shot("phonemore.sheet.insomnia--already-on",
        base.copy(said = said(SheetSaid.INSOMNIA_ON, "Your Mac is already kept working.")), Sheet.Insomnia)
}
