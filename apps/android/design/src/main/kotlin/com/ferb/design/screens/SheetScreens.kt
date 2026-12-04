package com.ferb.design.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.ExactCommand
import com.ferb.design.components.FingerprintNote
import com.ferb.design.components.Mark
import com.ferb.design.components.MarkKind
import com.ferb.design.components.PhoneSwitch
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.SecretCodeBoxes
import com.ferb.design.components.SecretKeypad
import com.ferb.design.components.Sheet
import com.ferb.design.components.SheetIcon
import com.ferb.design.components.SheetTitle

// The sheets (MobileScreens.swift "Sheets", Conversation.swift CartSheet).

/**
 * MobileScreens.swift QuestionSheet: a question slides up over whatever is open and shows the exact thing; Yes asks
 * for the fingerprint. [exact] is the thing itself (a command, an item and its price).
 */
@Composable
fun QuestionSheet(
    icon: ImageVector,
    title: String,
    reason: String,
    yes: String,
    insets: PhoneInsets = PhoneInsets.Lab,
    count: String? = null,
    no: String = "No",
    onNo: (() -> Unit)? = {},
    onYes: (() -> Unit)? = {},
    note: String? = "Yes asks for your fingerprint.",
    onDismiss: (() -> Unit)? = null,
    /** More answers the Mac offers beyond Yes and No (kb PHN-607), each a grey pill under them; none by default. */
    more: List<Pair<String, (() -> Unit)?>> = emptyList(),
    /** One short line under the further answers (what "until I'm back at my Mac" means, PHN-611); none by default. */
    moreNote: String? = null,
    /** FERB.app's header over the question ("Check before FERB goes on", kb PHN-739); none in the lab's. */
    header: String? = null,
    /** What FERB.app shows under the exact thing: the task's reason, the evidence (kb PHN-739). */
    below: @Composable () -> Unit = {},
    /** FERB.app's line under its buttons (what the 30-minute answer covers). */
    answerNote: String? = null,
    exact: @Composable () -> Unit,
) {
    Sheet(title = title, bottomInset = insets.bottom, onDismiss = onDismiss) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            SheetIcon(icon)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (header != null) PhoneText(header, 13.5f, FerbType.Medium, Ink.detail)
                PhoneText(title, 22f, FerbType.Semibold)
                if (reason.isNotEmpty()) PhoneText(reason, 15.5f, color = Ink.detail)
            }
            if (count != null) PhoneText(count, 14f, FerbType.Medium, Ink.faint, maxLines = 1)
        }
        Box(Modifier.padding(top = 14.dp)) { exact() }
        below()
        if (note != null) FingerprintNote(note, Modifier.padding(top = 12.dp))
        Row(Modifier.fillMaxWidth().padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            // The lab gives Yes the layout priority: No takes what its word needs, Yes the rest.
            Pill(no, kind = PillKind.GREY, fill = false, onClick = onNo)
            Pill(yes, Modifier.weight(1f), PillKind.BLACK, onClick = onYes)
        }
        for ((label, onClick) in more) Pill(label, Modifier.padding(top = 10.dp), PillKind.GREY, onClick = onClick)
        if (moreNote != null) PhoneText(moreNote, 14f, color = Ink.detail, modifier = Modifier.fillMaxWidth().padding(top = 8.dp, start = 4.dp, end = 4.dp))
        if (answerNote != null) PhoneText(answerNote, 13.5f, color = Ink.detail, modifier = Modifier.fillMaxWidth().padding(top = 10.dp, start = 4.dp, end = 4.dp))
    }
}

/** The lab's question: run a command in Terminal (MobileScreens.swift QuestionSheet's invented example). */
@Composable
fun TerminalQuestion(command: String, reason: String, count: String?, insets: PhoneInsets = PhoneInsets.Lab) {
    QuestionSheet(FerbIcons.terminal, "Run this in Terminal?", reason, "Yes, run it", insets, count) { ExactCommand(command) }
}

/**
 * MobileScreens.swift SecretSheet: a private answer goes straight to the Mac and is not kept on the phone. The sheet
 * sits over the keypad.
 */
@Composable
fun SecretSheet(title: String, detail: String, filled: Int, insets: PhoneInsets = PhoneInsets.Lab) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        Sheet(title = title, bottomInset = insets.bottom, lift = (4 * 57 + 18).dp + insets.bottom) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                SheetIcon(FerbIcons.key)
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    PhoneText(title, 19f, FerbType.Semibold)
                    PhoneText(detail, 15f, color = Ink.detail)
                }
            }
            SecretCodeBoxes(filled, Modifier.padding(top = 16.dp))
            Row(Modifier.padding(top = 12.dp).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                FerbIcon(FerbIcons.lockFill, 14f, Ink.detail, Modifier.padding(top = 1.dp))
                PhoneText("Private: it goes straight to your Mac and is not kept on this phone.", 14f, color = Ink.detail)
            }
        }
        SecretKeypad(bottomInset = insets.bottom)
    }
}

/**
 * What the relay sheet says (Sheets.swift relaySheets): the explanation, what works on the shared relay now (what, when,
 * and whether it works: [ok]), the three faint lines at its foot, and the words of its two other states.
 */
data class RelayCopy(
    val explanation: String,
    val works: List<Pair<String, String>>,
    val ok: List<Boolean>,
    val foot: List<String>,
    val title: String = "Through the shared relay",
    val trying: String = "Trying for a direct connection",
    val directTitle: String = "Connected directly",
    val direct: String = "Connected directly again. Everything works at full speed.",
)

/**
 * Sheets.swift relaySheets: on the shared relay, two sentences, the table of what works now, "Trying for a direct
 * connection" with the spinner only while the link tries ([trying]), and the three faint lines; when the link goes
 * direct while it is open ([direct]), titled "Connected directly" with a done mark and its one sentence.
 */
@Composable
fun RelaySheet(copy: RelayCopy, insets: PhoneInsets = PhoneInsets.Lab, onClose: (() -> Unit)? = {}, trying: Boolean = false, direct: Boolean = false) {
    com.ferb.design.components.PaperSheet(if (direct) copy.directTitle else copy.title, insets.bottom, onClose) {
        if (direct) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Mark(MarkKind.DONE, 26.dp)
                PhoneText(copy.direct, com.ferb.design.PhoneInk.BODY, com.ferb.design.PhoneTone.onPaper)
            }
        } else {
            com.ferb.design.components.SheetWords(copy.explanation)
            RelayTable(copy)
            if (trying) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    PhoneText(copy.trying, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
                    com.ferb.design.components.Spinner(12.dp, com.ferb.design.PhoneTone.onPaperDim)
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                for (line in copy.foot) PhoneText(line, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
            }
        }
    }
}

/** Sheets.swift relayTable: what works on the shared relay, what over when, a black tick or a short grey dash at the end. */
@Composable
fun RelayTable(copy: RelayCopy) {
    com.ferb.design.components.PaperWell {
        com.ferb.design.components.RowStack(copy.works.mapIndexed { i, (what, how) ->
            @Composable { RelayLine(what, how, copy.ok.getOrElse(i) { false }) }
        }, inset = 0.dp)
    }
}

@Composable
private fun RelayLine(what: String, how: String, ok: Boolean) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(what, com.ferb.design.PhoneInk.LABEL, com.ferb.design.PhoneTone.onPaper)
            PhoneText(how, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim)
        }
        if (ok) com.ferb.design.components.Tick(14.dp, com.ferb.design.PhoneTone.onPaper)
        else Box(Modifier.size(12.dp, 2.dp).background(com.ferb.design.PhoneTone.onPaperFaint, androidx.compose.foundation.shape.CircleShape))
    }
}

/** MobileScreens.swift ProfileSheet: this phone's own settings, the lock, staying connected, forgetting the Mac. */
@Composable
fun ProfileSheet(
    macName: String,
    pairedSince: String,
    insets: PhoneInsets = PhoneInsets.Lab,
    lockOn: Boolean = true,
    stayConnected: Boolean = true,
    onClose: (() -> Unit)? = {},
    /** The lock switch's change (kb PHN-835); null: the lab's switch, drawn only. */
    onLock: ((Boolean) -> Unit)? = null,
    onStayConnected: ((Boolean) -> Unit)? = null,
    onForget: (() -> Unit)? = null,
    more: (@Composable () -> Unit)? = null,
    /** PHN-801: the connection's row, first (its state as the top bar's badge shows it; its sheet on a tap). */
    connection: (@Composable () -> Unit)? = null,
    /** kb PHN-847: "Lock FERB now", right under the lock switch; nothing in the lab. */
    lockNow: (@Composable () -> Unit)? = null,
) {
    Sheet(title = "This phone", bottomInset = insets.bottom, onDismiss = onClose) {
        SheetTitle("This phone", onClose)
        Column(Modifier.padding(top = 8.dp).outset(14.dp)) {
            if (connection != null) {
                connection()
                Divide()
            }
            CardRow("Fingerprint to open", "Every time FERB opens", leading = { RowIcon(FerbIcons.lock) },
                trailing = { PhoneSwitch(lockOn, onLock, "Fingerprint to open") })
            if (lockNow != null) {
                Divide()
                lockNow()
            }
            Divide()
            CardRow("Stay connected", "Questions arrive while the app is closed", leading = { RowIcon(FerbIcons.bell) },
                trailing = { PhoneSwitch(stayConnected, onStayConnected, "Stay connected") })
            if (more != null) more()
            Divide()
            CardRow("Paired with $macName", "Since $pairedSince", leading = { RowIcon(FerbIcons.laptop) })
            Divide()
            CardRow("Forget this Mac", danger = true, onClick = onForget, leading = { RowIcon(FerbIcons.link, danger = true) })
        }
    }
}

/**
 * Kit+PhoneMore.swift `LinkMark`: the link's mark in a sheet row, on a black round 30 across: a green dot (direct), a
 * green ring with a dot (the owner's relay), a green ring (the shared relay), the white spinner (connecting), an amber
 * "!" (can't reach).
 */
@Composable
fun LinkDisc(mark: com.ferb.design.components.LinkMark) {
    val green = com.ferb.design.Lamp.green
    Box(Modifier.size(30.dp).background(Ink.black, androidx.compose.foundation.shape.CircleShape), contentAlignment = Alignment.Center) {
        val circle = androidx.compose.foundation.shape.CircleShape
        when (mark) {
            com.ferb.design.components.LinkMark.DIRECT -> Box(Modifier.size(12.dp).background(green, circle))
            com.ferb.design.components.LinkMark.OWN_RELAY -> Box(Modifier.size(18.dp).border(2.dp, green, circle), contentAlignment = Alignment.Center) {
                Box(Modifier.size(8.dp).background(green, circle))
            }
            com.ferb.design.components.LinkMark.SHARED_RELAY -> Box(Modifier.size(14.dp).border(2.2.dp, green, circle))
            com.ferb.design.components.LinkMark.CONNECTING -> com.ferb.design.components.Spinner(14.dp, Ink.white)
            com.ferb.design.components.LinkMark.UNREACHABLE -> Box(Modifier.size(18.dp).background(Ink.amber, circle), contentAlignment = Alignment.Center) {
                PhoneText("!", 13f, androidx.compose.ui.text.font.FontWeight.Black, Ink.black)
            }
        }
    }
}

/**
 * The connection's row on the profile page (PHN-801): the link's mark in a black round, the state, the path, and the
 * connection sheet on a tap (Try again, the relay, the Mac tab).
 */
@Composable
fun ConnectionRow(mark: com.ferb.design.components.LinkMark, state: String, path: String?, onClick: (() -> Unit)?) {
    com.ferb.design.components.CardRow(state, path, onClick = onClick, leading = {
        Box(Modifier.size(28.dp).background(Ink.black, androidx.compose.foundation.shape.CircleShape), contentAlignment = Alignment.Center) {
            com.ferb.design.components.LinkMarkView(mark, 9.dp)
        }
    }, trailing = { com.ferb.design.components.Opens() })
}

/**
 * The connection sheet (kb PHN-752; Sheets.swift connectionSheet): the Mac's name as the title; the link's mark beside
 * how it stands and the path (or why it can't connect); on the shared relay the table of what works now; Try again only
 * while the Mac can't be reached, becoming "Trying" once pressed ([trying]); and the way to the Mac tab.
 */
@Composable
fun ConnectionSheet(
    mac: String,
    mark: com.ferb.design.components.LinkMark,
    state: String,
    path: String?,
    relay: RelayCopy?,
    tryAgain: String?,
    onTryAgain: (() -> Unit)?,
    more: String,
    onMore: () -> Unit,
    insets: PhoneInsets = PhoneInsets.Lab,
    onClose: (() -> Unit)? = {},
    trying: String? = null,
) {
    com.ferb.design.components.PaperSheet(mac, insets.bottom, onClose) {
        Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            LinkDisc(mark)
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                PhoneText(state, com.ferb.design.PhoneInk.HEADING, com.ferb.design.PhoneTone.onPaper)
                if (path != null) PhoneText(path, com.ferb.design.PhoneInk.BODY, com.ferb.design.PhoneTone.onPaperDim)
            }
        }
        if (relay != null) RelayTable(relay)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (tryAgain != null) Pill(tryAgain, Modifier.fillMaxWidth(), PillKind.BLACK,
                phase = if (trying != null) com.ferb.design.components.ActionPhase.Working(trying) else com.ferb.design.components.ActionPhase.Idle,
                onClick = onTryAgain)
            Pill(more, Modifier.fillMaxWidth(), PillKind.GREY, height = 48.dp, onClick = onMore)
        }
    }
}
