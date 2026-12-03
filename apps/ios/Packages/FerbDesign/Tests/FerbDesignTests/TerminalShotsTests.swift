#if canImport(UIKit)
import SwiftUI
import XCTest
@testable import FerbDesign

/// Terminal on the phone (HAND-730, PHN-857, T-1367) at the lab's iPhone size, 402 by 874 points at one pixel a point,
/// against the committed goldens in Screenshots/terminal: the list with the banner of terminals opened before the hook,
/// the list with no banner and no sessions (the banner only when there are any), New terminal over the list, a
/// session's terminal (xterm.js is the app's web view; a still stand-in here) with its menu and a note, the list
/// reconnecting, and the Mac page with its Terminal row.
/// Android draws the same pages under the same names (PHN-416).
@MainActor
final class TerminalShotsTests: XCTestCase {
    private func shoot<V: View>(_ view: V, _ name: String) {
        let framed = view.frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
        Snapshot.assert(framed, size: PhoneInsets.labSize, path: "terminal/\(name).png")
    }

    // decision: HAND-730, PHN-857, PHN-416
    func testTheListWithTheBanner() {
        shoot(TerminalListPage(), "list")
    }

    /// No terminal opened before the hook: no banner at all; no sessions: what to do; the Mac's hook off: where to turn
    /// it on.
    // decision: HAND-730
    func testTheListWithNothingOpenHasNoBanner() {
        shoot(TerminalListPage(rows: [], banner: nil,
                               note: "Terminals you open on your Mac show up here once Terminal sessions on your phone is on in FERB on your Mac (Settings, Phone)."),
              "list-empty")
    }

    // decision: HAND-730, PHN-857
    func testNewTerminalOverTheList() {
        let view = ZStack {
            TerminalListPage()
            NewTerminalSheet(command: "claude") { CommandFieldLook(text: "claude", placeholder: "Empty for a plain terminal") }
        }
        shoot(view, "new")
    }

    /// The command is empty by default: the field says a plain terminal starts.
    // decision: HAND-730
    func testNewTerminalStartsPlainByDefault() {
        let view = ZStack {
            TerminalListPage()
            NewTerminalSheet(place: 0, folder: "~", canGoUp: false,
                             folders: ["Desktop", "Documents", "Downloads", "Projects"]) {
                CommandFieldLook(text: "", placeholder: "Empty for a plain terminal")
            }
        }
        shoot(view, "new-plain")
    }

    // decision: PHN-857, HAND-730
    func testASessionsTerminal() {
        shoot(TerminalPage(scrolls: false, screen: { TerminalStandIn() }, draft: { EmptyView() }), "page")
    }

    /// Reconnecting, Mac Width, Ctrl armed and the Draft box open.
    // decision: PHN-857
    func testASessionsTerminalWithTheDraftBox() {
        var keys = TerminalSample.keys
        keys[10].on = true
        keys[16].on = true
        let page = TerminalPage(status: "Reconnecting…", connected: false, fit: "Mac Width", keys: keys, scrolls: false, showsDraft: true,
                                screen: { TerminalStandIn() },
                                draft: {
                                    TerminalDraft(empty: false) {
                                        Text("rename the reminder to\nwater the basil").font(.system(size: 15)).foregroundStyle(Ink.white)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                })
        shoot(page, "page-draft")
    }

    /// The session's More menu: FERB's own dark panel under the bar (as the top bar's menu), not the system's sheet.
    // decision: PHN-416, PHN-857
    func testASessionsMenu() {
        shoot(TerminalPage(scrolls: false, menuOpen: true, screen: { TerminalStandIn() }, draft: { EmptyView() }), "page-menu")
    }

    /// Keys that may not have reached the Mac: the app's note over the page.
    // decision: PHN-857
    func testWhatYouTypedMayNotHaveArrived() {
        shoot(TerminalPage(scrolls: false, notice: "What you typed may not have reached your Mac.", screen: { TerminalStandIn() },
                           draft: { EmptyView() }), "page-notice")
    }

    /// The link dropped under the list: the turning mark says it comes again.
    // decision: PHN-857, PHN-416
    func testTheListReconnecting() {
        shoot(TerminalListPage(banner: nil, waiting: "Reconnecting…"), "list-reconnecting")
    }

    /// The Mac page with the Terminal row above Stop everything in its card (drawn only when the app gives it, so the lab's page stays).
    // decision: HAND-730, PHN-416
    func testTheMacPagesTerminalRow() {
        let view = PhoneScreen(moment: .lab(12.5), glide: false) {
            MacPage(terminal: (title: "Terminal", detail: "Opening it asks for Face ID"))
        }
        shoot(view, "mac-noon")
    }
}
#endif
