package com.ferb.app.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.app.UiState
import com.ferb.app.model.Provider
import com.ferb.app.model.SignInStep
import com.ferb.design.FerbIcons
import com.ferb.design.Ink
import com.ferb.design.components.CardRow
import com.ferb.design.components.Divide
import com.ferb.design.components.Opens
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.Sheet as SheetFrame
import com.ferb.design.components.SheetTitle
import com.ferb.design.screens.MacFirstPage
import com.ferb.design.screens.MacFirstWords
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.SignInPage
import com.ferb.design.screens.SignInWords
import com.ferb.design.screens.PaperLineKind
import com.ferb.design.components.ActionPhase
import androidx.compose.ui.platform.LocalContext

/**
 * The sign-in page (kb PHN-827): after the lock, before anything else, while signed out of FERB's account. The button
 * pressed carries the sign-in's progress (the redesign's phone.signin); [signedIn]: held a moment after it finished,
 * the Google button's tick and the line naming the account.
 */
@Composable
internal fun SignIn(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, signedIn: Boolean = false) {
    val a = ui.account
    val waiting = a.step != SignInStep.IDLE || "signin" in ui.busy
    val done = ActionPhase.Done(stringResource(R.string.signin_done))
    SignInPage(
        SignInWords(stringResource(R.string.signin_title), stringResource(R.string.signin_text), stringResource(R.string.signin_google),
            stringResource(R.string.signin_apple), stringResource(R.string.signin_footnote)),
        insets,
        line = when {
            signedIn -> a.account?.email?.let { stringResource(R.string.signin_signed_in_as, it) }
            else -> a.note?.let { noteText(it) }
        },
        lineKind = when {
            signedIn -> PaperLineKind.DONE
            a.note?.res in SIGN_IN_PROBLEMS -> PaperLineKind.PROBLEM
            else -> PaperLineKind.INFO
        },
        google = when {
            signedIn && a.provider != Provider.APPLE -> done
            waiting && a.provider != Provider.APPLE -> ActionPhase.Working(stringResource(R.string.signin_finishing_browser))
            else -> ActionPhase.Idle
        },
        apple = when {
            signedIn && a.provider == Provider.APPLE -> done
            waiting && a.provider == Provider.APPLE -> ActionPhase.Working(stringResource(R.string.signin_finishing_apple))
            else -> ActionPhase.Idle
        },
        onGoogle = { vm.signIn(Provider.GOOGLE) },
        onApple = { vm.signIn(Provider.APPLE) },
    )
}

/** The sign-in lines that say something went wrong (red on the faint wash); the rest are notices in grey. */
private val SIGN_IN_PROBLEMS = setOf(R.string.signin_failed, R.string.signin_unreachable, R.string.signin_not_answering,
    R.string.signin_slow_down, R.string.signin_no_email, R.string.signin_account_conflict)

/**
 * Signed in, no Mac paired yet (kb PHN-841): FERB runs on the Mac, its address opens the site; then pair. "Use another
 * account" signs out at once, nothing being paired to lose (owner kb PHN-842), as "Signing out" with its spinner.
 */
@Composable
internal fun MacFirst(vm: FerbViewModel, ui: UiState, insets: PhoneInsets) {
    val email = ui.account.account?.email.orEmpty()
    val context = LocalContext.current
    val url = stringResource(R.string.mac_app_url)
    MacFirstPage(
        MacFirstWords(stringResource(R.string.macfirst_title), stringResource(R.string.macfirst_text, email), stringResource(R.string.macfirst_site),
            stringResource(R.string.macfirst_pair), stringResource(R.string.signin_signed_in_as, email), stringResource(R.string.account_other)),
        insets,
        signingOut = if (ui.signingOut) stringResource(R.string.account_signing_out_short) else null,
        onPair = { vm.pairNow(true) },
        onSite = { context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url))) },
        onOther = { vm.signOut() },
    )
}

/** "with Google", "with Apple" or both, from the account's providers (the server's words for them). */
@Composable
internal fun providerWords(providers: List<String>): String? {
    val google = "google" in providers
    val apple = "apple" in providers
    return when {
        google && apple -> stringResource(R.string.account_with_both)
        google -> stringResource(R.string.account_with_google)
        apple -> stringResource(R.string.account_with_apple)
        else -> null
    }
}

/** This phone's settings' Account row: who is signed in; a tap opens the account page. */
@Composable
internal fun AccountRow(vm: FerbViewModel, ui: UiState) {
    val a = ui.account.account ?: return
    CardRow(stringResource(R.string.account_signed_in_as, a.email), providerWords(a.providers), leading = { RowIcon(FerbIcons.person) },
        onClick = { vm.show(Sheet.Account) }, trailing = { Opens() })
}

/**
 * The account page (phonemore.sheet.account · Your account, Couldn't check): what the last check said in a grey chip on
 * top, then who is signed in and how, Sign out (its question on a tap) and Delete account…, the rows inside the
 * sheet's own margins.
 */
@Composable
internal fun AccountSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, close: () -> Unit) {
    val a = ui.account.account ?: return
    val busy = "account" in ui.busy
    com.ferb.design.components.PaperSheet(stringResource(R.string.account_title), insets.bottom, close) {
        val line = ui.accountNote?.let { noteText(it) } ?: if (ui.account.checkFailed) stringResource(R.string.account_check_failed) else null
        if (line != null) com.ferb.design.components.PaperChip(line)
        com.ferb.design.components.RowStack(listOf(
            { com.ferb.design.components.WrapRow(stringResource(R.string.account_signed_in_as, a.email), detail = providerWords(a.providers),
                icon = FerbIcons.personCircle, trailing = null) },
            { com.ferb.design.components.WrapRow(stringResource(R.string.account_sign_out), icon = FerbIcons.signOut,
                onClick = if (busy) null else ({ vm.show(Sheet.SignOut) })) },
            { com.ferb.design.components.WrapRow(stringResource(R.string.account_delete), icon = FerbIcons.trash, danger = true,
                onClick = if (busy) null else ({ vm.show(Sheet.DeleteAccount) }), trailing = null) },
        ))
    }
}

/** Sign out's question (phonemore.sheet.account · Sign out?, Signing out): its pill becomes "Signing out". */
@Composable
internal fun SignOutSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets) {
    val back = { vm.show(Sheet.Account) }
    val busy = "account" in ui.busy
    com.ferb.design.components.ConfirmSheet(stringResource(R.string.signout_title), stringResource(R.string.signout_text), stringResource(R.string.signout_yes),
        insets.bottom, back, icon = FerbIcons.signOut, cancel = stringResource(R.string.cancel),
        phase = if (busy) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_signing_out)) else com.ferb.design.components.ActionPhase.Idle) {
        vm.signOut()
    }
}

/**
 * Delete account's question (phonemore.sheet.account · Delete account?, Deleting, Couldn't delete): the server must
 * delete it before anything here goes; a failure is said in red in this sheet, above Delete account to try again.
 */
@Composable
internal fun DeleteAccountSheet(vm: FerbViewModel, ui: UiState, insets: PhoneInsets) {
    val email = ui.account.account?.email ?: return
    val back = { vm.show(Sheet.Account) }
    val busy = "account" in ui.busy
    val haptics = com.ferb.design.components.rememberHaptics()
    val problem = ui.said?.takeIf { it.at == com.ferb.app.SheetSaid.DELETE }?.note
    // an error tap if it fails (the lab's haptic)
    androidx.compose.runtime.LaunchedEffect(problem) { if (problem != null) haptics.error() }
    com.ferb.design.components.ConfirmSheet(stringResource(R.string.delete_title), stringResource(R.string.delete_text, email), stringResource(R.string.delete_yes),
        insets.bottom, back, icon = FerbIcons.trash, cancel = stringResource(R.string.cancel), problem = problem?.let { noteText(it) },
        phase = if (busy) com.ferb.design.components.ActionPhase.Working(stringResource(R.string.sheet_deleting_account)) else com.ferb.design.components.ActionPhase.Idle) {
        vm.deleteAccount()
    }
}
