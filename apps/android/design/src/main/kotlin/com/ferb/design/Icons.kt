package com.ferb.design

import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material.icons.outlined.NotificationImportant
import androidx.compose.material.icons.outlined.NotificationsOff
import androidx.compose.material.icons.outlined.Sensors
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.NearMe
import androidx.compose.material.icons.rounded.NearMe
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.rounded.NorthEast
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.automirrored.rounded.Reply
import androidx.compose.material.icons.outlined.ArrowCircleDown
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.DesktopWindows
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Inventory2
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.ShoppingCart
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.PauseCircle
import androidx.compose.material.icons.outlined.VideocamOff
import androidx.compose.material.icons.outlined.FileDownload
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.Fingerprint
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Link
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SignalCellularAlt
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.foundation.Image as FoundationImage
import androidx.compose.ui.unit.dp

/**
 * The lab draws SF Symbols, which Apple licenses for its own platforms only. Android draws the closest Material
 * Symbol (androidx material-icons-extended, Apache 2.0), one per SF name, so a later swap is one line here.
 */
object FerbIcons {
    val bubble = Icons.Outlined.ChatBubbleOutline          // bubble.left
    val bubbleFill = Icons.Rounded.ChatBubble              // bubble.left.fill
    val checklist = Icons.Rounded.Checklist                // checklist
    val folder = Icons.Outlined.Folder                     // folder
    val folderFill = Icons.Rounded.Folder                  // folder.fill
    val laptop = Icons.Outlined.LaptopMac                  // laptopcomputer
    val person = Icons.Rounded.Person                      // person.fill
    val chevronRight = Icons.Rounded.ChevronRight          // chevron.right
    val arrowDown = Icons.Rounded.ArrowDownward            // arrow.down (not from the lab: the chat's new-message pill)
    val check = Icons.Rounded.Check                        // checkmark
    val copy = Icons.Outlined.ContentCopy                  // doc.on.doc
    val eye = Icons.Outlined.Visibility                    // eye
    val stop = Icons.Rounded.Stop                          // stop.fill
    val plus = Icons.Rounded.Add                           // plus
    val mic = Icons.Outlined.Mic                           // mic
    val arrowUp = Icons.Rounded.ArrowUpward                // arrow.up
    val search = Icons.Rounded.Search                      // magnifyingglass
    val desktop = Icons.Outlined.DesktopWindows            // menubar.dock.rectangle
    val doc = Icons.Outlined.Description                   // doc
    val download = Icons.Outlined.ArrowCircleDown          // arrow.down.circle
    val sendFile = Icons.Outlined.UploadFile               // arrow.up.doc
    val phone = Icons.Outlined.Smartphone                  // iphone
    val cloud = Icons.Outlined.Cloud                       // cloud
    val server = Icons.Outlined.Dns                        // server.rack
    val sliders = Icons.Rounded.Tune                       // slider.horizontal.3
    val stopCircle = Icons.Outlined.StopCircle             // stop.circle
    val fingerprint = Icons.Rounded.Fingerprint            // touchid
    val qrScan = Icons.Rounded.QrCodeScanner               // qrcode.viewfinder
    val keyboard = Icons.Outlined.Keyboard                 // keyboard
    val help = Icons.AutoMirrored.Outlined.HelpOutline     // questionmark.circle
    val info = Icons.Outlined.Info                         // info.circle (not from the lab: a question's info icon, T-1346)
    val alert = Icons.Outlined.ErrorOutline                // exclamationmark.circle (FERB's alerts, kb PHN-791)
    val terminal = Icons.Rounded.Terminal                  // terminal
    val key = Icons.Outlined.Key                           // key
    val lock = Icons.Outlined.Lock                         // lock
    val lockFill = Icons.Rounded.Lock                      // lock.fill
    val backspace = Icons.AutoMirrored.Outlined.Backspace  // delete.left
    val close = Icons.Rounded.Close                        // xmark
    val reply = Icons.AutoMirrored.Rounded.Reply           // arrowshape.turn.up.left (not from the lab: FERB.app's reply arrow, APP-1146)
    val chevronUp = Icons.Rounded.ExpandLess               // chevron.up (the alerts' count, kb APP-1109)
    val chevronDown = Icons.Rounded.ExpandMore             // chevron.down
    val bell = Icons.Outlined.Notifications                // bell
    val location = Icons.Outlined.LocationOn               // location (not from the lab: the first run's asks, PHN-636)
    val camera = Icons.Outlined.PhotoCamera                // camera (the same)
    val link = Icons.Rounded.Link                          // link
    val cart = Icons.Outlined.ShoppingCart                 // cart
    val photo = Icons.Outlined.Image                       // photo
    val play = Icons.Rounded.PlayArrow                     // play.fill
    val waveform = Icons.Rounded.GraphicEq                 // waveform
    val code = Icons.Rounded.Code                          // chevron.left.forwardslash.chevron.right
    val archive = Icons.Outlined.Inventory2                // shippingbox
    val cellular = Icons.Rounded.SignalCellularAlt         // cellularbars (previews' status bar)
    val wifi = Icons.Rounded.Wifi                          // wifi (previews' status bar)
    val pauseCircle = Icons.Outlined.PauseCircle           // pause.circle
    val wifiOff = Icons.Rounded.WifiOff                    // wifi.slash
    val videoOff = Icons.Outlined.VideocamOff              // video.slash
    val saveDown = Icons.Outlined.FileDownload             // square.and.arrow.down
    // the redesign's sheets (phonemore.sheet.*, phonemore.android.*)
    val eyeSlash = Icons.Outlined.VisibilityOff            // eye.slash
    val bellBadge = Icons.Outlined.NotificationImportant   // bell.badge (the nearest: a bell with a mark on it)
    val bellSlash = Icons.Outlined.NotificationsOff        // bell.slash
    val antenna = Icons.Outlined.Sensors                   // antenna.radiowaves.left.and.right
    val personCircle = Icons.Outlined.AccountCircle        // person.crop.circle
    val nearMe = Icons.Outlined.NearMe                     // location (the arrow)
    val nearMeFill = Icons.Rounded.NearMe                  // location.fill
    val signOut = Icons.AutoMirrored.Outlined.Logout       // rectangle.portrait.and.arrow.right
    val trash = Icons.Outlined.Delete                      // trash
    val arrowUpRight = Icons.Rounded.NorthEast             // arrow.up.right

    /**
     * An SF Symbol set in a font of [points] is about that tall and a little wider; a Material Symbol's glyph fills
     * about 20 of its 24 units. Drawing the Material one in a box of 1.2 x points gives the same visual size.
     */
    const val SF_TO_MATERIAL = 1.2f
}

/** An icon drawn at the size the lab's `.font(.system(size: points))` gives it. Decorative unless [description]. */
@Composable
fun FerbIcon(icon: ImageVector, points: Float, tint: Color, modifier: Modifier = Modifier, description: String? = null) {
    FoundationImage(
        imageVector = icon,
        contentDescription = description,
        modifier = modifier.size((points * FerbIcons.SF_TO_MATERIAL).dp),
        colorFilter = ColorFilter.tint(tint),
    )
}
