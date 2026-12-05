package com.ferb.app

import android.app.Application
import android.os.Looper
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.ferb.app.model.ChatRow
import com.ferb.app.model.LocalFiles
import com.ferb.app.model.Phase
import com.ferb.app.model.Viewing
import com.ferb.app.ui.Host
import com.ferb.app.ui.LocalPdfOpener
import com.ferb.app.ui.Main
import com.ferb.app.ui.PdfPages
import com.ferb.core.KeyHealth
import com.ferb.core.KeyState
import com.ferb.design.Phone
import com.ferb.design.components.PhoneTab
import com.ferb.design.preview.labMoment
import com.ferb.design.screens.LabAndroidChrome
import com.ferb.design.screens.PhoneInsets
import com.ferb.design.screens.PhoneScreen
import com.ferb.mobile.GivenThing
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.nio.file.Files

/**
 * The chat's viewer (the owner, 2026-12-05: "i want a smooth curved box on teh chat view only, whatever size the chat is
 * - inside it ... i wanna see evey sent/attached all"): a tap on a thing in the chat opens it in a box over the chat,
 * its bytes fetched as the Files tab fetches; × closes it and a key place's copy goes then (PHN-11). Pictures of each
 * kind in app/src/test/screenshots (viewer-*.png).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(application = Application::class, qualifiers = "w412dp-h1000dp-port-mdpi")
class ViewerTest {
    @get:Rule val compose = createComposeRule()

    private val phone = FakePhone()
    private val root: File = Files.createTempDirectory("ferb-viewer").toFile()
    private val session = Session { 0L }
    private val vm by lazy {
        FerbViewModel(phone, session, Prefs(ApplicationProvider.getApplicationContext()), { true }, null, SavedStateHandle(),
            LocalFiles(root) { null }, account = testAccount()).also {
            it.prompts = object : Prompts {
                override fun signer(kind: com.ferb.core.KeyKind, why: com.ferb.app.model.Why) = FakeSigner(kind, false)
                override suspend fun local() = true
            }
        }
    }
    private val handedOut = ArrayList<String>()
    private val host = object : Host {
        override fun stayConnected(on: Boolean) {}
        override fun blockScreenshots(on: Boolean) {}
        override fun askNotifications() {}
        override fun pickFiles(forChat: Boolean) {}
        override fun handOut(key: String, file: File, name: String, share: Boolean) { handedOut += name }
    }
    private val base = UiState(gate = Gate.MAIN, link = FakePhone.status(), keys = KeyHealth(KeyState.OK, KeyState.OK, KeyState.OK))

    @Before
    fun setUp() {
        session.unlocked()
        session.foreground(true)
    }

    @After
    fun tearDown() { root.deleteRecursively() }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun until(what: String, cond: () -> Boolean) {
        val end = System.currentTimeMillis() + 5_000
        while (!cond() && System.currentTimeMillis() < end) { idle(); compose.mainClock.advanceTimeByFrame(); Thread.sleep(10) }
        assertTrue("waited for $what", cond())
    }

    private fun sent(name: String, path: String, kind: String, size: Long, pages: UInt? = null) =
        ChatRow.Owner("m:$name", "Here it is", listOf(name), null, paths = listOf(path)).also {
            phone.things = phone.things + (path to GivenThing(path, name, kind, size.toULong(), pages, false, false))
        }

    @Composable
    private fun Frame(rows: List<ChatRow>, pdf: ((File) -> PdfPages?)? = null) {
        Box(Modifier.size(Phone.frameWidth, Phone.frameHeight).testTag("phone")) {
            PhoneScreen(labMoment(22.5), insets = PhoneInsets.Lab, glide = false, sheet = { LabAndroidChrome() }) {
                val content: @Composable () -> Unit = { Main(vm, base.copy(conversation = "c1", rows = rows), PhoneTab.CHAT, home = false, PhoneInsets.Lab, labMoment(22.5), host) }
                if (pdf != null) CompositionLocalProvider(LocalPdfOpener provides pdf) { content() } else content()
            }
        }
    }

    private fun shoot(name: String, settle: Boolean = true) {
        compose.mainClock.autoAdvance = false
        if (settle) repeat(40) { compose.mainClock.advanceTimeByFrame() }
        compose.onNodeWithTag("phone").captureRoboImage("src/test/screenshots/$name", roborazziOptions = ScreenShotsTest.options)
        System.getenv("FERB_VIEWER_SHOTS")?.let { dir ->
            compose.onNodeWithTag("phone").captureRoboImage(File(dir, name).path, roborazziOptions = ScreenShotsTest.options)
        }
    }

    /** A photo-like picture: a sky over a sea and sand, drawn here. */
    private fun beach(): ByteArray {
        val b = android.graphics.Bitmap.createBitmap(800, 533, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(b)
        val p = android.graphics.Paint()
        p.shader = android.graphics.LinearGradient(0f, 0f, 0f, 300f, 0xFF6FB7E9.toInt(), 0xFFCFE8F7.toInt(), android.graphics.Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, 800f, 300f, p)
        p.shader = null
        p.color = 0xFF2B7FB4.toInt(); c.drawRect(0f, 300f, 800f, 400f, p)
        p.color = 0xFFE9D3A4.toInt(); c.drawRect(0f, 400f, 800f, 533f, p)
        p.color = 0xFFFFE08A.toInt(); c.drawCircle(620f, 110f, 54f, p)
        val out = java.io.ByteArrayOutputStream()
        b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    /** Two A4 pages of grey lines standing in for a PDF (Robolectric has no pdfium). */
    private val twoPages = { _: File ->
        object : PdfPages {
            override val count = 2
            override fun tall(page: Int) = 1.414f
            override fun draw(page: Int, width: Int): ImageBitmap {
                val h = (width * 1.414f).toInt()
                val b = android.graphics.Bitmap.createBitmap(width, h, android.graphics.Bitmap.Config.ARGB_8888)
                b.eraseColor(android.graphics.Color.WHITE)
                val c = android.graphics.Canvas(b)
                val p = android.graphics.Paint().apply { color = 0xFF222222.toInt() }
                c.drawRect(width * 0.1f, h * 0.07f, width * 0.6f, h * 0.07f + 14f, p)
                p.color = 0xFFBBBBBB.toInt()
                var y = h * 0.14f
                while (y < h * 0.9f) { c.drawRect(width * 0.1f, y, width * (if ((y / 22).toInt() % 5 == 4) 0.55f else 0.9f), y + 6f, p); y += 22f }
                return b.asImageBitmap()
            }
            override fun close() {}
        }
    }

    // His tap on his photo opens the chat's viewer: the photo fetched by its path, never another app (owner, 2026-12-05)
    // decision: PHN-894
    @Test
    fun a_tap_on_his_sent_picture_opens_it_in_the_chats_viewer_and_x_closes_it() {
        phone.fetchBytes = beach()
        phone.pictures = mapOf("/Users/o/Pictures/beach.png" to phone.fetchBytes)
        val row = sent("beach.png", "/Users/o/Pictures/beach.png", "picture", phone.fetchBytes.size.toLong())
        compose.setContent { Frame(listOf(row, ChatRow.Ferb("f", "Got it. That's the one from Sunday."))) }
        until("the tile") { runCatching { compose.onNodeWithContentDescription("beach.png", substring = true).assertIsDisplayed() }.isSuccess }
        until("its small picture") { vm.givenPictures.value.isNotEmpty() }
        assertNull(vm.viewer.value)
        shoot("viewer-before-picture.png")
        compose.mainClock.autoAdvance = true
        compose.onNodeWithContentDescription("beach.png", substring = true).performClick()
        val open = vm.viewer.value
        assertTrue("the viewer holds his picture", open?.what is Viewing.MacFile && (open.what as Viewing.MacFile).path == "/Users/o/Pictures/beach.png")
        until("the picture's bytes") { vm.transfers.list.value.firstOrNull { it.key == vm.viewer.value?.key }?.phase == Phase.DONE }
        assertTrue("fetched by its path", phone.calls.any { it.startsWith("fetch:/Users/o/Pictures/beach.png") })
        assertTrue("never on the Files tab", vm.transfers.list.value.all { it.viewer })
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithTag("viewer-picture").assertIsDisplayed() }.isSuccess }
        shoot("viewer-picture.png")
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag("viewer-close").performClick()
        assertNull(vm.viewer.value)
        // a finished file stays in the app's cache like any fetched file (PHN-515)
        assertEquals(1, vm.transfers.list.value.size)
        assertTrue(handedOut.isEmpty())
    }

    // decision: PHN-11
    @Test
    fun a_key_places_file_goes_when_the_viewer_closes_and_an_unfinished_fetch_stops() {
        vm.view(Viewing.MacFile("/Users/o/.ssh/notes.txt", "notes.txt", 10, closed = true))
        until("the key place's file") { vm.transfers.list.value.firstOrNull()?.phase == Phase.DONE }
        assertTrue(vm.transfers.list.value.single().keyPlace)
        vm.closeViewer()
        until("its copy gone") { vm.transfers.list.value.isEmpty() }

        phone.fetchGate = kotlinx.coroutines.CompletableDeferred()
        vm.view(Viewing.MacFile("/Users/o/Movies/trip.mov", "trip.mov", 10))
        until("the video coming") { vm.transfers.list.value.firstOrNull()?.phase == Phase.RUNNING }
        vm.closeViewer()
        until("the fetch stopped and gone") { vm.transfers.list.value.isEmpty() }
    }

    @Test
    fun a_kind_the_phone_cant_draw_is_fetched_only_for_open_with() {
        vm.view(Viewing.MacFile("/Users/o/Documents/Budget.numbers", "Budget.numbers", 10))
        assertNull(vm.viewer.value?.key)
        assertFalse(phone.calls.any { it.startsWith("fetch:") })
        vm.viewerFetch()
        until("its bytes") { vm.transfers.list.value.firstOrNull()?.phase == Phase.DONE }
        assertTrue(phone.calls.any { it.startsWith("fetch:/Users/o/Documents/Budget.numbers") })
    }

    @Test
    fun a_pdf_pages_in_the_viewer() {
        val row = sent("Lease.pdf", "/Users/o/Documents/Lease.pdf", "document", 248_000, pages = 2u)
        compose.setContent { Frame(listOf(row), pdf = twoPages) }
        until("the tile") { runCatching { compose.onNodeWithContentDescription("Lease.pdf", substring = true).assertIsDisplayed() }.isSuccess }
        compose.onNodeWithContentDescription("Lease.pdf", substring = true).performClick()
        until("its bytes") { vm.transfers.list.value.firstOrNull()?.phase == Phase.DONE }
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithTag("viewer-pdf").assertIsDisplayed() }.isSuccess }
        shoot("viewer-pdf.png")
    }

    @Test
    fun a_text_file_reads_in_the_viewer() {
        phone.fetchBytes = ("# Trip notes\n\nFlights: Friday 7:40 from SFO, back Monday night.\nHotel: the one by the harbour, two nights.\n\n" +
            "- Passport and charger\n- Book the ferry for Saturday morning\n- Ask Maya about the dinner place\n").toByteArray()
        val row = sent("Trip notes.md", "/Users/o/Documents/Trip notes.md", "document", phone.fetchBytes.size.toLong())
        compose.setContent { Frame(listOf(row)) }
        until("the tile") { runCatching { compose.onNodeWithContentDescription("Trip notes.md", substring = true).assertIsDisplayed() }.isSuccess }
        compose.onNodeWithContentDescription("Trip notes.md", substring = true).performClick()
        until("its bytes") { vm.transfers.list.value.firstOrNull()?.phase == Phase.DONE }
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithTag("viewer-text").assertIsDisplayed() }.isSuccess }
        shoot("viewer-text.png")
    }

    /** Where the node tagged [tag] is drawn now. */
    private fun at(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot

    // The owner, 2026-12-05: "i didnt wanted an abrupt open ... it shoudl be smooth expanded transition with curved
    // borders": the box grows out of the tile he tapped, and shrinks back into it when it closes.
    // decision: PHN-894, PHN-896, APP-1227
    @Test
    fun the_viewer_grows_out_of_the_tile_he_tapped_and_shrinks_back_into_it() {
        phone.fetchBytes = beach()
        phone.pictures = mapOf("/Users/o/Pictures/beach.png" to phone.fetchBytes)
        val row = sent("beach.png", "/Users/o/Pictures/beach.png", "picture", phone.fetchBytes.size.toLong())
        compose.setContent { Frame(listOf(row, ChatRow.Ferb("f", "Got it. That's the one from Sunday."))) }
        until("the tile") { runCatching { compose.onNodeWithContentDescription("beach.png", substring = true).assertIsDisplayed() }.isSuccess }
        until("its small picture") { vm.givenPictures.value.isNotEmpty() }
        val tile = compose.onNodeWithContentDescription("beach.png", substring = true).fetchSemanticsNode().boundsInRoot
        // its bytes held on their way, so the frame drawn mid-open is the same every run
        phone.fetchGate = kotlinx.coroutines.CompletableDeferred()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithContentDescription("beach.png", substring = true).performClick()
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.advanceTimeByFrame()
        val early = at("chat-viewer")
        // a few frames in it is still about the tile's size, where the tile is
        assertTrue("starts near the tile's size: $early vs $tile", early.width < tile.width * 1.6f && early.height < tile.height * 1.8f)
        assertTrue("starts where the tile is: $early vs $tile", early.overlaps(tile))
        compose.mainClock.advanceTimeBy(100)
        shoot("viewer-opening.png", settle = false)
        val mid = at("chat-viewer")
        assertTrue("grows: $mid after $early", mid.width > early.width && mid.height > early.height)
        compose.mainClock.advanceTimeBy(1_000)
        val whole = at("chat-viewer")
        assertTrue("then fills the chat: $whole", whole.width > mid.width && whole.height > mid.height && whole.width > tile.width * 1.5f)
        // × shrinks it back into the tile, then it is gone
        compose.onNodeWithTag("viewer-close").performClick()
        assertNull(vm.viewer.value)
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.advanceTimeBy(150)
        val going = at("chat-viewer")
        assertTrue("shrinks toward the tile: $going", going.width < whole.width && going.overlaps(tile))
        compose.mainClock.advanceTimeBy(1_000)
        compose.onNodeWithTag("chat-viewer").assertDoesNotExist()
    }

    // A picture FERB showed that the Mac no longer holds (it lives in the daemon's memory only, ORCH-807; a restart
    // loses it): its place with FERB.app's own line, as the Mac draws it (the owner, 2026-12-05: "on phone there is no
    // error message like this, shouldnt there be???")
    // decision: ORCH-807
    // decision: PHN-894, PHN-896
    @Test
    fun a_picture_the_mac_no_longer_holds_says_so_where_it_was() {
        val answer = com.ferb.app.model.AnswerUi(true, com.ferb.design.components.plainBlocks("Here is the back room."),
            "Here is the back room.", null, emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), emptyList(), null,
            pictures = listOf(com.ferb.app.model.PictureShown("pic-gone", "The back room")))
        val rows = listOf(ChatRow.Owner("o1", "What does the back room look like?", emptyList(), null), ChatRow.Answer("o1:answer", answer))
        compose.setContent { Frame(rows) }
        until("the Mac's answer") { "pic-gone" in vm.picturesGone.value }
        assertTrue(phone.calls.contains("shown:pic-gone"))
        compose.onNodeWithText("This picture is no longer available.").assertIsDisplayed()
        compose.onNodeWithTag("picture-gone:pic-gone").assertIsDisplayed()
        shoot("answer-picture-gone.png")
        // it is never offered to the viewer
        assertFalse(vm.shownPictures.value.containsKey("pic-gone"))
    }

    @Test
    fun a_file_the_phone_cant_draw_says_its_name_and_size_with_open_with() {
        val row = sent("Budget 2027.numbers", "/Users/o/Documents/Budget 2027.numbers", "document", 1_840_000)
        compose.setContent { Frame(listOf(row)) }
        until("the tile") { runCatching { compose.onNodeWithContentDescription("Budget 2027.numbers", substring = true).assertIsDisplayed() }.isSuccess }
        compose.onNodeWithContentDescription("Budget 2027.numbers", substring = true).performClick()
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithTag("viewer-other").assertIsDisplayed() }.isSuccess }
        shoot("viewer-other.png")
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag("viewer-open-with").performClick()
        until("handed to the system's Open with") { handedOut == listOf("Budget 2027.numbers") }
    }
}
