package com.ferb.app

import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import androidx.compose.ui.test.junit4.ComposeContentTestRule
import androidx.compose.ui.test.onNodeWithTag
import java.io.File

/**
 * The Android half of the two phones' parity sheet (T-1369): when FERB_PARITY_DIR is set, a shot test's picture is also
 * written there under the lab's own name (`<lab id>--<state>.png`), to be laid beside the iPhone's. Nothing is compared
 * and nothing is written into the repository; without the variable it does nothing.
 */
object ParityPictures {
    private val dir: File? = System.getenv("FERB_PARITY_DIR")?.takeIf { it.isNotBlank() }?.let(::File)
    val on: Boolean get() = dir != null

    /** Golden names of the shot tests that are also a parity state, by the lab's name. */
    private val names = mapOf(
        "request-working-noon" to "re.phone.request--working",
        "request-needs-you-noon" to "re.phone.request--needs-you",
        "request-needs-you-night" to "re.phone.request--needs-you-night",
        "request-done-noon" to "re.phone.request--done",
        "parts-running-noon" to "re.phone.parts--running",
        "parts-a-part-couldnt-golden" to "re.phone.parts--a-part-couldnt",
        "parts-delivered-with-gaps-night" to "re.phone.parts--delivered-with-gaps",
        "question-terminal-noon" to "phonechat.question.more--terminal",
        "question-private-code-night" to "phonechat.question.private--code",
        "question-yes-or-no-noon" to "phonechat.question.yesno--routine",
        "home-busy-noon" to "re.phone.home--busy",
        "home-needs-you-golden" to "re.phone.home--needs-you",
        "home-quiet-morning" to "re.phone.home--quiet",
        "home-loading-noon" to "re.phone.home--loading",
        "tasks-three-groups-noon" to "phonemore.tasks--three-groups",
        "mac-direct-noon" to "phonemore.mac--connected-directly",
        "mac-shared-relay-night" to "phonemore.mac--shared-relay",
        "sheet-this-phone-noon" to "phonemore.sheet.phone--top",
        "sheet-stop-everything-noon" to "phonemore.sheet.stop--resting",
        "owner-on-its-way-noon" to "phonechat.owner--on-its-way",
        "toast-alert-night" to "phonechat.toasts--alert",
        "workrow-one-task-night" to "phonechat.workrow--out-of-sight",
        "composer-files.png" to "re.phone.given--composer-with-files",
        "chat-sending-files.png" to "re.phone.given--sent-with-files",
        "composer-mic.png" to "phonechat.voice--listening",
        "files-places.png" to "phonemore.files--places",
        "files-folder.png" to "phonemore.files.folder--resting",
        "pair-wrong-code.png" to "phone.pair--wrong-code",
        "no-screen-lock.png" to "phone.gates--no-screen-lock",
        "settings.png" to "phonemore.sheet.settings--switch",
        "share-city.png" to "phonemore.sheet.location--your-city",
        "exact-location.png" to "phonemore.sheet.location--resting",
        "mac-relay.png" to "phonemore.sheet.relay--table",
        "fingerprint-changed.png" to "phonechat.fingerprint--changed",
        "first-run.png" to "phone.firstrun--four-asks",
        "list.png" to "phonemore.terminal.list--sessions",
        "new.png" to "phonemore.terminal.new--a-command",
        "locked.png" to "phonemore.terminal.way--locked",
        "session-input-lost.png" to "phonemore.terminal.session--typing-lost",
        "sign-in-412.png" to "phone.signin--resting",
    )

    /** Writes the shot [golden] (a shot test's own name) under its parity name, when it has one and the folder is set. */
    fun shot(compose: ComposeContentTestRule, golden: String, tag: String = "phone") {
        names[golden.substringAfterLast('/')]?.let { save(compose, it, tag) }
    }

    /** Writes the node [tag] as `<name>.png` into the parity folder (when set), recorded whatever the run checks. */
    fun save(compose: ComposeContentTestRule, name: String, tag: String = "phone") {
        val d = dir ?: return
        d.mkdirs()
        compose.onNodeWithTag(tag).captureRoboImage(File(d, "$name.png"),
            roborazziOptions = RoborazziOptions(taskType = RoborazziTaskType.Record))
    }
}
