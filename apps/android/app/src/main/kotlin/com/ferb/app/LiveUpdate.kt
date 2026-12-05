package com.ferb.app

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.ferb.core.Outcome
import com.ferb.app.model.RunningModel
import com.ferb.mobile.Item
import com.ferb.mobile.LinkPhase
import com.ferb.core.PhoneState
import com.ferb.mobile.PhoneStatus
import com.ferb.mobile.TranscriptView
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * A running task outside the app (the redesign's re.phone.android, APP-1192): Android's ongoing Live Update in the shade
 * with the task's name, its live line, a segmented bar with one segment per step and Stop; promoted on Android 16, whose
 * status-bar chip then says "2 of 4", or "Answer" while a question of FERB's waits. Below Android 16 it is the same
 * ongoing notification with a plain bar and no chip. On the lock screen only its public version shows: "FERB is
 * working" and the count, never the words (PHN-422).
 *
 * It is drawn from what the phone already reads while FERB runs on it (the Mac's status and, unlocked, the chat's live
 * view: [Notifier.look]); with the app closed it is not kept current until the closed-app push (stage 5, PHN-421).
 */
object LiveUpdate {
    /** One running task as the Live Update shows it: [done] of [total] steps (none known: no bar); [asking]: it waits on him. */
    data class Task(val taskId: String, val title: String, val line: String, val done: Int, val total: Int, val asking: Boolean)

    /**
     * The tasks the work row shows as running ([RunningModel.of]: the chat's live view, and the Mac's status for the ones
     * started elsewhere), with the checklist's count where the chat holds it (the same count the chat draws, APP-1159).
     * Paused tasks are not working and get none.
     */
    fun tasks(view: TranscriptView?, status: PhoneStatus?, shown: com.ferb.mobile.ActivityShown? = null): List<Task> {
        // the library's one reading of what runs outside the app (contract e3 §5, the same for both phones): its count and
        // live line where the phone follows the task; a paused task (the chat's live view says so) still gets none
        if (shown != null) {
            val paused = RunningModel.of(view, status)?.tasks.orEmpty().filter { it.paused }.mapNotNullTo(HashSet()) { it.taskId }
            return shown.running.filter { it.taskId !in paused }.map { r ->
                Task(r.taskId, r.name, r.line.orEmpty(), (r.done ?: 0u).toInt(), (r.total ?: 0u).toInt(), shown.asks.any { it.taskId == r.taskId })
            }
        }
        val run = RunningModel.of(view, status) ?: return emptyList()
        val turns = view?.items.orEmpty().mapNotNull { (it as? Item.Turn)?.turn }.associateBy { it.entry }
        val live = view?.live.orEmpty().associateBy { it.entry }
        return run.tasks.mapNotNull { r ->
            val id = r.taskId ?: return@mapNotNull null
            if (r.paused) return@mapNotNull null
            val c = turns[r.entry]?.checklist
            val rows = live[r.entry]?.checklist.orEmpty().associateBy { it.id }
            val done = c?.steps?.count { s -> (rows[s.id]?.kind ?: c.ended[s.id]) == "done" } ?: 0
            Task(id, r.title, r.line, done, c?.steps?.size ?: 0, r.waiting)
        }
    }

    private val shown = HashSet<String>()

    /** Posts (or updates, quietly) one Live Update per running task, and takes away the ones that ended. */
    fun post(context: Context, tasks: List<Task>) {
        val nm = context.getSystemService(NotificationManager::class.java)
        val now = tasks.mapTo(HashSet()) { it.taskId }
        for (gone in shown - now) nm.cancel(TAG, gone.hashCode())
        shown.retainAll(now)
        if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        for (t in tasks) {
            nm.notify(TAG, t.taskId.hashCode(), build(context, t))
            shown += t.taskId
        }
    }

    /** Every Live Update away (the app locked or signed out, or nothing runs). */
    fun clear(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        for (id in shown) nm.cancel(TAG, id.hashCode())
        shown.clear()
    }

    internal fun build(context: Context, t: Task): Notification {
        val count = if (t.total > 0) context.getString(R.string.live_update_count, t.done.coerceAtMost(t.total), t.total) else null
        val open = PendingIntent.getActivity(context, "live:${t.taskId}".hashCode(),
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        // Stop needs no unlock: a locked connection may stop FERB (PHN-125)
        val stop = PendingIntent.getBroadcast(context, "stop:${t.taskId}".hashCode(),
            Intent(context, StopReceiver::class.java).setAction(StopReceiver.ACTION).putExtra(StopReceiver.TASK, t.taskId),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val public = Notification.Builder(context, Notifier.CH_LIVE).setSmallIcon(R.drawable.ic_stat_ferb).setColor(Notifier.MARK_TILE)
            .setContentTitle(context.getString(R.string.live_update_public))
            .apply { if (count != null) setContentText(count) }
            .build()
        val b = Notification.Builder(context, Notifier.CH_LIVE)
            .setSmallIcon(R.drawable.ic_stat_ferb).setColor(Notifier.MARK_TILE)
            .setContentTitle(t.title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, context.getString(R.string.live_stop), stop).build())
        if (t.line.isNotEmpty()) b.setContentText(t.line)
        if (android.os.Build.VERSION.SDK_INT >= 36) {
            // Android 16's promoted progress: one segment per step, and the chip's words ("2 of 4", or Answer)
            if (t.total > 0) {
                b.setStyle(Notification.ProgressStyle()
                    .setProgressSegments(List(t.total) { Notification.ProgressStyle.Segment(1) })
                    .setProgress(t.done.coerceAtMost(t.total))
                    .setStyledByProgress(true))
            }
            // the promoted chip came in Android 16's first update (36.1), not 16 itself: calling it on a 36.0 phone
            // crashed the app at every Live Update (live, a moto g85 on 36.0, 2026-12-05)
            if (android.os.Build.VERSION.SDK_INT_FULL >= android.os.Build.VERSION_CODES_FULL.BAKLAVA_1) {
                b.setRequestPromotedOngoing(true)
                (if (t.asking) context.getString(R.string.live_update_answer) else count)?.let { b.setShortCriticalText(it) }
            } else {
                count?.let { b.setSubText(it) }
            }
        } else {
            if (t.total > 0) b.setProgress(t.total, t.done.coerceAtMost(t.total), false)
            count?.let { b.setSubText(it) }
        }
        return b.build()
    }

    const val TAG = "live_update"
}

/** Stop from a Live Update (PHN-125: allowed while locked): that one task, through the same stop the app's Stop calls. */
class StopReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        val id = intent.getStringExtra(TASK) ?: return
        val app = context.applicationContext as FerbApplication
        val pending = goAsync()
        app.scope.launch {
            try {
                withTimeoutOrNull(8_000) {
                    app.phone.state.first { it is PhoneState.Open }
                    app.phone.link.first { it?.phase == LinkPhase.ONLINE }
                }
                if (app.api.stop(listOf(id)) is Outcome.Ok) {
                    context.getSystemService(NotificationManager::class.java).cancel(LiveUpdate.TAG, id.hashCode())
                }
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION = "com.ferb.app.STOP_TASK"
        const val TASK = "task_id"
    }
}
