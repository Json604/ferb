package com.ferb.app.ui

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.Sheet
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.VideocamOff
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import com.ferb.design.FerbIcons
import com.ferb.design.Ink
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.QrFrame
import com.ferb.design.screens.PaperLine
import com.ferb.design.screens.PaperLineKind
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.unavailable
import com.ferb.design.screens.paddingOverBottom
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import zxingcpp.BarcodeReader

/**
 * The pairing code's scanner (kb PHN-447): CameraX's preview and analysis with zxing-cpp's reader, QR codes only,
 * normal and light-on-dark; no Google Play services and no ML Kit. The camera is asked for here, in context, and
 * only frames go to the reader: nothing is recorded or kept. The first FERB code read pairs (on the paired app: Update
 * fingerprint's code, [FerbViewModel.codeRead]); "Type code" is the way without the camera. [found]: a code was read
 * and the pairing it started is under way (the redesign's phone.scan "Code read"); [update]: the code is Update
 * fingerprint's, on the paired app.
 */
@Composable
fun Scanner(vm: FerbViewModel, insets: PhoneInsets, found: Boolean = false, update: Boolean = false, onFound: () -> Unit = {}, close: () -> Unit) {
    val context = LocalContext.current
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    var allowed by remember { mutableStateOf(context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var denied by remember { mutableStateOf(false) }
    var asking by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> asking = false; allowed = ok; denied = !ok }
    // the camera he said no to is turned on in Android's page for FERB; back from it, the scanner reads it again (APP-1165)
    val settings = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        allowed = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        denied = !allowed
    }
    ScannerPage(
        insets,
        camera = when {
            !hasCamera -> CameraAccess.NONE
            found -> CameraAccess.FOUND
            allowed -> CameraAccess.ALLOWED
            denied -> CameraAccess.DENIED
            asking -> CameraAccess.ASKING
            else -> CameraAccess.NOT_ASKED
        },
        update = update,
        onAllow = { asking = true; runCatching { ask.launch(Manifest.permission.CAMERA) }.onFailure { asking = false } },
        onOpenSettings = {
            settings.launch(android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                android.net.Uri.fromParts("package", context.packageName, null)))
        },
        onTypeCode = { vm.show(Sheet.TypeCode) },
        onCancel = close,
    ) { CameraPreview { code -> onFound(); vm.codeRead(code) } }
}

/** Where the camera stands for FERB on this page: [FOUND] a code was just read; [NONE] the phone has no camera. */
enum class CameraAccess { ALLOWED, NOT_ASKED, ASKING, DENIED, NONE, FOUND }

/**
 * The scanner page as it is drawn (stateless, for the screenshots; the redesign's phone.scan): at the top a white
 * card holding the camera's well ([preview], kb PHN-618) or why there is no picture, and the line under it; at the
 * foot the white card with "Scan the code" (on the paired app with where the Mac's code is), the camera's own way on
 * (Allow the camera, Open Settings once he said no, Type code without a camera), then Type code and Cancel side by
 * side, faded the moment a code is read. The iPhone draws the same page (kb PHN-619).
 */
@Composable
fun ScannerPage(
    insets: PhoneInsets,
    camera: CameraAccess,
    onAllow: () -> Unit,
    onTypeCode: () -> Unit,
    onCancel: () -> Unit,
    onOpenSettings: () -> Unit = {},
    update: Boolean = false,
    preview: @Composable () -> Unit,
) {
    val live = camera == CameraAccess.ALLOWED || camera == CameraAccess.FOUND
    val read = camera == CameraAccess.FOUND
    Column(Modifier.fillMaxSize()) {
        QrFrame(
            Modifier.padding(start = 16.dp, end = 16.dp, top = 20.dp),
            found = read,
            explain = when (camera) {
                CameraAccess.DENIED -> Icons.Rounded.VideocamOff to stringResource(R.string.scan_denied)
                CameraAccess.NONE -> Icons.Rounded.VideocamOff to stringResource(R.string.scan_none)
                CameraAccess.NOT_ASKED, CameraAccess.ASKING -> Icons.Rounded.PhotoCamera to stringResource(R.string.scan_camera_why)
                else -> null
            },
            line = when (camera) {
                CameraAccess.ALLOWED -> ({ PhoneText(stringResource(R.string.scan_hint), PhoneInk.NOTE, PhoneTone.onPaperDim) })
                CameraAccess.FOUND -> ({ PaperLine(stringResource(R.string.scan_got_it), PaperLineKind.WORKING) })
                else -> null
            },
            preview = if (live) preview else ({}),
        )
        Spacer(Modifier.weight(1f).heightIn(min = 12.dp))
        Column(
            Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp).fillMaxWidth()
                .background(PhoneTone.paper, RoundedCornerShape(PhoneRadius.card)).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                PhoneText(stringResource(R.string.scan_title), PhoneInk.HEADING, Ink.black, Modifier.semantics { heading() })
                if (update) PhoneText(stringResource(R.string.scan_update_line), PhoneInk.NOTE, PhoneTone.onPaperDim)
            }
            when (camera) {
                CameraAccess.NOT_ASKED, CameraAccess.ASKING -> Pill(stringResource(R.string.scan_allow), icon = FerbIcons.qrScan,
                    phase = if (camera == CameraAccess.ASKING) ActionPhase.Working(stringResource(R.string.scan_asking)) else ActionPhase.Idle,
                    onClick = if (camera == CameraAccess.ASKING) null else onAllow)
                // said no: Android asks no more, so its page for FERB is where the camera goes back on (APP-1165)
                CameraAccess.DENIED -> Pill(stringResource(R.string.cant_notify_open_settings), Modifier.testTag("scan-open-settings"),
                    icon = Icons.AutoMirrored.Rounded.OpenInNew, onClick = onOpenSettings)
                CameraAccess.NONE -> Pill(stringResource(R.string.scan_type_code), icon = FerbIcons.keyboard, onClick = onTypeCode)
                else -> Unit
            }
            Row(Modifier.fillMaxWidth().unavailable(read), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (camera != CameraAccess.NONE) {
                    Pill(stringResource(R.string.scan_type_code), Modifier.weight(1f), PillKind.GREY, icon = FerbIcons.keyboard, height = 48.dp,
                        onClick = if (read) null else onTypeCode)
                }
                Pill(stringResource(R.string.cancel), Modifier.weight(1f), PillKind.GREY, height = 48.dp, onClick = if (read) null else onCancel)
            }
        }
    }
}

/** The camera's preview with the reader on its frames; [found] gets the first FERB code once. */
@Composable
private fun CameraPreview(found: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val done = remember { AtomicBoolean(false) }
    val worker = remember { Executors.newSingleThreadExecutor() }
    val reader = remember {
        BarcodeReader().apply {
            options.formats = setOf(BarcodeReader.Format.QR_CODE)
            options.tryInvert = true
            options.tryRotate = true
        }
    }
    DisposableEffect(Unit) { onDispose { worker.shutdown() } }
    AndroidView(
        factory = { c ->
            // TextureView, not SurfaceView (kb PHN-618): a SurfaceView is its own window layer that Compose can't clip
            // or move, so on a phone the picture showed as a rectangle of its own size beside the frame's rounded well.
            // A TextureView draws inside the app's own frame, so the well's clip and every placement apply to it.
            val view = PreviewView(c).apply {
                implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                scaleType = PreviewView.ScaleType.FILL_CENTER
                setBackgroundColor(android.graphics.Color.BLACK)
            }
            val future = ProcessCameraProvider.getInstance(c)
            future.addListener({
                val provider = future.get()
                val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
                val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
                analysis.setAnalyzer(worker) { image ->
                    image.use {
                        if (done.get()) return@use
                        val text = runCatching { reader.read(it) }.getOrNull()?.firstOrNull { r -> r.text?.startsWith("FERB-", ignoreCase = true) == true || r.text?.contains("ferb", ignoreCase = true) == true }?.text
                        if (text != null && done.compareAndSet(false, true)) view.post { found(text) }
                    }
                }
                provider.unbindAll()
                runCatching { provider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis) }
            }, context.mainExecutor)
            view
        },
        modifier = Modifier.fillMaxSize().clipToBounds(),
        onRelease = { runCatching { ProcessCameraProvider.getInstance(context).get().unbindAll() } },
    )
}
