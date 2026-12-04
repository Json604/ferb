package com.ferb.design.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.Ink
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneTone
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.LinkKind
import com.ferb.design.components.LinkPicture
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.SignInButton
import com.ferb.design.components.SignInProvider
import com.ferb.design.components.pressable

// FERB's account on the phone (kb PHN-839, PHN-841), as the redesign's phone.signin and phone.macfirst draw it: the gate
// pages' sky hero or link picture over the white card at the foot. Stateless: the app passes its words.

/** What the sign-in page says: its title and line, the two ways in, the footnote. */
class SignInWords(val title: String, val text: String, val google: String, val apple: String, val footnote: String)

/**
 * The sign-in page (Account.swift signInPage): FERB's mark and "Welcome to FERB" on the sky, where they stay whatever
 * the card says; the card holds the line, what happened last ([line] and its [lineKind]: a notice in grey, a problem in
 * red on a faint red wash, the result with its tick), the two ways in and the footnote. The button pressed becomes its
 * own progress ([google], [apple]) and the other fades and stops taking taps.
 */
@Composable
fun SignInPage(
    words: SignInWords,
    insets: PhoneInsets = PhoneInsets.Lab,
    line: String? = null,
    lineKind: PaperLineKind = PaperLineKind.INFO,
    google: ActionPhase = ActionPhase.Idle,
    apple: ActionPhase = ActionPhase.Idle,
    onGoogle: (() -> Unit)? = {},
    onApple: (() -> Unit)? = {},
) {
    val googleBusy = google != ActionPhase.Idle
    val appleBusy = apple != ActionPhase.Idle
    GatePage(insets, hero = { SkyHero(words.title) }) {
        PhoneText(words.text, PhoneInk.BODY, PhoneTone.onPaperDim)
        if (line != null) PaperLine(line, lineKind)
        // the lab's plain marks in the button's ink (the redesign's phone.signin, APP-1192)
        SignInButton(SignInProvider.GOOGLE, words.google, Modifier.unavailable(appleBusy), phase = google,
            onClick = if (googleBusy || appleBusy) null else onGoogle)
        SignInButton(SignInProvider.APPLE, words.apple, Modifier.unavailable(googleBusy), phase = apple,
            onClick = if (googleBusy || appleBusy) null else onApple)
        PhoneText(words.footnote, PhoneInk.CAPTION, PhoneTone.onPaperFaint)
    }
}

/** What the phone-first page says (its text already names the account's e-mail); [other]: "Use another account". */
class MacFirstWords(val title: String, val text: String, val site: String, val pair: String, val signedInAs: String, val other: String)

/**
 * Signed in with no Mac paired yet (Account.swift macFirstPage; kb PHN-841): FERB runs on the Mac. The Mac app's
 * address is a row that opens the site ([onSite]), then the way on to pairing; under a line, who is signed in and
 * "Use another account", a grey pill that becomes "Signing out" with its spinner while the pair button fades
 * ([signingOut]: its words).
 */
@Composable
fun MacFirstPage(
    words: MacFirstWords,
    insets: PhoneInsets = PhoneInsets.Lab,
    signingOut: String? = null,
    onPair: (() -> Unit)? = {},
    onSite: (() -> Unit)? = {},
    onOther: (() -> Unit)? = {},
) {
    val waiting = signingOut != null
    GatePage(insets, hero = { LinkPicture(LinkKind.SEARCH, modifier = Modifier.padding(top = 72.dp), status = "Not paired yet") }) {
        PhoneText(words.title, PhoneInk.HEADING, Ink.black, Modifier.semantics { heading() })
        PhoneText(words.text, PhoneInk.BODY, PhoneTone.onPaperDim)
        Row(
            Modifier.fillMaxWidth().pressable(onSite, label = words.site).heightIn(min = 48.dp).background(PhoneTone.paperFill, CircleShape)
                .padding(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            FerbIcon(FerbIcons.laptop, 15f, Ink.black)
            PhoneText(words.site, PhoneInk.STRONG, Ink.black, Modifier.weight(1f))
            FerbIcon(Icons.Rounded.NorthEast, 13f, PhoneTone.onPaperDim)
        }
        Pill(words.pair, Modifier.unavailable(waiting), onClick = if (waiting) null else onPair)
        Box(Modifier.fillMaxWidth().padding(top = 2.dp).height(1.dp).background(PhoneTone.paperLine))
        PhoneText(words.signedInAs, PhoneInk.NOTE, PhoneTone.onPaperDim)
        Pill(words.other, kind = PillKind.GREY, height = 44.dp, onClick = if (waiting) null else onOther,
            phase = if (signingOut != null) ActionPhase.Working(signingOut) else ActionPhase.Idle)
    }
}
