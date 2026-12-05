#if canImport(UIKit)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import UserNotifications
import XCTest
@testable import FerbAppUI

/// The app's own screens (FerbAppUI) drawn from the app model over a fake phone, at noon in Delhi on 2026-11-14 at the
/// lab's iPhone size: where the app shows a lab screen it must draw the design's golden (Android's ScreenShotsTest
/// does the same against :design's); app-only states have goldens of their own (Screenshots/app). Also the privacy
/// cover, the notification requests and the string catalog.
@MainActor
final class AppScreensTests: XCTestCase {
    private var rig: Rig!

    override func setUp() async throws { rig = Rig() }
    override func tearDown() async throws { rig.tearDown() }

    private func screen<V: View>(_ page: V) -> some View {
        PhoneScreen(moment: .lab(12.5), glide: false) { page }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
            .stillMotion()
    }

    private func shot<V: View>(_ page: V, app name: String) {
        AppSnapshot.assert(screen(page), size: PhoneInsets.labSize, path: "app/\(name).png")
    }

    /// Against the design's golden. 0.2 %: a page whose actions have callbacks wraps them in buttons, and a button
    /// places its label on whole points, so a label in a column of fractional width moves by under a point (the
    /// pairing page's "Type code": 450 pixels, 0.13 %); anything more is a real difference.
    private func same<V: View>(_ page: V, asDesign name: String) {
        AppSnapshot.assert(screen(page), size: PhoneInsets.labSize, path: name, at: AppSnapshot.designGolden("screens/\(name).png"),
                           allowed: 0.002)
    }

    // decision: PHN-416, PHN-509
    func testThePairingPageIsTheLabsAndItsProblemsSayWhatHappened() async {
        rig.phone.link = FakePhone.status(.idle, paired: false)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("pair") { vm.ui.gate == .pair }
        same(PairView(model: vm, insets: .lab), asDesign: "pair-noon")
        vm.note(nil)
        await vm.pair("FERB-wrong").value
        rig.phone.link = FakePhone.status(.waiting, paired: false,
                                          problem: LinkProblem(code: "pair_secret_wrong", detail: "The code is wrong.", allow: nil))
        await eventually("the pairing's problem") { vm.ui.pairError != nil }
        shot(PairView(model: vm, insets: .lab), app: "pair-wrong-code-noon")
    }

    /// The scanner with the camera on, at dawn, noon and night (kb PHN-618): the camera's picture is a stand-in larger
    /// than the frame and pushed up and to the right, as Android's phone drew it before; nothing of it may show outside
    /// the frame's well, the corner marks sit over it, and the hint and the card below stay clear.
    // decision: PHN-617, PHN-618, PHN-619, PHN-447, PHN-564
    func testTheScannerKeepsTheCameraInsideItsFrame() {
        let maroon = (r: UInt8(0x7A), g: UInt8(0x2E), b: UInt8(0x4A))
        for (name, hour) in [("dawn", 6.1), ("noon", 12.5), ("night", 22.5)] {
            let page = ScanPageLayout(state: .live, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) {
                ZStack {
                    Color(red: Double(maroon.r) / 255, green: Double(maroon.g) / 255, blue: Double(maroon.b) / 255)
                    Color.white.frame(width: 150, height: 110)
                }
                .frame(width: 420, height: 560)
                .offset(x: 60, y: -60)
            }
            let view = PhoneScreen(moment: .lab(hour), glide: false) { page }
                .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
                .stillMotion()
            let px = AppSnapshot.pixels(AppSnapshot.render(view, size: PhoneInsets.labSize).cgImage!)
            var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1, count = 0
            for y in 0..<px.height {
                for x in 0..<px.width {
                    let i = (y * px.width + x) * 4
                    guard px.bytes[i] == maroon.r, px.bytes[i + 1] == maroon.g, px.bytes[i + 2] == maroon.b else { continue }
                    count += 1
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            // the well (the redesign's phone.scan): 16 page margin + 12 card padding each side of 402 points, 330 high
            XCTAssertGreaterThan(count, 30_000, "\(name): the picture shows in the well")
            XCTAssertGreaterThanOrEqual(minX, 28, name)
            XCTAssertLessThanOrEqual(maxX, 374, name)
            XCTAssertLessThanOrEqual(maxY - minY + 1, 330, "\(name): no taller than the well")
            AppSnapshot.assert(view, size: PhoneInsets.labSize, path: "app/scanner-live-\(name).png")
        }
        shot(ScanPageLayout(state: .none, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) { EmptyView() }, app: "scanner-no-camera-noon")
        shot(ScanPageLayout(state: .notAsked, insets: .lab, onAllow: {}, onTypeCode: {}, onCancel: {}) { EmptyView() }, app: "scanner-camera-noon")
    }

    /// FERB's account pages at an iPhone SE's width and height (375 by 667, the smallest iOS 17 runs on) and the lab's
    /// (402 by 874): the sign-in, its line, and phone first, with the app's words.
    // decision: PHN-839, PHN-841, PHN-416, APP-1140
    func testTheSignInAndPhoneFirstPagesAtBothWidths() async {
        let phones: [(String, CGSize, PhoneInsets)] = [("375", CGSize(width: 375, height: 667), PhoneInsets(top: 20, bottom: 0)),
                                                       ("402", PhoneInsets.labSize, .lab)]
        rig.phone.link = FakePhone.status(.idle, paired: false)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("phone first") { vm.ui.gate == .pair && vm.ui.macFirst }
        func draw<V: View>(_ page: V, _ size: CGSize, _ insets: PhoneInsets) -> some View {
            PhoneScreen(moment: .lab(12.5), insets: insets, glide: false) { page }
                .frame(width: size.width, height: size.height)
                .stillMotion()
        }
        for (w, size, insets) in phones {
            AppSnapshot.assert(draw(MacFirstView(model: vm, insets: insets), size, insets), size: size, path: "app/mac-first-\(w)-noon.png")
        }
        rig.account.clearLocal()
        await eventually("sign-in") { vm.ui.gate == .signIn }
        for (w, size, insets) in phones {
            AppSnapshot.assert(draw(SignInView(account: rig.account, insets: insets), size, insets), size: size, path: "app/sign-in-\(w)-noon.png")
            AppSnapshot.assert(draw(SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"),
                                               apple: L.s("signin_apple"), footnote: L.s("signin_footnote"), line: L.s("signin_cancelled"),
                                               insets: insets), size, insets),
                               size: size, path: "app/sign-in-cancelled-\(w)-noon.png")
        }
        AppSnapshot.assert(draw(SignInPage(title: L.s("signin_title"), text: L.s("signin_text"), google: L.s("signin_google"),
                                           apple: L.s("signin_apple"), footnote: L.s("signin_footnote"), line: L.s("signin_finishing"),
                                           working: true, insets: .lab), PhoneInsets.labSize, .lab),
                           size: PhoneInsets.labSize, path: "app/sign-in-browser-402-noon.png")
    }

    /// Another account (owner kb PHN-842) at the lab's size: phone first while signing out, the Mac's refusal of this
    /// phone's account and its removal over it with "Use another account", and the sign-in after a sign-out the site
    /// didn't hear (PHN-843).
    // decision: PHN-842, PHN-843, PHN-416
    func testAnotherAccountWhereverThePhoneCanBeOnTheWrongOne() async {
        let words = "This phone is signed in as someone@example.com, but FERB on this Mac is signed in as other@example.com. Sign in with the same account on both."
        rig.phone.link = FakePhone.status(.idle, paired: false)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("phone first") { vm.ui.gate == .pair && vm.ui.macFirst }
        shot(MacFirstPage(title: L.s("macfirst_title"), text: L.s("macfirst_text", "someone@example.com"), address: L.s("macfirst_site"),
                          pairTitle: L.s("macfirst_pair"), signedInAs: L.s("signin_signed_in_as", "someone@example.com"),
                          otherTitle: L.s("account_other"), signingOut: L.s("account_signing_out"), insets: .lab),
             app: "mac-first-signing-out-noon")
        vm.choosePair()
        rig.phone.pairResult = .failed(.Refused(detail: words, linkCode: "account_mismatch"))
        await vm.pair("FERB-ABC").value
        XCTAssertTrue(vm.pairAccountRefused)
        shot(PairView(model: vm, insets: .lab), app: "pair-account-refused-noon")
        shot(MessagePage(title: L.s("removed_title"), text: words, action: L.s("pair_again"), insets: .lab,
                         other: AnyView(OtherAccountPill(model: vm).padding(.top, 4))), app: "removed-account-noon")
        rig.http.offline = true
        await vm.signOut().value
        await eventually("sign-in") { vm.ui.gate == .signIn }
        shot(SignInView(account: rig.account, insets: .lab), app: "sign-in-signed-out-unheard-noon")
    }

    // decision: PHN-416, PHN-835
    func testTheLockIsTheLabsUnlockPage() {
        same(UnlockPage(insets: .lab, bio: "Face ID", symbol: "faceid"), asDesign: "unlock-noon")
        shot(UnlockPage(insets: .lab, bio: L.bioWord(.touchID), symbol: "touchid"), app: "unlock-touch-id-noon")
    }

    // decision: PHN-566, PHN-416, PHN-801, PHN-847
    func testThisPhoneSaysWhatArrivesWhileFERBIsClosed() async {
        let sheet = ProfileSheet(macName: "MacBook Pro", pairedSince: "10 November", insets: .lab, lockOn: true,
                                 lockTitle: L.s("profile_lock").replacingOccurrences(of: "%@", with: "Face ID"),
                                 instead: (title: L.s("background_title"), detail: L.s("background_detail"), onClick: nil),
                                 // PHN-801: the connection's row first (the top bar's badge; its sheet on a tap)
                                 connection: AnyView(ConnectionRow(mark: .direct, state: L.s("conn_connected"),
                                                                   path: L.s("conn_direct"), onClick: nil)),
                                 // kb PHN-847: Lock FERB now under the switch
                                 lockNow: AnyView(CardRow(title: L.s("profile_lock_now"), detail: L.bio("profile_lock_now_detail", .faceID),
                                                          onClick: nil) { RowIcon(symbol: "lock.fill") } trailing: { EmptyView() }))
        AppSnapshot.assert(PhoneScreen(moment: .lab(12.5), glide: false, sheet: { sheet }, page: { HomePage(insets: .lab) })
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion(),
                           size: PhoneInsets.labSize, path: "app/profile-noon.png")
    }

    // decision: PHN-416, PHN-418
    func testTheMacOnTheSharedRelayAndWithNoLink() async {
        rig.phone.link = FakePhone.status(.online, paired: true, path: .publicRelay)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        shot(MacView(model: vm, waiting: nil), app: "mac-shared-relay-noon")
        rig.phone.link = FakePhone.status(.waiting, paired: true, path: .offline)
        await eventually("offline") { vm.ui.link?.phase == .waiting }
        shot(MacView(model: vm, waiting: nil), app: "mac-offline-noon")
    }

    /// "Until I'm back at my Mac" (PHN-611): the screen-use question with the third choice and its line, and the Mac
    /// tab's line with "Ask me again" while it holds (Android's question-until-back and mac-screen-use).
    // decision: PHN-611
    func testUntilImBackOnTheQuestionAndTheMacTab() async {
        let q = Question(approvalId: "ap-4", taskId: "t-1", title: "Use your screen for this?",
                         reason: "FERB needs to click in Keynote, which works only in front.", exact: nil, kind: "owner_question",
                         capability: "screen.foreground", options: ["Yes", "No"], labels: ["Use the screen", "Not now"], hidden: false,
                         needs: QuestionNeeds(canAnswer: true, needsUnlock: false, hidden: false, fingerprint: false, challenge: "ch-1",
                                              problem: nil, untilBack: true))
        let vm = rig.model()
        // the question on the composer (the redesign's re.phone.request; PHN-770's reason kept: never a sheet)
        AppSnapshot.assert(PhoneScreen(moment: .lab(12.5), glide: false) {
                               AskDock {
                                   QuestionCard(model: vm, approvalId: q.approvalId, title: q.title, reason: nil).environment(\.questions, [q])
                               } field: {
                                   PhoneComposer(placeholder: QuestionCard.fieldHint(q) ?? L.s("question_instead"), attach: false, docked: true)
                               }
                               .padding(16).padding(.bottom, PhoneInsets.lab.bottom).frame(maxHeight: .infinity, alignment: .bottom)
                           }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion(),
                           size: PhoneInsets.labSize, path: "app/question-until-back-noon.png")
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [],
                                       screenUse: ScreenUse(active: true, since: "2026-11-17T10:00:00+05:30", phone: "phone-1",
                                                            phoneName: "iPhone", canOffer: true))
        rig.phone.view = emptyView()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        await eventually("screen use") { vm.ui.status?.screenUse?.active == true }
        shot(MacView(model: vm, waiting: nil), app: "mac-screen-use-noon")
    }

    // ---- the privacy cover (PHN-811) ---------------------------------------------------------------------------

    private func centre<V: View>(_ v: V) -> (r: UInt8, g: UInt8, b: UInt8) {
        let image = AppSnapshot.render(v.frame(width: 200, height: 400), size: CGSize(width: 200, height: 400)).cgImage!
        let p = AppSnapshot.pixels(image)
        let i = (300 * p.width + 20) * 4
        return (p.bytes[i], p.bytes[i + 1], p.bytes[i + 2])
    }

    private var white: some View { Color.white }

    /// The app switcher and Control Center never see FERB: whenever the scene isn't active, the cover shows.
    // decision: PHN-811, PHN-15
    func testTheCoverShowsWheneverTheSceneIsNotActive() {
        let active = centre(white.ferbPrivacy(hideWhenCaptured: false, mustHide: false, capturedForTest: false).environment(\.scenePhase, .active))
        XCTAssertEqual(active.r, 255, "active: the app shows")
        for phase in [ScenePhase.inactive, .background] {
            let c = centre(white.ferbPrivacy(hideWhenCaptured: false, mustHide: false, capturedForTest: false).environment(\.scenePhase, phase))
            // FERB's own dark cover (the redesign's ink, APP-1192), never the app's white
            XCTAssertTrue(c.r < 20 && c.g < 20 && c.b < 20, "\(phase): covered, got \([c.r, c.g, c.b])")
        }
    }

    /// While the screen is recorded or mirrored: hidden by the owner's switch, and always for a private answer
    /// (mustHide); never otherwise.
    // decision: PHN-811, PHN-810, PHN-110
    func testACapturedScreenHidesFERBByTheSwitchAndAlwaysForWhatMustStayPrivate() {
        func shown(switchOn: Bool, must: Bool, captured: Bool) -> Bool {
            centre(white.ferbPrivacy(hideWhenCaptured: switchOn, mustHide: must, capturedForTest: captured).environment(\.scenePhase, .active)).r == 255
        }
        XCTAssertFalse(shown(switchOn: true, must: false, captured: true))
        XCTAssertFalse(shown(switchOn: false, must: true, captured: true))
        XCTAssertTrue(shown(switchOn: false, must: false, captured: true))
        XCTAssertTrue(shown(switchOn: true, must: true, captured: false))
    }

    /// A window FERB presents (a file's preview, the share sheet) sits above the root's cover: it gets the same cover,
    /// from the same switch and private state, carried in by `ferbFullScreenCover` / `ferbSheet`.
    // decision: PHN-811, PHN-15, PHN-110
    func testAPresentedWindowGetsTheSameCoverFromTheSamePlace() {
        func shown(block: Bool, must: Bool, captured: Bool, phase: ScenePhase = .active) -> Bool {
            centre(FerbPresenting<URL, Color>.presented(white, block: block, mustHide: must, capturedForTest: captured)
                .environment(\.scenePhase, phase)).r == 255
        }
        XCTAssertFalse(shown(block: false, must: false, captured: false, phase: .inactive), "the app switcher never sees it")
        XCTAssertFalse(shown(block: false, must: false, captured: false, phase: .background))
        XCTAssertFalse(shown(block: true, must: false, captured: true), "recorded with the switch on: hidden")
        XCTAssertTrue(shown(block: false, must: false, captured: true), "recorded with the switch off: shown")
        XCTAssertFalse(shown(block: false, must: true, captured: true), "a private answer: hidden whatever the switch says")
        XCTAssertTrue(shown(block: true, must: false, captured: false))
    }

    /// Every window FERB presents goes through the one place: no `.fullScreenCover(` or `.sheet(` in the app's screens
    /// except the helpers themselves, so a new one can't skip the cover (kb PHN-811).
    // decision: PHN-811
    func testEveryPresentedWindowGoesThroughTheOnePlace() throws {
        let ui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/FerbAppUI").standardized
        let files = try FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        var raw: [String] = []
        for f in files where f.lastPathComponent != "Privacy.swift" {
            let text = try String(contentsOf: f, encoding: .utf8)
            for (n, line) in text.components(separatedBy: "\n").enumerated()
            where line.contains(".fullScreenCover(") || line.contains(".sheet(") || line.contains(".popover(") {
                raw.append("\(f.lastPathComponent):\(n + 1)")
            }
        }
        XCTAssertEqual(raw, [], "present through ferbFullScreenCover / ferbSheet (Privacy.swift)")
    }

    /// The pictures of the Mac are shielded while the owner's switch is on and drawn plainly while it is off: one
    /// environment value set at the root decides, on where nothing set it (kb PHN-810, PHN-811).
    // decision: PHN-810, PHN-811
    func testTheShieldFollowsTheSwitchFromTheRoot() {
        func shielded(_ block: Bool?) -> Bool {
            let picture = Color.red.screenshotShielded()
            let v: AnyView = block.map { AnyView(picture.environment(\.ferbBlockScreenshots, $0)) } ?? AnyView(picture)
            let host = UIHostingController(rootView: v.frame(width: 100, height: 100))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            defer { window.isHidden = true }
            func find(_ v: UIView) -> Bool { v is ShieldView || v.subviews.contains(where: find) }
            return find(host.view)
        }
        XCTAssertTrue(shielded(true), "the switch on: in the shield")
        XCTAssertFalse(shielded(false), "the switch off: drawn plainly, in screenshots like every page")
        XCTAssertTrue(shielded(nil), "nothing set it: shielded (fail safe)")
        // the root sets it from the owner's switch (Root.swift: ferbScreens)
        let root = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FerbAppUI/Root.swift").standardized, encoding: .utf8)) ?? ""
        XCTAssertTrue(root.contains(".ferbScreens(blockScreenshots: model.settings.blockScreenshots, mustHide: model.mustSecure)"))
    }

    /// Under a screen drawn edge to edge (Watch live, the camera) the page takes no touch and VoiceOver doesn't reach it
    /// (owner 2026-11-23).
    // decision: PHN-826
    func testThePageUnderAWholeScreenSheetIsOutOfReach() {
        for sheet: AppSheet in [.live(taskId: "t"), .camera] {
            XCTAssertTrue(RootView.coversPage(sheet), "\(sheet)")
        }
        for sheet: AppSheet? in [nil, .profile, .settings, .task(taskId: "t", worker: nil)] {
            XCTAssertFalse(RootView.coversPage(sheet), "\(String(describing: sheet)): a sheet with the page showing above it")
        }
        let root = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/FerbAppUI/Root.swift").standardized, encoding: .utf8)) ?? ""
        XCTAssertTrue(root.contains(".allowsHitTesting(!Self.coversPage(model.sheet))"))
        XCTAssertTrue(root.contains(".accessibilityHidden(Self.coversPage(model.sheet))"))
    }

    // ---- notifications as iOS gets them (PHN-415, PHN-417, PHN-422, PHN-566) ------------------------------------

    // decision: PHN-417, PHN-519, PHN-566, PHN-854
    func testARoutineQuestionGetsItsButtonsAndAWordlessCheckNone() {
        let routine = PlannedNotification(id: "q:a-1", kind: .question, title: "Send the invoice to Dana?", body: "Invented reason",
                                          publicText: "FERB has a question", wordless: false,
                                          buttons: [NotificationButton(label: "Yes", choice: 1, placeholder: nil, unlock: true),
                                                    NotificationButton(label: "No", choice: 0, placeholder: nil),
                                                    NotificationButton(label: "Answer", choice: nil, placeholder: "Your answer", unlock: true)],
                                          tap: .question("a-1"), quietly: false)
        let r = NotificationPoster.request(routine)
        XCTAssertEqual(r.identifier, "q:a-1")
        XCTAssertEqual(r.content.title, "Send the invoice to Dana?")
        XCTAssertEqual(r.content.categoryIdentifier, "q.q:a-1", "its own buttons")
        XCTAssertNotNil(r.content.sound)
        XCTAssertNil(r.trigger, "now, from the app itself: no server")
        let c = NotificationPoster.category(id: r.content.categoryIdentifier, buttons: routine.buttons, publicText: routine.publicText)
        XCTAssertEqual(c.actions.map(\.identifier), ["choice.1", "choice.0", "typed"])
        XCTAssertTrue(c.actions[2] is UNTextInputNotificationAction)
        // the Yes and the typed answer ask for the phone's unlock first; the No doesn't (kb PHN-854)
        XCTAssertEqual(c.actions.map { $0.options.contains(.authenticationRequired) }, [true, false, true])
        XCTAssertEqual(c.hiddenPreviewsBodyPlaceholder, "FERB has a question", "a lock screen hiding previews shows only this")

        let check = PlannedNotification(id: "q:a-2", kind: .check, title: "FERB has a check for you", body: "Unlock your phone to see it.",
                                        publicText: "FERB has a question", wordless: true, buttons: [], tap: .question("a-2"), quietly: true)
        let r2 = NotificationPoster.request(check)
        XCTAssertEqual(r2.content.categoryIdentifier, "check", "no buttons")
        XCTAssertNil(r2.content.sound, "a quiet re-post makes no sound")
        XCTAssertEqual(r2.content.interruptionLevel, .passive)
        XCTAssertTrue(r2.content.attachments.isEmpty, "never a picture")
    }

    // ---- the catalog (PHN-567) --------------------------------------------------------------------------------------

    /// Every key the app's Swift names (L.s, L.bio, L.plural, Note) is in the one catalog.
    // decision: PHN-567
    func testEveryKeyTheAppNamesIsInTheCatalog() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardized
        let pattern = try NSRegularExpression(pattern: #"(?:L\.(?:s|bio|plural)|Note)\(\s*"([a-z_0-9]+)""#)
        var keys: Set<String> = []
        let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)!
        for case let url as URL in walker where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                keys.insert(String(text[Range(m.range(at: 1), in: text)!]))
            }
        }
        XCTAssertGreaterThan(keys.count, 100)
        let missing = keys.filter { !L.has($0) }.sorted()
        XCTAssertEqual(missing, [], "keys the app names that the catalog lacks")
        XCTAssertEqual(L.plural("tr_unreadable", 1), "1 file couldn't be read, so it wasn't sent.")
        XCTAssertEqual(L.plural("tr_unreadable", 3), "3 files couldn't be read, so they weren't sent.")
        XCTAssertEqual(L.plural("search_skipped", 2, .faceID), "2 places that need Face ID weren't searched.")
        XCTAssertEqual(L.bio("files_key_place", .touchID), "Asks for Touch ID each time")
        XCTAssertEqual(L.s("outbox_failed", "the Mac said no"), "Not sent: the Mac said no")
    }
}
#endif
