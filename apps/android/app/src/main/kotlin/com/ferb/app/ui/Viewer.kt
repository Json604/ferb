package com.ferb.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.model.Phase
import com.ferb.app.model.Transfer
import com.ferb.app.model.ViewKind
import com.ferb.app.model.ViewerState
import com.ferb.app.model.Viewing
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Motion
import com.ferb.design.PhoneInk
import com.ferb.design.PhoneRadius
import com.ferb.design.PhoneTone
import com.ferb.design.components.ActionPhase
import com.ferb.design.components.FileIcon
import com.ferb.design.components.MeasuredBar
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Spinner
import com.ferb.design.components.VerbLook
import com.ferb.design.components.VerbPill
import com.ferb.design.components.pressable
import com.ferb.design.glass.panelShadow
import com.ferb.design.rememberReducedMotion
import java.io.File
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

// The chat's viewer (the owner, 2026-12-05: "i want a smooth curved box on teh chat view only, whatever size the chat is
// - inside it. not this another shit. the smae viewer in phone apps too ... i wanna see evey sent/attached all"). A
// thing tapped in the chat opens in one rounded black box laid over the chat's own area, never a new screen or another
// app: pictures zoom, videos play, PDFs page, text reads; anything else says its name and size with Open with. It closes
// with its ×, a swipe down, a tap beside it or Back. The same box on the iPhone (FerbAppUI Viewer.swift).

/** A PDF's pages as the viewer draws them; the phone's PdfRenderer, or a test's stand-in (Robolectric has no pdfium). */
interface PdfPages {
    val count: Int
    /** A page's height over its width. */
    fun tall(page: Int): Float
    /** The page drawn [width] pixels wide, white behind it; called off the main thread, one page at a time. */
    fun draw(page: Int, width: Int): ImageBitmap?
    fun close()
}

/** How the viewer opens a PDF ([PdfPages]); null: it can't be read here. */
val LocalPdfOpener = staticCompositionLocalOf<(File) -> PdfPages?> { { f -> RendererPages.open(f) } }

private class RendererPages(private val fd: android.os.ParcelFileDescriptor, private val pdf: android.graphics.pdf.PdfRenderer) : PdfPages {
    override val count: Int get() = pdf.pageCount
    override fun tall(page: Int): Float = pdf.openPage(page).use { it.height.toFloat() / it.width.coerceAtLeast(1) }
    override fun draw(page: Int, width: Int): ImageBitmap? = pdf.openPage(page).use { p ->
        val h = (width * p.height.toFloat() / p.width.coerceAtLeast(1)).roundToInt().coerceAtLeast(1)
        val bmp = android.graphics.Bitmap.createBitmap(width, h, android.graphics.Bitmap.Config.ARGB_8888)
        bmp.eraseColor(android.graphics.Color.WHITE)
        p.render(bmp, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        bmp.asImageBitmap()
    }
    override fun close() { runCatching { pdf.close() }; runCatching { fd.close() } }

    companion object {
        fun open(f: File): PdfPages? = runCatching {
            val fd = android.os.ParcelFileDescriptor.open(f, android.os.ParcelFileDescriptor.MODE_READ_ONLY)
            RendererPages(fd, android.graphics.pdf.PdfRenderer(fd))
        }.getOrNull()
    }
}

/** At most this much of a text file is read into the viewer. */
private const val TEXT_MOST = 1 shl 20

/** The viewer over the chat's area (the box this is called in): nothing while nothing is open. */
@Composable
internal fun BoxScope.ChatViewer(vm: FerbViewModel, host: Host) {
    val open by vm.viewer.collectAsState()
    // the last thing shown stays drawn while the box fades out
    val last = remember { arrayOfNulls<ViewerState>(1) }
    open?.let { last[0] = it }
    val reduced = rememberReducedMotion()
    val appear = remember { Animatable(0f) }
    var dragY by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(open) {
        if (open != null) {
            if (appear.value == 0f) dragY = 0f
            appear.animateTo(1f, if (reduced) tween(Motion.REDUCED_MS) else Motion.panel.spec())
        } else appear.animateTo(0f, tween(Motion.EXIT_MS))
    }
    val s = open ?: last[0] ?: return
    if (open == null && appear.value == 0f) return
    BackHandler(enabled = open != null) { vm.closeViewer() }
    // the chat behind it dims, and a tap there closes it
    Box(Modifier.matchParentSize().graphicsLayer { alpha = appear.value.coerceIn(0f, 1f) }
        .background(Color.Black.copy(alpha = Motion.SCRIM_ALPHA))
        .pointerInput(Unit) { detectTapGestures { vm.closeViewer() } }.testTag("viewer-scrim"))
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    BoxWithConstraints(Modifier.matchParentSize().padding(8.dp)) {
        val height = constraints.maxHeight.toFloat().coerceAtLeast(1f)
        var zoomed by remember(s.what) { mutableStateOf(false) }
        // released past a quarter of its height, or flung down, it closes; else it springs back (the sheet's spring)
        val settle: (Float) -> Unit = { v ->
            if (dragY > height * Motion.DISMISS_FRACTION || v > with(density) { Motion.DISMISS_VELOCITY_DP.dp.toPx() }) vm.closeViewer()
            else scope.launch { animate(dragY, 0f, animationSpec = Motion.sheet.spec()) { y, _ -> dragY = y } }
        }
        // a list inside (a PDF's pages, a long text) pulled down past its top moves the box
        val pulled = remember(height) {
            object : NestedScrollConnection {
                override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                    if (available.y < 0 && dragY > 0) {
                        val used = maxOf(available.y, -dragY)
                        dragY += used
                        return Offset(0f, used)
                    }
                    return Offset.Zero
                }
                override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                    if (source == NestedScrollSource.UserInput && available.y > 0) {
                        dragY += available.y
                        return Offset(0f, available.y)
                    }
                    return Offset.Zero
                }
                override suspend fun onPreFling(available: Velocity): Velocity {
                    if (dragY > 0) { settle(available.y); return available }
                    return Velocity.Zero
                }
            }
        }
        val shape = RoundedCornerShape(PhoneRadius.card)
        Column(
            Modifier.fillMaxSize()
                .offset { IntOffset(0, dragY.roundToInt()) }
                .graphicsLayer {
                    val a = appear.value
                    alpha = a.coerceIn(0f, 1f)
                    val scale = if (reduced) 1f else 0.96f + 0.04f * a
                    scaleX = scale; scaleY = scale
                }
                // FERB's surface for this sky: black, lifted one step over a dark sky so its curve never melts into the night
                .panelShadow(shape).clip(shape).background(com.ferb.design.LocalFerb.current)
                // drawn over the scrim, the box takes its own touches: a tap inside never reaches the scrim
                .draggable(rememberDraggableState { d -> dragY = (dragY + d).coerceAtLeast(0f) }, Orientation.Vertical,
                    enabled = !zoomed, onDragStopped = { v -> settle(v) })
                .nestedScroll(pulled)
                .testTag("chat-viewer"),
        ) {
            ViewerHead(vm, s, onClose = { vm.closeViewer() })
            Box(Modifier.fillMaxWidth().weight(1f).padding(start = 8.dp, end = 8.dp, bottom = 8.dp).clip(RoundedCornerShape(PhoneRadius.inner))) {
                ViewerBody(vm, host, s, onZoomed = { zoomed = it })
            }
        }
    }
}

/** The box's head: the thing's name and what it is, and its × (the kit's close, on FERB's black). */
@Composable
private fun ViewerHead(vm: FerbViewModel, s: ViewerState, onClose: () -> Unit) {
    val context = LocalContext.current
    val given by vm.given.collectAsState()
    val detail = when (val w = s.what) {
        is Viewing.MacFile -> {
            val t = given[w.path]
            when {
                w.gone || t?.gone == true -> stringResource(R.string.given_gone)
                t != null -> givenDetail(context, t)
                else -> listOfNotNull(w.pages?.let { pluralStringResource(R.plurals.given_pages, it, it) },
                    w.size.takeIf { it > 0 }?.let { android.text.format.Formatter.formatShortFileSize(context, it) }).joinToString(" · ")
            }
        }
        is Viewing.TaskFile -> w.detail.orEmpty()
        is Viewing.Held -> w.size.takeIf { it > 0 }?.let { android.text.format.Formatter.formatShortFileSize(context, it) }.orEmpty()
        is Viewing.Link -> vm.linkPages.collectAsState().value[w.url]?.page?.site ?: shortAddress(w.url)
        else -> ""
    }
    Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 12.dp, top = 12.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            PhoneText(s.what.name, PhoneInk.STRONG, PhoneTone.onFerb, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (detail.isNotEmpty()) PhoneText(detail, PhoneInk.NOTE, PhoneTone.onFerbDim, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(12.dp))
        val close = stringResource(R.string.viewer_close)
        Box(Modifier.pressable(onClose, label = close).size(36.dp).background(PhoneTone.ferbFill, CircleShape)
            .semantics { contentDescription = close }.testTag("viewer-close"), contentAlignment = Alignment.Center) {
            FerbIcon(FerbIcons.close, 14f, PhoneTone.onFerb)
        }
    }
}

@Composable
private fun ViewerBody(vm: FerbViewModel, host: Host, s: ViewerState, onZoomed: (Boolean) -> Unit) {
    when (val w = s.what) {
        is Viewing.Picture -> {
            val pictures by vm.shownPictures.collectAsState()
            pictures[w.id]?.let { ZoomPicture(it, w.name, onZoomed) } ?: Waiting()
        }
        is Viewing.Pasted -> TextBody(w.text, cut = false)
        is Viewing.Link -> LinkBody(vm, w)
        is Viewing.Held -> FileBody(File(w.path), w.name, onZoomed, otherwise = { Otherwise(w.name, w.size, null) })
        is Viewing.MacFile ->
            if (w.gone || vm.given.collectAsState().value[w.path]?.gone == true) Otherwise(w.name, 0, null, gone = true)
            else Fetched(vm, host, s, w.name, w.size, thumbnail = vm.givenPictures.collectAsState().value[w.path], onZoomed)
        is Viewing.TaskFile -> Fetched(vm, host, s, w.name, 0, thumbnail = null, onZoomed)
    }
}

/** A file of the Mac: its bytes on their way, why they didn't come, or the file itself once here. */
@Composable
private fun Fetched(vm: FerbViewModel, host: Host, s: ViewerState, name: String, size: Long, thumbnail: ImageBitmap?, onZoomed: (Boolean) -> Unit) {
    val moving by vm.transfers.list.collectAsState()
    val t = s.key?.let { k -> moving.firstOrNull { it.key == k } }
    val kind = ViewKind.of(name)
    val openWith: () -> Unit = {
        if (t?.phase == Phase.DONE) host.handOut(t.key, File(t.local), t.name, share = false) else vm.viewerFetch()
    }
    when {
        !kind.draws -> Otherwise(name, t?.total?.takeIf { it > 0 } ?: size, t, onOpenWith = openWith, host = host)
        t == null -> Problem(null) { vm.viewerFetch() }
        t.phase == Phase.DONE -> FileBody(File(t.local), name, onZoomed,
            otherwise = { Otherwise(name, t.total, t, onOpenWith = openWith, host = host) })
        t.phase == Phase.RUNNING -> Getting(name, t, thumbnail)
        else -> Problem(t.problem?.let { noteText(it) }) { vm.viewerFetch() }
    }
}

/** A file on this phone, drawn by what it is; [otherwise] when the phone can't draw it. */
@Composable
private fun FileBody(file: File, name: String, onZoomed: (Boolean) -> Unit, otherwise: @Composable () -> Unit) {
    when (ViewKind.of(name)) {
        ViewKind.PICTURE -> {
            val image by produceState<Result<ImageBitmap>?>(null, file) { value = withContext(Dispatchers.IO) { runCatching { decodePicture(file) } } }
            when (val r = image) {
                null -> Waiting()
                else -> r.getOrNull()?.let { ZoomPicture(it, name, onZoomed) } ?: otherwise()
            }
        }
        ViewKind.VIDEO -> VideoBody(file)
        ViewKind.PDF -> PdfBody(file, otherwise)
        ViewKind.TEXT -> {
            val text by produceState<Pair<String, Boolean>?>(null, file) { value = withContext(Dispatchers.IO) { runCatching { readText(file) }.getOrNull() } }
            text?.let { (words, cut) -> TextBody(words, cut) } ?: Waiting()
        }
        ViewKind.OTHER -> otherwise()
    }
}

/** A picture fit to the box: two fingers zoom it (to 5 times) and move it, a double tap zooms to 2.5 times and back. */
@Composable
private fun ZoomPicture(image: ImageBitmap, name: String, onZoomed: (Boolean) -> Unit) {
    var scale by remember(image) { mutableFloatStateOf(1f) }
    var shift by remember(image) { mutableStateOf(Offset.Zero) }
    LaunchedEffect(scale > 1f) { onZoomed(scale > 1f) }
    BoxWithConstraints(Modifier.fillMaxSize().testTag("viewer-picture"), contentAlignment = Alignment.Center) {
        val w = constraints.maxWidth.toFloat()
        val h = constraints.maxHeight.toFloat()
        fun clamp(o: Offset, k: Float) = Offset(o.x.coerceIn(-w * (k - 1) / 2, w * (k - 1) / 2), o.y.coerceIn(-h * (k - 1) / 2, h * (k - 1) / 2))
        Image(image, name.ifEmpty { null },
            Modifier.fillMaxSize()
                .pointerInput(image) {
                    detectTapGestures(onDoubleTap = { p ->
                        if (scale > 1f) { scale = 1f; shift = Offset.Zero }
                        else { scale = 2.5f; shift = clamp((Offset(w / 2, h / 2) - p) * 1.5f, 2.5f) }
                    })
                }
                .pointerInput(image) {
                    // two fingers zoom; one finger moves a zoomed picture; one finger on a whole picture is the box's swipe
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val e = awaitPointerEvent()
                            val fingers = e.changes.count { it.pressed }
                            if (fingers >= 2 || scale > 1f) {
                                val k = (scale * e.calculateZoom()).coerceIn(1f, 5f)
                                shift = if (k <= 1f) Offset.Zero else clamp(shift + e.calculatePan(), k)
                                scale = k
                                e.changes.forEach { if (it.positionChanged()) it.consume() }
                            }
                        } while (e.changes.any { it.pressed })
                    }
                }
                .graphicsLayer { scaleX = scale; scaleY = scale; translationX = shift.x; translationY = shift.y },
            contentScale = ContentScale.Fit)
    }
}

/** A video, playing at once: a tap pauses and plays it; paused, the play disc shows. Drawn on a TextureView, so the
 *  box's corners round it. */
@Composable
private fun VideoBody(file: File) {
    val player = remember(file) { android.media.MediaPlayer() }
    var playing by remember(file) { mutableStateOf(false) }
    var ratio by remember(file) { mutableFloatStateOf(16f / 9f) }
    DisposableEffect(player) { onDispose { runCatching { player.release() } } }
    Box(Modifier.fillMaxSize().background(Color.Black).testTag("viewer-video")
        .pointerInput(player) {
            detectTapGestures {
                runCatching { if (player.isPlaying) { player.pause(); playing = false } else { player.start(); playing = true } }
            }
        }, contentAlignment = Alignment.Center) {
        AndroidView({ c ->
            android.view.TextureView(c).apply {
                surfaceTextureListener = object : android.view.TextureView.SurfaceTextureListener {
                    override fun onSurfaceTextureAvailable(st: android.graphics.SurfaceTexture, width: Int, height: Int) {
                        runCatching {
                            player.setSurface(android.view.Surface(st))
                            player.setDataSource(file.path)
                            player.setOnVideoSizeChangedListener { _, vw, vh -> if (vw > 0 && vh > 0) ratio = vw.toFloat() / vh }
                            player.setOnPreparedListener { it.start(); playing = true }
                            player.setOnCompletionListener { playing = false }
                            player.prepareAsync()
                        }
                    }
                    override fun onSurfaceTextureSizeChanged(st: android.graphics.SurfaceTexture, width: Int, height: Int) {}
                    override fun onSurfaceTextureDestroyed(st: android.graphics.SurfaceTexture): Boolean = true
                    override fun onSurfaceTextureUpdated(st: android.graphics.SurfaceTexture) {}
                }
            }
        }, Modifier.fillMaxWidth().aspectRatio(ratio))
        if (!playing) Box(Modifier.size(56.dp).background(Color.White.copy(alpha = 0.12f), CircleShape), contentAlignment = Alignment.Center) {
            FerbIcon(FerbIcons.play, 24f, Color.White)
        }
    }
}

/** A PDF's pages top to bottom, white, the box's width, and which page he is on at the foot. */
@Composable
private fun PdfBody(file: File, otherwise: @Composable () -> Unit) {
    val opener = LocalPdfOpener.current
    val pages by produceState<Result<PdfPages?>?>(null, file) { value = withContext(Dispatchers.IO) { runCatching { opener(file) } } }
    val p = pages ?: run { Waiting(); return }
    val doc = p.getOrNull()
    if (doc == null || doc.count == 0) { otherwise(); return }
    DisposableEffect(doc) { onDispose { doc.close() } }
    val one = remember(doc) { Mutex() }
    val first = remember(doc) { runCatching { doc.tall(0) }.getOrDefault(1.414f) }
    val list = rememberLazyListState()
    BoxWithConstraints(Modifier.fillMaxSize().testTag("viewer-pdf")) {
        val width = constraints.maxWidth
        LazyColumn(Modifier.fillMaxSize(), state = list, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(doc.count) { i ->
                val page by produceState<ImageBitmap?>(null, doc, i, width) {
                    value = withContext(Dispatchers.IO) { one.withLock { runCatching { doc.draw(i, width) }.getOrNull() } }
                }
                val tall = page?.let { it.height.toFloat() / it.width } ?: first
                Box(Modifier.fillMaxWidth().aspectRatio(1f / tall).background(Color.White, RoundedCornerShape(PhoneRadius.chip))
                    .clip(RoundedCornerShape(PhoneRadius.chip))) {
                    page?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.FillWidth) }
                }
            }
        }
        val at by remember(list) { derivedStateOf { list.firstVisibleItemIndex + 1 } }
        if (doc.count > 1) Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp)
            .background(PhoneTone.ferbLifted.copy(alpha = 0.92f), RoundedCornerShape(16.dp)).padding(horizontal = 12.dp, vertical = 6.dp)) {
            PhoneText(stringResource(R.string.viewer_page_of, at, doc.count), PhoneInk.STATUS, PhoneTone.onFerbDim)
        }
    }
}

/** Words: selectable, the whole of them as far as was read, and a line when the file goes on past it. */
@Composable
private fun TextBody(text: String, cut: Boolean) {
    val code = remember(text) { text.lineSequence().take(40).count { it.startsWith("  ") || it.startsWith("\t") || it.trimEnd().endsWith("{") || it.trimEnd().endsWith(";") } > 3 }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 6.dp).testTag("viewer-text"),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SelectionContainer {
            val style = if (code) FerbType.style(13f, androidx.compose.ui.text.font.FontWeight.Normal, PhoneTone.onFerb, 3f).copy(fontFamily = FontFamily.Monospace)
            else FerbType.style(15f, androidx.compose.ui.text.font.FontWeight.Normal, PhoneTone.onFerb, 3f)
            BasicText(text, style = style)
        }
        if (cut) PhoneText(stringResource(R.string.viewer_text_cut), PhoneInk.NOTE, PhoneTone.onFerbDim)
    }
}

/** A pasted address: the page's own picture, its title, its words and its site, and Open page. */
@Composable
private fun LinkBody(vm: FerbViewModel, w: Viewing.Link) {
    val tiles by vm.linkPages.collectAsState()
    val tile = tiles[w.url]
    if (tile == null) { Waiting(); return }
    val page = tile.page
    val picture = remember(page?.picture) {
        page?.picture?.let { b -> runCatching { android.graphics.BitmapFactory.decodeByteArray(b, 0, b.size)?.asImageBitmap() }.getOrNull() }
    }
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    val site = page?.site ?: runCatching { java.net.URI(w.url).host }.getOrNull()?.removePrefix("www.") ?: shortAddress(w.url)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 6.dp).testTag("viewer-link"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        picture?.let {
            Image(it, null, Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(PhoneRadius.inner)), contentScale = ContentScale.Crop)
        }
        PhoneText(page?.title?.takeIf { page.read } ?: site, PhoneInk.HEADING, PhoneTone.onFerb)
        page?.summary?.takeIf { page.read && it.isNotBlank() }?.let { PhoneText(it, PhoneInk.BODY, PhoneTone.onFerbDim, lineSpacing = 2f) }
        PhoneText(shortAddress(w.url), PhoneInk.CAPTION, PhoneTone.onFerbDim, maxLines = 2)
        if (w.url.startsWith("https://") || w.url.startsWith("http://")) {
            VerbPill(stringResource(R.string.viewer_open_page), Modifier.padding(top = 4.dp), look = VerbLook.MAIN,
                onClick = { runCatching { uri.openUri(w.url) } })
        }
    }
}

/** A kind the phone doesn't draw: its name and size, and Open with (its bytes first, then the system's chooser). */
@Composable
private fun Otherwise(name: String, size: Long, t: Transfer?, gone: Boolean = false, onOpenWith: (() -> Unit)? = null, host: Host? = null) {
    val context = LocalContext.current
    // his Open with waits for the bytes, then opens the chooser once (his tap, PHN-517)
    var asked by remember(name) { mutableStateOf(false) }
    LaunchedEffect(asked, t?.phase) {
        if (asked && t?.phase == Phase.DONE && host != null) { asked = false; host.handOut(t.key, File(t.local), t.name, share = false) }
    }
    Column(Modifier.fillMaxSize().padding(24.dp).testTag("viewer-other"), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically)) {
        FileIcon(name, 56.dp)
        PhoneText(name, PhoneInk.HEADING, PhoneTone.onFerb, align = TextAlign.Center, maxLines = 3)
        val detail = if (gone) stringResource(R.string.given_gone) else size.takeIf { it > 0 }?.let { android.text.format.Formatter.formatShortFileSize(context, it) }
        detail?.let { PhoneText(it, PhoneInk.NOTE, PhoneTone.onFerbDim, align = TextAlign.Center) }
        if (!gone && onOpenWith != null) {
            val getting = t?.phase == Phase.RUNNING
            val pct = t?.let { (it.fraction * 100).toInt() } ?: 0
            VerbPill(stringResource(R.string.open_with), Modifier.padding(top = 8.dp).testTag("viewer-open-with"), look = VerbLook.MAIN,
                phase = if (getting) ActionPhase.Working(stringResource(R.string.tr_card_getting, pct)) else ActionPhase.Idle,
                onClick = { asked = t?.phase != Phase.DONE; onOpenWith() })
            t?.problem?.takeIf { t.phase != Phase.RUNNING && t.phase != Phase.DONE }?.let {
                PhoneText(noteText(it), PhoneInk.NOTE, PhoneTone.redOnFerb, align = TextAlign.Center)
            }
        }
    }
}

/** The bytes on their way: how far, in the Files tab's words; a picture's small picture under it while it comes. */
@Composable
private fun Getting(name: String, t: Transfer, thumbnail: ImageBitmap?) {
    val context = LocalContext.current
    fun size(n: Long) = android.text.format.Formatter.formatShortFileSize(context, n)
    Box(Modifier.fillMaxSize().testTag("viewer-getting"), contentAlignment = Alignment.Center) {
        thumbnail?.let { Image(it, null, Modifier.fillMaxSize().graphicsLayer { alpha = 0.5f }, contentScale = ContentScale.Fit) }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (thumbnail == null) FileIcon(name, 48.dp)
            PhoneText(stringResource(R.string.trail_loading), PhoneInk.LABEL, PhoneTone.onFerb)
            MeasuredBar(t.fraction, Modifier.width(160.dp))
            if (t.total > 0) PhoneText(stringResource(R.string.tr_card_amount, size(t.done), size(t.total)), PhoneInk.CAPTION, PhoneTone.onFerbDim)
        }
    }
}

/** Why it didn't come, in the Files tab's words, and Try again. */
@Composable
private fun Problem(words: String?, onAgain: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(24.dp).testTag("viewer-problem"), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically)) {
        words?.let { PhoneText(it, PhoneInk.BODY, PhoneTone.redOnFerb, align = TextAlign.Center) }
        VerbPill(stringResource(R.string.try_again), look = VerbLook.MAIN, onClick = onAgain)
    }
}

/** Its bytes not here yet: the kit's spinner. */
@Composable
private fun Waiting() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Spinner(22.dp, PhoneTone.onFerbDim) }
}

/** A picture file decoded no larger than 4096 on its long side. */
private fun decodePicture(file: File): ImageBitmap {
    val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
    android.graphics.BitmapFactory.decodeFile(file.path, bounds)
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 4096) sample *= 2
    val bmp = android.graphics.BitmapFactory.decodeFile(file.path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
        ?: error("not a picture")
    return bmp.asImageBitmap()
}

/** A text file's words, at most [TEXT_MOST] bytes of it, and whether it goes on past them. */
private fun readText(file: File): Pair<String, Boolean> {
    val len = file.length()
    val bytes = ByteArray(minOf(len, TEXT_MOST.toLong()).toInt())
    var at = 0
    file.inputStream().use { s -> while (at < bytes.size) { val n = s.read(bytes, at, bytes.size - at); if (n < 0) break; at += n } }
    return String(bytes, 0, at, Charsets.UTF_8) to (len > TEXT_MOST)
}
