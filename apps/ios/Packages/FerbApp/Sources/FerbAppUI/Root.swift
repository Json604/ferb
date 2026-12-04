import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI

/// Everything on screen (Android's Root.kt): the live sky behind every page (the shared city's coarse place, else the
/// time zone's, PHN-420/450), the page the gate allows, and a sheet over it. Nothing of FERB's is drawn before the
/// gate is main (PHN-835). The app switcher and screen captures are covered (Privacy.swift, PHN-811).
public struct FerbRoot: View {
    @ObservedObject var app: AppShell
    @Environment(\.scenePhase) private var phase

    public init(app: AppShell) { self.app = app }

    public var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "FERBUITestShield") { ShieldCheckPage() }
        else if UserDefaults.standard.bool(forKey: "FERBUITestTerminal") { TerminalCheckPage() }
        else if UserDefaults.standard.bool(forKey: "FERBUITestPager") { PagerCheckPage() }
        else if UserDefaults.standard.bool(forKey: "FERBUITestHoldPull") { HoldPullCheckPage() }
        else { root }
        #else
        root
        #endif
    }

    private var root: some View {
        RootView(model: app.model, shell: app)
            .environment(\.cardWords, CardWords(theirEmail: L.s("result_their_email"), copy: L.s("result_copy"), directions: L.s("result_directions")))
            .onChange(of: phase, initial: true) { _, p in app.scene(p) }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// A Debug simulator started with `-FERBUITestShield YES` shows only this: a plain half and a shielded half, for
/// checking by `xcrun simctl io booted screenshot` (and the simulator's own Trigger Screenshot) what the screenshot
/// shield does here (kb PHN-811; shielded whatever the switch says: nothing above it sets it). Never in a Release build
/// or on a phone.
struct ShieldCheckPage: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("PLAIN: always in screenshots").font(.title2.bold()).foregroundStyle(.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.yellow)
                .accessibilityIdentifier("shield-plain")
            Text(ScreenshotShield.available ? "SHIELDED: should be blank in a screenshot" : "NO SHIELD ON THIS iOS")
                .font(.title2.bold()).foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.red)
                .screenshotShielded()
                .accessibilityElement()
                .accessibilityLabel(Text(ScreenshotShield.available ? "shielded" : "no shield"))
                .accessibilityIdentifier("shield-shielded")
        }
        .ignoresSafeArea()
    }
}
#endif

struct RootView: View {
    @Bindable var model: AppModel
    let shell: AppShell
    /// "FERB couldn't start" → Try again is under way (the button says so, phone.gates).
    @State private var trying = false
    /// The Mac just said yes: the codes page says "Paired" for a moment before the chat rises in (phone.codes, Matched).
    @State private var matched = false
    /// The six digits last shown, kept for that moment.
    @State private var lastCode = ""

    var body: some View {
        GeometryReader { geo in
            let insets = PhoneInsets(top: geo.safeAreaInsets.top, bottom: geo.safeAreaInsets.bottom,
                                     left: geo.safeAreaInsets.leading, right: geo.safeAreaInsets.trailing)
            LiveSky(place: model.skyPlace()) { moment in
                let gate = matched ? .codes : model.ui.gate
                PhoneScreen(moment: moment, insets: insets,
                            season: gate == .main && model.tab == .chat && model.home,
                            sheet: {
                                if gate == .main || gate == .pair {
                                    SheetsView(model: model, shell: shell, insets: insets)
                                }
                            }, page: {
                                // the gate's pages change with a rise and a fade; the lock and the start replace
                                // everything at once (PHN-835), and the page after the lock comes in (kb PHN-623)
                                // the first run's asks come once, after the first unlock, before pairing or the app
                                // (kb PHN-636)
                                let asks = !shell.firstRun.pending.isEmpty && (gate == .pair || gate == .main)
                                // Update fingerprint's scanner is a page of the chat's gate the same way (PHN-849)
                                let scan = (gate == .pair && model.sheet == .scan && !model.ui.pairing)
                    || (gate == .pair && model.ui.pairing && model.ui.scanned)
                                    || (gate == .main && model.sheet == .fingerprintScan)
                                MotionSwitch(Screen(gate: gate, scan: scan, asks: asks,
                                                    macFirst: gate == .pair && model.ui.macFirst),
                                             instant: { $0.gate == .locked || $0.gate == .starting }) { s in
                                    if s.asks { AsksPage(asker: shell.firstRun, insets: insets) } else { page(s.gate, insets: insets, moment: moment) }
                                }
                                // under a screen that covers it whole (Watch live, the camera) the page takes no touch and
                                // VoiceOver doesn't reach it (owner 2026-11-23, kb PHN-826)
                                .allowsHitTesting(!Self.coversPage(model.sheet))
                                .accessibilityHidden(Self.coversPage(model.sheet))
                            })
                    .preferredColorScheme(moment.ink.topIsDark ? .light : .dark)
            }
        }
        // the launch (kb PHN-631..634): FERB's mark from the first frame over everything, settling into the lock
        // page's mark as soon as the gate allows a page
        .launchOverlay(shell.launch, ready: model.ui.gate != .starting)
        .onAppear { StartLog.mark("first frame") }
        // Forget this Mac done: the firm success tap, after the sheet went (phonemore.sheet.forget, PS-G38)
        .sensoryFeedback(.success, trigger: model.forgotten)
        .onChange(of: model.ui.gate, initial: true) { _, g in if g != .starting { StartLog.mark("page", "\(g)") } }
        .onChange(of: model.ui.gate) { old, new in
            guard old == .codes, new == .main else { return }
            matched = true
            Task { try? await Task.sleep(for: .seconds(1.4)); matched = false }
        }
        .onChange(of: model.ui.link?.pairingCode) { _, c in if let c, !c.isEmpty { lastCode = c } }
        // the one place for the owner's screenshot switch: the cover, every shielded picture, every presented window (PHN-811)
        .ferbScreens(blockScreenshots: model.settings.blockScreenshots, mustHide: model.mustSecure)
        .task(id: model.ui.gate) {
            await shell.firstRun.refresh()
            await askNotificationsOnce()
        }
    }

    /// The sheets drawn over the whole screen (opaque, edge to edge): the page under them is out of reach (PHN-826).
    static func coversPage(_ sheet: AppSheet?) -> Bool {
        switch sheet {
        case .live, .camera: true
        default: false
        }
    }

    /// Which page shows: the gate's, and the scanner as a page of the pairing gate of its own (MotionSwitch's key).
    private struct Screen: Hashable {
        let gate: Gate
        let scan: Bool
        var asks = false
        /// The pairing gate's phone-first page (kb PHN-829).
        var macFirst = false
    }

    @ViewBuilder private func page(_ gate: Gate, insets: PhoneInsets, moment: SkyMoment) -> some View {
        switch gate {
        case .starting:
            // after the launch (unlocked before the phone opened): the mark breathes where the launch left it
            if shell.launch.done { StartingMark() } else { Color.clear }
        case .failed:
            // the mark's dot turns red, the one part of the mark that ever changes; Try again is its own progress
            MessagePage(title: L.s("failed_title"), text: L.s("failed_text"), action: L.s("try_again"), insets: insets,
                        onAction: {
                            trying = true
                            Task { await shell.phone.start(); trying = false }
                        },
                        phase: trying ? .working("Trying again") : .idle, dot: Lamp.red)
        case .noScreenLock:
            MessagePage(title: L.s("no_lock_title"), text: L.s("no_lock_text"), action: L.s("no_lock_open_settings"), insets: insets,
                        onAction: {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        },
                        dot: Lamp.amber, symbol: "arrow.up.forward.app")
        case .locked:
            // the button answers: "Unlocking" while the system's prompt is up, "Unlocked" the moment it opens; a closed
            // prompt says so in the card (the redesign's phone.unlock)
            UnlockPage(insets: insets, bio: Words.bioName, symbol: Words.bioSymbol, onUnlock: { model.unlockApp() },
                       phase: model.ui.unlockDone ? .done("Unlocked")
                           : model.ui.busy.contains("unlock") ? .working("Unlocking") : .idle,
                       cancelled: model.ui.unlockCancelled
                           ? "\(Words.bio == .none ? "The passcode" : Words.bioName) was closed, so FERB is still locked." : nil,
                       unlockTitle: L.bio("terminal_unlock"))
        case .signIn:
            // kb PHN-827: signed out, FERB shows only this after the lock
            SignInView(account: model.account, insets: insets)
        case .pair where model.ui.pairErrorCode == "pair_denied" && !model.ui.pairing:
            // the Mac said no: the codes page says so in red with Pair again (the redesign's phone.codes, Said no)
            CodesPage(code: lastCode, insets: insets, stage: .refused, onPairAgain: { model.clearPairError() })
        case .pair:
            if model.ui.macFirst {
                MacFirstView(model: model, insets: insets)
            } else if (model.sheet == .scan && !model.ui.pairing) || (model.ui.pairing && model.ui.scanned) {
                ScanPage(model: model, insets: insets)
            } else {
                PairView(model: model, insets: insets)
            }
        case .codes:
            CodesPage(code: matched ? lastCode : model.ui.link?.pairingCode ?? lastCode, insets: insets,
                      onCancel: { model.cancelPairing() }, cancelling: model.ui.busy.contains("pair"),
                      stage: matched ? .matched : .waiting)
        case .removed:
            // the Mac's own words when it removed this phone over its account (kb PHN-828), and then another account as
            // the other way on (kb PHN-842)
            // the Mac signed in with another account: the title says what to do (the redesign's phone.removed), and
            // Pair again fades while "Use another account" signs out
            MessagePage(title: model.ui.removedWords == nil ? L.s("removed_title") : "Use the same account",
                        text: model.ui.removedWords ?? L.bio(model.ui.pairReason == .keys ? "pair_reason_keys"
                                    : model.ui.pairReason == .unknown ? "pair_reason_unknown" : "pair_reason_removed"),
                        action: L.s("pair_again"), insets: insets,
                        other: model.ui.removedWords == nil ? nil : AnyView(OtherAccountPill(model: model)),
                        onAction: { model.forget() }, actionUnavailable: model.signingOut)
        case .main where model.sheet == .fingerprintScan:
            ScanPage(model: model, insets: insets, update: true)
        case .main:
            // the connection control in every page's top bar (kb PHN-751)
            MainView(model: model, shell: shell, insets: insets, moment: moment).environment(\.connection, connection(model))
        }
    }

    /// Notifications are asked once, after FERB's own words, when the phone is first paired (iOS asks only once; no
    /// Stay connected switch to hang it on, kb PHN-566).
    private func askNotificationsOnce() async {
        guard model.ui.gate == .main, !shell.prefs.notificationsExplained, model.sheet == nil, shell.firstRun.pending.isEmpty else { return }
        guard await NotificationPoster.notAsked() else { shell.prefs.notificationsExplained = true; return }
        model.show(.notifications)
    }
}

/// The pairing page (the redesign's phone.pair): the lab's page with what happened where it belongs: why the phone must
/// pair again as a plain grey line under the title, a problem in red right above the button that tries again, the
/// Mac's refusal of this phone's account with "Use another account" under it, and reaching the Mac as the button's own
/// progress with a light travelling along the way (a loader, never an error, PHN-750).
struct PairView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets

    var body: some View {
        PairPage(insets: insets,
                 onScan: { model.clearPairError(); model.show(.scan) },
                 onTypeCode: { model.clearPairError(); model.show(.typeCode) },
                 onGetMacApp: { if let u = URL(string: L.s("mac_app_url")) { UIApplication.shared.open(u) } },
                 onHelp: { model.show(.help) },
                 reason: reason, problem: model.ui.pairing ? nil : model.ui.pairError?.text,
                 other: model.pairAccountRefused && !model.ui.pairing ? AnyView(OtherAccountPill(model: model)) : nil,
                 reaching: model.ui.pairing,
                 words: PairWords(again: L.s("removed_title"), reaching: L.s("pair_reaching")))
    }

    private var reason: String? {
        switch model.ui.pairReason {
        case .wiped: return L.s("pair_reason_wiped")
        case .removed: return L.s("pair_reason_removed")
        case .keys: return L.bio("pair_reason_keys")
        case .unknown: return L.s("pair_reason_unknown")
        case nil: return nil
        }
    }
}

/// "Use another account" under the Mac's refusal of this phone's account or its removal over it (kb PHN-842): signs
/// out at once; "Signing out…" while it works (Android's OtherAccountPill).
struct OtherAccountPill: View {
    @Bindable var model: AppModel

    var body: some View {
        PhonePill(L.s("account_other"), look: .grey, phase: model.signingOut ? .working(L.s("sheet_signing_out")) : .idle,
                  height: PhoneMetric.hitTarget, action: { model.signOut() })
    }
}

/// The scanner as a page of its own (the redesign's phone.scan): the camera in its well, or why the camera is needed
/// inside the well itself; under it the white card with Scan the code and its buttons. The moment a code is read the
/// well shows it with a tick and "Got it. Reaching your Mac" until the codes page. Without a camera (the simulator) or
/// with it refused, the typed code.
struct ScanPage: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    /// Update fingerprint's code (PHN-849) rather than a pairing's: the same scanner, the code goes to the update.
    var update = false
    @State private var access = CameraAccess.now
    @State private var asking = false
    @State private var read = false

    var body: some View {
        ScanPageLayout(state: state, update: update, insets: insets,
                       onAllow: {
                           asking = true
                           Task { _ = await CameraAccess.ask(); access = CameraAccess.now; asking = false }
                       },
                       onTypeCode: { model.show(update ? .fingerprintTypeCode : .typeCode) },
                       onCancel: { model.show(nil) }) {
            QRScanner { code in
                if update { read = true; model.updateFingerprint(code) } else { model.pair(code, scanned: true) }
            }
        }
        .onChange(of: model.ui.pairing) { _, on in if !on { read = false } }
    }

    private var state: ScanState {
        if read || (model.ui.pairing && model.ui.scanned) { return .found }
        if asking { return .asking }
        switch access {
        case .allowed: return .live
        case .notAsked: return .notAsked
        case .denied: return .denied
        case .none: return .none
        }
    }
}

/// What the scanner's page shows (the redesign's phone.scan states).
enum ScanState: Equatable { case notAsked, asking, denied, none, live, found }

/// ScanPage as it is drawn (stateless, for the snapshots; the redesign's phone.scan): the well 330 high in a white card
/// (the camera, or why it is needed with its symbol), the hint or "Got it. Reaching your Mac" under it; at the foot the
/// white card (PHN-651) with Scan the code (and, updating the fingerprint, where on the Mac), the camera's way on, then
/// Type code beside Cancel, both grey.
struct ScanPageLayout<Preview: View>: View {
    let state: ScanState
    var update = false
    let insets: PhoneInsets
    let onAllow: () -> Void
    let onTypeCode: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let preview: () -> Preview

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                well
                    .frame(height: 330)
                    .clipShape(PhoneRadius.shape(PhoneRadius.inner))
                Group {
                    switch state {
                    case .live: Text(L.s("scan_hint")).phone(.note, PhoneTone.onPaperDim)
                    case .found: PaperLine("Got it. Reaching your Mac", .working)
                    default: EmptyView()
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
            .padding(.horizontal, 16)
            .padding(.top, insets.top + 20)
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.s("scan_title")).phone(.heading, .black).accessibilityAddTraits(.isHeader)
                    if update { Text("On your Mac: Settings → Phone → Update fingerprint.").phone(.note, PhoneTone.onPaperDim) }
                }
                switch state {
                case .notAsked, .asking:
                    PhonePill(L.s("scan_allow"), symbol: "qrcode.viewfinder",
                              phase: state == .asking ? .working("Asking for the camera") : .idle, action: onAllow)
                case .denied:
                    PhonePill(L.s("no_lock_open_settings"), symbol: "arrow.up.forward.app", action: {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    })
                case .none: PhonePill(L.s("scan_type_code"), symbol: "keyboard", action: onTypeCode)
                default: EmptyView()
                }
                HStack(spacing: 10) {
                    if state != .none {
                        PhonePill(L.s("scan_type_code"), symbol: "keyboard", look: .grey, height: 48, action: onTypeCode)
                    }
                    PhonePill(L.s("cancel"), look: .grey, height: 48, action: onCancel)
                }
                .unavailable(state == .found)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
            .padding(.horizontal, 16)
            .padding(.bottom, insets.bottom + 8)
        }
    }

    @ViewBuilder private var well: some View {
        switch state {
        case .live, .found:
            ZStack {
                // the camera lies over the well and never sizes it: a picture larger than the well is cut at its edge
                Color.black.overlay { preview().frame(maxWidth: .infinity, maxHeight: .infinity) }
                ScanCorners().stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .padding(state == .found ? 98 : 30)
                    .shadow(color: .black.opacity(0.35), radius: 4)
                    .animation(KitMotion.quick, value: state)
                if state == .found {
                    Color.white.opacity(0.18)
                    Tick(size: 26, color: .black).frame(width: 56, height: 56).background(.white, in: Circle())
                }
            }
            .accessibilityHidden(true)
        default:
            let (symbol, words): (String, String) = switch state {
            case .denied: ("video.slash.fill", L.s("scan_denied"))
            case .none: ("video.slash.fill", L.s("scan_no_camera"))
            default: ("camera.fill", L.s("scan_camera_why"))
            }
            VStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(PhoneTone.onPaperDim)
                Text(words).phone(.body, .black).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PhoneTone.paperFill)
        }
    }
}

/// The four corners of the scanner's frame (the lab's ScanCorners).
struct ScanCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let l = rect.width * 0.18, r: CGFloat = 10
        var path = Path()
        for (corner, dx, dy) in [(CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
                                 (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0), (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0)] {
            path.move(to: CGPoint(x: corner.x, y: corner.y + dy * l))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * r))
            path.addQuadCurve(to: CGPoint(x: corner.x + dx * r, y: corner.y), control: corner)
            path.addLine(to: CGPoint(x: corner.x + dx * l, y: corner.y))
        }
        return path
    }
}

/// The phone's own kind in the app's words (Android says "fingerprint").
enum Words {
    static var bio: Biometry { Biometry.current }
    /// "Face ID", "Touch ID", "your passcode".
    static var bioName: String { L.bioWord(bio) }
    /// As a row's title: "Face ID", "Touch ID", "Passcode".
    static var bioTitle: String {
        let w = bioName
        return w.hasPrefix("your ") ? String(w.dropFirst(5)).capitalized : w
    }
    static var bioSymbol: String {
        switch bio {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .none: "lock"
        }
    }
}

/// The phone still opening after the launch ended: the launch's mark, breathing over the sky (no ink0 ground).
private struct StartingMark: View {
    @State private var state = LaunchState(reduced: UIAccessibility.isReduceMotionEnabled)
    var body: some View { LaunchOverlay(state: state, target: nil, ground: false) }
}

/// The first run's page with the app's words (kb PHN-636; Android's Asks in Root.kt).
private struct AsksPage: View {
    let asker: FirstRunAsker
    let insets: PhoneInsets

    var body: some View {
        let rows = asker.pending.map { ($0, Self.row($0)) }
        var states: [AskRow: AskState] = [:]
        for (ask, row) in rows { if let s = asker.states[ask] { states[row] = s } }
        return PermissionsPage(title: L.s("first_run_title"), intro: L.s("first_run_intro"), rows: rows.map(\.1),
                               continueTitle: L.s("first_run_continue"), notNowTitle: L.s("first_run_not_now"), insets: insets,
                               onContinue: { asker.start() }, onNotNow: { asker.notNow() },
                               states: states, phase: phase)
    }

    /// Continue says which ask it is asking, then "All set" with its tick (the redesign's phone.firstrun).
    private var phase: ActionPhase {
        if asker.allSet { return .done("All set") }
        guard asker.asking else { return .idle }
        switch asker.current {
        case .notifications: return .working("Asking for notifications")
        case .location: return .working("Asking for your city")
        case .camera: return .working("Asking for the camera")
        case .microphone: return .working("Asking for the microphone")
        case nil: return .working(L.s("first_run_continue"))
        }
    }

    static func row(_ a: FirstRun.Ask) -> AskRow {
        switch a {
        case .notifications: AskRow(symbol: "bell.fill", title: L.s("first_run_notifications"), why: L.s("first_run_notifications_why"))
        case .location: AskRow(symbol: "location.fill", title: L.s("first_run_location"), why: L.s("first_run_location_why"))
        case .camera: AskRow(symbol: "camera.fill", title: L.s("first_run_camera"), why: L.s("first_run_camera_why"))
        case .microphone: AskRow(symbol: "mic.fill", title: L.s("first_run_microphone"), why: L.s("first_run_microphone_why"))
        }
    }
}
