import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import UIKit

/// The ways the Mac takes (the contract's `variant`).
let shieldWay = "shield"
let lockedWay = "locked"

/// The Mac tab's "Keep my Mac working" (APP-980; the redesign's phonemore.mac.cards): on white, the switch with the Mac's
/// own line under it (off: what that means; starting: "Starting…" with the spinner and the switch dimmed), the Mac's
/// warnings as amber lines with their dot, a problem with FERB's helper in red in the Mac's own words, and End, which
/// says "Ending" while it works. Someone at the Mac (APP-983) turns it into FERB's amber-tinted card: its heading in
/// amber, the Mac's words, Show me as the one white button, Lock my Mac (then "Locking your Mac") and It's fine. Shown
/// only when the Mac says it can (an older Mac has no `insomnia`).
struct InsomniaCard: View {
    @Bindable var model: AppModel
    let i: Insomnia

    var body: some View {
        let busy = model.ui.busy
        let ending = busy.contains("insomnia-end")
        let starting = busy.contains("insomnia")
        Group {
            if i.on, let n = i.notice {
                let locking = busy.contains("lock-mac")
                VStack(alignment: .leading, spacing: 10) {
                    Text(L.s(n.kind == "activation" ? "n_insomnia_activation" : "n_insomnia_touched")).phone(.heading, CardTint.asking.phoneAccent)
                    Text(n.text).phone(.note, CardTint.asking.phoneInkDim).fixedSize(horizontal: false, vertical: true)
                    PhonePill(L.s("insomnia_show_me"), symbol: "camera", look: .white, height: 46) { model.showCamera() }
                    HStack(spacing: 8) {
                        PhonePill(L.s("insomnia_lock_mac"), look: .onColour, phase: locking ? .working(L.s("insomnia_locking")) : .idle, height: 44) {
                            model.lockMac()
                        }
                        if !locking {
                            PhonePill(L.s("insomnia_fine"), look: .onColour, height: 44,
                                      action: busy.contains("insomnia-fine") ? nil : { model.insomniaFine(n.id) })
                                .transition(.opacity)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { ZStack { SurfaceFill(radius: PhoneRadius.card); PhoneRadius.shape(PhoneRadius.card).fill(CardTint.asking.phoneWash) } }
                .animation(KitMotion.quick, value: locking)
            } else {
                let helperFix = MacAsleep.helperProblem(i) == nil ? nil : FixShown.of(i.helper?.fix, resend: nil)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L.s("insomnia_row")).phone(.strong, .black)
                            let line = starting && !i.on ? L.s("insomnia_starting") : (i.on ? i.line : L.s("insomnia_off_line"))
                            if !line.isEmpty {
                                HStack(spacing: 7) {
                                    Text(line).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                                        .accessibilityAddTraits(.updatesFrequently)
                                    if starting && !i.on { Spin(size: 12, color: PhoneTone.onPaperDim) }
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        PhoneSwitch(on: i.on || starting, onChange: ending || starting ? nil : { on in
                            if on { model.askInsomnia() } else { _ = model.ask(.endInsomnia) }
                        }, label: L.s("insomnia_row"))
                        .opacity(starting ? 0.5 : 1)
                    }
                    if i.on {
                        ForEach(Array(i.warnings.enumerated()), id: \.offset) { _, w in
                            HStack(alignment: .top, spacing: 8) {
                                LampDot(color: PhoneTone.amber, size: 7).padding(.top, 6)
                                Text(w.text).phone(.note, PhoneTone.amberOnPaper).fixedSize(horizontal: false, vertical: true)
                            }
                            // the cover is down and the Mac's words say he can lock his Mac from here: Lock my Mac
                            // (PHN-655: what the words offer, the card does)
                            if w.kind == "shield_down" {
                                PhonePill(L.s("insomnia_lock_mac"), symbol: "lock", look: .grey,
                                          phase: busy.contains("lock-mac") ? .working(L.s("insomnia_locking")) : .idle, height: 44) { model.lockMac() }
                                    .accessibilityIdentifier("insomnia-lock")
                            }
                            // the lid closed on battery without FERB's helper: the same place, unless the helper's line offers it
                            if w.kind == "lid_closed_battery", helperFix == nil, let lidFix = FixShown.of(i.lidFix, resend: nil) {
                                InsomniaFix(model: model, fix: lidFix)
                            }
                        }
                    }
                    // why the mode isn't on yet, or why its helper is off: red, in the Mac's own words (APP-1162)
                    // with what fixes it, opened on the Mac (APP-1165): FERB in Login Items
                    if let problem = MacAsleep.helperProblem(i) {
                        Text(problem).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true)
                        if let helperFix { InsomniaFix(model: model, fix: helperFix) }
                    }
                    if i.on {
                        PhonePill(L.s("insomnia_end"), look: .grey, phase: ending ? .working(L.s("insomnia_ending")) : .idle, height: 44) {
                            _ = model.ask(.endInsomnia)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
}

/// One fix on the insomnia card or sheet (APP-1165): opened on the Mac, after the phone's prompt, on a white card.
struct InsomniaFix: View {
    @Bindable var model: AppModel
    let fix: FixShown
    var body: some View {
        FixButtons(model: model, place: "insomnia", fix: fix, look: .black, second: .grey, onPaper: true)
    }
}

/// The warning before the phone turns it on (APP-980; the redesign's phonemore.sheet.insomnia; Android's InsomniaSheet):
/// the same words as the Mac's dialog, the two ways in a grey well (Cover the screen by default) each with its round
/// mark, the one Yes under the first (on by default, APP-984), when it ends, Keep it working (Face ID / Touch ID signs
/// it) becoming "Starting" with Not now gone, and Not now. Already on: said in place, with Close.
struct InsomniaSheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    @State private var way = shieldWay
    @State private var screenYes = true

    var body: some View {
        let close = { model.show(nil) }
        let minutes = Int(model.ui.status?.insomnia?.graceMinutes ?? 10)
        let starting = model.ui.busy.contains("insomnia")
        let already = model.ui.said["insomnia"]
        PaperSheet(L.s("insomnia_title"), insets: insets, onDismiss: starting ? nil : close) {
            // the open-lid sentence; with the lid closed, the closed-lid one in its place (phonemore.sheet.insomnia "Lid
            // closed"): the Mac's own, true to its helper's state (an older Mac: the app's words)
            let i = model.ui.status?.insomnia
            SheetWords(i?.power.lidClosed == true
                       ? (i?.lidLine.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? L.s("insomnia_body_closed"))
                       : L.s("insomnia_body_open"))
            PaperWell {
                choice(L.s("insomnia_shield"), L.s("insomnia_shield_text"), shieldWay)
                if way == shieldWay {
                    Button { screenYes.toggle() } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: screenYes ? "checkmark.square.fill" : "square").font(.system(size: 20)).foregroundStyle(.black)
                            Text(L.s("insomnia_screen_yes")).phone(.note, .black).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(Text(screenYes ? "On" : "Off"))
                }
                PaperHairline()
                choice(L.s("insomnia_locked"), L.s("insomnia_locked_text"), lockedWay)
            }
            if let already {
                Text(already.text).phone(.note, .black).fixedSize(horizontal: false, vertical: true).transition(.motionItem)
            } else {
                Text(L.s("insomnia_ends", minutes)).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                if already == nil {
                    Pill(title: L.s("insomnia_go"), kind: .black, symbol: Words.bioSymbol,
                         phase: starting ? .working(L.s("sheet_starting")) : .idle,
                         onClick: starting ? nil : { model.startInsomnia(variant: way, screenYes: way == shieldWay && screenYes) })
                }
                // the second answer is a grey pill, as every sheet's; Close once it is already on
                if !starting { Pill(title: L.s(already != nil ? "sheet_close" : "insomnia_not_now"), kind: .grey, height: 48, onClick: close) }
            }
        }
        .sensoryFeedback(.success, trigger: model.ui.status?.insomnia?.on == true) { old, new in !old && new }
    }

    /// One of the two ways: its name, what it means, a round mark at its end, black with a white tick when chosen and a
    /// grey ring when not, moving as it changes.
    private func choice(_ title: String, _ text: String, _ value: String) -> some View {
        let chosen = way == value
        return Button { way = value } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).phone(.strong, .black)
                    Text(text).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                ZStack {
                    Circle().strokeBorder(chosen ? Color.clear : PhoneTone.chevron, lineWidth: 1.5)
                    if chosen { Circle().fill(.black).transition(.scale.combined(with: .opacity)); Tick(size: 11, color: .white) }
                }
                .frame(width: 24, height: 24)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .animation(KitMotion.quick, value: chosen)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Show me (APP-983): the Mac's camera while this shows (the redesign's phonemore.camera, FullScreen.swift `cameraPage`):
/// the title at the phone's title size and its close button; opened from a notice, the reason at the top on FERB's
/// amber-tinted card; the picture in a 4:3 well in the middle (the wait with the spinner after its words, every ending its
/// calm symbol); at the foot the way on for the state. With the owner's screenshot switch on, the picture is kept out of
/// screenshots where this iOS allows it (the secure canvas) and the app is hidden while the screen is captured (PHN-811).
struct CameraView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    var bio: Biometry = .current

    var body: some View {
        if let v = model.camera.view {
            let image = v.frame.flatMap { UIImage(data: $0) }
            let notice = model.ui.status?.insomnia?.notice
            let locking = model.ui.busy.contains("lock-mac")
            let unlock = v.needsUnlock
            // it ended, or the Mac says it is off or didn't start: Watch again
            let over = v.ended != nil || v.state == "off" || v.state == "failed"
            let denied = v.ended == nil && v.state == "denied"
            VStack(spacing: 0) {
                DarkHead(L.s("camera_title"), onClose: { model.closeCamera() })
                if let n = notice, v.ended == nil {
                    // the reason it was opened stays at the top, on FERB's amber-tinted card
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L.s(n.kind == "activation" ? "n_insomnia_activation" : "n_insomnia_touched")).phone(.strong, CardTint.asking.phoneAccent)
                        Text(n.text).phone(.note, CardTint.asking.phoneInkDim).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { ZStack { PhoneRadius.shape(PhoneRadius.card).fill(PhoneTone.ferbLifted); PhoneRadius.shape(PhoneRadius.card).fill(CardTint.asking.phoneWash) } }
                    .padding(.horizontal, 12).padding(.top, 14)
                }
                Spacer()
                ZStack {
                    PhoneRadius.shape(PhoneRadius.inner).fill(DarkWell.fill)
                    if let image, !over {
                        Image(uiImage: image).resizable().scaledToFill().screenshotShielded()
                            .clipShape(PhoneRadius.shape(PhoneRadius.inner))
                            .accessibilityLabel(Text(L.s("camera_title")))
                    } else {
                        let symbol: String? = unlock ? bioSymbol(bio)
                            : v.endCode == "needs_better_path" ? "cloud"
                            : (over || denied) ? "video.slash" : nil
                        WellWords(v.ended?.text ?? v.text ?? L.s("camera_starting"), spinner: !over && !denied && v.text == nil,
                                  symbol: symbol)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                .padding(.horizontal, 12)
                Spacer()
                VStack(spacing: 10) {
                    if locking {
                        PhonePill(L.s("insomnia_lock_mac"), look: .white, phase: .working(L.s("insomnia_locking")), height: 48)
                    } else if unlock {
                        PhonePill(L.s("mac_needs_unlock"), symbol: bioSymbol(bio), look: .white, height: 48) { model.cameraAgain() }
                        DarkPill(L.s("live_close")) { model.closeCamera() }
                    } else if over {
                        PhonePill(L.s("live_again"), symbol: "eye", look: .white, height: 48) { model.cameraAgain() }
                        DarkPill(L.s("live_close")) { model.closeCamera() }
                    } else if let n = notice {
                        PhonePill(L.s("insomnia_lock_mac"), symbol: "lock", look: .white, height: 48) { model.lockMac() }
                        DarkPill(L.s("insomnia_fine")) {
                            model.insomniaFine(n.id)
                            model.closeCamera()
                        }
                    } else {
                        DarkPill(L.s("insomnia_lock_mac"), symbol: "lock") { model.lockMac() }
                        DarkPill(L.s("live_close")) { model.closeCamera() }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
            .padding(.top, insets.top).padding(.bottom, insets.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.black.ignoresSafeArea())
            .environment(\.onFerb, true)
            // opened over the page, it rises and fades in, and fades out (kb PHN-623)
            .presenceFade()
        }
    }
}
