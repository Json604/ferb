package com.ferb.app.ui

import com.ferb.design.verticalScrollWithBar

import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import com.ferb.design.components.backPreview
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.ArrowBackIos
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.ferb.app.FerbViewModel
import com.ferb.app.R
import com.ferb.app.UiState
import com.ferb.app.model.Batch
import com.ferb.app.model.Phase
import com.ferb.app.model.Transfer
import com.ferb.app.model.Way
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.FerbType
import com.ferb.design.Ink
import com.ferb.design.AppearAfterFirst
import com.ferb.design.MotionKind
import com.ferb.design.MotionSwitch
import com.ferb.design.heldWhileLeaving
import com.ferb.design.motionAppear
import com.ferb.design.components.Card
import com.ferb.design.components.CardInk
import com.ferb.design.components.CardRow
import com.ferb.design.components.Spinner
import com.ferb.design.Phone
import androidx.compose.ui.platform.testTag
import com.ferb.design.components.Divide
import com.ferb.design.components.FileIcon
import com.ferb.design.components.FileKind
import com.ferb.design.components.LocalSkyInk
import com.ferb.design.components.Opens
import com.ferb.design.components.PhoneTab
import com.ferb.design.components.PhoneText
import com.ferb.design.components.Pill
import com.ferb.design.components.PillKind
import com.ferb.design.components.RowIcon
import com.ferb.design.components.SkyLabel
import com.ferb.design.components.TopBar
import com.ferb.design.components.pressable
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.paddingOverBottom
import com.ferb.mobile.FileEntry
import com.ferb.mobile.FoundFile
import com.ferb.mobile.LinkPhase
import java.io.File
import java.text.DateFormat
import java.time.OffsetDateTime
import java.util.Date

/**
 * MobileScreens.swift PhoneFilesPage: search, the transfers under way (the lab's progress card), the places, and
 * sending files to the Mac; a place opens as a folder of the lab's rows. A key place's entry shows its lock and asks
 * for the fingerprint for that very path (PHN-121). Search looks through names on the Mac (inside the folder open);
 * Recent is the Mac's list of what FERB made and what this phone fetched or sent (T-1211). A folder goes whole either
 * way (PHN-13).
 */
@Composable
fun Files(vm: FerbViewModel, ui: UiState, insets: PhoneInsets, waiting: PhoneTab?, onTab: (PhoneTab) -> Unit, onProfile: () -> Unit, host: Host) {
    // a message's own files show with the message in the chat, not here (kb PHN-691)
    val moving by vm.transfers.list.collectAsState()
    // and what the chat's viewer fetched shows in the viewer (owner, 2026-12-05)
    val transfers = remember(moving) { moving.filterNot { it.message || it.viewer } }
    val batches by vm.transfers.batches.collectAsState()
    val folder = ui.files.folder
    val search = ui.files.search
    BackHandler(enabled = search != null) { vm.closeSearch() }
    val ink = LocalSkyInk.current
    Column(Modifier.fillMaxSize()) {
        TopBar(PhoneTab.FILES, waiting = waiting, onTab = onTab, onProfile = onProfile)
        // a folder slides right while Back is held and goes up a level when let go (phonemore.android.back · A folder)
        Column(Modifier.weight(1f).backPreview(com.ferb.design.components.BackPreview.SLIDE, enabled = folder != null && search == null) { vm.folderUp() }
            .verticalScrollWithBar().padding(horizontal = 16.dp)) {
            SearchField(vm, ui)
            // a transfer's card that arrives rises in (kb PHN-624)
            AppearAfterFirst {
                for (group in groups(transfers)) key(group.first().batch ?: group.first().key) {
                    TransferCard(vm, group, host, Modifier.padding(top = 12.dp).motionAppear(), batch = group.first().batch?.let { batches[it] })
                }
            }
            // on the shared relay: why on FERB's surface under the search, the amber dot leading it (phonemore.files)
            if (relayOnly(ui)) {
                com.ferb.design.components.FerbNote(stringResource(R.string.files_needs_better_path), Modifier.padding(top = 8.dp), attention = true)
            }
            // a folder opened comes in from the right, going up from the left; the one going shows what it showed (PHN-623)
            val view = when {
                search != null -> FilesView("search", 0)
                // a place opening shows its page at once, with rows in their shape (the redesign's phonemore.files.folder)
                folder == null && ui.files.loading == null -> FilesView("places", 0)
                folder == null -> FilesView(ui.files.loading!!, 1 + ui.files.loading.count { it == '/' })
                else -> FilesView(folder.path, 1 + folder.path.count { it == '/' })
            }
            MotionSwitch(view, Modifier.fillMaxWidth(), MotionKind.TAB, direction = { a, b -> b.depth.compareTo(a.depth) }) { v ->
                val held = heldWhileLeaving(ui)
                Column {
                    when (v.id) {
                        "search" -> Found(vm, held)
                        "places" -> Places(vm, held)
                        else -> FolderView(vm, held)
                    }
                }
            }
        }
        Row(Modifier.paddingOverBottom(insets, 8.dp, start = 16.dp, end = 16.dp, top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            // dimmed on the shared relay, where it can't go (the note above says why)
            val bulk = !relayOnly(ui)
            Pill("Send files to your Mac", Modifier.weight(1f).then(Modifier.alpha(if (bulk) 1f else 0.35f)), PillKind.BLACK, FerbIcons.sendFile,
                onClick = if (bulk) ({ host.pickFiles(false) }) else null)
            Pill(stringResource(R.string.files_send_folder), kind = PillKind.GREY, icon = FerbIcons.folder, fill = false, onClick = { host.pickFolder(false) })
        }
    }
}

/**
 * How many of a list's [total] rows to compose now: a screenful and more at once, then [REVEAL_STEP] more on each frame
 * after, so a folder of 500 (a page, PHN-609) never holds one frame for all of them (it held 494 ms on an emulator, and
 * about 2 s on his phone, kb PHN-715). The rows past the first screen are below the fold while they come; the page,
 * its slide and its rows look and move as before.
 */
@Composable
private fun revealed(key: Any, total: Int): Int {
    var n by remember(key) { androidx.compose.runtime.mutableIntStateOf(REVEAL_FIRST) }
    androidx.compose.runtime.LaunchedEffect(key, total) {
        while (n < total) {
            androidx.compose.runtime.withFrameNanos { }
            n += REVEAL_STEP
        }
    }
    return minOf(n, total)
}

private const val REVEAL_FIRST = 40
private const val REVEAL_STEP = 40

/** A folder's row, a composable of its own: rows already there are skipped when more come (kb PHN-715). */
@Composable
private fun EntryRow(vm: FerbViewModel, e: FileEntry, opening: Boolean = false) {
    val context = LocalContext.current
    // a file tapped says "Opening…" with the spinner in place of its chevron until it is here (the redesign's
    // phonemore.files.folder "Opening a file")
    CardRow(
        e.name, if (opening) stringResource(R.string.files_opening) else detail(context, e), onClick = { vm.openEntry(e) },
        leading = { if (e.dir) com.ferb.design.components.PhoneFolderIcon() else FileIcon(e.name, 26.dp) },
        trailing = {
            when {
                opening -> Spinner(15.dp, CardInk.current().secondary)
                e.locked -> FerbIcon(FerbIcons.lockFill, 15f, Ink.faint)
                else -> Opens()
            }
        },
    )
}

/** A search's row, a composable of its own (as [EntryRow]). */
@Composable
private fun FoundRow(vm: FerbViewModel, e: FoundFile) {
    val context = LocalContext.current
    CardRow(e.name, foundDetail(context, e), onClick = { vm.openFound(e) },
        leading = { if (e.dir) com.ferb.design.components.PhoneFolderIcon() else FileIcon(e.name, 26.dp) }, trailing = { Opens() })
}

/** What the Files page shows under its search field: the places, a folder (by its depth) or a search's answer. */
private data class FilesView(val id: String, val depth: Int)

/** The lab's black search pill, now a field: the Mac's names, inside the folder open (or the whole home folder). */
@Composable
private fun SearchField(vm: FerbViewModel, ui: UiState) {
    var text by remember { mutableStateOf("") }
    val searching = ui.files.search != null
    val folder = ui.files.folder
    val hint = folder?.let { stringResource(R.string.search_in, nameOf(it.path)) } ?: "Search your Mac"
    Row(
        Modifier.padding(top = 14.dp).fillMaxWidth().heightIn(min = 50.dp).background(Ink.black, CircleShape)
            .padding(start = 18.dp, end = if (searching || text.isNotEmpty()) 4.dp else 18.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        FerbIcon(FerbIcons.search, 17f, Ink.onDark)
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            BasicTextField(
                text, { text = it }, Modifier.fillMaxWidth().semantics { contentDescription = hint },
                textStyle = FerbType.style(16.5f, color = Ink.onDark), cursorBrush = SolidColor(Ink.onDark), singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { vm.search(text) }),
            )
            if (text.isEmpty()) PhoneText(hint, 16.5f, color = Ink.onDark, maxLines = 1)
        }
        // while the Mac looks, the spinner in the capsule (the redesign's phonemore.files.search "Looking")
        if (ui.files.search?.loading == true) Spinner(15.dp, com.ferb.design.PhoneTone.onFerbDim)
        // the x in a 30 circle of FERB's quiet fill, a 44 target
        if (searching || text.isNotEmpty()) {
            Box(Modifier.size(44.dp).pressable({ text = ""; vm.closeSearch() }, label = stringResource(R.string.search_close)), contentAlignment = Alignment.Center) {
                Box(Modifier.size(30.dp).background(com.ferb.design.PhoneTone.ferbFill, CircleShape), contentAlignment = Alignment.Center) {
                    FerbIcon(FerbIcons.close, 13f, Ink.white)
                }
            }
        }
    }
}

/** "Load more" (PHN-609): the last row of the list's own card; pressed, "Loading more…" with the spinner in place. */
@Composable
private fun LoadMoreRow(ui: UiState, onClick: () -> Unit) {
    val loading = "more" in ui.busy
    Divide()
    CardRow(stringResource(if (loading) R.string.files_loading_more else R.string.files_load_more), null,
        onClick = if (loading) null else onClick, leading = { RowIcon(FerbIcons.download) },
        trailing = { if (loading) Spinner(15.dp, CardInk.current().secondary) })
}

/** A search's answer: what matched (folders open here, files are fetched), and what the Mac says it left out. */
@Composable
private fun Found(vm: FerbViewModel, ui: UiState) {
    val s = ui.files.search ?: return
    val foot: @Composable (String) -> Unit = { com.ferb.design.components.SkyFootnote(it, Modifier.fillMaxWidth()) }
    when {
        // looking: "Looking…" as the section's name, three rows in their shape under it
        s.loading -> {
            SkyLabel(stringResource(R.string.search_looking))
            Card {
                for ((i, w) in listOf(160 to 120, 130 to 150, 180 to 100).withIndex()) {
                    if (i > 0) Divide()
                    com.ferb.design.components.SkeletonFileRow(w.first.dp, w.second.dp, Modifier.padding(horizontal = Phone.rowPaddingH))
                }
            }
        }
        s.problem != null -> {
            SkyLabel(foundLabel(s))
            com.ferb.design.components.PaperProblem(noteText(s.problem))
        }
        else -> {
            val f = s.found ?: return
            if (f.files.isEmpty()) {
                PaperWords(stringResource(R.string.search_none, s.query), Modifier.padding(top = 14.dp))
            } else {
                SkyLabel(foundLabel(s))
                Card {
                    val n = revealed(s.query to s.path, f.files.size)
                    f.files.take(n).forEachIndexed { i, e ->
                        if (i > 0) Divide()
                        FoundRow(vm, e)
                    }
                    // more pages (PHN-609): "Load more" while the Mac says there are
                    if (f.next != null) LoadMoreRow(ui) { vm.searchMore() }
                }
            }
            if (f.next == null && f.cut) foot(stringResource(R.string.search_cut, f.files.size))
            if (f.incomplete) foot(stringResource(R.string.search_incomplete, f.looked.toInt()))
            if (f.skipped > 0u) foot(pluralStringResource(R.plurals.search_skipped, f.skipped.toInt(), f.skipped.toInt()))
        }
    }
}

@Composable
private fun foundLabel(s: com.ferb.app.SearchUi): String = s.path?.let { stringResource(R.string.search_found_in, nameOf(it)) } ?: stringResource(R.string.search_found_mac)

/** A line on a white card (the lab's empty lines: "This folder is empty.", nothing found), 18 inside. */
@Composable
private fun PaperWords(words: String, modifier: Modifier = Modifier, note: Boolean = false) {
    Card(modifier, padding = 18.dp) {
        PhoneText(words, if (note) com.ferb.design.PhoneInk.NOTE else com.ferb.design.PhoneInk.BODY, com.ferb.design.PhoneTone.onPaperDim, Modifier.fillMaxWidth())
    }
}

/** Files can't be got or sent on the shared relay (the link's bulk rule). */
private fun relayOnly(ui: UiState): Boolean = ui.link?.phase == LinkPhase.ONLINE && ui.link.bulkAllowed == false

/**
 * A folder that couldn't be read (the redesign's phonemore.files "Couldn't open"): red words on a pale red wash, Try
 * again under them when it was a folder being opened.
 */
@Composable
private fun FilesProblem(vm: FerbViewModel, ui: UiState) {
    val p = ui.files.problem ?: return
    val again = ui.files.failedPath
    com.ferb.design.components.PaperProblem(noteText(p), Modifier.padding(top = 8.dp).testTag("files-problem"),
        action = if (again != null) stringResource(R.string.try_again) else null, onAction = again?.let { { vm.openFolder(it) } })
}

@Composable
private fun Places(vm: FerbViewModel, ui: UiState) {
    val context = LocalContext.current
    val places = listOf(
        Triple(FerbViewModel.PLACES[0], R.string.place_desktop, FerbIcons.desktop),
        Triple(FerbViewModel.PLACES[1], R.string.place_documents, FerbIcons.doc),
        Triple(FerbViewModel.PLACES[2], R.string.place_downloads, FerbIcons.download),
    )
    val recent = ui.files.recent
    // the page's lists still on their way: counts and Recent in their shape
    val loading = recent == null && ui.files.recentNote == null
    SkyLabel(stringResource(R.string.files_places))
    Card {
        places.forEachIndexed { i, (path, title, icon) ->
            if (i > 0) Divide()
            val opening = ui.files.loading == path
            val count = ui.files.counts[path]
            CardRow(stringResource(title), if (opening) stringResource(R.string.files_opening) else null,
                onClick = { vm.openFolder(path) }, leading = { RowIcon(icon) },
                // the redesign's phonemore.files: the spinner in place of the chevron while it opens, so the tap visibly took
                trailing = {
                    when {
                        opening -> Spinner(15.dp, CardInk.current().secondary)
                        count == null && loading -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            com.ferb.design.components.PhoneSkeleton(width = 22.dp, height = 12.dp, onPaper = true)
                            Opens()
                        }
                        else -> Opens(count?.toString())
                    }
                })
        }
    }
    // a place that couldn't be read: under Places (the redesign's "Couldn't open")
    FilesProblem(vm, ui)
    SkyLabel(stringResource(R.string.files_recent))
    when {
        loading -> Card {
            for ((i, w) in listOf(150 to 110, 190 to 90, 130 to 120).withIndex()) {
                if (i > 0) Divide()
                com.ferb.design.components.SkeletonFileRow(w.first.dp, w.second.dp, Modifier.padding(horizontal = Phone.rowPaddingH))
            }
        }
        recent == null -> ui.files.recentNote?.let { com.ferb.design.components.PaperProblem(noteText(it)) }
        recent.files.isEmpty() -> PaperWords(stringResource(R.string.recent_empty), note = true)
        else -> Card {
            recent.files.forEachIndexed { i, e ->
                if (i > 0) Divide()
                CardRow(e.name, recentDetail(context, e), onClick = { vm.openFound(e) },
                    leading = { if (e.dir) com.ferb.design.components.PhoneFolderIcon() else FileIcon(e.name, 26.dp) }, trailing = { Opens() })
            }
        }
    }
    if (recent != null && recent.skipped > 0u) {
        com.ferb.design.components.SkyFootnote(pluralStringResource(R.plurals.recent_skipped, recent.skipped.toInt(), recent.skipped.toInt()), Modifier.fillMaxWidth())
    }
}

@Composable
private fun FolderView(vm: FerbViewModel, ui: UiState) {
    val folder = ui.files.folder
    val ink = LocalSkyInk.current
    val context = LocalContext.current
    // a folder opening: its name at once and rows in their shape until its list arrives (the redesign's
    // phonemore.files.folder "Loading")
    val opening = ui.files.loading?.takeIf { it != folder?.path }
    if (folder == null && opening == null) return
    // the folder's head (the lab's FolderHead): the back chevron and the folder's name as a heading on the sky
    Row(Modifier.fillMaxWidth().padding(top = 8.dp).offset(x = (-8).dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(44.dp).pressable({ vm.folderUp() }, label = stringResource(R.string.files_back)), contentAlignment = Alignment.Center) {
            FerbIcon(Icons.AutoMirrored.Rounded.ArrowBackIos, 18f, ink.top, Modifier.offset(x = 3.dp))
        }
        PhoneText(nameOf(opening ?: folder!!.path), com.ferb.design.PhoneInk.HEADING, ink.top, Modifier.weight(1f, fill = false), maxLines = 1)
        if (folder?.locked == true && opening == null) FerbIcon(FerbIcons.lockFill, 14f, ink.topDim)
    }
    FilesProblem(vm, ui)
    if (opening != null) {
        Card(Modifier.padding(top = 4.dp).testTag("folder-loading")) {
            for ((i, w) in listOf(120 to 160, 170 to 140, 140 to 150, 110 to 130).withIndex()) {
                if (i > 0) Divide()
                com.ferb.design.components.SkeletonFileRow(w.first.dp, w.second.dp, Modifier.padding(horizontal = Phone.rowPaddingH))
            }
        }
        return
    }
    val f = folder ?: return
    if (f.entries.isEmpty()) {
        PaperWords(stringResource(R.string.files_empty), Modifier.padding(top = 4.dp))
        return
    }
    val moving by vm.transfers.list.collectAsState()
    val fetching = remember(moving) {
        moving.filter { it.way == com.ferb.app.model.Way.FETCH && it.batch == null && it.phase == com.ferb.app.model.Phase.RUNNING }.mapNotNull { it.macPath }.toSet()
    }
    Card(Modifier.padding(top = 4.dp)) {
        val n = revealed(f.path, f.entries.size)
        f.entries.take(n).forEachIndexed { i, e ->
            if (i > 0) Divide()
            EntryRow(vm, e, opening = !e.dir && e.path in fetching)
        }
        // "Load more" is the list's last row (the redesign's phonemore.files.folder "Long folder")
        if (f.next != null) LoadMoreRow(ui) { vm.folderMore() }
    }
    // how much is shown, under the card
    if (f.cut) com.ferb.design.components.SkyFootnote(stringResource(R.string.files_cut, f.entries.size, f.total.toInt()), Modifier.fillMaxWidth())
    // a key place's folder isn't fetched whole: each of its files asks for the fingerprint by itself (PHN-121)
    if (!f.locked && f.entries.any { !it.locked }) {
        val getting = "tree" in ui.busy
        Card(Modifier.padding(top = 12.dp)) {
            CardRow(stringResource(if (getting) R.string.files_getting_list else R.string.files_get_folder), null,
                onClick = if (getting) null else ({ vm.fetchFolder() }), leading = { RowIcon(FerbIcons.saveDown) },
                trailing = { if (getting) Spinner(15.dp, CardInk.current().secondary) })
        }
    }
}

@Composable
private fun detail(context: android.content.Context, e: FileEntry): String? {
    if (e.locked) return stringResource(R.string.files_key_place)
    // a folder says it is one (its count once the Mac sends it: contract request PT-G45)
    if (e.dir) return stringResource(R.string.files_folder_row)
    val size = Formatter.formatShortFileSize(context, e.size.toLong())
    val day = if (e.modified > 0) dayWords(e.modified * 1000) else return size
    return stringResource(R.string.file_detail, size, day)
}

/** A day as the redesign says it under a file: today, yesterday, the weekday within the week, else "12 Nov". */
@Composable
internal fun dayWords(ms: Long): String {
    val zone = java.time.ZoneId.systemDefault()
    val day = java.time.Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()
    val today = java.time.LocalDate.now(zone)
    val locale = androidx.compose.ui.platform.LocalConfiguration.current.locales[0]
    return when {
        day == today -> stringResource(R.string.file_today)
        day == today.minusDays(1) -> stringResource(R.string.file_yesterday)
        day.isAfter(today.minusDays(7)) && !day.isAfter(today) -> day.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, locale)
        day.year == today.year -> java.time.format.DateTimeFormatter.ofPattern("d MMM", locale).format(day)
        else -> java.time.format.DateTimeFormatter.ofPattern("d MMM yyyy", locale).format(day)
    }
}

/** A found file: where it is under the Mac's home folder ("Documents › Bills") and its size, or that it is a folder. */
@Composable
private fun foundDetail(context: android.content.Context, e: FoundFile): String? {
    val where = breadcrumb(e.path)
    if (e.dir) return where?.let { stringResource(R.string.found_folder, it) } ?: stringResource(R.string.files_folder_row)
    val size = Formatter.formatShortFileSize(context, e.size.toLong())
    return where?.let { stringResource(R.string.file_detail, it, size) } ?: size
}

/** The folders a path is in, under the Mac's home folder, joined by " › " (null for one right in the home folder). */
internal fun breadcrumb(path: String): String? {
    val parent = path.trimEnd('/').substringBeforeLast('/', "")
    val under = when {
        parent.startsWith("~/") -> parent.removePrefix("~/")
        Regex("^/Users/[^/]+/").containsMatchIn("$parent/") -> parent.replaceFirst(Regex("^/Users/[^/]+/?"), "")
        else -> parent.trimStart('/')
    }
    return under.split('/').filter { it.isNotEmpty() && it != "~" }.joinToString(" › ").ifEmpty { null }
}

/** A recent file: made by FERB (for which task), fetched or sent by this phone, and the day. */
@Composable
private fun recentDetail(context: android.content.Context, e: FoundFile): String? {
    val ms = e.at?.let { runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }
        ?: e.modified.takeIf { it > 0 }?.times(1000)
    val day = ms?.let { dayWords(it) } ?: return null
    return when (e.source) {
        "made" -> e.taskName?.takeIf { it.isNotBlank() }?.let { stringResource(R.string.recent_made_for, it, day) } ?: stringResource(R.string.recent_made, day)
        "fetched" -> stringResource(R.string.recent_fetched, day)
        "sent" -> stringResource(R.string.recent_sent, day)
        else -> day
    }
}

/** A Mac path's last part (`~` is the Mac's home folder). */
@Composable
internal fun nameOf(path: String): String =
    if (path == "~" || path.isEmpty()) stringResource(R.string.search_mac) else path.trimEnd('/').substringAfterLast('/').ifEmpty { path }

/** A fetch is its own card; the files sent together share one (the lab's "Sending 2 photos to your Mac"). */
private fun groups(all: List<Transfer>): List<List<Transfer>> {
    val out = ArrayList<List<Transfer>>()
    val seen = HashSet<String>()
    for (t in all) {
        val b = t.batch
        if (b == null) out.add(listOf(t)) else if (seen.add(b)) out.add(all.filter { it.batch == b })
    }
    return out
}

/**
 * The lab's progress card, with Pause or Go on and Cancel; a fetched file gets Open and Share, on the owner's tap only.
 * A whole folder says how many of its files and bytes are done, what the Mac left out and where its listing stopped;
 * a folder fetched can't be opened in another app, so its files are shared together.
 */
@Composable
fun TransferCard(vm: FerbViewModel, group: List<Transfer>, host: Host, modifier: Modifier = Modifier.padding(top = 12.dp), batch: Batch? = null) {
    val context = LocalContext.current
    val first = group.first()
    val folder = batch?.folder
    val done = group.all { it.phase == Phase.DONE }
    val total = group.sumOf { it.total }.coerceAtLeast(1)
    val fraction = (group.sumOf { it.done }.toFloat() / total).coerceIn(0f, 1f)
    val photos = group.all { FileKind.of(it.name) == FileKind.IMAGE }
    val title = when {
        folder != null && first.way == Way.FETCH -> if (done) stringResource(R.string.tr_folder_here, folder) else stringResource(R.string.tr_getting, folder)
        folder != null -> if (done) stringResource(R.string.tr_sent_one, folder) else stringResource(R.string.tr_sending_one, folder)
        first.way == Way.FETCH -> if (done) first.name else stringResource(R.string.tr_getting, first.name)
        done && group.size == 1 -> stringResource(R.string.tr_sent_one, first.name)
        done -> stringResource(R.string.tr_sent_files, group.size)
        group.size == 1 -> stringResource(R.string.tr_sending_one, first.name)
        photos -> stringResource(R.string.tr_sending_photos, group.size)
        else -> stringResource(R.string.tr_sending_files, group.size)
    }
    val problem = group.firstNotNullOfOrNull { it.problem }
    // how it stands: running while any part moves; else failed, waiting for a better path, or paused (the lab's stages)
    val stage = when {
        done -> com.ferb.design.components.BarLook.DONE
        group.any { it.phase == Phase.RUNNING } -> com.ferb.design.components.BarLook.RUNNING
        group.any { it.phase == Phase.FAILED } -> com.ferb.design.components.BarLook.FAILED
        else -> com.ferb.design.components.BarLook.PAUSED
    }
    val waitingPath = stage == com.ferb.design.components.BarLook.PAUSED && group.any { it.phase == Phase.WAITING_PATH }
    val paused = stage == com.ferb.design.components.BarLook.PAUSED && !waitingPath
    // the amount in words under the bar: "2.3 of 3.8 MB", "3 of 12 files, 11 of 41 MB", "2 of 3 photos, 6.1 of 8.4 MB"
    val bytes = amount(context, group.sumOf { it.done }, group.sumOf { it.total })
    val count = when {
        folder != null || group.size > 1 -> stringResource(if (photos && folder == null) R.string.tr_count_photos else R.string.tr_count_files,
            group.count { it.phase == Phase.DONE }, group.size, bytes)
        else -> bytes
    }
    Card(modifier, padding = 18.dp) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                when {
                    done -> com.ferb.design.screens.TaskMark(com.ferb.design.components.MarkKind.DONE, size = 26.dp)
                    folder != null -> com.ferb.design.components.PhoneFolderIcon()
                    else -> FileIcon(first.name, 26.dp)
                }
                PhoneText(title, com.ferb.design.PhoneInk.STRONG, if (paused) com.ferb.design.PhoneTone.onPaperDim else Ink.black, Modifier.weight(1f))
            }
            if (!done) Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                com.ferb.design.components.PaperBar(fraction, stage)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    PhoneText(count, com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim, Modifier.weight(1f), maxLines = 1)
                    when {
                        paused -> PhoneText(stringResource(R.string.tr_paused), 13f, FerbType.Semibold, com.ferb.design.PhoneTone.onPaperDim)
                        waitingPath -> PhoneText(stringResource(R.string.tr_waiting), com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.onPaperDim)
                        stage == com.ferb.design.components.BarLook.FAILED -> PhoneText(stringResource(R.string.tr_stopped), com.ferb.design.PhoneInk.CAPTION, com.ferb.design.PhoneTone.red)
                    }
                }
            }
            val notes = ArrayList<String>()
            if (folder != null) {
                if (batch.cut) notes += stringResource(R.string.files_tree_cut, group.size)
                if (batch.skipped > 0) notes += pluralStringResource(R.plurals.files_tree_skipped, batch.skipped.toInt(), batch.skipped.toInt())
                if (batch.unreadable > 0) notes += pluralStringResource(R.plurals.tr_unreadable, batch.unreadable, batch.unreadable)
            }
            when {
                waitingPath -> notes += stringResource(R.string.tr_waiting_path)
                problem != null -> {}
                folder != null && first.way == Way.FETCH && done -> notes += stringResource(R.string.tr_on_phone)
                first.way == Way.SEND && done -> notes.add(0, stringResource(R.string.tr_place,
                    group.firstNotNullOfOrNull { it.macPlace } ?: vm.ui.value.mac?.uploadFolder?.shown ?: stringResource(R.string.tr_place_default)))
                first.way == Way.FETCH && done -> notes += stringResource(if (first.keyPlace) R.string.tr_key_place else R.string.tr_on_phone)
            }
            for (line in notes) PhoneText(line, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onPaperDim, Modifier.fillMaxWidth())
            // why it failed, in red (a paused or waiting transfer's own words stay grey)
            if (problem != null && !waitingPath) PhoneText(noteText(problem), com.ferb.design.PhoneInk.NOTE,
                if (stage == com.ferb.design.components.BarLook.FAILED) com.ferb.design.PhoneTone.red else com.ferb.design.PhoneTone.onPaperDim, Modifier.fillMaxWidth())
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val h = 44.dp
                when {
                    done && first.way == Way.FETCH && folder != null -> {
                        Pill(stringResource(R.string.tr_share), Modifier.weight(1f), PillKind.BLACK, height = h, onClick = { host.shareMany(group.map { File(it.local) }) })
                        Pill(stringResource(R.string.tr_done), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.transfers.remove(first.key) })
                    }
                    done && first.way == Way.FETCH -> {
                        Pill(stringResource(R.string.tr_open), Modifier.weight(1f), PillKind.BLACK, height = h,
                            onClick = { host.handOut(first.key, File(first.local), first.name, share = false) })
                        Pill(stringResource(R.string.tr_share), Modifier.weight(1f), PillKind.GREY, height = h,
                            onClick = { host.handOut(first.key, File(first.local), first.name, share = true) })
                        Pill(stringResource(R.string.tr_done), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.transfers.remove(first.key) })
                    }
                    done -> {
                        Pill(stringResource(R.string.tr_add_message), Modifier.weight(1f), PillKind.BLACK, height = h, onClick = { vm.attachToChat(first.batch!!) })
                        Pill(stringResource(R.string.tr_done), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.transfers.remove(first.key) })
                    }
                    // waiting for a better path: only Cancel (it goes on by itself once the way allows)
                    waitingPath -> Pill(stringResource(R.string.tr_cancel), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.transfers.remove(first.key) })
                    else -> {
                        when (stage) {
                            com.ferb.design.components.BarLook.FAILED ->
                                Pill(stringResource(R.string.try_again), Modifier.weight(1f), PillKind.BLACK, height = h, onClick = { vm.transfers.resume(first.key) })
                            com.ferb.design.components.BarLook.PAUSED ->
                                Pill(stringResource(R.string.tr_resume), Modifier.weight(1f), PillKind.BLACK, height = h, onClick = { vm.transfers.resume(first.key) })
                            else -> Pill(stringResource(R.string.tr_pause), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.pause(first.key) })
                        }
                        Pill(stringResource(R.string.tr_cancel), Modifier.weight(1f), PillKind.GREY, height = h, onClick = { vm.transfers.remove(first.key) })
                    }
                }
            }
        }
    }
}

/** Bytes done of a total in words, the unit said once when both share it ("2.3 of 3.8 MB"). */
private fun amount(context: android.content.Context, done: Long, total: Long): String {
    val a = Formatter.formatShortFileSize(context, done)
    val b = Formatter.formatShortFileSize(context, total)
    val unitA = a.substringAfterLast(' ', "")
    val unitB = b.substringAfterLast(' ', "")
    val first = if (unitA.isNotEmpty() && unitA == unitB) a.substringBeforeLast(' ') else a
    return context.getString(R.string.tr_count_bytes, first, b)
}
