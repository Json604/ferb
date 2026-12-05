package com.ferb.app

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import com.ferb.app.model.NotWaiting
import com.ferb.core.linkCode
import com.ferb.app.model.Questions
import com.ferb.core.Outcome
import com.ferb.core.PhoneState
import com.ferb.mobile.AnswerInput
import com.ferb.mobile.FerbException
import com.ferb.mobile.LinkPhase
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Stay connected (PHN-421): a foreground service that keeps the link up while the app is not on screen, so FERB's
 * questions, replies and finished tasks reach the phone as notifications. It holds no loop of its own: the link's
 * events drive everything (battery: no polling). With it on, the link survives the app being swiped away; with it
 * off, the link closes when the app leaves the screen and nothing arrives until it is opened again.
 *
 * Type remoteMessaging (Android 14+): it carries FERB's messages between the owner's Mac and this phone. dataSync was
 * not taken (Android 15 stops it after 6 hours a day), connectedDevice needs extra permissions and names hardware
 * peripherals, specialUse needs a store's review of a free-text reason. kb PHN-501.
 */
class StayConnectedService : Service() {
    override fun onCreate() {
        super.onCreate()
        val app = application as FerbApplication
        app.notifier.channels()
        val tap = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val note = Notification.Builder(this, Notifier.CH_STAY)
            .setSmallIcon(R.drawable.ic_stat_ferb).setColor(Notifier.MARK_TILE)
            .setContentTitle(getString(R.string.stay_title))
            .setContentText(getString(R.string.stay_text))
            .setOngoing(true)
            .setContentIntent(tap)
            // the line in the shade can be dealt with where it is (phonemore.android.stay · The ongoing notice)
            .addAction(Notification.Action.Builder(null, getString(R.string.stay_turn_off),
                PendingIntent.getBroadcast(this, 0, Intent(this, StayOffReceiver::class.java), PendingIntent.FLAG_IMMUTABLE)).build())
            // shown at once: the owner just turned it on (Android defers a new service's line up to 10 s otherwise)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
        startForeground(ID, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING)
        running = true
        app.signals.stayConnected = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

    override fun onDestroy() {
        running = false
        (application as FerbApplication).signals.stayConnected = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ID = 1
        @Volatile var running = false
            private set

        /** Turned on or off from the app on screen (a foreground service may only be started from there). */
        fun set(context: Context, on: Boolean) {
            val i = Intent(context, StayConnectedService::class.java)
            if (on) context.startForegroundService(i) else context.stopService(i)
        }
    }
}

/** The ongoing notice's Turn off: Stay connected off, as the switch in This phone turns it off. */
class StayOffReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as FerbApplication
        app.prefs.stayConnected = false
        StayConnectedService.set(context, false)
    }
}

/** After an update of the app, Stay connected comes back by itself if it was on (no permission needed for this). */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val app = context.applicationContext as FerbApplication
        if (app.prefs.stayConnected) runCatching { StayConnectedService.set(context, true) }
    }
}

/**
 * An answer given in a notification (PHN-415, PHN-417): sent at once, never queued, with no prompt of FERB's own (a
 * routine Yes, an ordinary answer and a plain No need no fingerprint, PHN-470). Every answer but a plain No needs the
 * phone unlocked (kb PHN-854): its button asks for the unlock first, and one that reaches here while the phone is
 * locked (Android 11 has no such button) is not sent: the notification says to unlock and answer in FERB. When the Mac
 * says this one needs the phone's own proof, the notification says so and a tap opens the question in the app, where
 * the fingerprint is asked (PHN-13).
 */
class AnswerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(ID) ?: return
        val choice = intent.getIntExtra(CHOICE, -1)
        val typed = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(TEXT)?.toString()?.trim().orEmpty()
        val app = context.applicationContext as FerbApplication
        val pending = goAsync()
        app.scope.launch {
            try {
                // a process started for this answer opens the phone first (bounded: a receiver has seconds)
                withTimeoutOrNull(8_000) {
                    app.phone.state.first { it is PhoneState.Open }
                    app.phone.link.first { it?.phase == LinkPhase.ONLINE }
                }
                // the question as the chat holds it, else as the Mac's status gives it (a locked app reads no chat)
                val status = app.api.lastStatus() ?: (app.api.status() as? Outcome.Ok)?.value
                val view = (app.api.transcript() as? Outcome.Ok)?.value
                val fromChat = view?.questions?.firstOrNull { it.approvalId == id && it.open }?.let(Questions::parse)
                // one the Mac already said no longer waits is not answered again (kb PHN-108)
                val closed = id in NotWaiting.still(app.prefs.notWaiting, view?.questions, status)
                val q = Questions.merged(listOfNotNull(fromChat), status).firstOrNull { it.approvalId == id }?.takeIf { !closed }
                if (q == null || q.hidden) { app.notifier.answered(id, context.getString(R.string.question_gone), false); return@launch }
                // a button is only on a routine question; one that needs the phone's proof is answered in the app
                if (!q.routine) { app.notifier.answered(id, context.getString(R.string.n_needs_fingerprint_text), true); return@launch }
                val input: AnswerInput = when {
                    choice == UNTIL_BACK -> if (q.untilBack) AnswerInput.UntilBack else return@launch
                    choice >= 0 -> q.choices.getOrNull(choice)?.input ?: return@launch
                    typed.isNotEmpty() -> AnswerInput.Words(typed)
                    else -> return@launch
                }
                val keyguard = context.getSystemService(android.app.KeyguardManager::class.java)
                if (!plainNo(input) && keyguard?.isDeviceLocked != false) {
                    app.notifier.answered(id, context.getString(R.string.n_needs_unlock), true)
                    return@launch
                }
                // a typed answer says it is on its way in the shade until the Mac has it (re.phone.android)
                app.notifier.sending(id, typed = input is AnswerInput.Words)
                when (val r = app.api.answer(id, input, null)) {
                    is Outcome.Ok -> app.notifier.answered(id, null, false)
                    is Outcome.Failed -> {
                        val e = r.error
                        // the Mac says it no longer waits: its notification goes and it stays closed (kb PHN-108)
                        if (e.linkCode == NotWaiting.CODE) {
                            app.prefs.notWaiting = NotWaiting.close(app.prefs.notWaiting, id, view?.questions)
                            app.notifier.answered(id, null, false)
                            return@launch
                        }
                        // "until I'm back" needs the app opened (its unlock), not a fingerprint: said so
                        if (e is FerbException.NeedsUnlock && input is AnswerInput.UntilBack) app.notifier.answered(id, context.getString(R.string.n_until_back_open), false)
                        else if (e is FerbException.NeedsUnlock) app.notifier.answered(id, context.getString(R.string.n_needs_fingerprint_text), true)
                        // the same button's answer again from here, where trying again may work (APP-1165)
                        else app.notifier.answered(id, FerbViewModel.errorNote(e).let { n -> context.getString(n.res, n.words.orEmpty()) }, false,
                            again = choice.takeIf { (it >= 0 || it == UNTIL_BACK) && tryAgainFits(e) })
                    }
                }
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION = "com.ferb.app.ANSWER"
        const val ID = "approval_id"
        const val CHOICE = "choice"
        const val TEXT = "answer"

        /** The notification's "Yes, until I'm back at my Mac" (not an index into the question's choices). */
        const val UNTIL_BACK = -2

        /** The gateway's plain No: the one answer a locked phone may give from a notification (kb PHN-854, PHN-470). */
        fun plainNo(input: AnswerInput): Boolean = input is AnswerInput.Approve && !input.granted

        /**
         * Whether the same tap may go through if made again (APP-1165): the Mac out of reach, or the phone's own failure;
         * never the Mac's refusal, which a second tap gets again.
         */
        fun tryAgainFits(e: FerbException): Boolean = FerbViewModel.errorNote(e).res.let { it == R.string.err_offline || it == R.string.err_failed }
    }
}

/**
 * Lock my Mac and It's fine from the insomnia notice (APP-983): sent at once, never queued, with no prompt (both are
 * plain calls the Mac takes while the phone is locked: they only take something away or say he saw it). Show me opens
 * the app instead (its unlock, then the camera view). What stopped one is said in the notification (PHN-302).
 */
class InsomniaReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(NOTICE) ?: return
        val action = intent.action ?: return
        if (action != LOCK && action != FINE) return
        // Lock my Mac from a warning (the cover is down), not from a notice
        val warning = intent.getBooleanExtra(WARNING, false)
        val app = context.applicationContext as FerbApplication
        val pending = goAsync()
        app.scope.launch {
            try {
                // a process started for this answer opens the phone first (bounded: a receiver has seconds)
                withTimeoutOrNull(8_000) {
                    app.phone.state.first { it is PhoneState.Open }
                    app.phone.link.first { it?.phase == LinkPhase.ONLINE }
                }
                val r = if (action == LOCK) app.api.lockMac() else app.api.dismissInsomniaNotice(id)
                when (r) {
                    is Outcome.Ok -> app.notifier.insomniaAnswered(id, null, warning)
                    // what stopped it, with Try again where the same tap may go through (APP-1165)
                    is Outcome.Failed -> app.notifier.insomniaAnswered(id,
                        FerbViewModel.errorNote(r.error).let { n -> context.getString(n.res, n.words.orEmpty()) }, warning,
                        again = action.takeIf { AnswerReceiver.tryAgainFits(r.error) })
                }
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val LOCK = "com.ferb.app.INSOMNIA_LOCK"
        const val FINE = "com.ferb.app.INSOMNIA_FINE"
        const val NOTICE = "notice_id"
        const val WARNING = "warning"
    }
}
