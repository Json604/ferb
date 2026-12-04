import XCTest

/// The app on the simulator, from the outside: what a person sees at launch. The simulator has no Mac to pair with,
/// so these stop where a Mac would be needed. `-FERBUITestUnlock` is honoured only by a Debug build on the simulator
/// (FerbAppUI Prompts): it stands in for the Face ID or passcode sheet, which a UI test cannot answer.
final class FERBUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// A fresh install signed in to an invented account (`-FERBUITestSignedIn`: in memory, a stand-in site; nothing
    /// leaves the simulator).
    private func launch(_ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestUnlock", "YES", "-FERBUITestFresh", "YES", "-FERBUITestFirstRunDone", "YES",
                               "-FERBUITestSignedIn", "YES"] + more
        app.launch()
        return app
    }

    /// Phone first (kb PHN-829): "FERB runs on your Mac", then on to the pairing page.
    private func toPairing(_ app: XCUIApplication, timeout: Double = 30) {
        XCTAssertTrue(app.staticTexts["FERB runs on your Mac"].waitForExistence(timeout: timeout), "phone first, signed in")
        app.buttons["I've installed it — pair now"].tap()
        XCTAssertTrue(app.staticTexts["Use FERB from your phone"].waitForExistence(timeout: 10))
    }

    /// A fresh install shows the sign-in after the unlock and nothing of FERB's before it (kb PHN-827); the sheet's
    /// stand-in closes at once and the page says so.
    // decision: PHN-839, PHN-835
    func testAFreshInstallSignsInFirst() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestUnlock", "YES", "-FERBUITestFresh", "YES", "-FERBUITestFirstRunDone", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to FERB"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Continue with Google"].exists)
        XCTAssertTrue(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.staticTexts["Use FERB from your phone"].exists)
        XCTAssertFalse(app.staticTexts["FERB runs on your Mac"].exists)
        app.buttons["Continue with Google"].tap()
        XCTAssertTrue(app.staticTexts["Sign-in was cancelled. Try again when you're ready."].waitForExistence(timeout: 10))
    }

    /// A fresh install asks for what FERB needs once, after the unlock (kb PHN-636); Not now still leads to pairing
    /// (PHN-639).
    // decision: PHN-635, PHN-636, PHN-639
    func testTheFirstRunAsksOnceAndNotNowStillPairs() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestUnlock", "YES", "-FERBUITestFresh", "YES", "-FERBUITestSignedIn", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Before you start"].waitForExistence(timeout: 30), "the first run's asks after the unlock")
        app.buttons["Not now"].tap()
        toPairing(app, timeout: 10)   // pairing with everything declined
        // never again on a relaunch: FirstRunTests (a relaunch here would meet the simulator's own passcode sheet)
    }

    /// The screenshot shield on this iOS: the secure canvas is found and the shielded half is drawn where it belongs
    /// beside a plain half, taking touches through (kb PHN-811). Whether a screenshot is blank needs an iPhone (the live
    /// check): the simulator does not honour the mark.
    // decision: PHN-811
    func testTheShieldIsFoundAndDrawnInPlace() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestShield", "YES"]
        app.launch()
        let plain = app.staticTexts["shield-plain"], shielded = app.otherElements["shield-shielded"]
        XCTAssertTrue(plain.waitForExistence(timeout: 30))
        XCTAssertTrue(shielded.waitForExistence(timeout: 10))
        XCTAssertEqual(shielded.label, "shielded", "this iOS builds the secure canvas")
        XCTAssertEqual(shielded.frame.minY, plain.frame.maxY, accuracy: 1)
        XCTAssertEqual(shielded.frame.height, plain.frame.height, accuracy: 1)
        XCTAssertTrue(shielded.isHittable)
    }

    /// Opening FERB asks by itself: the stand-in prompt passes at once and the pairing page shows, nothing tapped.
    // decision: PHN-835, PHN-794, PHN-615
    func testLaunchAsksByItselfAndOpensThePairingPage() throws {
        let app = launch()
        toPairing(app)   // a fresh install signed in pairs first
    }

    /// A cancelled prompt leaves the lock page with its button and does not come back by itself; the button asks.
    // decision: PHN-835, PHN-794, PHN-615, PHN-616
    func testACancelledPromptWaitsForTheButton() throws {
        let app = launch(["-FERBUITestCancelPrompts", "1"])
        XCTAssertTrue(app.staticTexts["FERB is locked"].waitForExistence(timeout: 30), "nothing of FERB's before the lock")
        XCTAssertTrue(app.buttons["unlock"].waitForExistence(timeout: 10))
        // a second prompt by itself would pass at once and open the phone-first page
        XCTAssertFalse(app.staticTexts["FERB runs on your Mac"].waitForExistence(timeout: 4), "no prompt again after a cancel")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait
        XCTAssertFalse(app.staticTexts["FERB runs on your Mac"].waitForExistence(timeout: 3), "none after a turn of the phone")
        app.buttons["unlock"].tap()
        XCTAssertTrue(app.staticTexts["FERB runs on your Mac"].waitForExistence(timeout: 30))
    }

    // decision: PHN-442, PHN-564
    func testATypedCodeTheMacNeverMadeIsRefusedInPlainWords() throws {
        let app = launch()
        toPairing(app)
        let typeCode = app.buttons["Type code"]
        XCTAssertTrue(typeCode.waitForExistence(timeout: 30))
        typeCode.tap()
        let field = app.textFields["FERB-…"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("FERB-not-a-code")
        app.buttons["Pair"].tap()
        XCTAssertTrue(app.staticTexts["That code didn't work. Check it on your Mac and try again."].waitForExistence(timeout: 30))
    }

    /// The scanner on a phone without a camera (the simulator) says so and offers the typed code.
    // decision: PHN-564, PHN-619
    func testTheScannerWithoutACameraOffersTheTypedCode() throws {
        let app = launch()
        toPairing(app)
        let scan = app.buttons["Scan the code"]
        XCTAssertTrue(scan.waitForExistence(timeout: 30))
        scan.tap()
        XCTAssertTrue(app.staticTexts["This iPhone has no camera FERB can use here. Type the code instead."].waitForExistence(timeout: 10))
    }

    /// Leaving FERB for the Home Screen and coming back within five minutes doesn't lock it (PHN-15).
    // decision: PHN-15, PHN-811
    func testComingBackSoonStaysOpen() throws {
        let app = launch()
        toPairing(app)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Use FERB from your phone"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["FERB is locked"].exists)
    }

    /// Terminal over a stand-in Mac (T-1367, `-FERBUITestTerminal`, Debug on the simulator): the real page (xterm.js in
    /// the web view, the hidden field, the quick keys). Keys typed on the system keyboard reach the "Mac" one by one;
    /// Backspace on an empty field is still a DEL; Enter is CR; a tap on the terminal never takes the keyboard from the
    /// hidden field (typing after it still arrives); Esc and the sticky Ctrl go as control keys. Pictures of the page
    /// are written where TEST_RUNNER_FERB_SHOTS says (for a person to look at; never compared).
    // decision: PHN-857, HAND-730
    func testTerminalTypesLiveAndATapNeverTakesTheKeyboard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestTerminal", "YES"]
        app.launch()
        let received = app.staticTexts["terminal-received"]
        XCTAssertTrue(received.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Esc"].waitForExistence(timeout: 30), "the terminal page with its quick keys")
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        sleep(2)
        shoot(app, "terminal-replay")
        web.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "a tap on the terminal brings the keyboard")
        XCTAssertTrue(app.textViews["Terminal input"].firstMatch.waitForExistence(timeout: 10))
        app.typeText("ls")
        expect(received, "ls")
        // a tap on the terminal again: the keyboard stays with the hidden field (no space typed: the keyboard's own
        // autocorrection would be free to change a command word, which is the owner's choice, PHN-857)
        web.tap()
        sleep(1)
        app.typeText("-la")
        expect(received, "ls-la")
        shoot(app, "terminal-typed")
        // two back over "la", then Enter; then Backspace on the empty field is one more DEL
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        expect(received, "ls-la⌫⌫")
        app.typeText("\n")
        expect(received, "ls-la⌫⌫⏎")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        expect(received, "ls-la⌫⌫⏎⌫")
        app.buttons["Esc"].tap()
        expect(received, "⏎⌫^[")
        // the strip scrolls sideways to its later keys
        let ctrl = app.buttons["Ctrl"]
        let frame = ctrl.frame
        let width = app.windows.firstMatch.frame.width
        if frame.maxX > width - 8 {
            let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: width - 20, dy: frame.midY))
            let to = origin.withOffset(CGVector(dx: width - 20 - (frame.maxX - width + 60), dy: frame.midY))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        ctrl.tap()
        app.typeText("c")
        expect(received, "⏎⌫^[^C")
        shoot(app, "terminal-keys")
    }

    /// Swiping between the pages (the owner, 2026-12-03, `-FERBUITestPager`: the real top bar and pager over stand-in
    /// pages): a sideways drag on Chat lands on Tasks and the bar's pill goes with it, back again the other way; a drag on
    /// the message box's row of tiles scrolls the tiles and leaves the page where it is (nested scrolling: the inner
    /// row takes the drag first).
    func testASidewaysSwipeTurnsThePageAndTheTilesKeepTheirOwn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestPager", "YES"]
        app.launch()
        let chat = app.staticTexts["on-chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        let window = app.windows.firstMatch
        func drag(from: CGFloat, to: CGFloat, y: CGFloat) {
            let a = window.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y))
            let b = window.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        drag(from: 0.85, to: 0.15, y: 0.45)
        XCTAssertTrue(app.staticTexts["on-tasks"].waitForExistence(timeout: 5), "a swipe to the left turns Chat to Tasks")
        let tasksTab = app.buttons.matching(NSPredicate(format: "label == 'Tasks'")).firstMatch
        expectSelected(tasksTab)
        drag(from: 0.15, to: 0.85, y: 0.45)
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        expectSelected(app.buttons.matching(NSPredicate(format: "label == 'Chat'")).firstMatch)
        // on the tiles: the row scrolls, the page stays on Chat
        let tiles = app.descendants(matching: .any)["tiles"].firstMatch
        XCTAssertTrue(tiles.waitForExistence(timeout: 5))
        let y = tiles.frame.midY / window.frame.height
        drag(from: 0.85, to: 0.15, y: y)
        sleep(1)
        XCTAssertTrue(chat.isHittable, "a drag on the tiles leaves the page on Chat")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Chat'")).firstMatch.isSelected)
        shoot(app, "pager-tiles")
    }

    /// The pull and hold at the top of today's chat (the owner, 2026-12-04: "scroll down and hold for 1-2 seconds to go
    /// back", `-FERBUITestHoldPull`: the real chat list on a real scroll view): pulled down and let go at once, nothing;
    /// held half the time, nothing; held until the ring fills and let go, it opens once.
    func testAPullHeldUntilTheRingFillsOpensAndAShortOneDoesNot() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-FERBUITestHoldPull", "YES"]
        app.launch()
        let opened = app.staticTexts["opened"]
        XCTAssertTrue(opened.waitForExistence(timeout: 20))
        let window = app.windows.firstMatch
        func pull(hold: TimeInterval) {
            let a = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            let b = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .fast, thenHoldForDuration: hold)
        }
        pull(hold: 0.1)
        sleep(1)
        XCTAssertEqual(opened.label, "opened-0", "let go at once: nothing")
        pull(hold: 0.75)
        sleep(1)
        XCTAssertEqual(opened.label, "opened-0", "let go before the ring filled: nothing")
        pull(hold: 2.2)
        expect(opened, "opened-1")
        shoot(app, "hold-pull-opened")
    }

    private func expectSelected(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: element)
        wait(for: [done], timeout: 5)
    }

    private func expect(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        wait(for: [done], timeout: 10)
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["FERB_SHOTS"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
