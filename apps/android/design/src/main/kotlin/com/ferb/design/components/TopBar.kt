package com.ferb.design.components

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.unit.Dp
import com.ferb.design.FerbType
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.BoxWithConstraints

import androidx.compose.foundation.layout.width

import androidx.compose.foundation.border

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.addOutline
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.testTag
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import com.ferb.design.FerbIcon
import com.ferb.design.FerbIcons
import com.ferb.design.Ink
import com.ferb.design.LocalMotionPresence
import com.ferb.design.Motion
import com.ferb.design.rememberReducedMotion
import kotlinx.coroutines.launch
import com.ferb.design.Phone

/** Mobile.swift Tab: the four pages. */
enum class PhoneTab(val title: String, val icon: ImageVector, val chosenIcon: ImageVector) {
    CHAT("Chat", FerbIcons.bubble, FerbIcons.bubbleFill),
    TASKS("Tasks", FerbIcons.checklist, FerbIcons.checklist),
    FILES("Files", FerbIcons.folder, FerbIcons.folderFill),
    MAC("Mac", FerbIcons.laptop, FerbIcons.laptop),
}

/**
 * How the link to the Mac stands, as the top bar's connection control shows it (kb PHN-751): connecting (the design's
 * turning arc, as FERB.app shows "Connecting to FERB…"), connected by its path (a quiet solid dot: white directly, white
 * with a ring through his own relay, grey through the shared relay), or can't reach (an amber lamp, only after
 * connecting has really failed).
 */
enum class LinkMark { CONNECTING, DIRECT, OWN_RELAY, SHARED_RELAY, UNREACHABLE }

/** The connection control: its [mark], what a screen reader says ([label]) and its tap (the connection sheet). */
data class Connection(val mark: LinkMark, val label: String, val onClick: (() -> Unit)?)

/** The connection control every page's top bar shows beside the profile button (kb PHN-751); none: no control. */
val LocalConnection = staticCompositionLocalOf<Connection?> { null }

/** What a page's own TopBar hands the one bar of a [TabBarHost]. */
private data class BarValue(val chosen: PhoneTab, val waiting: PhoneTab?, val onTab: ((PhoneTab) -> Unit)?, val onProfile: (() -> Unit)?,
                            val temporary: TemporaryToggle? = null)

private class TabBarState {
    var bar by mutableStateOf<BarValue?>(null)
    /** The folded bar's menu is open (PHN-820): drawn by the host over every page. */
    val menu = mutableStateOf(false)
}

/** The folded bar's menu, open or not: the host's, so its panel and the tap that closes it cover the pages. */
private val LocalBarMenu = staticCompositionLocalOf<androidx.compose.runtime.MutableState<Boolean>?> { null }

/** What the folded bar's menu offers (PHN-820), handed to the host that draws it. */
private class MenuValue(val temporary: TemporaryToggle, val onProfile: (() -> Unit)?, val connection: String?, val sideEnd: Dp,
                        val mark: LinkMark? = null)

private val LocalBarMenuValue = staticCompositionLocalOf<androidx.compose.runtime.MutableState<MenuValue?>?> { null }

/**
 * The bar's left and right insets (the display cutout and the system bars, PHN-820): read from the window unless given
 * here (a golden's stand-in for a phone with a notch at the side).
 */
data class BarSides(val start: Dp, val end: Dp)

val LocalBarSides = staticCompositionLocalOf<BarSides?> { null }

/** How the bar fits its width (PHN-820), in the order things give way. */
enum class BarFit {
    /** Every tab (unchosen ones at least 36), the temporary chat's bubble on the chat tab, the profile button. */
    NORMAL,
    /** The bubble and the profile button folded into one menu button; the tabs as in NORMAL. */
    FOLDED,
    /** Folded, and the chosen tab shows only its icon in the white pill. */
    CONTRACTED,
}

/** The bar as it fits: how, each unchosen tab's width, whether the chosen tab shows its name, whether there is a menu. */
data class BarLayout(val fit: BarFit, val tabWidth: Dp, val showName: Boolean, val menu: Boolean)

/**
 * The order of giving way (owner 2026-11-23, PHN-820), a pure function of the bar's room ([barWidth]: the window less
 * its side insets and the bar's own margins), the chosen tab's name as measured at the font scale ([nameWidth]) and the
 * round buttons it would carry ([buttons]: 2 on the chat tab with the bubble, else 1): normal while every unchosen tab
 * keeps 36 (PHN-801's narrowest); else the two round buttons fold into one menu button; else the chosen tab drops its
 * name. One round button alone never folds (a menu of one saves nothing): it goes straight to dropping the name.
 */
fun barLayout(barWidth: Dp, nameWidth: Dp, buttons: Int): BarLayout {
    val others = PhoneTab.entries.size - 1
    val named = Phone.tabPadding * 2 + 16.dp + Phone.tabNameGap + nameWidth
    val iconOnly = Phone.tabPadding * 2 + 16.dp
    fun tabs(round: Int, chosen: Dp) = (barWidth - Phone.tabBarPadding * 2 - (Phone.profileButton + Phone.barButtonGap) * round - chosen) / others
    val normal = tabs(buttons, named)
    if (normal >= Phone.tabNarrowest) return BarLayout(BarFit.NORMAL, normal.coerceAtMost(Phone.tabMinWidth), true, false)
    if (buttons > 1) {
        val folded = tabs(1, named)
        if (folded >= Phone.tabNarrowest) return BarLayout(BarFit.FOLDED, folded.coerceAtMost(Phone.tabMinWidth), true, true)
    }
    // the icon (16) always keeps a little room around it, however narrow
    val contracted = tabs(1, iconOnly).coerceIn(21.dp, Phone.tabMinWidth)
    return BarLayout(BarFit.CONTRACTED, contracted, false, buttons > 1)
}

private val LocalTabBar = staticCompositionLocalOf<TabBarState?> { null }

/**
 * How far a swipe between the pages has gone (the owner's 2026-12-03 addition: swipe left and right between the tabs):
 * -1..1, a whole page toward the tab before (negative) or after (positive); 0 at rest. The page swipe writes it each
 * drag frame; the bar's pill reads it while it draws, so nothing recomposes as the finger moves.
 */
val LocalTabSwipe = staticCompositionLocalOf<androidx.compose.runtime.MutableFloatState?> { null }

/**
 * One tab bar that stays while the pages under it change (kb PHN-622): each page's own TopBar keeps its room, draws
 * nothing and hands its tabs here; this draws the bar once, over them, so its white pill slides from tab to tab
 * (PairIt's bar). A page on its way out hands nothing.
 */
@Composable
fun TabBarHost(
    modifier: Modifier = Modifier,
    /** For a page that gives no tab callbacks of its own (the gallery's lab pages): the host's own. */
    onTab: ((PhoneTab) -> Unit)? = null,
    onProfile: (() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    val state = remember { TabBarState() }
    val swipe = remember { androidx.compose.runtime.mutableFloatStateOf(0f) }
    Box(modifier) {
        CompositionLocalProvider(LocalTabBar provides state, LocalTabSwipe provides swipe, content = content)
        val menuValue = remember { mutableStateOf<MenuValue?>(null) }
        state.bar?.let { b ->
            CompositionLocalProvider(LocalTabBar provides null, LocalMotionPresence provides null, LocalBarMenu provides state.menu,
                LocalBarMenuValue provides menuValue, LocalTabSwipe provides swipe) {
                TopBar(b.chosen, waiting = b.waiting, onTab = b.onTab ?: onTab, onProfile = b.onProfile ?: onProfile, temporary = b.temporary)
            }
        }
        val m = menuValue.value
        if (state.menu.value && m != null) {
            // a tap anywhere else closes it
            Box(Modifier.fillMaxSize().pressable({ state.menu.value = false }).testTag("topbar-menu-scrim"))
            BarMenu(m, Modifier.align(Alignment.TopEnd).padding(top = 2.dp + Phone.profileButton + 10.dp, end = 16.dp + m.sideEnd)) { state.menu.value = false }
        }
    }
}

/**
 * Mobile.swift TopBar: the top of every page, a short black pill of tabs (the chosen one shows its name, PHN-801) and
 * the profile button with the link's state as its badge. [waiting] puts an amber dot on a tab that is not chosen. Inside a [TabBarHost] it only keeps its
 * room and gives its tabs to the host's bar. Not from the lab: [temporary], the temporary chat's dashed bubble beside the
 * profile button (the chat tab only; it takes its 42 and a gap from the tabs' room, as on the iPhone).
 */
@Composable
fun TopBar(
    chosen: PhoneTab,
    modifier: Modifier = Modifier,
    waiting: PhoneTab? = PhoneTab.TASKS,
    onTab: ((PhoneTab) -> Unit)? = null,
    onProfile: (() -> Unit)? = null,
    temporary: TemporaryToggle? = null,
) {
    val host = LocalTabBar.current
    if (host != null) {
        if (LocalMotionPresence.current?.leaving != true) SideEffect { host.bar = BarValue(chosen, waiting, onTab, onProfile, temporary) }
        Box(modifier.alpha(0f).clearAndSetSemantics { }) { Bar(chosen, Modifier, null, null, null, null) }
        return
    }
    Bar(chosen, modifier, waiting, onTab, onProfile, temporary)
}

/** Where the white pill is (MotionHosts' tab spring): the chosen tab's place, reached by a spring that may overshoot. */
private class Pill {
    val cells = mutableStateListOf<Rect?>().apply { repeat(PhoneTab.entries.size) { add(null) } }
    val x = Animatable(0f)
    val w = Animatable(0f)
    var placed by mutableStateOf(false)
}

@Composable
private fun Bar(
    chosen: PhoneTab,
    modifier: Modifier,
    waiting: PhoneTab?,
    onTab: ((PhoneTab) -> Unit)?,
    onProfile: (() -> Unit)?,
    temporary: TemporaryToggle? = null,
) {
    val pill = remember { Pill() }
    val reduced = rememberReducedMotion()
    val now by rememberUpdatedState(chosen)
    val swipe = LocalTabSwipe.current
    LaunchedEffect(pill) {
        snapshotFlow { pill.cells[now.ordinal] }.collect { target ->
            if (target == null) return@collect
            if (!pill.placed || reduced) {
                pill.x.snapTo(target.left)
                pill.w.snapTo(target.width)
                pill.placed = true
            } else {
                launch { pill.x.animateTo(target.left, Motion.tab.spec()) }
                launch { pill.w.animateTo(target.width, Motion.tab.spec()) }
            }
        }
    }
    // a page swipe moves the pill itself, from the tab the swipe began on toward the next one, as far as the page has
    // gone; once the tab has changed, its spring carries on from there (no jump back to the old tab first)
    LaunchedEffect(pill, swipe) {
        if (swipe == null) return@LaunchedEffect
        var base: PhoneTab? = null
        snapshotFlow { swipe.floatValue }.collect { f ->
            val from = base ?: now
            if (now != from) { if (f == 0f) base = null; return@collect }
            val a = pill.cells[from.ordinal] ?: return@collect
            if (f == 0f) {
                if (base != null && pill.placed) { pill.x.snapTo(a.left); pill.w.snapTo(a.width) }
                base = null
                return@collect
            }
            base = from
            val b = pill.cells.getOrNull(from.ordinal + if (f > 0f) 1 else -1) ?: return@collect
            val t = kotlin.math.abs(f).coerceIn(0f, 1f)
            pill.x.snapTo(a.left + (b.left - a.left) * t)
            pill.w.snapTo(a.width + (b.width - a.width) * t)
            pill.placed = true
        }
    }
    // decision: PHN-801 — the chosen tab's name in the pill; the tabs share what is left (the lab's 46 at most); the
    // link's state is a badge on the profile button, whose page holds the connection
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val conn = LocalConnection.current
    // decision: PHN-820 — the room is the window less its side insets (a cutout, the system bars) and the bar's margins
    val sides = LocalBarSides.current ?: run {
        val ins = WindowInsets.displayCutout.union(WindowInsets.systemBars)
        val dir = androidx.compose.ui.platform.LocalLayoutDirection.current
        with(density) { BarSides(ins.getLeft(this, dir).toDp(), ins.getRight(this, dir).toDp()) }
    }
    BoxWithConstraints(modifier.fillMaxWidth().padding(start = 16.dp + sides.start, end = 16.dp + sides.end, top = 2.dp, bottom = 2.dp)) {
        val name = with(density) { measurer.measure(chosen.title, FerbType.style(15f, FontWeight.SemiBold, Ink.black)).size.width.toDp() }
        val fit = barLayout(maxWidth, name, if (temporary != null) 2 else 1)
        val tabW = fit.tabWidth
        val menuOpen = LocalBarMenu.current
        val menuValue = LocalBarMenuValue.current
        if (fit.menu && temporary != null) {
            val value = MenuValue(temporary, onProfile, conn?.label, sides.end, conn?.mark)
            SideEffect { menuValue?.value = value }
        } else {
            SideEffect { menuValue?.value = null; menuOpen?.value = false }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            // The tabs are drawn twice in the same places: white over the bar, and dark only where the pill is, so a
            // tab reads on whatever is under it while the pill moves (a swipe, a tap), never white on white.
            Box(
                Modifier.background(com.ferb.design.LocalFerb.current, CircleShape).drawBehind { drawPill(pill, chosen) }
                    .padding(Phone.tabBarPadding),
            ) {
                Tabs(chosen, waiting, onTab, tabW, fit.showName, Ink.white, pill, Modifier.selectableGroup())
                Tabs(chosen, null, null, tabW, fit.showName, Ink.black, null,
                    Modifier.clearAndSetSemantics {}.drawWithContent {
                        val at = pill.cells[chosen.ordinal] ?: return@drawWithContent
                        val x = if (pill.placed) pill.x.value else at.left
                        val w = if (pill.placed) pill.w.value else at.width
                        clipRect(x, at.top, x + w, at.bottom) { this@drawWithContent.drawContent() }
                    })
            }
            Spacer(Modifier.weight(1f))
            if (fit.menu && temporary != null) {
                MenuButton(temporary, conn, open = menuOpen?.value == true) { menuOpen?.let { it.value = !it.value } }
                return@Row
            }
            if (temporary != null) {
                TemporaryButton(temporary, Modifier.testTag("temporary-chat"))
                Spacer(Modifier.width(Phone.barButtonGap))
            }
            val label = if (conn != null) "This phone. ${conn.label}" else "This phone"
            Box(
                Modifier.pressable(onProfile, label = label).semantics { contentDescription = label }
                    .size(Phone.profileButton).background(com.ferb.design.LocalFerb.current, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                FerbIcon(FerbIcons.person, 16f, Ink.white)
                // the link's state as a badge on the profile button (PHN-801; its sheet is a row on the profile page): 16
                // across, a shape as well as a colour, on a disc of FERB's surface at (1, 1) past the corner (PhoneTopBar)
                if (conn != null) LinkBadge(conn.mark, Modifier.align(Alignment.BottomEnd).offset(1.dp, 1.dp))
            }
        }
    }
}

/** The four tabs in one ink; [pill] given, each tab's place is told to it (the copy that is pressed and read). */
@Composable
private fun Tabs(
    chosen: PhoneTab,
    waiting: PhoneTab?,
    onTab: ((PhoneTab) -> Unit)?,
    tabW: Dp,
    showName: Boolean,
    ink: Color,
    pill: Pill?,
    modifier: Modifier,
) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(Phone.tabSpacing)) {
        for (tab in PhoneTab.entries) {
            val on = tab == chosen
            val dot = waiting == tab && !on
            Box(if (pill == null) Modifier else Modifier.onPlaced { c ->
                val r = c.boundsInParent()
                if (pill.cells[tab.ordinal] != r) pill.cells[tab.ordinal] = r
            }) {
                Row(
                    Modifier
                        .then(if (pill != null) Modifier.pressable(onTab?.let { { it(tab) } }, role = Role.Tab)
                            .semantics(mergeDescendants = true) {
                                selected = on
                                contentDescription = if (dot) "${tab.title}, something is waiting" else tab.title
                            } else Modifier)
                        .animateContentSize(Motion.enter())
                        .then(if (on) Modifier.padding(horizontal = Phone.tabPadding) else Modifier.width(tabW))
                        .then(if (pill != null) Modifier.testTag(if (on) "tab-chosen" else "tab-${tab.name.lowercase()}") else Modifier)
                        .heightIn(min = Phone.tabHeight),
                    horizontalArrangement = Arrangement.spacedBy(Phone.tabNameGap, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // PhoneTopBar draws each tab's one symbol, filled, chosen or not; the chosen tab's name fades in
                    FerbIcon(tab.chosenIcon, 16f, ink)
                    androidx.compose.animation.AnimatedVisibility(on && showName, enter = androidx.compose.animation.fadeIn(Motion.enter()),
                        exit = androidx.compose.animation.fadeOut(Motion.exit())) {
                        PhoneText(tab.title, 15f, FontWeight.SemiBold, ink, maxLines = 1)
                    }
                }
                if (dot) {
                    // PhoneTopBar's waiting dot: an 8 amber dot stroked 2 in FERB's surface on its edge, at (-6, 5) from the corner
                    Box(
                        Modifier.align(Alignment.TopEnd).offset((-5).dp, 4.dp).size(10.dp)
                            .background(com.ferb.design.LocalFerb.current, CircleShape).padding(2.dp).background(Ink.amber, CircleShape),
                    )
                }
            }
        }
    }
}

/**
 * The white pill under the chosen tab, where its spring has it; what overshoots the bar's ends is cut by the bar's own
 * round ends (PairIt's iPhone bar, ReceiverView.swift:322: `.clipShape(Capsule())`). Before the spring has a place it is
 * drawn at the chosen tab, so the first frame is never without it.
 */
private fun DrawScope.drawPill(pill: Pill, chosen: PhoneTab) {
    val target = pill.cells[chosen.ordinal] ?: return
    val pad = Phone.tabBarPadding.toPx()
    val x = if (pill.placed) pill.x.value else target.left
    val w = if (pill.placed) pill.w.value else target.width
    val pillOutline = { drawOutline(CircleShape.createOutline(Size(w, target.height), layoutDirection, this), Ink.white) }
    if (x >= 0f && x + w <= size.width - 2 * pad) {
        translate(pad + x, pad + target.top) { pillOutline() }
    } else {
        val bar = Path().apply { addOutline(CircleShape.createOutline(size, layoutDirection, this@drawPill)) }
        clipPath(bar) { translate(pad + x, pad + target.top) { pillOutline() } }
    }
}

/** The connection control (kb PHN-751): the profile button's round, with the link's mark in it. */
@Composable
fun ConnectionButton(c: Connection, modifier: Modifier = Modifier) {
    Box(
        modifier.pressable(c.onClick, label = c.label).semantics { contentDescription = c.label }
            .size(Phone.profileButton).background(com.ferb.design.LocalFerb.current, CircleShape),
        contentAlignment = Alignment.Center,
    ) { LinkBadge(c.mark, size = 40.dp) }
}

/**
 * The link's badge (the top bar exhibit's LinkMark): a disc of FERB's surface [size] across with the state as a shape
 * as well as a colour, so the five read at a glance and without colour: a green dot (direct), a green dot in a ring (his
 * own relay), a green ring (the shared relay: it works, big files wait), the spinner (connecting), an amber "!" (can't
 * reach).
 */
@Composable
fun LinkBadge(mark: LinkMark, modifier: Modifier = Modifier, size: Dp = Phone.linkBadge) {
    Box(modifier.size(size).background(com.ferb.design.LocalFerb.current, CircleShape), contentAlignment = Alignment.Center) {
        LinkMarkView(mark, size)
    }
}

/** The link's mark inside a badge [size] across. */
@Composable
fun LinkMarkView(mark: LinkMark, size: Dp, modifier: Modifier = Modifier) {
    val green = com.ferb.design.Lamp.green
    when (mark) {
        // FerbKit's LinkBadge: a green dot 3 in from the disc's edge, a green ring 2 wide there, the spinner 9 of 16, an
        // amber "!" 10 of 16
        LinkMark.DIRECT -> Box(modifier.size(size * 0.625f).background(green, CircleShape))
        LinkMark.OWN_RELAY -> Box(modifier.size(size * 0.72f).border(1.5.dp, green, CircleShape), contentAlignment = Alignment.Center) {
            Box(Modifier.size(size * 0.32f).background(green, CircleShape))
        }
        LinkMark.SHARED_RELAY -> Box(modifier.size(size * 0.625f).border(2.dp, green, CircleShape))
        LinkMark.CONNECTING -> Spinner(size * 0.5625f, Ink.white, modifier)
        LinkMark.UNREACHABLE -> Box(modifier.size(size * 0.625f).background(Ink.amber, CircleShape), contentAlignment = Alignment.Center) {
            androidx.compose.foundation.text.BasicText("!", style = FerbType.style(0f, FontWeight.Black, Ink.black)
                .copy(fontSize = with(androidx.compose.ui.platform.LocalDensity.current) { (size * 0.5f).toSp() }, letterSpacing = 0.sp,
                    lineHeight = with(androidx.compose.ui.platform.LocalDensity.current) { (size * 0.5f).toSp() }))
        }
    }
}

/**
 * The folded bar's one round button (PHN-820; the top bar exhibit): three lines 17 wide and 2 thick, 4 apart, on FERB's
 * surface; while the temporary chat is on the round turns white and the lines black, as the bubble does (instead of a
 * second badge); the link's badge where the profile button has it.
 */
@Composable
private fun MenuButton(temporary: TemporaryToggle, conn: Connection?, open: Boolean, onClick: () -> Unit) {
    val label = if (conn != null) "${temporary.more}. ${conn.label}" else temporary.more
    Box(
        Modifier.pressable(onClick, label = label).semantics { contentDescription = label; selected = open }
            .size(Phone.profileButton).background(if (temporary.on) Ink.white else com.ferb.design.LocalFerb.current, CircleShape)
            .testTag("topbar-menu"),
        contentAlignment = Alignment.Center,
    ) {
        // the on look (a white round, black lines) is what the tag marks
        androidx.compose.foundation.Canvas(Modifier.size(17.dp, 14.dp).then(if (temporary.on) Modifier.testTag("topbar-menu-temporary") else Modifier)) {
            drawHamburger(if (temporary.on) Ink.black else Ink.white)
        }
        if (conn != null) LinkBadge(conn.mark, Modifier.align(Alignment.BottomEnd).offset(3.dp, 3.dp))
    }
}

/** Three lines 17 wide and 2 thick with round caps, 4 apart (6 between centres), centred. */
private fun DrawScope.drawHamburger(ink: androidx.compose.ui.graphics.Color) {
    val w = 2.dp.toPx()
    val step = 6.dp.toPx()
    val cy = size.height / 2
    val half = w / 2
    for (i in -1..1) {
        val y = cy + i * step
        drawLine(ink, androidx.compose.ui.geometry.Offset(half, y), androidx.compose.ui.geometry.Offset(size.width - half, y), w,
            cap = androidx.compose.ui.graphics.StrokeCap.Round)
    }
}

/**
 * The folded bar's menu (PHN-820; the top bar exhibit's BarMenu): a card of FERB's surface 280 wide under the menu
 * button, two full rows with their state in words: the temporary chat (its bubble on a quiet round, the spinner while it
 * starts or ends; what it does or that it is on), then this phone (its icon with the link's badge, "This phone" and the
 * link's state, amber when it can't reach), which opens the profile page as the profile button does.
 */
@Composable
private fun BarMenu(m: MenuValue, modifier: Modifier, close: () -> Unit) {
    val t = m.temporary
    androidx.compose.foundation.layout.Column(
        modifier.width(280.dp).shadow(22.dp, androidx.compose.foundation.shape.RoundedCornerShape(com.ferb.design.PhoneRadius.card), clip = false,
            ambientColor = Ink.black.copy(alpha = 0.3f), spotColor = Ink.black.copy(alpha = 0.3f))
            .background(com.ferb.design.LocalFerb.current, androidx.compose.foundation.shape.RoundedCornerShape(com.ferb.design.PhoneRadius.card))
            .padding(6.dp).testTag("topbar-menu-panel"),
    ) {
        Row(
            Modifier.fillMaxWidth().pressable(if (t.busy) null else ({ close(); t.onClick() }), label = t.label)
                .semantics(mergeDescendants = true) { contentDescription = t.label; selected = t.on }.heightIn(min = 60.dp)
                .padding(horizontal = 12.dp, vertical = 10.dp).testTag("topbar-menu-temporary-row"),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(40.dp).background(if (t.on) Ink.white else Ink.darkFill, CircleShape), contentAlignment = Alignment.Center) {
                if (t.busy) Spinner(14.dp, if (t.on) Ink.black else Ink.white) else DashedBubble(t.on)
            }
            androidx.compose.foundation.layout.Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText(t.label, com.ferb.design.PhoneInk.STRONG, Ink.white, maxLines = 1)
                t.detail?.let { PhoneText(it, com.ferb.design.PhoneInk.NOTE, com.ferb.design.PhoneTone.onFerbDim) }
            }
        }
        Box(Modifier.fillMaxWidth().padding(start = 66.dp).height(1.dp).background(Ink.white.copy(alpha = 0.1f)))
        val label = if (m.connection != null) "This phone. ${m.connection}" else "This phone"
        Row(
            Modifier.fillMaxWidth().pressable(m.onProfile?.let { f -> { close(); f() } }, label = label)
                .semantics(mergeDescendants = true) { contentDescription = label }.heightIn(min = 60.dp)
                .padding(horizontal = 12.dp, vertical = 10.dp).testTag("topbar-menu-profile-row"),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(40.dp).background(Ink.darkFill, CircleShape), contentAlignment = Alignment.Center) {
                FerbIcon(FerbIcons.person, 16f, Ink.white)
                m.mark?.let { LinkBadge(it, Modifier.align(Alignment.BottomEnd).offset(3.dp, 3.dp), size = 18.dp) }
            }
            androidx.compose.foundation.layout.Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                PhoneText("This phone", com.ferb.design.PhoneInk.STRONG, Ink.white, maxLines = 1)
                m.connection?.let {
                    PhoneText(it, com.ferb.design.PhoneInk.NOTE, if (m.mark == LinkMark.UNREACHABLE) Ink.amber else com.ferb.design.PhoneTone.onFerbDim, maxLines = 1)
                }
            }
        }
    }
}
