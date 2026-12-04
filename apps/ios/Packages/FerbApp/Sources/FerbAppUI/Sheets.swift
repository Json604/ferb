import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import UIKit

/// The sheet over the page (Mobile.swift Sheet; Android's Sheets.kt), or nothing.
struct SheetsView: View {
    @Bindable var model: AppModel
    @Environment(\.openURL) private var openURL
    let shell: AppShell
    let insets: PhoneInsets

    var body: some View {
        // one sheet at a time, up from below and back down; a going one keeps what it last showed (kb PHN-623)
        MotionSwitch((model.sheet == .scan || model.sheet == .fingerprintScan ? nil : model.sheet).map(SheetKey.init), kind: .sheet) { k in sheet(k.sheet) }
    }

    /// The sheet as the switch's key (AppSheet is Equatable only).
    private struct SheetKey: Hashable {
        let sheet: AppSheet
        func hash(into h: inout Hasher) { h.combine(String(describing: sheet)) }
    }

    @ViewBuilder private func sheet(_ shown: AppSheet) -> some View {
        let close = { model.show(nil) }
        switch Optional(shown) {
        case nil, .scan, .fingerprintScan:
            EmptyView()   // the scanner is a page of its own (Root's ScanPage)
        case .relay:
            // the link's real state: trying for a direct path only while it is on the shared relay; direct again said
            // with a tick (phonemore.sheet.relay)
            let link = model.ui.link
            RelaySheet(copy: LabSample.relay, insets: insets, trying: link?.phase == .online && link?.path == .publicRelay,
                       direct: link?.phase == .online && link?.path == .direct ? L.s("conn_direct") : nil, onClose: close)
        case .connection:
            ConnectionSheetFor(model: model, insets: insets, close: close)
        case .profile:
            Profile(model: model, shell: shell, insets: insets, close: close)
        case .stopAll:
            // the redesign's confirm (phonemore.sheet.stop)
            Confirm(title: L.s("stop_all_title"), text: L.s("stop_all_text"), act: L.s("stop_all_yes"), insets: insets,
                    busy: model.ui.busy.contains("stop-all"), symbol: "stop.fill", close: close) { model.stopEverything() }
        case .settings:
            SettingsView(model: model, insets: insets, close: close)
        case .days(let key):
            DaysView(model: model, key: key, insets: insets)
        case .live:
            LiveView(model: model, insets: insets)
        case .insomnia:
            InsomniaSheet(model: model, insets: insets)
        case .camera:
            CameraView(model: model, insets: insets)
        // a running task's short view (kb PHN-725; FERB.app's TaskShortView): its picture, title, line, Watch live, Stop
        case .task(let taskId):
            let r = ((model.ui.running?.tasks ?? []) + (model.temporaryRunning?.tasks ?? [])).first { $0.taskId == taskId }
            let shown = model.live.view
            // its steps, from the request's card or checklist in the chat (the same count as its slip, PHN-856)
            let steps = Requests.group(model.rows, model.requests).lazy.compactMap { row -> (Int, Int)? in
                if case .slip(_, let slip) = row, slip.request.taskId == taskId, slip.total > 0 { return (slip.done, slip.total) }
                return nil
            }.first
            // while it asks him: "FERB has a question", the question in strong black, then where to answer it
            let asks = r?.waiting == true
            let q = asks ? model.ui.questions.first { $0.taskId == taskId && !$0.held } : nil
            Sheet(bottomInset: insets.bottom, onDismiss: close) {
                SheetTitle(asks ? L.s("task_short_question_title") : (r?.title ?? L.s("question_default_title")), onClose: close)
                TaskShortView(task: WorkTask(id: taskId, title: r?.title ?? "", line: shown?.line ?? r?.line ?? "", waiting: r?.waiting ?? false,
                                             paused: r?.paused ?? false, picture: shown?.frame.flatMap { UIImage(data: $0) }),
                              empty: shown?.ended?.text ?? shown?.empty,
                              onWatch: { model.watchLive(taskId) }, onStop: { model.stop(taskId) },
                              shield: { AnyView($0.screenshotShielded()) },
                              stopping: model.ui.busy.contains("stop:\(taskId)"), stopped: model.stoppedTasks.contains(taskId),
                              done: steps?.0, total: steps?.1, count: { L.s("progress", $0, $1) }, words: stopWords,
                              watchTitle: L.s("live_title"), question: q.map { $0.shown?.question ?? $0.title ?? $0.reason })
                    .padding(.top, 4)
            }
            // "Stopped" with its tick a moment, then the sheet folds (phonemore.sheet.task)
            .task(id: model.stoppedTasks.contains(taskId)) {
                guard model.stoppedTasks.contains(taskId) else { return }
                try? await Task.sleep(for: .seconds(1.2))
                if case .task(taskId)? = model.sheet { close() }
            }
        case .review:
            ReviewSheet(model: model, insets: insets, close: close)
        case .terminal:
            TerminalScreens(model: model, insets: insets)
        case .sites(let row):
            let sites: [String] = model.rows.lazy.compactMap { if case .answer(let k, let ui) = $0, k == row { return ui.sites } else { return nil } }.first ?? []
            Sheet(bottomInset: insets.bottom, onDismiss: close) {
                SheetTitle(L.s("sites_visited"), onClose: close)
                Card {
                    ForEach(Array(sites.enumerated()), id: \.offset) { i, h in
                        if i > 0 { Divide() }
                        CardRow(title: h, onClick: { if let u = Present.siteLink(h) { openURL(u) } }) {
                            Image(systemName: "globe").font(.system(size: 20))
                        } trailing: {
                            // it opens in Safari: the arrow says it leaves FERB (the redesign's phonemore.sheet.sites)
                            Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.onPaperFaint)
                        }
                    }
                }
                .padding(.top, 8)
            }
        case .forget:
            Confirm(title: L.s("forget_title"), text: L.s("forget_text"), act: L.s("forget_yes"), insets: insets,
                    busy: model.ui.busy.contains("forget"), close: close) { model.forget() }
        case .confirming(let ask):
            AskSheet(model: model, ask: ask, insets: insets, close: close)
        case .typeCode:
            TypeCode(model: model, insets: insets, close: close)
        case .fingerprintTypeCode:
            TypeCode(model: model, insets: insets, close: close, update: true)
        case .ownRelay:
            let url = model.ui.link?.ownRelayUrl
            Plain(title: L.s("mac_own_relay_title"), text: url.map { L.s("mac_own_relay_set", hostOf($0)) } ?? L.s("mac_own_relay_none"),
                  insets: insets, close: close)
        case .notifications:
            Plain(title: L.s("notify_title"), text: L.s("notify_text"), insets: insets, close: {
                shell.prefs.notificationsExplained = true
                close()
            }) {
                Pill(title: L.s("notify_allow"), kind: .black) {
                    shell.prefs.notificationsExplained = true
                    Task {
                        if !(await NotificationPoster.ask()) { model.note(Note("notify_denied")) }
                        model.show(nil)
                    }
                }
                .padding(.top, 18)
                Pill(title: L.s("cancel"), kind: .grey, height: 48) { shell.prefs.notificationsExplained = true; close() }.padding(.top, 8)
            }
        case .voice(let kind):
            let text = L.s(kind == .onDevice ? "voice_text_device" : "voice_text_service")
            Plain(title: L.s("voice_title"), text: AppleSpeech.allowed ? text : text + "\n\n" + L.s("voice_ask_next"), insets: insets, close: close) {
                Pill(title: L.s("voice_continue"), kind: .black, symbol: "mic") {
                    model.voiceTold(kind)
                    if AppleSpeech.allowed { model.microphoneAnswered(true) }
                    else { Task { model.microphoneAnswered(await AppleSpeech.ask()) } }
                }
                .padding(.top, 18)
                Pill(title: L.s("cancel"), kind: .grey, height: 48, onClick: close).padding(.top, 8)
            }
        case .location(let id):
            let busy = model.ui.busy.contains("location")
            Plain(title: L.s("exact_title"), text: L.s(busy ? "exact_reading" : "exact_text"), insets: insets, close: { model.declineLocation(id) }) {
                Pill(title: L.s("exact_share"), kind: .black, phase: busy ? .working(L.s("exact_reading")) : .idle, onClick: {
                    shell.sensors.ask { granted in model.shareLocation(id, granted: granted) }
                }).padding(.top, 18)
                Pill(title: L.s("exact_no"), kind: .grey, height: 48, onClick: busy ? nil : { model.declineLocation(id) }).padding(.top, 8)
                    .unavailable(busy)
            }
        case .city:
            Plain(title: L.s("city_title"), text: L.s("city_text"), insets: insets, close: close) {
                Pill(title: L.s("city_continue"), kind: .black) {
                    shell.sensors.ask { granted in
                        shell.prefs.shareCity = granted
                        shell.sensors.cityStateChanged()
                        model.show(.profile)
                        model.cityChanged(granted: granted)
                    }
                }
                .padding(.top, 18)
                Pill(title: L.s("cancel"), kind: .grey, height: 48) { model.show(.profile) }.padding(.top, 8)
            }
        case .help:
            Plain(title: L.s("help_title"), text: L.s("help_text"), insets: insets, close: close)
        case .background:
            Plain(title: L.s("background_title"), text: L.s("background_text"), insets: insets, close: { model.show(.profile) })
        case .account:
            AccountSheet(model: model, insets: insets, close: { model.show(.profile) })
        case .signOut:
            SignOutSheet(model: model, insets: insets, close: close)
        case .deleteAccount:
            DeleteAccountSheet(model: model, insets: insets, close: { model.show(.account) })
        }
    }
}

/// A sheet with a title, a close button, its words and what else it holds (the relay and profile sheets' frame).
struct Plain<More: View>: View {
    let title: String
    let text: String
    let insets: PhoneInsets
    let close: () -> Void
    @ViewBuilder var more: More

    var body: some View {
        Sheet(bottomInset: insets.bottom, onDismiss: close) {
            SheetTitle(title, onClose: close)
            Text(text).phone(.body, Ink.detail).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            more
        }
    }
}

extension Plain where More == EmptyView {
    init(title: String, text: String, insets: PhoneInsets, close: @escaping () -> Void) {
        self.init(title: title, text: text, insets: insets, close: close) { EmptyView() }
    }
}

/// The question before something the owner presses that is hard to undo (the owner, 2026-12-03: "a confirmation to
/// close terminal and other things that do these hard-to-undo things"; kb APP-1168): one look for every such question on
/// this phone, the redesign's ConfirmSheet (phonemore.sheet.stop). Its title asks and its line says what goes; the act is
/// red words on a pale red wash that becomes its own progress while it runs (`busy`); the safe answer under it in grey
/// (Cancel, or a "Keep …" that says it better), gone while the act runs. Never for what is easily undone (hiding,
/// folding, switching tabs). The same as Android's Confirm.
struct Confirm<Problem: View>: View {
    let title: String
    let text: String
    let act: String
    let insets: PhoneInsets
    var keep = L.s("cancel")
    var busy = false
    var working: String? = nil
    var symbol: String? = nil
    let close: () -> Void
    @ViewBuilder var problem: Problem
    let onAct: () -> Void

    init(title: String, text: String, act: String, insets: PhoneInsets, keep: String = L.s("cancel"), busy: Bool = false,
         working: String? = nil, symbol: String? = nil, close: @escaping () -> Void, @ViewBuilder problem: () -> Problem,
         onAct: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.act = act
        self.insets = insets
        self.keep = keep
        self.busy = busy
        self.working = working
        self.symbol = symbol
        self.close = close
        self.problem = problem()
        self.onAct = onAct
    }

    var body: some View {
        Plain(title: title, text: text, insets: insets, close: close) {
            problem
            Pill(title: act, kind: .red, symbol: symbol, phase: busy ? .working(working ?? act) : .idle,
                 onClick: busy ? nil : onAct).padding(.top, 18).accessibilityIdentifier("confirm-act")
            if !busy { Pill(title: keep, kind: .grey, height: 48, onClick: close).padding(.top, 8).accessibilityIdentifier("confirm-keep") }
        }
    }
}

extension Confirm where Problem == EmptyView {
    init(title: String, text: String, act: String, insets: PhoneInsets, keep: String = L.s("cancel"), busy: Bool = false,
         working: String? = nil, symbol: String? = nil, close: @escaping () -> Void, onAct: @escaping () -> Void) {
        self.init(title: title, text: text, act: act, insets: insets, keep: keep, busy: busy, working: working, symbol: symbol,
                  close: close, problem: { EmptyView() }, onAct: onAct)
    }
}

/// The questions of `Ask`, in Confirm's look; the Yes goes to the model, which does the act.
struct AskSheet: View {
    let model: AppModel
    let ask: Ask
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let yes: () -> Void = { _ = model.confirmed(ask) }
        switch ask {
        case .removeUnsent:
            Confirm(title: L.s("confirm_unsent_title"), text: L.s("confirm_unsent_text"), act: L.s("outbox_remove"), insets: insets,
                    keep: L.s("confirm_keep_it"), close: close, onAct: yes)
        case .removeSending:
            Confirm(title: L.s("confirm_unsent_title"), text: L.s("confirm_sending_text"), act: L.s("outbox_remove"), insets: insets,
                    keep: L.s("confirm_keep_it"), close: close, onAct: yes)
        case .endTemporary:
            Confirm(title: L.s("confirm_temporary_title"), text: L.s("confirm_temporary_text"), act: L.s("confirm_temporary_end"),
                    insets: insets, keep: L.s("confirm_temporary_keep"), close: close, onAct: yes)
        case .endInsomnia:
            Confirm(title: L.s("confirm_insomnia_title"), text: L.s("confirm_insomnia_text"), act: L.s("confirm_insomnia_end"),
                    insets: insets, keep: L.s("confirm_insomnia_keep"), close: close, onAct: yes)
        }
    }
}

/// A grey field for typed words (the type-code sheet, a question's answer).
struct Field: View {
    @Binding var text: String
    let hint: String
    var capitals = false
    var number = false

    var body: some View {
        TextField(hint, text: $text, axis: .vertical)
            .font(.system(size: 16)).foregroundStyle(Ink.black).lineLimit(1...4)
            .textInputAutocapitalization(capitals ? .characters : .sentences)
            .autocorrectionDisabled(capitals || number)
            .keyboardType(number ? .numberPad : .default)
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 54)
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct TypeCode: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void
    /// Update fingerprint's code (PHN-849): the button updates instead of pairing.
    var update = false
    @State private var code = ""

    var body: some View {
        let ready = !code.trimmingCharacters(in: .whitespaces).isEmpty
        Plain(title: L.s("type_code_title"), text: L.s("type_code_text"), insets: insets, close: close) {
            TextField(L.s("type_code_hint"), text: $code)
                .font(.system(size: 16)).foregroundStyle(Ink.black)
                .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.asciiCapable)
                .padding(.horizontal, 16).frame(minHeight: 54)
                .background(Ink.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 16)
            Pill(title: L.s(update ? "type_code_update" : "type_code_pair"), kind: .black,
                 onClick: !ready ? nil : update ? { model.updateFingerprint(code) } : { model.pair(code) })
                .padding(.top, 14)
        }
    }
}

/// MobileScreens.swift ProfileSheet with this phone's switches working (PHN-835, PHN-420, PHN-422, PHN-811, PHN-566).
struct Profile: View {
    @Bindable var model: AppModel
    let shell: AppShell
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let s = model.settings
        // the Mac's own date for this phone's pairing, else the day this phone first saw it paired
        let pairedAt: Date? = model.ui.mac?.pairedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
            ?? (s.pairedSince > 0 ? Date(timeIntervalSince1970: TimeInterval(s.pairedSince) / 1000) : nil)
        let since = pairedAt?.formatted(date: .long, time: .omitted) ?? "—"
        ProfileSheet(macName: model.ui.mac?.name ?? L.s("profile_mac_name"), pairedSince: since, insets: insets,
                     // kb PHN-835, PHN-845: Face ID to open, on by default; turning it off takes the prompt
                     lockOn: s.lockOn,
                     onClose: close, onLock: model.ui.busy.contains("app-lock") ? nil : { model.setAppLock($0) },
                     onForget: { model.show(.forget) },
                     more: AnyView(VStack(spacing: 0) {
                         // FERB's account (kb PHN-827): who is signed in; its sheet signs out or deletes the account
                         Divide()
                         CardRow(title: L.s("account_signed_in_as", model.account.account?.email ?? ""),
                                 detail: AccountModel.providerWords(model.account.account?.providers ?? []),
                                 onClick: { model.show(.account) }) { RowIcon(symbol: "person.crop.circle") } trailing: { Opens() }
                         Divide()
                         CardRow(title: L.s("profile_screenshots"),
                                 // says honestly whether this iOS keeps the pictures of the Mac out of screenshots (PHN-811)
                                 detail: L.s(ScreenshotShield.available ? "profile_screenshots_detail_shield" : "profile_screenshots_detail_no_shield")) { RowIcon(symbol: "eye") } trailing: {
                             PhoneSwitch(on: s.blockScreenshots, onChange: { model.blockScreenshots($0) }, label: L.s("profile_screenshots"))
                         }
                         Divide()
                         CardRow(title: L.s("profile_lock_screen"), detail: L.s("profile_lock_screen_detail")) { RowIcon(symbol: "bell") } trailing: {
                             PhoneSwitch(on: s.hideChecks, onChange: { model.hideChecks($0) }, label: L.s("profile_lock_screen"))
                         }
                         Divide()
                         CardRow(title: L.s("profile_city"), detail: L.s("profile_city_detail")) { RowIcon(symbol: "location") } trailing: {
                             PhoneSwitch(on: s.shareCity, onChange: { on in
                                 if on { model.show(.city) } else {
                                     shell.prefs.shareCity = false
                                     shell.sensors.cityStateChanged()
                                     model.refreshProfile()
                                 }
                             }, label: L.s("profile_city"))
                         }
                         if model.ui.newKeys {
                             Divide()
                             CardRow(title: L.bio("keys_row"), detail: L.bio("keys_row_detail"),
                                     onClick: model.ui.busy.contains("keys") ? nil : { model.registerKeys() }) { RowIcon(symbol: Words.bioSymbol) } trailing: { Opens() }
                         }
                     }),
                     lockTitle: L.s("profile_lock").replacingOccurrences(of: "%@", with: Words.bioTitle),
                     instead: (title: L.s("background_title"), detail: L.s("background_detail"), onClick: { model.show(.background) }),
                     // PHN-801: the connection's row (the top bar's badge); its sheet keeps Try again, the relay and the Mac tab
                     connection: AnyView(ConnectionRow(mark: linkMark(model.ui.link, lost: model.ui.linkLost),
                                                       state: linkStateWords(linkMark(model.ui.link, lost: model.ui.linkLost)),
                                                       path: linkPathWords(linkMark(model.ui.link, lost: model.ui.linkLost)),
                                                       onClick: { model.show(.connection) })),
                     // kb PHN-847: locks at once, whatever the switch says; the sheet closes into the lock page
                     lockNow: AnyView(CardRow(title: L.s("profile_lock_now"), detail: L.bio("profile_lock_now_detail"),
                                              onClick: { model.lockNow() }) { RowIcon(symbol: "lock.fill") } trailing: { EmptyView() }))
    }
}

/// Watch live (PHN-454, PHN-810): the task's window on the Mac as FERB.app's preview shows it, full screen, with
/// FERB's line and Stop. The frame lives in memory only; screenshots and captures as the owner's switch says (PHN-811).
struct LiveView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    var bio: Biometry = .current

    var body: some View {
        if let v = model.live.view {
            let image = v.frame.flatMap { UIImage(data: $0) }.map { Image(uiImage: $0) }
            let placeholder = v.ended?.text ?? v.empty ?? L.s("live_waiting")
            let unlock = v.needsUnlock || v.ended?.key == "err_needs_unlock"
            ZStack(alignment: .bottom) {
                LivePage(title: L.s("live_title"), frame: image, placeholder: placeholder, line: v.ended == nil ? v.line : nil,
                         closeTitle: L.s("live_close"), stopTitle: L.s("live_stop"), insets: insets,
                         onClose: { model.closeLive() }, onStop: { model.stop(v.taskId) },
                         // the picture of the Mac out of screenshots while the owner's switch is on (PHN-810, PHN-811)
                         shieldFrame: { AnyView($0.screenshotShielded()) },
                         waiting: v.ended == nil && v.empty == nil, stopping: model.ui.busy.contains("stop:\(v.taskId)"),
                         stopped: model.stoppedTasks.contains(v.taskId), words: stopWords,
                         // every ending its own calm symbol and its way on (phonemore.live): Unlock with the phone's own
                         // mark when it must be unlocked, else Watch again; never Stop
                         ended: v.ended != nil, endSymbol: endSymbol(v.ended?.key, unlock: unlock ? bioSymbol(bio) : nil),
                         again: unlock ? (L.s("mac_needs_unlock"), bioSymbol(bio)) : (L.s("live_again"), "eye"),
                         onAgain: { model.watchAgain() })
            }
            // opened over the page, it rises and fades in, and fades out (kb PHN-623)
            .presenceFade()
            // "Stopped" a moment, then the page closes (phonemore.live)
            .task(id: model.stoppedTasks.contains(v.taskId)) {
                guard model.stoppedTasks.contains(v.taskId) else { return }
                try? await Task.sleep(for: .seconds(1.2))
                if model.live.view?.taskId == v.taskId { model.closeLive() }
            }
        }
    }
}

/// The lab's "FERB's settings" row as a plain sheet (Android's Settings.kt): the switch and the day counts change
/// from here, one Face ID per change; the two lists are shown as they are (PHN-404, PHN-133).
struct SettingsView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let rows = model.ui.settings
        let plain = (rows ?? []).filter { $0.spec.kind != .days }
        let days = (rows ?? []).filter { $0.spec.kind == .days }
        SettingsSheet(title: L.s("settings_title"), rows: plain.map(row), groupTitle: days.isEmpty ? nil : L.s("settings_how_long"),
                      groupRows: days.map(row), note: L.bio("settings_note"), loading: rows == nil ? L.s("settings_loading") : nil,
                      insets: insets, onClose: close)
    }

    private func row(_ r: MacSettingRow) -> SettingRow {
        let busy = model.ui.busy.contains("setting:\(r.spec.key)")
        switch r.spec.kind {
        case .toggle:
            return .toggle(title: r.spec.title, symbol: "eye", on: r.on, onChange: busy ? nil : { model.setSwitch(r.spec.key, on: $0) })
        case .list:
            return .list(title: r.spec.title, symbol: "lock", detail: r.items.isEmpty ? L.s("set_none") : r.items.joined(separator: ", "))
        case .days:
            return .value(title: r.spec.title, value: r.days.map { L.s("set_days_value", $0) }, onClick: busy ? nil : { model.show(.days(key: r.spec.key)) })
        }
    }
}

/// One day count: typed, then saved after one Face ID.
struct DaysView: View {
    @Bindable var model: AppModel
    let key: String
    let insets: PhoneInsets
    @State private var text: String?

    var body: some View {
        if let row = model.ui.settings?.first(where: { $0.spec.key == key }) {
            let back = { model.show(.settings) }
            let value = Binding(get: { text ?? row.days.map(String.init) ?? "" },
                                set: { text = String($0.filter(\.isNumber).prefix(5)) })
            Plain(title: row.spec.title, text: L.bio("set_days_text"), insets: insets, close: back) {
                Field(text: value, hint: L.s("set_days_hint"), number: true).padding(.top, 16)
                Pill(title: L.s("set_days_save"), kind: .black,
                     onClick: model.ui.busy.contains("setting:\(key)") || value.wrappedValue.isEmpty ? nil : { model.setDays(key, text: value.wrappedValue) })
                    .padding(.top, 14)
                Pill(title: L.s("cancel"), kind: .grey, height: 48, onClick: back).padding(.top, 8)
            }
        }
    }
}

/// The calm symbol over a dark well that ended (phonemore.live, phonemore.camera): stopped, unlock, the shared relay, the
/// Mac out of reach; nil for the Mac's own words about anything else.
func endSymbol(_ key: String?, unlock: String?, stopped: String = "pause.circle") -> String? {
    if let unlock { return unlock }
    switch key {
    case "live_ended", "camera_ended": return stopped
    case "not_on_shared_relay", "err_needs_better_path": return "cloud"
    case "err_offline": return "wifi.slash"
    default: return nil
    }
}

/// The phone's own unlock mark: Face ID, Touch ID or Optic ID, else the lock.
func bioSymbol(_ bio: Biometry) -> String {
    switch bio {
    case .faceID: return "faceid"
    case .touchID: return "touchid"
    case .opticID: return "opticid"
    case .none: return "lock"
    }
}

/// The words of a task's Stop (phonemore.sheet.task, phonemore.live): it asks first, then says it is at work.
@MainActor var stopWords: StopWords {
    StopWords(stop: L.s("live_stop"), ask: L.s("task_stop_ask"), keep: L.s("task_keep_going"), yes: L.s("task_stop_yes"),
              stopping: L.s("task_stopping"), stopped: L.s("slip_stopped"), stoppingLine: L.s("task_short_stopping"),
              stoppedLine: L.s("stopped"), stoppedNote: L.s("task_short_stopped_kept"), firstPicture: L.s("live_waiting"),
              waitingAnswer: L.s("task_short_waiting_answer"), doneCount: { L.s("task_short_done_count", $0, $1) })
}
