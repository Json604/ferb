package com.ferb.app.model

import com.ferb.mobile.Fix
import com.ferb.mobile.ReplyQuote

/**
 * What one of a fix's buttons does from this phone (APP-1165; the fix contract): the phone's own path for each kind
 * FERB names. The engine chooses the fix and its words; nothing here judges what a failure means.
 */
sealed interface FixAct {
    /** Try again: the turn's own words sent again, the way a typed message goes. */
    data object Resend : FixAct

    /**
     * Another service for [role] from now on (`runtimes.use`, signed; every role when the fix names none), then the
     * turn's own words again where they can be sent again.
     */
    data class UseRuntime(val runtime: String, val role: String?) : FixAct

    /** One of the answer's choices: [words] sent as his next message. */
    data class Send(val words: String) : FixAct

    /** A place on the Mac (`setup.open_place`, signed): a System Settings pane, or a tab (and page) of FERB's Settings. */
    data class OpenPlace(val pane: String?, val tab: String?, val page: String?) : FixAct

    /** A browser profile on the Mac at FERB's extension (`setup.browser_open`), or paired (`setup.browser_pair`), signed. */
    data class OpenBrowser(val browser: String, val folder: String, val pair: Boolean) : FixAct

    /** The phone's own unlock of the Mac's chat (PHN-649). */
    data object Unlock : FixAct

    /** The phone's own pairing again: Forget this Mac (asked first), then the pairing page. */
    data object PairAgain : FixAct
}

/**
 * A turn's request as Try again sends it (APP-1165): the owner's words and the message they replied to (APP-1146). A
 * turn whose words carried files has none: the phone can send only its own uploads, and without its files it would be
 * another request.
 */
data class Resend(val text: String, val replyTo: ReplyQuote? = null)

/** One button of a fix: the engine's own words ([label]), or null for the phone's "Try again". */
data class FixButton(val label: String?, val act: FixAct)

/**
 * A fix as this phone draws it: its buttons in order, and the line under them. [onMac]: a button opens something on
 * the Mac ("Opens on your Mac"); [restartOnMac]: the fix is restarting FERB, which only the Mac does (no button).
 */
data class FixUi(val buttons: List<FixButton>, val onMac: Boolean = false, val restartOnMac: Boolean = false)

object Fixes {
    /**
     * [fix] as this phone offers it, or null when it offers nothing: no fix, a kind this build doesn't know (it draws
     * nothing, never a guess), or one whose button would have nothing to do. [resend]: the turn's request can be sent
     * again ([Resend]; a turn FERB started, or one whose words carried files, can't: no Try again).
     */
    fun of(fix: Fix?, resend: Boolean): FixUi? {
        if (fix == null || fix.label.isBlank()) return null
        val label = fix.label
        var restart = false
        val buttons: List<FixButton> = when (fix.kind) {
            "retry" -> emptyList()
            // one button per service to switch to, each in the engine's words
            "use_runtime_and_continue" -> fix.choices.mapIndexedNotNull { i, runtime ->
                val words = fix.labels.getOrNull(i)?.takeIf { it.isNotBlank() } ?: return@mapIndexedNotNull null
                if (runtime.isBlank()) null else FixButton(words, FixAct.UseRuntime(runtime, fix.role?.takeIf { it.isNotBlank() }))
            }
            "choose" -> fix.choices.mapIndexedNotNull { i, words ->
                if (words.isBlank()) null else FixButton(fix.labels.getOrNull(i)?.takeIf { it.isNotBlank() } ?: words, FixAct.Send(words))
            }
            "open_pane" -> fix.pane?.takeIf { it.isNotBlank() }?.let { listOf(FixButton(label, FixAct.OpenPlace(it, null, null))) }.orEmpty()
            "open_ferb_settings" -> fix.tab?.takeIf { it.isNotBlank() }
                ?.let { listOf(FixButton(label, FixAct.OpenPlace(null, it, fix.page?.takeIf { p -> p.isNotBlank() }))) }.orEmpty()
            // signing in and keys are done in FERB's Settings, AI, on the Mac (a phone holds no sign-in of FERB's runtimes)
            "sign_in", "add_key" -> listOf(FixButton(label, FixAct.OpenPlace(null, AI_TAB, null)))
            "open_extension" -> {
                val browser = fix.browser?.takeIf { it.isNotBlank() }
                val folder = fix.folder?.takeIf { it.isNotBlank() }
                if (browser != null && folder != null) listOf(FixButton(label, FixAct.OpenBrowser(browser, folder, fix.pair))) else emptyList()
            }
            "restart_ferb" -> { restart = true; emptyList() }
            "unlock" -> listOf(FixButton(label, FixAct.Unlock))
            "pair_again" -> listOf(FixButton(label, FixAct.PairAgain))
            else -> return null
        }
        val onMac = buttons.any { it.act is FixAct.OpenPlace || it.act is FixAct.OpenBrowser }
        val again = if (resend && (fix.kind == "retry" || fix.retry)) listOf(FixButton(null, FixAct.Resend)) else emptyList()
        val all = buttons + again
        if (all.isEmpty() && !restart) return null
        return FixUi(all, onMac = onMac, restartOnMac = restart)
    }

    /** FERB's Settings tab where its AI services are signed in and their keys are kept (FERBWindowStore SettingsTab). */
    const val AI_TAB = "ai"
}
