package com.ferb.app.ui

import androidx.activity.compose.BackHandler
import com.ferb.design.components.backPreview
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.draw.clip
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import com.ferb.design.presenceFade
import com.ferb.app.model.LiveView
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.FerbIcon
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.components.CloseButton
import com.ferb.design.components.LocalOnFerb
import com.ferb.design.components.DarkHead
import com.ferb.design.components.DarkPill
import com.ferb.design.components.DarkWell
import com.ferb.design.components.MarkKind
import com.ferb.design.components.WellWords
import com.ferb.design.screens.TaskMark
import com.ferb.design.components.Spinner
import com.ferb.design.components.StopControls
import com.ferb.design.components.StopStage
import com.ferb.design.components.StopWords
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom

/**
 * Watch live (PHN-454): the task's window on the Mac as FERB.app's preview shows it, full screen, with FERB's line
 * under it and Stop. The frame lives in memory only; screenshots follow the owner's switch as every page does
 * (kb PHN-810; MainActivity's FLAG_SECURE through ScreenGuard) and recent apps are always covered (PHN-15).
 */
@Composable
fun LiveScreen(vm: FerbViewModel, insets: PhoneInsets) {
    val view by vm.live.view.collectAsState()
    val v = view ?: return
    val ui by vm.ui.collectAsState()
    var asking by remember(v.taskId) { mutableStateOf(false) }
    // Back with Stop's question open puts the question away; else the page shrinks toward the edge while the gesture
    // is held and closes when let go (phonemore.android.back · Watch live)
    BackHandler(enabled = asking) { asking = false }
    LivePage(v, insets, modifier = Modifier.backPreview(com.ferb.design.components.BackPreview.SHRINK, enabled = !asking) { vm.closeLive() }, onClose = vm::closeLive, onStop = { asking = false; vm.stop(v.taskId) },
        onAgain = if (v.ended != null) ({ vm.watchAgain() }) else null,
        stage = stopStage(vm, ui, v.taskId, asking), onAsk = { asking = it }, words = stopWords())
}

/**
 * The page itself (drawn from a [LiveView]; the screenshots hold it), the redesign's phonemore.live: the picture in its
 * well (or the wait with the spinner beside its words, or why there is none), FERB's line on two lines under it with
 * the running mark, and Close and Stop. Stop is the soft red on a deep red wash and asks first, in the same words as the
 * task's short view, then says "Stopping" with the spinner.
 */
@Composable
fun LivePage(
    v: LiveView, insets: PhoneInsets, onClose: () -> Unit, onStop: () -> Unit, onAgain: (() -> Unit)?,
    stage: StopStage = StopStage.IDLE, onAsk: ((Boolean) -> Unit)? = null, words: StopWords = StopWords(), modifier: Modifier = Modifier,
) {
    // opened over the page, it rises and fades in, and fades out (kb PHN-623)
    val ended = v.ended
    Column(modifier.presenceFade().fillMaxSize().background(Color.Black).paddingOverBottom(insets, 12.dp, top = insets.top)) {
        DarkHead(stringResource(R.string.live_title), onClose, closeLabel = stringResource(R.string.live_close))
        Spacer(Modifier.weight(1f))
        // the picture's well, 16:10 in the middle of the page; ended or locked, a calm symbol over its words in the same well
        Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).aspectRatio(16f / 10f).clip(RoundedCornerShape(PhoneRadius.inner))
            .background(DarkWell), contentAlignment = Alignment.Center) {
            val frame = v.frame
            when {
                ended != null -> WellWords(noteText(ended), symbol = endedSymbol(ended, v.needsUnlock))
                frame != null -> {
                    val image = remember(frame) { frame.asImageBitmap() }
                    Image(image, v.line ?: stringResource(R.string.live_title), Modifier.fillMaxSize().clip(RoundedCornerShape(PhoneRadius.inner)),
                        contentScale = ContentScale.Fit)
                }
                v.empty != null -> WellWords(v.empty)
                else -> WellWords(stringResource(R.string.live_waiting), spinner = true)
            }
        }
        // FERB's line under the picture with the running mark, on as many lines as it needs (none once it ended)
        val line = v.line.takeIf { ended == null && !it.isNullOrBlank() }
        if (line != null) {
            Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TaskMark(MarkKind.RUNNING, Modifier.padding(top = 1.dp), size = 22.dp)
                PhoneText(line, PhoneInk.BODY, Ink.white.copy(alpha = 0.8f), Modifier.semantics { liveRegion = LiveRegionMode.Polite })
            }
        }
        Spacer(Modifier.weight(1f))
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
                when {
                    // locked: the way on is Unlock with the phone's own mark, then Close (the redesign's "Unlock to watch")
                    ended != null && v.needsUnlock -> {
                        Pill(stringResource(R.string.mac_needs_unlock), kind = PillKind.WHITE, icon = FerbIcons.fingerprint, height = 48.dp, onClick = onAgain)
                        DarkPill(stringResource(R.string.live_close), onClick = onClose)
                    }
                    ended != null -> {
                        Pill(stringResource(R.string.live_again), kind = PillKind.WHITE, icon = FerbIcons.eye, height = 48.dp, onClick = onAgain)
                        DarkPill(stringResource(R.string.live_close), onClick = onClose)
                    }
                    else -> StopControls(words, stage, onAsk, onStop, onDark = true) {
                        DarkPill(stringResource(R.string.live_close), Modifier.weight(1f), onClick = onClose)
                    }
                }
            }
        }
    }
}

/** Each way Watch live ends has its own calm symbol (phonemore.live): stopped, locked, the shared relay, out of reach. */
internal fun endedSymbol(note: com.ferb.app.Note, locked: Boolean): androidx.compose.ui.graphics.vector.ImageVector = when {
    locked || note.res == R.string.live_needs_unlock || note.res == R.string.err_needs_unlock -> FerbIcons.fingerprint
    note.res == R.string.not_on_shared_relay || note.res == R.string.err_needs_better_path -> FerbIcons.cloud
    note.res == R.string.err_offline -> FerbIcons.wifiOff
    else -> FerbIcons.pauseCircle
}
