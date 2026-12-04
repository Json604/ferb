import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
@testable import NotchCore
import FerbKit

/// The redesign's first run and system surfaces (T-1369) drawn off screen for the owner to compare with his lab,
/// picture by picture: every tour line in the notch at the lab's surface width (the chat's 440 and its 16 of glass),
/// the strip in the open chat, the guide beside a window and the menu bar icon in every state. The words are FERB's own
/// (IntroCopy), never the lab's samples. Written only when FERB_REDESIGN_SHOTS names a folder (into its `firstrun`
/// folder); the test itself checks that every line draws and that the notch is sized to what it draws.
@MainActor
final class FirstRunShotsTests: XCTestCase {
    private static let surfaceWidth = Metric.chatWidth + 16
    private static let cameraBand: CGFloat = 32

    private func folder() throws -> URL? {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: dir).appendingPathComponent("firstrun", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    private func write<V: View>(_ view: V, _ name: String, appearance: NSAppearance.Name = .darkAqua) throws -> CGSize {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: appearance)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        XCTAssertGreaterThan(size.height, 10, name)
        guard let folder = try folder() else { return size }
        // a picture: in a window that is never shown, so what draws itself on appearing (a tick) has drawn
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        return size
    }

    /// A line as the notch says it: grown out of the camera's band on FERB's black, on a dim desk.
    private func surface(_ line: IntroLine, _ name: String, skip: Bool = false, room: CGFloat? = nil,
                         track: IntroTrack? = nil) throws {
        let width = Self.surfaceWidth
        let natural = IntroNarrationView.height(line, width: width, inset: IntroNarrationView.surfaceInset,
                                                interactive: true, cameraSpace: Self.cameraBand)
        let height = min(natural, room ?? .greatestFiniteMagnitude)
        let view = IntroNarrationView(line: line, cameraSpace: Self.cameraBand, act: { _ in }, canSkip: skip, track: track)
            .frame(width: width, height: height, alignment: .top)
            .background(Color.black, in: NotchShape())
            .overlay(alignment: .top) {                          // the camera housing, for scale
                Capsule().fill(Color(white: 0.04)).frame(width: 185, height: 26).offset(y: -12)
            }
            .padding(.horizontal, Space.xl).padding(.bottom, Space.xl)
            .background(LinearGradient(colors: [Tone.ink4, Tone.ink2], startPoint: .top, endPoint: .bottom))
        let size = try write(view, name)
        if room == nil {
            XCTAssertEqual(size.height, natural + Space.xl, accuracy: 2, "\(name): the notch is sized to its line")
        }
    }

    /// The same line in the open chat, as the strip above the composer.
    private func strip(_ line: IntroLine, _ name: String) throws {
        let width = Metric.chatWidth - 50
        let view = IntroNarrationView(line: line, cameraSpace: 0, act: { _ in }, inset: IntroNarrationView.chatInset)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
            .frame(width: width)
            .padding(Space.l)
            .background(Color.black)
        try write(view, name)
    }

    // MARK: The tour

    // decision: APP-1161, APP-613, APP-685, APP-616
    func testTheTourDraws() throws {
        let since = Date()
        // Meet
        try surface(IntroCopy.hello, "setup.meet--hello")
        try surface(IntroCopy.gettingReady.waiting(since: since), "setup.meet--getting-ready")
        try surface(IntroCopy.loginItems, "setup.meet--macos-wants-your-ok")
        try surface(IntroCopy.loginItemsWaiting.waiting(since: since), "setup.meet--in-login-items")
        try surface(IntroCopy.serviceFailed("macOS didn’t start FERB’s background service (it’s switched off in Login Items). Check System Settings → General → Login Items → allow FERB, then choose Try again."),
                    "setup.meet--couldn’t-start")
        // Your FERB account
        try surface(IntroCopy.account, "setup.account--ask")
        try surface(IntroCopy.accountOpening(.google), "setup.account--opening-your-browser")
        try surface(IntroCopy.accountWaiting().waiting(since: since), "setup.account--waiting-in-the-browser")
        try surface(IntroCopy.accountWaiting(copied: true).waiting(since: since), "setup.account--link-copied")
        try surface(IntroCopy.accountSignedIn("maya@example.com"), "setup.account--signed-in")
        try surface(IntroCopy.accountFailed(AccountWords.offline, provider: .google), "setup.account--couldn’t-sign-in")
        try surface(IntroCopy.accountEnded(.expired), "setup.account--signed-out-elsewhere")
        try surface(IntroCopy.accountPhonesRemoved("maya@example.com", names: ["Maya’s iPhone"]), "setup.account--phones-removed")
        try surface(IntroCopy.accountFailed(AccountWords.cancelled, provider: .google), "setup.account.lines--failed")
        try surface(IntroCopy.accountEnded(.deleted), "setup.account.lines--ended")
        // Connecting an AI
        try surface(IntroCopy.signIn, "setup.connect--ask")
        try surface(IntroCopy.codexWaiting(nil).waiting(since: since), "setup.connect--chatgpt-in-the-browser")
        try surface(IntroCopy.openingClaude.waiting(since: since), "setup.connect--opening-claude")
        try surface(IntroCopy.claudeWaiting(nil).waiting(since: since), "setup.connect--claude-in-the-browser")
        try surface(IntroCopy.claudeCode, "setup.connect--paste-a-code")
        try surface(IntroCopy.otherWays, "setup.connect--other-ways")
        try surface(IntroCopy.pasteKey(.anthropic), "setup.connect--api-key")
        try surface(IntroCopy.pasteKey(.anthropic, problem: IntroCopy.notStorable), "setup.connect--key-looks-wrong")
        try surface(IntroCopy.checking(nil).waiting(since: since), "setup.connect--checking")
        try surface(IntroCopy.connected("Claude"), "setup.connect--connected")
        try surface(IntroCopy.signInFailed("Not signed in. Try again when you're ready.", retry: IntroCopy.Pick.claude),
                    "setup.connect--didn’t-connect")
        // Browsers
        try surface(IntroCopy.browsers, "setup.browsers--ask")
        try surface(IntroCopy.lookingAtBrowsers.waiting(since: since), "setup.browsers--looking")
        try surface(IntroCopy.pairing(Self.pairing(done: 1)).waiting(since: since), "setup.browsers--pairing-2-of-3")
        let partly = Self.pairing(done: 3, braveAdd: true)
        try surface(IntroCopy.notPaired(partly, message: "x"), "setup.browsers--partly-paired")
        let brave = try XCTUnwrap(partly.rows.last)
        try surface(IntroCopy.openingStore(brave).waiting(since: since), "setup.browsers--opening-the-store-page")
        try surface(IntroCopy.waitingForAdd(brave, added: false).waiting(since: since), "setup.browsers--waiting-to-be-added")
        try surface(IntroCopy.waitingForAdd(brave, added: true).waiting(since: since), "setup.browsers--turn-it-on-there")
        try surface(IntroCopy.readyToPair(brave), "setup.browsers--pair-it-now?")
        try surface(IntroCopy.paired(Self.pairing(done: 3)), "setup.browsers--paired")
        try surface(IntroCopy.noProfiles("FERB found no browser profiles on this Mac. Open your browser once, then try again."),
                    "setup.browsers--none-found")
        // FERB's own email
        try surface(IntroCopy.identity, "setup.email--ask")
        try surface(IntroCopy.identityAddress, "setup.email--which-account")
        try surface(IntroCopy.identityLooking.waiting(since: since), "setup.email--looking")
        try surface(IntroCopy.identityNotFound, "setup.email--not-found")
        let candidates = [["browser": "chrome", "browser_name": "Chrome", "folder": "Profile 3", "name": "FERB",
                           "email": "maya.ferb@example.com", "only": true],
                          ["browser": "brave", "browser_name": "Brave", "folder": "Profile 1", "name": "Assistant",
                           "email": "maya.ferb@example.com", "only": true]].compactMap(IdentityCandidate.init)
        try surface(IntroCopy.identityProfiles(candidates), "setup.email--which-profile")
        try surface(IntroCopy.identityPairing.waiting(since: since), "setup.email--setting-up")
        try surface(IntroCopy.identityResult("FERB's own account is set up and paired."), "setup.email--done")
        // Try: in the notch until the task starts, then the strip in the open chat
        try surface(IntroCopy.checking(nil).waiting(since: since), "setup.try--checking")
        try surface(IntroCopy.saw("You spend most of your day in Figma, Mail and Chrome. Your Downloads folder holds 214 files from the last month."),
                    "setup.try--what-i-saw")
        try surface(IntroCopy.thinking.waiting(since: since), "setup.try--thinking")
        let suggestions = ["Sort the 214 files in Downloads into folders", "Draft a reply to Sam about Thursday’s dinner"]
        try surface(IntroCopy.suggest(suggestions), "setup.try--two-suggestions")
        try surface(IntroCopy.noSuggestions, "setup.try--no-suggestions")
        try strip(IntroCopy.starting.waiting(since: since), "setup.try--starting-it")
        try strip(IntroCopy.running(.step(2, 3, "Moving pictures into Pictures")).waiting(since: since), "setup.try--on-it")
        try strip(IntroCopy.running(.asking).waiting(since: since), "setup.try--waiting-for-your-answer")
        try strip(IntroCopy.ran(.done, otherLeft: true), "setup.try--done")
        try strip(IntroCopy.ran(.failed, otherLeft: true), "setup.try--didn’t-work-out")
        try strip(IntroCopy.ran(.stopped, otherLeft: true), "setup.try--stopped")
        try strip(IntroCopy.ran(.stillRunning, otherLeft: false), "setup.try--keeps-running")
        try surface(IntroCopy.ran(.notStarted, otherLeft: false), "setup.try--couldn’t-start", skip: true)
        // Control
        try surface(IntroCopy.control(.toggle), "setup.control--double-tap", skip: true)
        try surface(IntroCopy.control(.toggle, lit: true), "setup.control--you-did-it", skip: true)
        try surface(IntroCopy.control(.toggle, open: .init(doubleTap: false, combo: "⌥⌘F")), "setup.control--your-own-shortcut",
                    skip: true)
        try surface(IntroCopy.control(.toggle, open: .init(doubleTap: false, combo: nil)), "setup.control--no-keys-set", skip: true)
        try surface(IntroCopy.control(.talk), "setup.control--talk", skip: true)
        try surface(IntroCopy.control(.talk, lit: true, listening: true), "setup.control--talking", skip: true)
        try surface(IntroCopy.control(.stop), "setup.control--stop", skip: true)
        try surface(IntroCopy.stopOffer(suggestions[0]), "setup.control--task-still-running", skip: true)
        try strip(IntroCopy.stopping.waiting(since: since), "setup.control--stopping")
        try strip(IntroCopy.stopped, "setup.control--stopped")
        try strip(IntroCopy.finishedFirst, "setup.control--let-it-finish")
        try surface(IntroCopy.control(.pause), "setup.control--pause", skip: true)
        try surface(IntroCopy.alreadyPaused, "setup.control--already-paused", skip: true)
        try surface(IntroCopy.controlsDone, "setup.control--you’ve-got-it", skip: true)
        // Home, coming back, the background part's repair
        try surface(IntroCopy.home(), "setup.home--that’s-it", skip: true)
        try surface(IntroCopy.resuming.waiting(since: since), "setup.reentry--picking-up")
        try surface(IntroCopy.startingService.waiting(since: since), "setup.reentry--starting-again")
        try surface(IntroCopy.accountEnded(.expired), "setup.reentry--signed-out")
        try surface(IntroCopy.gettingReady.waiting(since: since), "setup.repair--repairing")
        try surface(IntroCopy.serviceFailed("FERB didn't answer within 30 seconds."), "setup.repair--didn’t-answer")
        try surface(IntroCopy.serviceFailed("FERB's setup command stopped (exit status 1)."), "setup.repair--setup-stopped")
        // Long lines and small screens
        try surface(IntroCopy.accountEnded(.deleted), "setup.overflow--longest-line")
        try surface(IntroCopy.stopOffer("Find a quiet table for four near the office on Thursday at 8, check that it takes card payments, and book it under my name with a note that one of us is vegetarian"),
                    "setup.overflow--long-quote", skip: true)
    }

    // decision: APP-1192
    func testTheTrackAndTheRecapDraw() throws {
        let beats = IntroBeat.allCases
        let lines: [(IntroBeat, IntroLine)] = [
            (.meet, IntroCopy.hello), (.account, IntroCopy.account), (.signIn, IntroCopy.signIn),
            (.browsers, IntroCopy.browsers), (.identity, IntroCopy.identity),
            (.control, IntroCopy.control(.toggle)), (.home, IntroCopy.home())]
        for (beat, line) in lines {
            let name = "setup.track--" + IntroCopy.beatName(beat).lowercased().replacingOccurrences(of: " ", with: "-")
            try surface(line, name, skip: beat >= .permissions, track: IntroTrack(plan: beats, at: beat))
        }
        var permissions = IntroLine(text: "A few permissions, one step at a time.",
                                    detail: "5 of 8 allowed. Pick any permission, or follow along below.",
                                    choices: [.primary(IntroCopy.Pick.permissionsNext, "Set up Accessibility")])
        try surface(permissions, "setup.track--permissions", skip: true, track: IntroTrack(plan: beats, at: .permissions))
        permissions.detail = "7 of 8 allowed. Pick any permission, or follow along below."
        permissions.choices = [.primary(IntroCopy.Pick.permissionsNext, "Set up Screen Recording")]
        try surface(permissions, "setup.track--partial-tour", skip: true,
                    track: IntroTrack(plan: [.permissions, .home], at: .permissions))
        try surface(IntroCopy.running(.step(2, 3, "Moving pictures into Pictures")), "setup.track--try", skip: true,
                    track: IntroTrack(plan: beats, at: .tryIt))
        let task = "Sort the 214 files in Downloads into folders"
        var all = IntroCopy.Recap(email: "maya@example.com", ai: "Claude", permissions: (8, 8, []),
                                  browsers: (3, 3, nil, false), ownEmail: true, firstTask: (task, .done))
        let home = IntroTrack(plan: beats, at: .home)
        try surface(IntroCopy.recap(all), "setup.recap--everything-set", skip: true, track: home)
        all.permissions = (7, 8, ["Screen Recording"])
        all.browsers = (2, 3, "Brave’s Default profile", true)
        all.ownEmail = false
        try surface(IntroCopy.recap(all), "setup.recap--something-left", skip: true, track: home)
    }

    // decision: APP-613, APP-510, APP-1156
    func testThePermissionChecklistDraws() throws {
        let since = Date()
        func row(_ id: String, _ status: GrantStatus = .denied, restart: Bool = false, blocked: String = "") -> PermissionRow {
            PermissionRow(id: id, status: status, process: "daemon", required: true, pane: nil, requestable: true,
                          restartToCheck: restart, blocked: blocked)
        }
        func rows(_ on: Set<String>, blocked: String? = nil, notifications: GrantStatus = .notDetermined) -> [PermissionRow] {
            ["microphone", "location", "clipboard", "notifications", "input_monitoring", "accessibility", "full_disk_access",
             "screen_recording"].map { id in
                let restart = ["input_monitoring", "full_disk_access", "screen_recording"].contains(id)
                if id == blocked { return row(id, restart: restart, blocked: "Your Mac’s administrator manages this switch, so FERB can’t ask for it.") }
                return row(id, on.contains(id) ? .granted : (id == "notifications" ? notifications : .denied), restart: restart)
            }
        }
        let quick: Set<String> = ["microphone", "location", "clipboard", "notifications"]
        func overview(_ rows: [PermissionRow], selected: String? = nil, requesting: Bool = false, added: Bool = false,
                      busy: Bool = false, wait: GrantWait.Step? = nil, confirmed: String? = nil) -> IntroLine {
            IntroCopy.permissionOverview(rows: rows, selected: selected, requesting: requesting, added: added, busy: busy,
                                         wait: wait.map { GrantWait(id: selected ?? "", step: $0, at: since) },
                                         confirmed: confirmed)
        }
        try surface(IntroCopy.checkingPermissions.waiting(since: since), "setup.permissions--checking", skip: true)
        try surface(overview(rows([])), "setup.permissions--overview", skip: true)
        try surface(overview(rows([]), selected: "microphone", requesting: true, busy: true, wait: .asking),
                    "setup.permissions--asking-macos", skip: true)
        try surface(overview(rows(["microphone", "location", "clipboard"]), selected: "notifications", busy: true,
                             wait: .waitingForSwitch), "setup.permissions--answer-the-banner", skip: true)
        try surface(overview(rows(quick, notifications: .granted), confirmed: "notifications"),
                    "setup.permissions--quick-ones-allowed", skip: true)
        try surface(overview(rows(quick, notifications: .granted), selected: "input_monitoring", busy: true, wait: .opening),
                    "setup.permissions--opening-system-settings", skip: true)
        try surface(overview(rows(quick, notifications: .granted), selected: "input_monitoring", busy: true,
                             wait: .waitingForSwitch), "setup.permissions--waiting-for-the-switch", skip: true)
        try surface(overview(rows(quick, notifications: .granted), selected: "input_monitoring", added: true, busy: true,
                             wait: .waitingForSwitch), "setup.permissions--added-to-the-list", skip: true)
        try surface(overview(rows(quick, notifications: .granted), selected: "input_monitoring", busy: true,
                             wait: .restarting(seenOn: true)), "setup.permissions--restarting", skip: true)
        let im = quick.union(["input_monitoring"])
        try surface(overview(rows(im, notifications: .granted), confirmed: "input_monitoring"),
                    "setup.permissions--confirmed", skip: true)
        try surface(overview(rows(im, notifications: .granted), selected: "accessibility", busy: true, wait: .checking),
                    "setup.permissions--checking-with-macos", skip: true)
        try surface(overview(rows(im.union(["accessibility", "full_disk_access"]), notifications: .granted), selected: "screen_recording",
                             busy: true, wait: .restarting(seenOn: false)), "setup.permissions--restarting-to-check", skip: true)
        try surface(overview(rows(im.union(["accessibility", "full_disk_access"]), blocked: "screen_recording", notifications: .granted)),
                    "setup.permissions--one-needs-attention", skip: true)
        var all = overview(rows(Set(quick).union(["input_monitoring", "accessibility", "full_disk_access", "screen_recording"]),
                                notifications: .granted))
        all.text = IntroCopy.allAllowed.text
        all.done = true
        all.choices = []
        try surface(all, "setup.permissions--all-allowed", skip: true)
        // A short screen: the rows scroll inside the notch, the line and the choice stay
        try surface(overview(rows([])), "setup.overflow--small-screen", skip: true, room: 360)
        try surface(overview(rows(Set(quick).union(["input_monitoring", "accessibility", "full_disk_access"]), notifications: .granted)),
                    "setup.reentry--a-permission-switched-off", skip: true)
        try surface(overview(rows(Set(quick).union(["input_monitoring", "accessibility", "full_disk_access"]),
                                  notifications: .granted), confirmed: "full_disk_access"),
                    "setup.reentry--back-after-quit-&-reopen", skip: true)
    }

    /// Pair all for three profiles (two in Chrome, Brave's Default), `done` of them landed.
    static func pairing(done: Int, braveAdd: Bool = false) -> PairProgress {
        var progress = PairProgress()
        let todo: [[String: Any]] = [
            ["browser": "chrome", "folder": "Default", "name": "Personal", "label": "Google Chrome", "email": "maya@example.com"],
            ["browser": "chrome", "folder": "Profile 1", "name": "Work", "label": "Google Chrome", "email": "maya@studio.example"],
            ["browser": "brave", "folder": "Default", "name": "Default", "label": "Brave"]]
        progress.apply(["type": "plan", "profiles": 3, "todo": todo, "skipped": [[String: Any]]()])
        for (index, profile) in todo.enumerated() where index < done {
            var result = profile
            result["type"] = "result"
            let add = braveAdd && profile["browser"] as? String == "brave"
            result["paired"] = !add
            if add {
                result["can_add"] = true
                result["reason"] = "not_added"
                result["why"] = "FERB isn’t added here yet. Add opens FERB’s store page in that profile."
            }
            progress.apply(result)
        }
        return progress
    }

    // MARK: The guide

    // decision: APP-603, APP-639, APP-614
    func testTheGuideDraws() throws {
        let states: [(String, IntroLine, Bool)] = [
            ("cards.guide--pointing", IntroCopy.dragMe, false),
            ("cards.guide--waiting-for-you", IntroCopy.dragMe, true),
            ("setup.guide--login-items", IntroCopy.loginItemsOrb, true),
            ("setup.guide--two-switches", IntroCopy.dragBoth, true),
            ("setup.guide--added-to-the-list", IntroLine(text: "Added to the list",
                detail: "Turn FERB on, then choose Quit & Reopen if macOS asks. I’ll pick up here.", done: true), true),
            ("setup.guide--confirmed", IntroCopy.grantOn("input_monitoring"), false),
            ("setup.meet--switched-on", IntroCopy.switchedOn, false),
            ("setup.guide--beside-a-browser", IntroCopy.pairingOrb, true),
        ]
        for (name, line, waiting) in states {
            let state = OrbViewState()
            state.instruction = line
            state.waiting = waiting
            state.opacity = 1
            let view = ZStack {
                OrbCanvas(state: state)
                GuideFace(state: state).frame(width: OrbController.size.width, height: OrbController.size.height)
            }
            .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.74)], startPoint: .top, endPoint: .bottom))
            try write(view, name, appearance: .aqua)
        }
    }

    // MARK: FERB's alerts

    // decision: APP-1192
    func testFERBsAlertsDraw() throws {
        let alerts: [(String, FerbAlertView)] = [
            ("setup.alerts--set-up-from-this-app", FerbAlertView(title: "Set up FERB from this app?",
                message: "FERB’s background service currently runs ~/Code/ferb/target/release/ferb. Setting up from this "
                    + "app runs it from /Applications/FERB.app instead. Your data in ~/.ferb stays.",
                buttons: [.init(title: "Not Now", rank: .regular), .init(title: "Set Up From This App", rank: .primary)],
                width: 340)),
            ("setup.alerts--a-file-couldnt-open", FerbAlertView(title: "FERB couldn’t open “Q3 report.pdf”.",
                message: "Try Quick Look, or reveal the file in Finder.", buttons: [.init(title: "OK", rank: .primary)],
                width: 280)),
            ("setup.alerts--service-not-installed", FerbAlertView(title: "FERB’s background service isn’t installed.",
                message: "From a checkout, run:", buttons: [.init(title: "OK", rank: .primary)], width: 280,
                code: "ferb setup")),
        ]
        // Keep your Mac working while you're away? (AV-G40 / SU-G22): the two options and the switch, as the daemon's lid
        // line says it; with Open Login Items… while the helper waits for his switch
        func keepWorking(_ lid: PowerHelperPlan.ClosedLid) -> FerbAlertView {
            let titles = InsomniaDialog.buttons(lid)
            let ranks: [ButtonRank] = [.primary, .regular, .quiet]
            return FerbAlertView(title: InsomniaWords.title, message: InsomniaWords.lead,
                                 buttons: titles.enumerated().map { .init(title: $1, rank: ranks[min($0, 2)]) }, width: 400,
                                 accessory: AnyView(InsomniaDialog.Choices(form: InsomniaDialog.Form(),
                                                                           lidLine: InsomniaWords.closedLid(lid),
                                                                           ends: InsomniaWords.ends(minutes: 10))))
        }
        let keepAwake: [(String, FerbAlertView)] = [
            ("setup.alerts--keep-working-while-away", keepWorking(.keepsWorking)),
            ("setup.alerts--keep-working:-login-items", keepWorking(.needsApproval)),
        ]
        for (name, alert) in alerts + keepAwake {
            try write(alert.padding(48).background(LinearGradient(colors: [Tone.ink4, Tone.ink2], startPoint: .top,
                                                                  endPoint: .bottom)), name)
        }
    }

    // MARK: The menu bar icon

    // decision: APP-960, APP-961, APP-747
    func testTheMenuBarIconDraws() throws {
        func specimen(_ state: MenuBarState, tint: StatusTint?) -> some View {
            let image = MenuBarIcon.image(for: state, tint: tint)
            return VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: 14) {
                    Image(systemName: "wifi")
                    Group {
                        if tint == nil { Image(nsImage: image).renderingMode(.template) } else { Image(nsImage: image) }
                    }
                    .frame(width: 18, height: 18)
                    Image(systemName: "battery.75percent")
                }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, Space.m).frame(height: 30)
                .background(Color(hex: 0x2A1B4D), in: Radius.shape(Radius.control))
                Group {
                    if tint == nil {
                        Image(nsImage: image).renderingMode(.template).resizable().interpolation(.high)
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high)
                    }
                }
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 90, height: 90)
                .padding(Space.m)
                .background(Color(hex: 0x2A1B4D), in: Radius.shape(Radius.surface))
                Text(state.statusLine).ink(.caption, .dim)
            }
            .frame(width: 150, alignment: .leading)
        }
        /// The pill's phase each state shows with it: working while working, attention for a question, done when ready.
        func phase(_ state: MenuBarState) -> SessionPhase {
            switch state {
            case .working: return .working
            case .needsYou: return .attention
            case .ready: return .result
            default: return .ready
            }
        }
        for (name, tinted) in [("notch.menubar--in-the-menu-bar", false), ("notch.menubar--with-the-pill-hidden", true)] {
            let board = VStack(alignment: .leading, spacing: Space.xl) {
                HStack(alignment: .top, spacing: Space.l) {
                    ForEach(Array(MenuBarState.every.prefix(4).enumerated()), id: \.offset) { _, state in
                        specimen(state, tint: tinted ? state.dotTint(phase: phase(state), pillHidden: true) : nil)
                    }
                }
                HStack(alignment: .top, spacing: Space.l) {
                    ForEach(Array(MenuBarState.every.dropFirst(4).enumerated()), id: \.offset) { _, state in
                        specimen(state, tint: tinted ? state.dotTint(phase: phase(state), pillHidden: true) : nil)
                    }
                }
            }
            .padding(Space.xxl)
            .background(Color(hex: 0x0F0E0D))
            try write(board, name)
        }
    }
}
