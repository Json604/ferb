package com.ferb.app.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.UiState
import com.ferb.design.components.Connection
import com.ferb.design.components.LinkMark
import com.ferb.design.components.PhoneTab
import com.ferb.design.screens.ConnectionSheet
import com.ferb.design.screens.PhoneInsets
import com.ferb.mobile.LinkPath
import com.ferb.mobile.LinkPhase
import com.ferb.mobile.LinkStatus

// The connection control in the top bar and its sheet (kb PHN-751, PHN-752): the one place the link's state is read
// for them. Connecting is never an error: "can't reach" waits for [UiState.linkLost] (PHN-753).

/** The link's mark: connected by its path, else connecting until the Mac has really been out of reach. */
fun linkMark(l: LinkStatus?, lost: Boolean): LinkMark = when {
    l?.phase == LinkPhase.ONLINE -> when (l.path) {
        LinkPath.DIRECT -> LinkMark.DIRECT
        LinkPath.OWN_RELAY -> LinkMark.OWN_RELAY
        else -> LinkMark.SHARED_RELAY
    }
    lost -> LinkMark.UNREACHABLE
    else -> LinkMark.CONNECTING
}

/** How the link stands, in his words. */
@Composable
fun linkStateWords(mark: LinkMark): String = stringResource(
    when (mark) {
        LinkMark.CONNECTING -> R.string.conn_connecting
        LinkMark.UNREACHABLE -> R.string.conn_unreachable
        else -> R.string.conn_connected
    },
)

/** The path, in his words, when connected. */
@Composable
fun linkPathWords(mark: LinkMark): String? = when (mark) {
    LinkMark.DIRECT -> stringResource(R.string.conn_direct)
    LinkMark.OWN_RELAY -> stringResource(R.string.mac_own_relay)
    LinkMark.SHARED_RELAY -> stringResource(R.string.conn_shared)
    else -> null
}

/** The control's value: its mark, what a screen reader says, and its tap (the sheet). */
@Composable
fun rememberConnection(vm: FerbViewModel, ui: UiState): Connection {
    val mark = linkMark(ui.link, ui.linkLost)
    val words = listOfNotNull(linkStateWords(mark), linkPathWords(mark)).joinToString(", ")
    return Connection(mark, stringResource(R.string.conn_a11y, words)) { vm.show(Sheet.Connection) }
}

/**
 * The connection sheet (phonemore.sheet.connection): the Mac's name, the state, the path (or, out of reach, the link's
 * own words for what would let it connect, else that the Mac didn't answer), on the shared relay what works now, Try
 * again only while the Mac can't be reached ("Trying" once pressed), and the Mac tab for the rest.
 */
@Composable
fun ConnectionSheetFor(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val mark = linkMark(ui.link, ui.linkLost)
    val unreachable = mark == LinkMark.UNREACHABLE
    ConnectionSheet(
        mac = ui.mac?.name ?: stringResource(R.string.mac_name),
        mark = mark,
        state = linkStateWords(mark),
        // what would bring the Mac back ("Open FERB on the Mac"), never the link's raw reason in brackets (ORCH-789)
        path = if (unreachable) ui.link?.problem?.allow?.takeIf { it.isNotBlank() } ?: stringResource(R.string.conn_unreachable_why)
            else linkPathWords(mark),
        relay = if (mark == LinkMark.SHARED_RELAY) relayCopy(ui) else null,
        tryAgain = if (unreachable) stringResource(R.string.try_again) else null,
        onTryAgain = { vm.retryLink() },
        trying = if ("retry-link" in ui.busy) stringResource(R.string.conn_trying) else null,
        more = stringResource(R.string.conn_more),
        onMore = { close(); vm.choose(PhoneTab.MAC) },
        insets = insets,
        onClose = close,
    )
}

/**
 * The relay sheet's words, its table from what this link carries now: messages, questions, answers and Stop always;
 * files, pictures and Watch live only where the path carries bulk ([com.ferb.mobile.LinkStatus.bulkAllowed]; never on
 * the shared relay, PHN-410, PHN-444).
 */
@Composable
fun relayCopy(ui: UiState): com.ferb.design.screens.RelayCopy {
    val bulk = ui.link?.bulkAllowed == true
    val notHere = stringResource(R.string.relay_not_here)
    val always = stringResource(R.string.relay_always)
    return com.ferb.design.screens.RelayCopy(
        explanation = stringResource(R.string.relay_explanation),
        works = listOf(
            stringResource(R.string.relay_messages) to always,
            stringResource(R.string.relay_files) to if (bulk) always else notHere,
            stringResource(R.string.relay_live) to if (bulk) always else notHere,
        ),
        ok = listOf(true, bulk, bulk),
        foot = listOf(stringResource(R.string.relay_foot_any), stringResource(R.string.relay_foot_nudge), stringResource(R.string.relay_foot_own)),
        title = stringResource(R.string.conn_shared),
        trying = stringResource(R.string.relay_trying),
        directTitle = stringResource(R.string.relay_direct_title),
        direct = stringResource(R.string.relay_direct_again),
    )
}
