package com.ferb.app.ui

import androidx.activity.compose.BackHandler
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
import com.ferb.design.components.RunningArc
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
    BackHandler { if (asking) asking = false else vm.closeLive() }
    LivePage(v, insets, onClose = vm::closeLive, onStop = { asking = false; vm.stop(v.taskId) },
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
    stage: StopStage = StopStage.IDLE, onAsk: ((Boolean) -> Unit)? = null, words: StopWords = StopWords(),
) {
    // opened over the page, it rises and fades in, and fades out (kb PHN-623)
    Column(Modifier.presenceFade().fillMaxSize().background(Color.Black).paddingOverBottom(insets, 12.dp, top = insets.top + 8.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            PhoneText(stringResource(R.string.live_title), PhoneInk.HEADING, Ink.white, Modifier.weight(1f).semantics { heading() })
            CloseButton(onClose)
        }
        Spacer(Modifier.weight(1f))
        Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).aspectRatio(16f / 10f).clip(RoundedCornerShape(PhoneRadius.inner))
            .background(PhoneTone.ferbFill), contentAlignment = Alignment.Center) {
            val frame = v.frame
            if (frame != null) {
                val image = remember(frame) { frame.asImageBitmap() }
                Image(image, v.line ?: stringResource(R.string.live_title), Modifier.fillMaxSize().padding(6.dp).clip(RoundedCornerShape(PhoneRadius.inner - 6.dp)),
                    contentScale = ContentScale.Fit)
            } else {
                val ended = v.ended?.let { noteText(it) } ?: v.empty
                val text = ended ?: stringResource(R.string.live_waiting)
                Column(Modifier.padding(horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (ended != null) FerbIcon(FerbIcons.desktop, 26f, PhoneTone.onFerbDim)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        PhoneText(text, PhoneInk.BODY, PhoneTone.onFerbDim, Modifier.weight(1f, fill = false).semantics { liveRegion = LiveRegionMode.Polite },
                            align = androidx.compose.ui.text.style.TextAlign.Center)
                        if (ended == null) Spinner(13.dp, PhoneTone.onFerbDim)
                    }
                }
            }
        }
        val line = if (v.frame != null) v.ended?.let { noteText(it) } ?: v.line else v.line.takeIf { v.ended == null }
        if (line != null) {
            Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (v.ended == null) RunningArc(22.dp, PhoneTone.amber, Modifier.padding(top = 1.dp))
                PhoneText(line, PhoneInk.BODY, Ink.white.copy(alpha = 0.8f), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, maxLines = 2)
            }
        }
        Spacer(Modifier.weight(1f))
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (onAgain != null) {
                Pill(stringResource(R.string.live_again), kind = PillKind.WHITE, icon = FerbIcons.eye, height = 48.dp, onClick = onAgain)
                androidx.compose.runtime.CompositionLocalProvider(LocalOnFerb provides true) {
                    Pill(stringResource(R.string.live_close), kind = PillKind.GREY, height = 48.dp, onClick = onClose)
                }
            } else {
                StopControls(words, stage, onAsk, onStop, onDark = true) {
                    Pill(stringResource(R.string.live_close), Modifier.weight(1f), PillKind.GREY, height = 48.dp, onClick = onClose)
                }
            }
        }
    }
}
