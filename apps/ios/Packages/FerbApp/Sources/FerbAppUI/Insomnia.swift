import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI
import UIKit

/// The ways the Mac takes (the contract's `variant`).
let shieldWay = "shield"
let lockedWay = "locked"

/// The Mac tab's "Keep my Mac working" (APP-980; Android's InsomniaCard): the switch (on opens the warning, off ends
/// it), the Mac's own line and End while it is on, someone at the Mac with Show me, Lock my Mac and It's fine (APP-983),
/// and the warnings (APP-981). Shown only when the Mac says it can (an older Mac has no `insomnia`).
struct InsomniaCard: View {
    @Bindable var model: AppModel
    let i: Insomnia

    var body: some View {
        let busy = model.ui.busy
        let ending = busy.contains("insomnia-end")
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.s("insomnia_row")).phone(.strong, Ink.black)
                        if i.on && !i.line.isEmpty {
                            Text(i.line).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    PhoneSwitch(on: i.on, onChange: ending || busy.contains("insomnia") ? nil : { on in
                        if on { model.askInsomnia() } else { _ = model.ask(.endInsomnia) }
                    }, label: L.s("insomnia_row"))
                }
                if i.on, let n = i.notice {
                    Text(n.text).phone(.body, Ink.black).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
                    HStack(spacing: 8) {
                        Pill(title: L.s("insomnia_show_me"), kind: .black, symbol: "camera", height: 44) { model.showCamera() }
                        Pill(title: L.s("insomnia_lock_mac"), kind: .grey, symbol: "lock", height: 44,
                             onClick: busy.contains("lock-mac") ? nil : { model.lockMac() })
                    }
                    .padding(.top, 10)
                    Pill(title: L.s("insomnia_fine"), kind: .plain, height: 40,
                         onClick: busy.contains("insomnia-fine") ? nil : { model.insomniaFine(n.id) })
                        .padding(.top, 4)
                }
                // why the mode isn't on yet, or why its helper is off (the Mac's own words, APP-1162): shown on and off,
                // with what fixes it, opened on the Mac (APP-1165): FERB in Login Items
                let problem = MacAsleep.helperProblem(i)
                let helperFix = problem == nil ? nil : FixShown.of(i.helper?.fix, resend: nil)
                if let problem {
                    Text(problem).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                    if let helperFix { InsomniaFix(model: model, fix: helperFix) }
                }
                if i.on {
                    // the lid closed on battery without FERB's helper: the same place, unless the helper's line offers it
                    let lidFix = helperFix == nil ? FixShown.of(i.lidFix, resend: nil) : nil
                    ForEach(Array(i.warnings.enumerated()), id: \.offset) { _, w in
                        Text(w.text).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                        // the cover is down and its words say he can lock his Mac from here: Lock my Mac (APP-1165,
                        // PHN-655); a notice above offers it already
                        if w.kind == "shield_down" && i.notice == nil {
                            Pill(title: L.s("insomnia_lock_mac"), kind: .grey, symbol: "lock", height: 44,
                                 phase: busy.contains("lock-mac") ? .working(L.s("insomnia_lock_mac")) : .idle) { model.lockMac() }
                                .padding(.top, 10)
                                .accessibilityIdentifier("insomnia-lock")
                        }
                        if w.kind == "lid_closed_battery", let lidFix { InsomniaFix(model: model, fix: lidFix) }
                    }
                    Pill(title: L.s("insomnia_end"), kind: .grey, height: 44, onClick: ending ? nil : { _ = model.ask(.endInsomnia) })
                        .padding(.top, 12)
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }
}

/// One fix on the insomnia card or sheet (APP-1165): opened on the Mac, after the phone's prompt, on a white card.
struct InsomniaFix: View {
    @Bindable var model: AppModel
    let fix: FixShown
    var body: some View {
        FixButtons(model: model, place: "insomnia", fix: fix, look: .black, second: .grey, onPaper: true).padding(.top, 10)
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

/// Show me (APP-983): the Mac's camera while this shows. With the owner's screenshot switch on, the picture is kept out
/// of screenshots where this iOS allows it (the secure canvas) and the app is hidden while the screen is captured (PHN-811).
struct CameraView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets

    var body: some View {
        if let v = model.camera.view {
            let image = v.frame.flatMap { UIImage(data: $0) }
            let notice = model.ui.status?.insomnia?.notice
            VStack(spacing: 0) {
                HStack {
                    Text(L.s("camera_title")).phone(.heading, Ink.white).accessibilityAddTraits(.isHeader)
                    Spacer()
                    CloseButton { model.closeCamera() }
                }
                .padding(.horizontal, 16)
                ZStack {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().screenshotShielded()
                            .accessibilityLabel(Text(L.s("camera_title")))
                    } else {
                        Text(v.ended?.text ?? v.text ?? L.s("camera_starting")).phone(.body, Ink.onDark)
                            .multilineTextAlignment(.center).padding(.horizontal, 16)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Pill(title: L.s("insomnia_lock_mac"), kind: .grey, symbol: "lock", height: 46,
                             onClick: model.ui.busy.contains("lock-mac") ? nil : { model.lockMac() })
                        if let n = notice {
                            Pill(title: L.s("insomnia_fine"), kind: .grey, height: 46) {
                                model.insomniaFine(n.id)
                                model.closeCamera()
                            }
                        }
                    }
                    if v.ended != nil {
                        Pill(title: L.s("live_again"), kind: .grey, symbol: "eye", height: 46) { model.cameraAgain() }
                    } else {
                        Pill(title: L.s("live_close"), kind: .grey, height: 46) { model.closeCamera() }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, insets.top + 8).padding(.bottom, insets.bottom + 8)
            .background(Color.black.ignoresSafeArea())
            .environment(\.onFerb, true)
            // opened over the page, it rises and fades in, and fades out (kb PHN-623)
            .presenceFade()
        }
    }
}
