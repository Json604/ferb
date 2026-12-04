import XCTest
@testable import FERBNotch
@testable import NotchCore

/// The redesign's window (T-1369, APP-1161): five places in the sidebar, Settings as ten tabs with pages one step in,
/// and every place an older FERB knew landing where that thing lives now (STORE-403).
@MainActor
final class WindowPlacesTests: XCTestCase {
    // decision: APP-1161
    func testTheSidebarHasFivePlacesAndSettingsTenTabs() {
        XCTAssertEqual(FERBSection.allCases.map(\.title), ["Today", "History", "Week ahead", "Memory", "Settings"])
        XCTAssertEqual(SettingsTab.allCases.map(\.title),
                       ["In place", "General", "Notch", "Sound", "AI", "Browsers", "Permissions", "Phone", "Data", "About"])
        for tab in SettingsTab.allCases { XCTAssertEqual(SettingsTab(title: tab.title), tab) }
        XCTAssertNil(SettingsTab(title: "Thinking"), "the tab is AI now")
    }

    // decision: APP-1161
    func testTheWindowOpensOnTodayAndSettingsOnInPlace() {
        let selection = FERBWindowSelection()
        XCTAssertEqual(selection.section, .today)
        XCTAssertEqual(selection.title, "Today")
        selection.place = .settings()
        XCTAssertEqual(selection.settingsTab, .inPlace)
        XCTAssertEqual(selection.title, "In place")
    }

    /// One step in, never two: a page inside a tab has the way back, and choosing another tab leaves the page.
    // decision: APP-1161
    func testAPageInsideATabAndTheWayBack() {
        let selection = FERBWindowSelection()
        selection.place = .settings(.general)
        selection.open(.account)
        XCTAssertEqual(selection.inside, .account)
        XCTAssertEqual(selection.title, "Account")
        selection.back()
        XCTAssertNil(selection.inside)
        XCTAssertEqual(selection.title, "General")
        selection.place = .settings(.data, inside: .everythingStored)
        XCTAssertEqual(selection.inside, .everythingStored)
        selection.settingsTab = .about
        XCTAssertNil(selection.inside, "another tab leaves the page inside the last one")
        selection.place = .settings(.about, inside: .advanced)
        selection.section = .memory
        XCTAssertNil(selection.place.inside, "a page inside a tab belongs to Settings only")
        selection.opened = OpenedRequest(taskID: "t1", from: .memory)
        selection.section = .today
        XCTAssertNil(selection.opened, "another place leaves the request that was open")
    }

    /// Every page and Settings page of the window before the redesign, by its old name, lands where that thing lives
    /// now, so a route or a value from an older FERB never opens a place that no longer exists.
    // decision: STORE-403, APP-1161
    func testEveryOldPlaceLandsWhereThatThingLivesNow() {
        let expected: [(String, WindowPlace)] = [
            ("Tasks", WindowPlace(section: .today)),
            ("Schedules & Reminders", WindowPlace(section: .week)),
            ("Noticed", WindowPlace(section: .memory)),
            ("Memory", WindowPlace(section: .memory)),
            ("Account", .settings(.general, inside: .account)),
            ("General", .settings(.general)),
            ("Notch & Shortcuts", .settings(.notch)),
            ("Sounds & Notifications", .settings(.sound)),
            ("Thinking", .settings(.ai)),
            ("Browsers", .settings(.browsers)),
            ("Permissions", .settings(.permissions)),
            ("Phone", .settings(.phone)),
            ("Privacy", .settings(.data)),
            ("Data", .settings(.data)),
            ("Stored data", .settings(.data, inside: .everythingStored)),
            ("Advanced", .settings(.about, inside: .advanced)),
            ("About", .settings(.about)),
        ]
        for (old, place) in expected { XCTAssertEqual(WindowPlace.legacy(old), place, old) }
        // the old enum's case names, as code and a saved value spelled them
        for (old, new) in [("tasks", "Tasks"), ("schedules", "Schedules & Reminders"), ("noticed", "Noticed"),
                           ("account", "Account"), ("notch", "Notch & Shortcuts"), ("notifications", "Sounds & Notifications"),
                           ("ai", "Thinking"), ("privacy", "Privacy"), ("stored", "Stored data"), ("advanced", "Advanced")] {
            XCTAssertEqual(WindowPlace.legacy(old), WindowPlace.legacy(new), old)
        }
        XCTAssertNil(WindowPlace.legacy("Experience"), "a sidebar heading was never a place")
    }

    /// The window's controller takes the old routes' places: the menu bar's Open FERB Window, ⌘, and the phone's card.
    // decision: APP-1161
    func testTheControllerOpensEachPlace() {
        let controller = FERBWindowController(store: FERBWindowStore(rpc: ScriptedRPC()),
            actions: FERBAppActions(feedback: SoundFeedback(), cursor: CursorController(makePanels: false)))
        controller.select(.settings(.phone))
        XCTAssertEqual(controller.selection.section, .settings)
        XCTAssertEqual(controller.selection.settingsTab, .phone)
        controller.select(WindowPlace.legacy("Stored data")!)
        XCTAssertEqual(controller.selection.settingsTab, .data)
        XCTAssertEqual(controller.selection.inside, .everythingStored)
        controller.select(WindowPlace(section: .today))
        XCTAssertEqual(controller.selection.title, "Today")
    }

    /// The sidebar's foot says what FERB is doing from the menu bar's own state: the mark's mood follows it, and the
    /// counts are the notch's (what runs, what waits for the owner).
    // decision: APP-1161, APP-564, APP-1192
    func testTheSidebarFootFollowsTheMenuBarsState() {
        XCTAssertEqual(WindowFoot(state: .ready, running: 0, questions: 0).mood, .ready)
        XCTAssertEqual(WindowFoot(state: .working(2), running: 2, questions: 0).mood, .working)
        // re.window.sidebar: a question waiting keeps the working mood while tasks run
        let asks = WindowFoot(state: .needsYou(1), running: 2, questions: 1)
        XCTAssertEqual(asks.mood, .working)
        XCTAssertEqual(WindowFoot(state: .needsYou(1), running: 0, questions: 1).mood, .asks)
        XCTAssertTrue(asks.line.contains("2") && asks.detail.contains("1"), "\(asks.line) / \(asks.detail)")
        for quiet in [MenuBarState.paused, .stopped, .notRunning, .connecting, .settingUp] {
            XCTAssertEqual(WindowFoot(state: quiet, running: 0, questions: 0).mood, .paused, "\(quiet)")
        }
        let stopped = WindowFoot(state: .stopped, running: 0, questions: 0)
        XCTAssertEqual([stopped.line, stopped.detail], ["FERB is stopped", "Resume it on Today"])
        XCTAssertEqual(WindowFoot(state: .ready, running: 0, questions: 0, settingsNeedsYou: true).detail, "Settings needs you")
        // the menu bar's own words, split into the foot's two lines so neither is cut off
        let paused = WindowFoot(state: .paused, running: 0, questions: 0)
        XCTAssertTrue(MenuBarState.paused.statusLine.hasPrefix(paused.line + ": "), paused.line)
        XCTAssertFalse(paused.detail.isEmpty)
    }
}
