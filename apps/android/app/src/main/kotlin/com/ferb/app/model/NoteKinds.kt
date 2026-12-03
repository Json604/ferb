package com.ferb.app.model

import com.ferb.app.R

/**
 * What kind of thing a note says, for its mark in the one toast (the redesign's phonechat.toasts: a green tick when
 * something is done, a red dot for a problem, none for plain information). The kind is the app's own word for its own
 * line, chosen by the line (never by reading what the Mac said); the iPhone keeps the same list by the same names.
 */
enum class NoteKind { PLAIN, DONE, PROBLEM }

object NoteKinds {
    val done: Set<Int> = setOf(
        R.string.fingerprint_done, R.string.keys_registered, R.string.profile_lock_off_note, R.string.stop_all_done, R.string.stop_all_stopped,
        R.string.stopped,
    )

    val problem: Set<Int> = setOf(
        R.string.account_delete_failed, R.string.err_app_older, R.string.err_mac_older, R.string.err_mac_said, R.string.err_offline,
        R.string.err_other, R.string.err_failed, R.string.err_try_again, R.string.files_folder_unreadable, R.string.files_unreadable, R.string.forget_mac_kept,
        R.string.fingerprint_none, R.string.pair_already, R.string.pair_busy, R.string.pair_denied, R.string.pair_expired, R.string.pair_limit,
        R.string.pair_needs_internet, R.string.pair_unreachable, R.string.pair_wrong_code, R.string.send_files_gone, R.string.set_days_invalid,
        R.string.signin_account_conflict, R.string.signin_failed, R.string.signin_no_email, R.string.signin_not_answering,
        R.string.signin_slow_down, R.string.signin_unreachable, R.string.signout_unreachable, R.string.terminal_input_lost,
        R.string.voice_unavailable,
    )

    /** The kind of a note's line (its own string; a note wrapping another is the outer line's). */
    fun of(res: Int): NoteKind = when (res) {
        in done -> NoteKind.DONE
        in problem -> NoteKind.PROBLEM
        else -> NoteKind.PLAIN
    }
}
