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
            RelaySheetFor(model: model, insets: insets, close: close)
        case .connection:
            ConnectionSheetFor(model: model, insets: insets, close: close)
        case .profile:
            ThisPhoneSheet(model: model, insets: insets, close: close) {
                shell.prefs.shareCity = false
                shell.sensors.cityStateChanged()
            }
        case .stopAll:
            // the redesign's confirm (phonemore.sheet.stop): "Stopping everything", then "Stopped" with its tick and the
            // sheet folds
            let stopped = model.ui.said["stop-all"] != nil
            Confirm(title: L.s("stop_all_title"), text: L.s("stop_all_text"), act: L.s("stop_all_yes"), insets: insets,
                    busy: model.ui.busy.contains("stop-all"), working: L.s("sheet_stopping_all"),
                    done: stopped ? L.s("sheet_stopped") : nil, symbol: "stop.fill", close: close) { model.stopEverything() }
                .sensoryFeedback(.impact(weight: .heavy), trigger: stopped) { _, new in new }
                .task(id: stopped) {
                    guard stopped else { return }
                    try? await Task.sleep(for: .seconds(1.2))
                    if model.sheet == .stopAll { close() }
                }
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
        case .task(let taskId, _):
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
                if case .task(taskId, _)? = model.sheet { close() }
            }
        // every running task, from a tap on the work row's picture when more than one runs (APP-1229; FERB.app's list
        // behind +N): each row its live picture, name and line, opening its short view; it folds once nothing runs
        case .running:
            // the chat's own tasks: the temporary chat's while it is on, as its work row shows them
            let tasks = (model.temporary != nil ? model.temporaryRunning : model.ui.running)?.tasks ?? []
            LongSheet(L.s("tasks_running"), insets: insets, onDismiss: close) {
                RunningTasksList(tasks: tasks.map { t in
                    // its own picture, or (a task whose parts show theirs, APP-891) one of its parts'
                    let picture = t.taskId.flatMap { id in
                        model.thumbnails.pictures[id] ?? model.thumbnails.pictures.first { $0.key.hasPrefix(id + "\u{1F}") }?.value
                    }
                    return WorkTask(id: t.entry, title: t.title, line: t.line, waiting: t.waiting, paused: t.paused, picture: picture)
                }) { w in model.showTask(tasks.first { $0.entry == w.id }?.taskId) }
            }
            .accessibilityIdentifier("running-tasks")
            .task(id: tasks.isEmpty) { if tasks.isEmpty { close() } }
        case .review:
            ReviewSheet(model: model, insets: insets, close: close)
        case .terminal:
            TerminalScreens(model: model, insets: insets)
        case .memory(let m):
            MemorySheet(model: model, memory: m, insets: insets, close: close)
        case .trail:
            TrailSheet(page: model.trail, loading: model.ui.busy.contains("trail"), problem: model.ui.said["trail"],
                       insets: insets, close: close) { h in if let u = Present.siteLink(h) { openURL(u) } }
        case .sites(let row):
            let sites: [String] = model.rows.lazy.compactMap { if case .answer(let k, let ui) = $0, k == row { return ui.sites } else { return nil } }.first ?? []
            SitesSheet(sites: sites, insets: insets, close: close) { h in if let u = Present.siteLink(h) { openURL(u) } }
        case .forget:
            // "Forgetting", then: the Mac couldn't be told, said in place with "Forgotten on this phone" before it closes
            // (phonemore.sheet.forget)
            let kept = model.ui.said["forget"]
            Confirm(title: L.s("forget_title"), text: L.s("forget_text"), act: L.s("forget_yes"), insets: insets,
                    busy: model.ui.busy.contains("forget"), working: L.s("sheet_forgetting"),
                    done: kept != nil ? L.s("sheet_forgotten") : nil, symbol: "link", close: close) {
                if let kept { PaperProblem(kept.text) }
            } onAct: {
                model.forget()
            }
            .sensoryFeedback(.error, trigger: kept != nil) { _, new in new }
                case .confirming(let ask):
            AskSheet(model: model, ask: ask, insets: insets, close: close)
        case .typeCode:
            TypeCode(model: model, insets: insets, close: close)
        case .fingerprintTypeCode:
            TypeCode(model: model, insets: insets, close: close, update: true)
        case .ownRelay:
            let url = model.ui.link?.ownRelayUrl
            Plain(title: L.s("mac_own_relay_title"), text: url.map { L.s("mac_own_relay_set", hostOf($0)) } ?? L.s("mac_own_relay_none"),
                  insets: insets, close: close) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: close)
            }
        case .notifications:
            NotifySheet(model: model, insets: insets) { shell.prefs.notificationsExplained = true }
        case .cantNotify:
            // notifications refused (phonemore.sheet.notifications "Notifications are off"): what it means, Open Settings
            Plain(title: L.s("cant_notify_title"), text: L.s("cant_notify_off"), insets: insets, close: close) {
                Pill(title: L.s("cant_notify_open_settings"), kind: .black) {
                    close()
                    if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                }
                Pill(title: L.s("first_run_not_now"), kind: .grey, height: 48, onClick: close)
            }
        case .voice(let kind):
            let text = L.s(kind == .onDevice ? "voice_text_device" : "voice_text_service")
            Plain(title: L.s("voice_title"), text: text, insets: insets, close: close) {
                // what iOS asks next, apart from the explanation (phonemore.sheet.voice)
                if !AppleSpeech.allowed { Text(L.s("voice_ask_next")).phone(.note, PhoneTone.onPaperFaint).fixedSize(horizontal: false, vertical: true) }
                Pill(title: L.s("voice_continue"), kind: .black, symbol: "mic") {
                    model.voiceTold(kind)
                    if AppleSpeech.allowed { model.microphoneAnswered(true) }
                    else { Task { model.microphoneAnswered(await AppleSpeech.ask()) } }
                }
                Pill(title: L.s("cancel"), kind: .grey, height: 48, onClick: close)
            }
        case .location(let id):
            LocationSheet(model: model, requestId: id, insets: insets) { shell.sensors.ask($0) }
        case .city:
            Plain(title: L.s("city_title"), text: L.s("city_text"), insets: insets, close: { model.show(.profile) }) {
                Pill(title: L.s("city_continue"), kind: .black) {
                    shell.sensors.ask { granted in
                        shell.prefs.shareCity = granted
                        shell.sensors.cityStateChanged()
                        model.show(.profile)
                        model.cityChanged(granted: granted)
                    }
                }
                Pill(title: L.s("cancel"), kind: .grey, height: 48) { model.show(.profile) }
            }
        case .help:
            Plain(title: L.s("help_title"), text: L.s("help_text"), insets: insets, close: close) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: close)
            }
        case .background:
            let back = { model.show(.profile) }
            Plain(title: L.s("background_title"), text: L.s("background_text"), insets: insets, close: back) {
                Pill(title: L.s("sheet_done"), kind: .grey, height: 48, onClick: back)
            }
        case .account:
            AccountSheet(model: model, insets: insets, close: { model.show(.profile) })
        case .signOut:
            SignOutSheet(model: model, insets: insets, close: close)
        case .deleteAccount:
            DeleteAccountSheet(model: model, insets: insets, close: { model.show(.account) })
        }
    }
}

/// A sheet with a title, its words and what else it holds, 16 apart (the redesign's PaperSheet with SheetWords).
struct Plain<More: View>: View {
    let title: String
    let text: String
    let insets: PhoneInsets
    let close: () -> Void
    @ViewBuilder var more: More

    var body: some View {
        PaperSheet(title, insets: insets, onDismiss: close) {
            SheetWords(text)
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
/// this phone, the redesign's ConfirmSheet (Kit+PhoneMore.swift). Its title asks and its words say what goes; a problem
/// in red under them; the act is red words on a pale red wash that becomes its own progress while it runs (`busy`,
/// `working`) and its result with a tick (`done`); the safe answer under it in grey (Cancel, or a "Keep …" that says it
/// better), gone while the act runs. A warning tap as it opens. The same as Android's Confirm.
struct Confirm<Problem: View>: View {
    let title: String
    let text: String
    let act: String
    let insets: PhoneInsets
    var keep = L.s("cancel")
    var busy = false
    var working: String? = nil
    var done: String? = nil
    var symbol: String? = nil
    let close: () -> Void
    @ViewBuilder var problem: Problem
    let onAct: () -> Void

    init(title: String, text: String, act: String, insets: PhoneInsets, keep: String = L.s("cancel"), busy: Bool = false,
         working: String? = nil, done: String? = nil, symbol: String? = nil, close: @escaping () -> Void,
         @ViewBuilder problem: () -> Problem, onAct: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.act = act
        self.insets = insets
        self.keep = keep
        self.busy = busy
        self.working = working
        self.done = done
        self.symbol = symbol
        self.close = close
        self.problem = problem()
        self.onAct = onAct
    }

    var body: some View {
        let phase: ActionPhase = done.map { .done($0) } ?? (busy ? .working(working ?? act) : .idle)
        PaperSheet(title, insets: insets, onDismiss: phase == .idle ? close : nil) {
            SheetWords(text)
            problem
            VStack(spacing: 8) {
                Pill(title: act, kind: .red, symbol: symbol, phase: phase, onClick: phase == .idle ? onAct : nil)
                    .accessibilityIdentifier("confirm-act")
                if phase == .idle {
                    Pill(title: keep, kind: .grey, height: 48, onClick: close).transition(.opacity).accessibilityIdentifier("confirm-keep")
                }
            }
            .padding(.top, 4)
        }
        .sensoryFeedback(.warning, trigger: title)
    }
}

extension Confirm where Problem == EmptyView {
    init(title: String, text: String, act: String, insets: PhoneInsets, keep: String = L.s("cancel"), busy: Bool = false,
         working: String? = nil, done: String? = nil, symbol: String? = nil, close: @escaping () -> Void, onAct: @escaping () -> Void) {
        self.init(title: title, text: text, act: act, insets: insets, keep: keep, busy: busy, working: working, done: done, symbol: symbol,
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
        let pairing = !update && (model.ui.busy.contains("pair") || model.ui.pairing) && model.ui.said["pair"] == nil
        let problem = update ? nil : model.ui.said["pair"]
        // the typed code in a monospaced face, a refusal in red under it with what he typed kept, Pair dimmed until
        // something is typed and "Pairing" while it reaches the Mac (phonemore.sheet.pairing)
        Plain(title: L.s("type_code_title"), text: L.s("type_code_text"), insets: insets, close: close) {
            PaperField(text: $code, hint: L.s("type_code_hint"), mono: true, problem: problem?.text, capitals: true)
                .onChange(of: code) { model.unsay("pair") }
            Pill(title: L.s(update ? "type_code_update" : "type_code_pair"), kind: .black,
                 phase: pairing ? .working(L.s("sheet_pairing")) : .idle,
                 onClick: !ready || pairing ? nil : update ? { model.updateFingerprint(code) } : { model.pair(code) })
                .opacity(ready ? 1 : 0.35)
        }
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
    }
}

/// This phone (the redesign's phonemore.sheet.phone): its rows straight on the sheet in the lab's order, scrolling under
/// a soft fade when taller than the screen, each result said under the row that was touched (PHN-835, PHN-420,
/// PHN-422, PHN-811, PHN-566).
struct ThisPhoneSheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void
    /// Share city turned off: the phone stops using its coarse place.
    let cityOff: () -> Void
    /// Whether iOS has notifications off for FERB.
    var notificationsOff: () async -> Bool = { await NotificationPoster.refused() }
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    /// iOS has notifications off for FERB: the row at the top says so (read when the sheet shows and FERB comes back).
    @State private var notifyOff = false

    var body: some View {
        let s = model.settings
        let said = model.ui.said
        // the Mac's own date for this phone's pairing, else the day this phone first saw it paired
        let pairedAt: Date? = model.ui.mac?.pairedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
            ?? (s.pairedSince > 0 ? Date(timeIntervalSince1970: TimeInterval(s.pairedSince) / 1000) : nil)
        let since = pairedAt?.formatted(Date.FormatStyle().day().month(.wide)) ?? "—"
        let mark = linkMark(model.ui.link, lost: model.ui.linkLost)
        let lockTitle = L.s("profile_lock").replacingOccurrences(of: "%@", with: Words.bioTitle)
        LongSheet(L.s("profile_title"), insets: insets, onDismiss: close) {
            RowStack {
                if notifyOff {
                    VStack(alignment: .leading, spacing: 10) {
                        WrapRow(L.s("cant_notify_title"), detail: L.s("cant_notify_off"), symbol: "bell.slash")
                        PhonePill(L.s("cant_notify_open_settings"), look: .black, height: 44) {
                            if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                        }
                        .padding(.leading, 40).padding(.bottom, 10)
                    }
                }
                // PHN-801: the connection's row (the top bar's badge); its sheet keeps Try again, the relay and the Mac tab
                WrapRow(linkStateWords(mark), detail: linkPathWords(mark), onClick: { model.show(.connection) }) {
                    LinkMarkView(mark, size: 28).background(Ink.black, in: Circle()).frame(width: 28)
                } trailing: { RowOpens() }
                .frame(minHeight: 60)
                // PHN-133: the Face ID / Touch ID key the Mac doesn't know yet; after it, "Done" under the row
                if model.ui.newKeys || said["keys"] != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        WrapRow(L.bio("keys_row"), detail: L.bio("keys_row_detail"), symbol: Words.bioSymbol,
                                onClick: said["keys"] != nil || model.ui.busy.contains("keys") ? nil : { model.registerKeys() }) {
                            if said["keys"] == nil { RowOpens() }
                        }
                        if let n = said["keys"] { PaperSaved(n.text).padding(.leading, 40).padding(.bottom, 12) }
                    }
                }
                // kb PHN-835, PHN-845: Face ID to open, on by default; turning it off takes the prompt, and what that did
                // is said under it
                VStack(alignment: .leading, spacing: 0) {
                    SwitchRow(title: lockTitle, detail: L.s("profile_lock_detail"), symbol: Words.bioSymbol, on: s.lockOn,
                              busy: model.ui.busy.contains("app-lock"), onChange: { model.setAppLock($0) })
                    if let n = said["lock"] { PaperChipNote(n.text).padding(.leading, 40).padding(.bottom, 12) }
                }
                // kb PHN-847: locks at once, whatever the switch says; the sheet closes into the lock page
                WrapRow(L.s("profile_lock_now"), detail: L.bio("profile_lock_now_detail"), symbol: "lock.fill", onClick: { model.lockNow() })
                // FERB's account (kb PHN-827): who is signed in; its sheet signs out or deletes the account
                WrapRow(L.s("account_signed_in_as", model.account.account?.email ?? ""),
                        detail: AccountModel.providerWords(model.account.account?.providers ?? []), symbol: "person.crop.circle",
                        onClick: { model.show(.account) }) { RowOpens() }
                // says honestly whether this iOS keeps the pictures of the Mac out of screenshots (PHN-811)
                SwitchRow(title: L.s("profile_screenshots"),
                          detail: L.s(ScreenshotShield.available ? "profile_screenshots_detail_shield" : "profile_screenshots_detail_no_shield"),
                          symbol: "eye.slash", on: s.blockScreenshots, onChange: { model.blockScreenshots($0) })
                SwitchRow(title: L.s("profile_lock_screen"), detail: L.s("profile_lock_screen_detail"), symbol: "bell.badge",
                          on: s.hideChecks, onChange: { model.hideChecks($0) })
                VStack(alignment: .leading, spacing: 0) {
                    SwitchRow(title: L.s("profile_city"), detail: L.s("profile_city_detail"), symbol: "location", on: s.shareCity) { on in
                        if on { model.show(.city) } else {
                            cityOff()
                            model.unsay("city")
                            model.refreshProfile()
                        }
                    }
                    if let n = said["city"] {
                        Text(n.text).phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 40).padding(.bottom, 12).transition(.motionItem)
                    }
                }
                // in Stay connected's place (an iPhone has none, kb PHN-566)
                WrapRow(L.s("background_title"), detail: L.s("background_detail"), symbol: "bell", onClick: { model.show(.background) }) { RowOpens() }
                WrapRow(L.s("profile_paired_with", model.ui.mac?.name ?? L.s("profile_mac_name")), detail: L.s("profile_paired_since", since),
                        symbol: "laptopcomputer")
                WrapRow(L.s("forget_yes"), symbol: "link", danger: true, onClick: { model.show(.forget) })
            }
            .animation(KitMotion.move, value: said)
        }
        .task(id: phase) { notifyOff = await notificationsOff() }
        .sensoryFeedback(.error, trigger: said["city"] != nil) { _, new in new }
        .sensoryFeedback(.success, trigger: said["keys"] != nil) { _, new in new }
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

/// FERB's settings (the redesign's phonemore.sheet.settings; Android's Settings.kt): rows in their shape while they are
/// read, a red line and Try again when they can't be, the switch and the day counts changed from here (one Face ID per
/// change, a spinner beside the switch while it saves and "Saved" under it), the two lists shown as they are (PHN-404,
/// PHN-133).
struct SettingsView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let rows = model.ui.settings
        let plain = (rows ?? []).filter { $0.spec.kind != .days }
        let days = (rows ?? []).filter { $0.spec.kind == .days }
        if let problem = model.ui.said["settings"], rows == nil {
            PaperSheet(L.s("settings_title"), insets: insets, onDismiss: close) {
                PaperProblem(problem.text, action: L.s("try_again"),
                             phase: model.ui.busy.contains("settings") ? .working(L.s("sheet_trying")) : .idle) { model.openSettings() }
            }
        } else if rows == nil {
            PaperSheet(L.s("settings_title"), insets: insets, onDismiss: close) {
                PaperLoader(L.s("settings_loading"))
                PaperSkeletonRows(widths: [150, 120, 170, 110, 140], circle: 24, spacing: 18).padding(.vertical, 8)
            }
        } else {
            LongSheet(L.s("settings_title"), insets: insets, onDismiss: close) {
                RowStack { ForEach(plain, id: \.spec.key) { row($0) } }
                if !days.isEmpty {
                    Text(L.s("settings_how_long")).phone(.label, PhoneTone.onPaperDim).padding(.top, 8).accessibilityAddTraits(.isHeader)
                    RowStack { ForEach(days, id: \.spec.key) { row($0) } }
                }
                Text(L.bio("settings_note")).phone(.note, PhoneTone.onPaperFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func row(_ r: MacSettingRow) -> some View {
        let busy = model.ui.busy.contains("setting:\(r.spec.key)")
        switch r.spec.kind {
        case .toggle:
            VStack(alignment: .leading, spacing: 0) {
                SwitchRow(title: r.spec.title, symbol: "eye", on: r.on, busy: busy, onChange: { model.setSwitch(r.spec.key, on: $0) })
                if let n = model.ui.said["saved:\(r.spec.key)"], !busy { PaperSaved(n.text).padding(.leading, 40).padding(.bottom, 10) }
            }
        case .list:
            WrapRow(r.spec.title, detail: r.items.isEmpty ? L.s("set_none") : r.items.joined(separator: ", "), symbol: "lock")
        case .days:
            // the days rows line up with the rows above them
            WrapRow(r.spec.title, onClick: busy ? nil : { model.show(.days(key: r.spec.key)) }) { EmptyView() } trailing: {
                RowOpens(r.days.map { L.s("set_days_value", $0) })
            }
            .padding(.leading, 40)
        }
    }
}

/// One day count: typed (a wrong number in red under the field), then saved after one Face ID; Cancel and Save side by
/// side, Save becoming "Saving" (phonemore.sheet.settings "Days").
struct DaysView: View {
    @Bindable var model: AppModel
    let key: String
    let insets: PhoneInsets
    @State private var text: String?

    var body: some View {
        if let row = model.ui.settings?.first(where: { $0.spec.key == key }) {
            let back = { model.show(.settings) }
            let saving = model.ui.busy.contains("setting:\(key)")
            let value = Binding(get: { text ?? row.days.map(String.init) ?? "" },
                                set: { text = String($0.filter(\.isNumber).prefix(5)) })
            Plain(title: row.spec.title, text: L.bio("set_days_text"), insets: insets, close: back) {
                PaperField(text: value, hint: L.s("set_days_hint"), problem: model.ui.said["days:\(key)"]?.text, number: true)
                    .onChange(of: text) { model.unsay("days:\(key)") }
                HStack(spacing: 8) {
                    Pill(title: L.s("cancel"), kind: .grey, onClick: saving ? nil : back)
                    Pill(title: L.s("set_days_save"), kind: .black, phase: saving ? .working(L.s("sheet_saving")) : .idle,
                         onClick: saving || value.wrappedValue.isEmpty ? nil : { model.setDays(key, text: value.wrappedValue) })
                }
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

/// Sites visited (the redesign's phonemore.sheet.sites): one row per site straight on the sheet, each with the site's
/// own icon and the arrow that says it opens in Safari; a long list scrolls under a soft fade.
struct SitesSheet: View {
    let sites: [String]
    let insets: PhoneInsets
    let close: () -> Void
    let open: (String) -> Void

    var body: some View {
        LongSheet(L.s("sites_visited"), insets: insets, onDismiss: close) {
            RowStack {
                ForEach(Array(sites.enumerated()), id: \.offset) { _, h in
                    WrapRow(h, onClick: { open(h) }) {
                        SiteFavicon(host: h, size: 22).frame(width: 26)
                    } trailing: {
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(PhoneTone.chevron)
                    }
                }
            }
        }
    }
}

/// "How it went" (the lab's re.phone.request "The trail", Request.swift `trailSheet`): how many sites and steps, then
/// one row per site with its icon, what FERB took there and the one it chose; a tap opens the site. Done closes it.
struct TrailSheet: View {
    let page: RequestPage?
    let loading: Bool
    let problem: Note?
    let insets: PhoneInsets
    let close: () -> Void
    let open: (String) -> Void

    /// "Four sites, four steps. …": the counts in words, as the lab writes them.
    static func line(sites: Int, steps: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .spellOut
        func word(_ n: Int) -> String { f.string(from: NSNumber(value: n)) ?? String(n) }
        let a = L.s(sites == 1 ? "trail_sites_one" : "trail_sites", word(sites))
        let b = L.s(steps == 1 ? "trail_steps_one" : "trail_steps", word(steps))
        return L.s("trail_line", a.prefix(1).uppercased() + a.dropFirst(), b)
    }

    var body: some View {
        PaperSheet(L.s("trail_title"), insets: insets, onDismiss: close) {
            if let page {
                let sites = page.trailSites
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.line(sites: sites.count, steps: page.trail.count)).phone(.note, PhoneTone.onPaperDim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                    ForEach(Array(sites.enumerated()), id: \.offset) { i, s in
                        if i > 0 { Rectangle().fill(PhoneTone.paperLine).frame(height: 1).padding(.leading, 42) }
                        TrailRow(site: s.site, took: s.took ?? s.title ?? "", chosen: s.chosen, chosenWord: L.s("trail_chosen"),
                                 onOpen: { open(s.site) })
                    }
                }
            } else if let problem {
                PaperProblem(problem.text)
            } else if loading {
                PaperLoader(L.s("trail_loading"))
            }
            PhonePill(L.s("sheet_done"), look: .grey, height: 52, action: close)
        }
    }
}

/// A site's own icon, or (until the Mac gives one, or when it has none) the lab's lettered stand-in (FerbKit
/// Rethought.swift `Favicon`): the site's first letter on a colour of its own (FerbDesign `Favicon`, `SiteIconStore`).
struct SiteFavicon: View {
    let host: String
    var size: CGFloat = 22
    var image: UIImage? = nil

    var body: some View { Favicon(host, size: size, image: image) }
}

/// The relay sheet (the redesign's phonemore.sheet.relay): the link's real state. On the shared relay its two sentences,
/// what works there and what doesn't, "Trying for a direct connection" only while it does (PHN-216), and how a direct
/// connection comes back; once the link is direct again, that with a tick.
struct RelaySheetFor: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let close: () -> Void

    var body: some View {
        let link = model.ui.link
        let direct = link?.phase == .online && link?.path == .direct
        PaperSheet(L.s(direct ? "relay_direct_title" : "conn_shared"), insets: insets, onDismiss: close) {
            if direct {
                HStack(spacing: 10) {
                    Mark(kind: .done, size: 26)
                    Text(L.s("relay_direct_again")).phone(.body, .black).fixedSize(horizontal: false, vertical: true)
                }
                .transition(.motionItem)
            } else {
                SheetWords(L.s("relay_text"))
                RelayTable()
                if link?.phase == .online && link?.path == .publicRelay {
                    HStack(spacing: 8) {
                        Text(L.s("relay_trying")).phone(.note, PhoneTone.onPaperDim)
                        Spin(size: 12, color: PhoneTone.onPaperDim)
                    }
                    .accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(["relay_foot_any_wifi", "relay_foot_nudge", "relay_foot_own"], id: \.self) {
                        Text(L.s($0)).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: direct) { _, new in new }
    }
}

/// What the shared relay carries (Sheets.swift `relayTable`): what over when, a black tick where it works and a short
/// grey dash where it doesn't. True of the shared relay itself (PHN-301, PHN-410): text, questions, answers and Stop
/// always; files, pictures and Watch live only directly or through his own relay.
struct RelayTable: View {
    var body: some View {
        PaperWell {
            RowStack(inset: 0) {
                line(L.s("relay_messages"), L.s("relay_always"), ok: true)
                line(L.s("relay_files"), L.s("relay_not_here"), ok: false)
                line(L.s("relay_live"), L.s("relay_not_here"), ok: false)
            }
        }
    }

    private func line(_ what: String, _ when: String, ok: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(what).phone(.label, .black)
                Text(when).phone(.note, PhoneTone.onPaperDim)
            }
            Spacer()
            if ok { Tick(size: 14, color: .black) } else { Capsule().fill(PhoneTone.onPaperFaint).frame(width: 12, height: 2) }
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// Before iOS asks to notify (phonemore.sheet.notifications): FERB's words, Continue becoming "Asking iOS" under iOS's
/// own question, Cancel; a refusal opens the sheet that says what it means.
struct NotifySheet: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    /// FERB said why it notifies (the sheet isn't shown again by itself).
    let explained: () -> Void
    @State private var asking = false

    var body: some View {
        let close = {
            explained()
            model.show(nil)
        }
        Plain(title: L.s("notify_title"), text: L.s("notify_text"), insets: insets, close: close) {
            Pill(title: L.s("notify_allow"), kind: .black, phase: asking ? .working(L.s("sheet_asking_ios")) : .idle, onClick: asking ? nil : {
                explained()
                asking = true
                Task {
                    let allowed = await NotificationPoster.ask()
                    asking = false
                    model.show(allowed ? nil : .cantNotify)
                }
            })
            if !asking { Pill(title: L.s("cancel"), kind: .grey, height: 48, onClick: close) }
        }
    }
}

/// The Mac asks for this phone's exact location once, for a task (GATE-613; phonemore.sheet.location): its words stay;
/// "Share once" becomes "Finding where this phone is" (Don't share goes), then "Sent to your Mac" with its tick and the
/// sheet folds; or the red line that the Mac was told, and Close. Closing the sheet is a no.
struct LocationSheet: View {
    @Bindable var model: AppModel
    let requestId: String
    let insets: PhoneInsets
    /// iOS's own location question, then its answer.
    let ask: (@escaping (Bool) -> Void) -> Void

    var body: some View {
        let said = model.ui.said["location"]
        let sent = said?.key == "sheet_exact_sent"
        let notShared = said?.key == "sheet_exact_not_shared"
        let finding = model.ui.busy.contains("location") && said == nil
        let phase: ActionPhase = sent ? .done(L.s("sheet_exact_sent")) : finding ? .working(L.s("sheet_exact_finding")) : .idle
        let decline = { model.declineLocation(requestId) }
        let close = { model.show(nil) }
        PaperSheet(L.s("exact_title"), insets: insets, onDismiss: notShared || sent ? close : finding ? nil : { decline() }) {
            SheetWords(L.s("exact_text"))
            if notShared {
                Text(said?.text ?? "").phone(.note, PhoneTone.red).fixedSize(horizontal: false, vertical: true).transition(.motionItem)
            }
            Pill(title: L.s("exact_share"), kind: .black, symbol: "location.fill", phase: phase, onClick: phase != .idle || notShared ? nil : {
                ask { granted in model.shareLocation(requestId, granted: granted) }
            })
            if phase == .idle {
                Pill(title: L.s(notShared ? "sheet_close" : "exact_no"), kind: .grey, height: 48, onClick: notShared ? close : { decline() })
            }
        }
        .sensoryFeedback(.success, trigger: sent) { _, new in new }
        .sensoryFeedback(.error, trigger: notShared) { _, new in new }
    }
}

/// The words of a task's Stop (phonemore.sheet.task, phonemore.live): it asks first, then says it is at work.
@MainActor var stopWords: StopWords {
    StopWords(stop: L.s("live_stop"), ask: L.s("task_stop_ask"), keep: L.s("task_keep_going"), yes: L.s("task_stop_yes"),
              stopping: L.s("task_stopping"), stopped: L.s("slip_stopped"), stoppingLine: L.s("task_short_stopping"),
              stoppedLine: L.s("stopped"), stoppedNote: L.s("task_short_stopped_kept"), firstPicture: L.s("live_waiting"),
              waitingAnswer: L.s("task_short_waiting_answer"), doneCount: { L.s("task_short_done_count", $0, $1) })
}

/// A memory FERB used, as the redesign draws it (re.phone.memory "Changing it" and "Forget asks first", IC-G36): his
/// words in a box he can change, the day he said them, Save (Face ID first: `editMemory`) and Forget this in red; Forget
/// this asks the Mac what would go and shows it ("FERB deletes:", the Mac's list), then Forget (Face ID first) or Keep it.
struct MemorySheet: View {
    @Bindable var model: AppModel
    let memory: UsedShown
    let insets: PhoneInsets
    let close: () -> Void
    @State private var words = ""

    /// "From what you said on Thursday.": the day it was kept, in the phone's words; nil when the Mac gave none.
    static func from(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return L.s("memory_from_today") }
        if days == 1 { return L.s("memory_from_yesterday") }
        let day = days < 7 ? date.formatted(.dateTime.weekday(.wide)) : date.formatted(.dateTime.day().month(.abbreviated))
        return L.s("memory_from_on", day)
    }

    var body: some View {
        let saving = model.ui.busy.contains("memory-save")
        let forgetting = model.ui.busy.contains("memory-forget")
        if let f = model.forgetting {
            PaperSheet(L.s("memory_forget_title"), insets: insets, onDismiss: close) {
                Text(L.s("memory_deletes")).phone(.strong, Ink.black)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(f.willDelete.enumerated()), id: \.offset) { _, line in
                        Text("\u{2022} " + line).phone(.note, PhoneTone.onPaperDim)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Text(L.s("memory_forget_keeps")).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                PhonePill(L.s("memory_forget"), symbol: Words.bioSymbol, look: .red, phase: forgetting ? .working(L.s("memory_forget")) : .idle) {
                    model.forgetMemory(memory.id)
                }
                PhonePill(L.s("memory_keep_it"), look: .grey) { model.keepMemory() }.disabled(forgetting)
                Text(L.bio("memory_forget_asks")).phone(.caption, PhoneTone.onPaperDim).frame(maxWidth: .infinity)
            }
        } else {
            PaperSheet(L.s("memory_title"), insets: insets, onDismiss: close) {
                TextField("", text: $words, axis: .vertical)
                    .phone(.body, Ink.black)
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                    .background(PhoneTone.paperFill, in: PhoneRadius.shape(PhoneRadius.inner))
                    .disabled(saving || forgetting)
                if memory.saidByOwner, let from = Self.from(memory.keptAt) {   // never "what you said" for what FERB noticed
                    Text(from).phone(.note, PhoneTone.onPaperDim).fixedSize(horizontal: false, vertical: true)
                }
                PhonePill(L.s("memory_save"), symbol: Words.bioSymbol, look: .black, phase: saving ? .working(L.s("memory_save")) : .idle) {
                    model.saveMemory(memory.id, words)
                }
                .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || forgetting)
                Text(L.bio("memory_save_asks")).phone(.caption, PhoneTone.onPaperDim).frame(maxWidth: .infinity)
                Button { model.forgetMemory(memory.id) } label: {
                    HStack(spacing: 8) {
                        Text(L.s("memory_forget_this")).phone(.strong, PhoneTone.red)
                        if forgetting { ProgressView().controlSize(.small).tint(PhoneTone.red) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(saving || forgetting)
            }
            .onAppear { if words.isEmpty { words = model.memoryWords[memory.id] ?? memory.words } }
        }
    }
}
