import AVFoundation
import PDFKit
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import PhotosUI
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The tabs (Mobile.swift TopBar; Android's Main.kt): chat (the home screen until a chat starts), tasks, files, the
/// Mac; a short note over the page.
struct MainView: View {
    @Bindable var model: AppModel
    let shell: AppShell
    let insets: PhoneInsets
    let moment: SkyMoment
    @State private var picking = Picking()
    /// Where the pages are while dragged: the bar's pill follows it (read by the bar alone).
    @State private var progress = PagerProgress()

    var body: some View {
        let waiting: PhoneTab? = (!model.ui.questions.isEmpty && model.tab != .tasks) ? .tasks : nil
        ZStack(alignment: .top) {
            // one tab bar whose pill slides; the page under it comes in from the side of its tab (kb PHN-622)
            TabBarHost(chosen: model.tab, waiting: barWaiting(waiting), onTab: { model.choose($0) }, onProfile: { model.show(.profile) },
                       temporary: model.tab == .chat ? temporaryToggle(model) : nil, progress: progress) {
                // the four pages side by side: a sideways swipe moves between them as a tab's tap does (the owner,
                // 2026-12-03); the chat's own pages (home, today, the earlier days, the temporary chat) change in place
                TabPager(chosen: model.tab, onSettle: { model.choose($0) }, onProgress: { [progress] in progress.value = $0 }) { tab in
                    switch tab {
                    case .chat:
                        MotionSwitch(TabKey(tab: .chat, home: !model.earlier && model.home, earlier: model.earlier,
                                            temporary: model.temporary != nil), kind: .tab, direction: { _, _ in 0 }) { k in
                            if k.home { HomeView(model: model, insets: insets, moment: moment, picking: picking) }
                            else { ChatView(model: model, insets: insets, waiting: waiting, picking: picking) }
                        }
                    case .tasks:
                        TasksView(model: model)
                    case .files:
                        FilesView(model: model, insets: insets, waiting: waiting, picking: picking)
                    case .mac:
                        MacView(model: model, waiting: waiting)
                    }
                }
            }
            // the one toast (the redesign's phone.toast): FERB's own notes rise at the foot, where the thumb is; on the
            // chat (and Home) they sit with the alerts above the message box, elsewhere over the page's foot
            if model.tab != .chat, let n = model.ui.note {
                NoteToast(model: model, note: n)
                    .padding(.horizontal, 16).padding(.bottom, insets.bottom + 8)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .animation(FerbMotion.enter.animation, value: model.ui.note)
        .ferbPickers(picking, model: model)
    }
}

/// The page the tab host shows: the tab, and for the chat whether it is still the home screen.
/// The tab and, for the chat, its page (kb PHN-696): today's home page, today's chat, or the earlier days.
private struct TabKey: Hashable {
    let tab: PhoneTab
    let home: Bool
    var earlier = false
    /// The temporary chat in place of the chat (the owner, 2026-11-23): its own page, so on and off change pages.
    var temporary = false
}

/// The temporary chat's dashed bubble in the chat tab's top bar: one tap starts it, the same tap ends it (the owner,
/// 2026-11-23, as ChatGPT's and Claude's apps); it waits while a toggle is on its way.
@MainActor func temporaryToggle(_ model: AppModel) -> TemporaryToggle {
    let on = model.temporary != nil
    return TemporaryToggle(on: on, label: L.s(on ? "temporary_chat_end" : "temporary_chat"), busy: model.ui.busy.contains("temporary"),
                           menuLabel: L.s("top_bar_more")) {
        // ending a temporary chat that holds messages asks first: they aren't kept (APP-1168)
        if on { _ = model.ask(.endTemporary) } else { model.toggleTemporary() }
    }
}

extension MainView {
    /// The amber dot as each page's own bar gives it (the home screen's comes from what happened while away; Tasks
    /// never has one).
    fileprivate func barWaiting(_ waiting: PhoneTab?) -> PhoneTab? {
        switch model.tab {
        case .chat where model.home: awayRows(model.ui).contains { $0.kind == .asking } ? .tasks : nil
        case .tasks: nil
        default: waiting
        }
    }
}

/// FERB's own note as the one toast (the redesign's phone.toast; kb APP-1105: never saved into the chat): it rises at
/// the foot and goes with its × or a tap; without a button it also goes by itself after six seconds (AlertToast.seconds)
/// unless his finger is on it. A note that has a fix carries it as the toast's one button (APP-1165): pressed, the toast
/// goes and the fix runs, each with its own sign of work where it acts (the link's badge, the unlock's line, the sheet it
/// opens); until then it stays, unless what it is about ends while it shows (`NoteAction.resolved`).
struct NoteToast: View {
    @Bindable var model: AppModel
    let note: Note
    @State private var held = false
    /// The note whose fix was still needed while it showed: only for it does an ending take the toast away.
    @State private var waited: String?
    @Environment(\.openURL) private var openURL
    var body: some View {
        let shown = "\(note.key)|\(note.args.joined(separator: "|"))"
        let ended = note.action?.resolved(model.ui) ?? false
        PhoneToast(note.text, kind: Self.kind(note), action: note.action.map { L.s($0.labelKey) }, onAction: { act() },
                   dismissLabel: L.s("alert_dismiss"), onDismiss: { model.note(nil) })
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in held = true }.onEnded { _ in held = false })
            .transition(.rise)
            .task(id: "\(note.key)|\(held)") {
                guard note.lapses, !held else { return }
                try? await Task.sleep(nanoseconds: UInt64(AlertToast.seconds(for: note.text) * 1_000_000_000))
                if !held, model.ui.note == note { model.note(nil) }
            }
            .task(id: "\(shown)|\(ended)") {
                guard note.action != nil else { return }
                if !ended { waited = shown } else if waited == shown, model.ui.note == note { model.note(nil) }
            }
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("note-toast")
    }

    /// The toast's button: this phone's Settings pages are opened here; everything else is the model's.
    private func act() {
        switch note.action {
        case .appSettings?: if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .notificationSettings?: if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
        default: break
        }
        model.act(on: note)
    }

    /// The note's mark: a tick when done, a red dot for a problem, none for plain information (phonechat.toasts).
    static func kind(_ n: Note) -> ToastKind {
        switch n.kind {
        case .plain: .info
        case .done: .done
        case .problem: .failed
        }
    }
}

// ---- picking files for the Mac (PHN-115, PHN-127): the system's pickers, no permission ---------------------------------

/// What the composer's + and the Files tab's buttons opened: the Files picker, the Photos picker, or a folder.
@Observable
final class Picking {
    var forChat = false
    var choosing = false
    var files = false
    var photos = false
    var folder = false
    var photoItems: [PhotosPickerItem] = []

    func ask(forChat: Bool) {
        self.forChat = forChat
        choosing = true
    }
}

/// A photo from the Photos picker, as a file copied into FERB's own temporary folder.
struct PickedPhoto: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .item) { SentTransferredFile($0.url) } importing: { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let to = dir.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: to)
            return PickedPhoto(url: to)
        }
    }
}

extension View {
    func ferbPickers(_ p: Picking, model: AppModel) -> some View {
        modifier(Pickers(p: p, model: model))
    }
}

private struct Pickers: ViewModifier {
    @Bindable var p: Picking
    let model: AppModel

    func body(content: Content) -> some View {
        content
            .confirmationDialog("", isPresented: $p.choosing, titleVisibility: .hidden) {
                Button(L.s("pick_photos")) { p.photos = true }
                Button(L.s("pick_files")) { p.files = true }
                // a whole folder goes from the Files tab; the chat's box takes files and photos (kb PHN-690)
                if !p.forChat { Button(L.s("files_send_folder")) { p.folder = true } }
                Button(L.s("cancel"), role: .cancel) {}
            }
            .fileImporter(isPresented: $p.files, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r, !urls.isEmpty { model.sendFiles(urls, forChat: p.forChat) }
            }
            .photosPicker(isPresented: $p.photos, selection: $p.photoItems, maxSelectionCount: 20, matching: nil)
            .onChange(of: p.photoItems) { _, items in
                guard !items.isEmpty else { return }
                p.photoItems = []
                let forChat = p.forChat
                Task {
                    var urls: [URL] = []
                    for item in items { if let photo = try? await item.loadTransferable(type: PickedPhoto.self) { urls.append(photo.url) } }
                    if urls.count < items.count { model.note(Note("files_unreadable")) }
                    if !urls.isEmpty { await model.sendFiles(urls, forChat: forChat).value }
                    for u in urls { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
                }
            }
            .fileImporter(isPresented: $p.folder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { r in
                if case .success(let urls) = r, let u = urls.first { model.sendFolder(u, forChat: p.forChat) }
            }
    }
}

// ---- the composer every page shares --------------------------------------------------------------------------------

/// A paste or an address as its tile shows it (the redesign's re.given.phone "Pasting a link"): an address is a grey
/// square and bar till the Mac answers, then its site over its address (GATE-645: FERB never opens a pasted link to
/// read its page); while the Mac can't be asked, its site alone.
@MainActor func givenPiece(_ kind: GivenPart.Kind, model: AppModel) -> GivenPiece {
    switch kind {
    case .paste(let first, let lines):
        return .paste(first: first, detail: lines == 1 ? L.s("given_pasted_line") : L.s("given_pasted_lines", lines))
    case .link(let url, let site):
        guard let page = model.linkPages[url] else {
            return .link(site: site, first: nil, second: site, reading: model.linkAsking(url))
        }
        let shownSite = page.site ?? site
        if !page.read { return .link(site: shownSite, first: shownSite, second: shortAddress(url), reading: false) }
        return .link(site: shownSite, first: page.title ?? shownSite, second: page.title == nil ? "" : shownSite, reading: false)
    }
}

/// An address as a link's tile writes it under its site: without "https://", "www." and a lone trailing slash.
func shortAddress(_ url: String) -> String {
    var rest = url.trimmingCharacters(in: .whitespacesAndNewlines)
    for scheme in ["https://", "http://"] where rest.lowercased().hasPrefix(scheme) { rest = String(rest.dropFirst(scheme.count)) }
    if rest.lowercased().hasPrefix("www.") { rest = String(rest.dropFirst(4)) }
    if rest.hasSuffix("/") { rest.removeLast() }
    return rest
}

/// The owner's draft and send (the redesign's phonechat.composer): + picks files that wait in the box as chips until he
/// sends (kb PHN-690: nothing leaves the phone before Send; the cross takes one out), with files already on the Mac from
/// the Files tab beside them. Send shows only when there is something to send; while FERB works on something of this
/// chat and nothing is typed, Stop stands in its place. When FERB needs an answer the question docks on the box as one
/// surface with it (`dock`, re.phone.request: answered where he types, never a sheet, PHN-770's reason kept); a typed
/// answer is written in the box's own field, and Send there answers the question.
struct Composer: View {
    @Bindable var model: AppModel
    let placeholder: String
    let picking: Picking
    /// The home page has no chat to float over: the toasts come in above the box here (kb APP-1109).
    var toast = false
    /// The question the box carries (the chat's; Home answers in its own shelf), with its place among those waiting.
    var dock: (Question, Int, Int)? = nil
    /// The running work row shows above the box while anything runs (phonechat.workrow; every task's circle, APP-1180).
    var workRow = true
    /// What the box's Stop does while FERB works (nil: no Stop): it opens the running task's short view, whose Stop asks
    /// first; with several running, the Tasks tab (the redesign's composer; the same on Android).
    var onStop: (() -> Void)? = nil
    @Environment(\.skyInk) private var ink
    @FocusState private var boxFocused: Bool
    /// Each message he sends, for its light tap (phonechat.feel).
    @State private var sends = 0
    /// The answer just pressed on the docked question (its question, its words): once the question is gone, one line keeps
    /// what he said for a moment, then the box returns (re.phone.request; Android's Main.kt, the same 2.5 s).
    @State private var answered: (id: String, label: String)?

    /// Every hold-to-talk failure is said above the composer in FERB's words (phonechat.voice), the microphone off too:
    /// the lab draws no Settings button there, so none is offered (the lead's ruling for IC-G21: APP-1192 over APP-1165).
    static func voiceLine(_ n: Note) -> Bool { n.key.hasPrefix("voice_") && n.key != "voice_ready" }

    var body: some View {
        let t = model.transfers
        let chips = model.outgoing.chips
        // the temporary chat's box is the chat's: + and its files too (the owner, 2026-11-24, ORCH-715)
        let temporary = model.temporary != nil
        // what he pasted as things waits in the box beside his files (re.phone.given)
        let hasFiles = !chips.isEmpty || !t.ready.isEmpty || !model.held.things.isEmpty
        let things = chips.count + t.ready.count + model.held.things.count
        let quote = model.shownQuote
        VStack(spacing: 8) {
            if toast { FootToasts(model: model) }
            // the work row above the message box (kb PHN-725; FERB.app ChatBody.swift WorkRowView)
            // (a temporary chat's own while it shows)
            if workRow, dock == nil, let r = temporary ? model.temporaryRunning : model.ui.running { WorkRowFor(model: model, r: r) }
            // why the microphone couldn't: one short line just above the composer, where he is looking (phonechat.voice)
            if let n = model.ui.note, Self.voiceLine(n) {
                StatusChip(n.text).frame(maxWidth: .infinity, alignment: .leading).transition(.arrive)
                    .task(id: n.key) {
                        try? await Task.sleep(nanoseconds: UInt64(AlertToast.seconds(for: n.text) * 1_000_000_000))
                        if !Task.isCancelled, model.ui.note == n { model.note(nil) }
                    }
                    .accessibilityIdentifier("voice-line")
            }
            // PHN-643: what the microphone is doing is said in the box's own field until words come ("Getting ready…",
            // "Listening…", "Getting your last words…"; the lab's phonechat.voice, Android's Main.kt the same); why it
            // couldn't is the one toast's
            if dock == nil, let said = answered, !said.label.isEmpty, !stillAsked {
                AskDock(answered: said.label, answeredWords: L.s("question_answered", "").trimmingCharacters(in: .whitespaces)) {
                    EmptyView()
                } field: {
                    // one card: the line on top, the box's own field under it (re.phone.request · Answered)
                    box(placeholder: hasFiles ? L.pluralWords("chat_placeholder_things", things) : placeholder, files: hasFiles, quote: quote, answering: nil, joined: true)
                }
                .accessibilityIdentifier("ask-dock-answered")
                .transition(.opacity)
            } else if let (q, n, of) = dock {
                AskDock {
                    QuestionCard(model: model, approvalId: q.approvalId, title: q.title, reason: q.reason.trimmingCharacters(in: .whitespaces).isEmpty ? nil : q.reason,
                                 count: (n, of))
                        .environment(\.questions, model.ui.questions)
                        .environment(\.busy, model.ui.busy)
                        .environment(\.answeredTold) { id, label in answered = (id, label) }
                } field: {
                    box(placeholder: QuestionCard.fieldHint(q) ?? L.s("question_instead"), files: false, quote: nil, answering: q)
                }
                .transition(.opacity)
            } else {
                box(placeholder: hasFiles ? L.pluralWords("chat_placeholder_things", things) : placeholder, files: hasFiles, quote: quote, answering: nil)
            }
        }
        .animation(FerbMotion.item.animation, value: quote?.entryId)
        .animation(KitMotion.move, value: dock?.0.approvalId)
        .animation(KitMotion.move, value: answered?.id)
        .task(id: "\(answered?.id ?? "")\(stillAsked)") {
            guard answered != nil, !stillAsked else { return }
            try? await Task.sleep(for: .seconds(2.5))
            answered = nil
        }
        // FERB's own question (a clarify) is answered by a message: its notification's tap puts the cursor here
        .task(id: model.focusAsk) {
            if model.focusAsk { boxFocused = true; model.focusTaken() }
        }
        // a light tap as his message goes (phonechat.feel)
        .sensoryFeedback(.impact(weight: .light), trigger: sends)
        // a tick when FERB starts and stops hearing him
        .sensoryFeedback(trigger: model.mic) { old, new in
            if new == .listening && old != .listening { return .start }
            if old == .listening && new != .listening { return .stop }
            return nil
        }
    }

    /// The box: the field, + (not under a question), the microphone, Send or Stop; the quote and the files inside it.
    private func box(placeholder: String, files: Bool, quote: ReplyQuote?, answering q: Question?, joined: Bool = false) -> some View {
        let t = model.transfers
        let chips = model.outgoing.chips
        let typedAnswer = q.flatMap { QuestionCard.fieldHint($0) } != nil
        // an answer typed under a question stays words; the chat's own box holds a pasted address or a long paste as a thing
        return PhoneComposer(placeholder: placeholder, text: Binding(get: { model.draft }, set: { model.typed($0, holding: q == nil) }),
                      onSend: {
                          // the words answer the docked question when it asks to be answered by typing (its field)
                          if let q, typedAnswer {
                              let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
                              guard !text.isEmpty, !model.ui.busy.contains("answer:\(q.approvalId)") else { return }
                              _ = model.answer(q.approvalId, q.shown?.answerBox == "correction" ? .correct(text: text) : .words(text: text))
                              model.typed("")
                          } else {
                              if !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.outgoing.chips.isEmpty
                                  || !model.held.things.isEmpty { sends += 1 }
                              model.send()
                          }
                      },
                      onAttach: { picking.ask(forChat: true) },
                      onMicDown: {
                          if model.voicePress() == .askMicrophone {
                              Task { model.microphoneAnswered(await AppleSpeech.ask()) }
                          }
                      },
                      onMicUp: { model.voiceRelease() }, listening: model.listening,
                      listeningText: micText ?? L.s("voice_listening"), micLabel: L.s("voice_speak"),
                      micState: model.mic, micLevel: model.micLevel,
                      // the message he replies to (kb APP-1146) and the box's files, inside the box above the words
                      attachments: !files && quote == nil ? nil : AnyView(VStack(spacing: 8) {
                          if let quote {
                              ReplyQuoteBar(quoteShown(quote, model: model), dropLabel: L.s("reply_drop")) { model.dropReplyQuote() }
                                  .accessibilityIdentifier("reply-quote")
                          }
                          if files {
                              AttachmentRow {
                                  // a pasted address as its page, a long paste as its first words (re.phone.given); its ×
                                  // takes it and its words out of the box
                                  ForEach(model.held.things) { h in
                                      GivenPieceTile(piece: givenPiece(h.shown, model: model),
                                                     removeLabel: L.s("attach_remove", h.name)) { model.removeHeld(h.id) }
                                          .task(id: h.id) { if case .link(let url) = h.kind { model.askLinkPages([url]) } }
                                  }
                                  ForEach(chips, id: \.key) { c in
                                      AttachmentChip(c.name, detail: Thumbnail.detail(c.path, c.name, size: c.size),
                                                     thumbnail: Thumbnail.of(c.path, c.name), length: Thumbnail.length(c.path, c.name),
                                                     removeLabel: L.s("attach_remove", c.name)) { model.unpick(c.key) }
                                  }
                                  ForEach(t.ready, id: \.uploadId) { a in
                                      AttachmentChip(a.name, detail: L.s("attach_on_mac"), removeLabel: L.s("attach_remove", a.name)) { t.unattach(a.uploadId) }
                                  }
                              }.accessibilityIdentifier("attachments")
                          }
                      }),
                      focus: $boxFocused, sendable: files,
                      onStop: onStop, stopLabel: L.s("live_stop"), sendLabel: L.s("question_send"),
                      attach: q == nil, docked: q != nil || joined,
                      // Silk behind the words while he holds the microphone (VOICE.md): the last second the meter heard
                      voice: model.mic == .listening ? model.heardVoice : nil)
    }

    /// The answered question still waits (its answer not taken yet): the card stays.
    private var stillAsked: Bool { answered.map { a in model.ui.questions.contains { $0.approvalId == a.id } } ?? false }

    private var micText: String? {
        switch model.mic {
        case .readying: L.s("voice_getting_ready")
        case .listening: L.s("voice_listening")
        case .finishing: L.s("voice_finishing")
        case .idle: nil
        }
    }
}

/// What floats over the chat's foot (the redesign's one toast, phone.toast): FERB's own note, then the Mac's alerts.
struct FootToasts: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(spacing: 8) {
            // hold-to-talk's failures are said in the line above the composer, not here (phonechat.voice)
            if let n = model.ui.note, !Composer.voiceLine(n) { NoteToast(model: model, note: n) }
            AlertToastView(model: model)
        }
        .animation(FerbMotion.enter.animation, value: model.ui.note)
    }
}

// ---- home ------------------------------------------------------------------------------------------------------

/// Home is the day (the redesign's re.phone.home, approved in APP-1161): the greeting and its line, then what needs him
/// (the question answered in place), what is running, what came back, and the composer at the foot. The work row is not
/// on Home: the Running shelf says what it said.
struct HomeView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let moment: SkyMoment
    let picking: Picking

    var body: some View {
        let texts = model.homeWords(moment) ?? HomeTexts(greeting: "Hello", subline: "")
        let w = model.ui.work
        let asking = L.s("question_default_title")
        // the question answered in place (its words known), else what waits, as rows that open the chat at it
        let docked = dockedQuestion(model, model.ui.questions.filter { model.temporary?.owns($0) != true && !$0.held && !$0.lines.isEmpty })
        let needsRows = docked == nil ? w.waiting.map { HomeRow(kind: .asking, title: $0.title.isEmpty ? asking : $0.title, detail: $0.detail) } : []
        let back = model.ui.away.filter { $0.kind == .failed } + model.ui.away.filter { $0.kind != .failed }
        let link = model.ui.link
        let reaching = model.ui.conversation == nil && model.rows.isEmpty && link?.phase != .online
        HomePage(temporary: temporaryToggle(model), texts: texts,
                 needs: docked.map { d in AnyView(HomeQuestion(model: model, q: d.0, count: (d.1, d.2))) },
                 needsRows: needsRows,
                 running: w.running.map { HomeRun(title: $0.title, done: $0.progress?.done ?? 0, total: $0.progress?.total ?? 0, line: $0.detail) },
                 runningCount: L.s("home_on_mac", w.running.count),
                 // a finished one as the thing it made (re.phone.home, Came back; e3 §2); its verb waits on e1
                 back: back.map { HomeRow(kind: $0.kind, title: $0.title.isEmpty ? asking : $0.title, detail: $0.detail,
                                          thing: $0.thing.map { ThingFace.of(kind: $0.kind, at: $0.at, amount: $0.amount, docType: $0.docType) }) },
                 backMore: back.count > 3 ? L.s("home_more", back.count - 3) : nil,
                 loading: reaching && link?.phase == .connecting,
                 awayNote: awayNote,
                 labels: HomeLabels(needs: L.s("home_needs_you"), running: L.s("tasks_running"), back: L.s("home_came_back"), day: L.s("home_your_day")),
                 insets: insets, onTab: { model.choose($0) }, onProfile: { model.show(.profile) },
                 onNeed: { i in if i < w.waiting.count { open(model, w.waiting[i]) } },
                 onRun: { i in if i < w.running.count { open(model, w.running[i]) } },
                 onBack: { i in if i < back.count { open(model, back[i]) } },
                 onMore: { model.choose(.tasks) },
                 composer: AnyView(Composer(model: model, placeholder: texts.placeholder, picking: picking, toast: true, workRow: false)),
                 // a new day with nothing said yet: earlier days are one tap away (kb PHN-626)
                 earlier: model.rows.contains { if case .older = $0 { return false }; return true } ? L.s("older_available") : nil,
                 onEarlier: { model.openChat() },
                 // the memory import's live card in Running while one runs (the owner, kb MEM-457)
                 live: homeImportCard(model.ui.status?.memoryImport),
                 // Update fingerprint (PHN-849), above the shelves
                 notice: model.ui.fingerprint.map { step in
                     AnyView(FingerprintCard(step: step, busy: model.ui.busy.contains("fingerprint")) { model.scanForFingerprint() })
                 })
    }

    /// When the Mac can't be reached: what still works, in a calm note under the greeting (re.phone.home's Mac asleep),
    /// in FERB's own words.
    private var awayNote: String? {
        if let line = MacAsleep.line(model.ui.status, model.ui.link) { return line }
        if MacAsleep.shown(model.ui.status, model.ui.link, lost: model.ui.linkLost) { return L.s("mac_asleep") }
        return nil
    }
}

/// The memory import's card above the home page's box while one runs (kb MEM-457), on FERB's dark surface as in the
/// chat; nil when there is none.
func homeImportCard(_ card: ImportCard?) -> AnyView? {
    guard let card, !card.rows.isEmpty else { return nil }
    return AnyView(MemoryImportCard(title: card.title, rows: card.rows.map {
        MemoryImportRow(key: $0.key, name: $0.name, line: $0.line, detail: $0.detail, done: Int($0.done), total: Int($0.total),
                        count: $0.count, foundLine: $0.foundLine, note: $0.note)
    })
    .environment(\.onFerb, true)
    .accessibilityIdentifier("memory-import"))
}

/// What happened while the owner was away: questions first, then failures, then what finished (HomePage).
func awayRows(_ ui: UiState) -> [WorkItem] {
    ui.work.waiting + ui.away.filter { $0.kind == .failed } + ui.away.filter { $0.kind != .failed }
}

/// A day's start as words: "Today", "Yesterday", else the weekday and date in the phone's language (kb PHN-627).
/// The chat's "today" as the model holds it (kb PHN-697); ChatModel.chatDay itself where none is held yet.
func chatDayOf(_ ui: UiState) -> Int { ui.chatDay > 0 ? ui.chatDay : ChatModel.chatDay(Date(), Calendar.current) }

/// A day's start as words: "Today", "Yesterday", else the weekday and date in the phone's language (kb PHN-627).
func dayLabel(_ day: Int, today: Int = ChatModel.chatDay(Date(), Calendar.current)) -> String {
    if day == today { return L.s("day_today") }
    if day == today - 1 { return L.s("day_yesterday") }
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let date = Date(timeIntervalSince1970: Double(day) * 86_400)
    let f = DateFormatter()
    f.timeZone = utc.timeZone
    f.setLocalizedDateFormatFromTemplate(today - day < 300 ? "EEEEdMMMM" : "EEEEdMMMMy")
    return f.string(from: date)
}

@MainActor func open(_ model: AppModel, _ item: WorkItem) {
    if let id = item.approvalId { model.goToQuestion(id) } else { model.openChat() }
}

// ---- chat ------------------------------------------------------------------------------------------------------

struct ChatView: View {
    @Bindable var model: AppModel
    let insets: PhoneInsets
    let waiting: PhoneTab?
    let picking: Picking
    @Environment(\.skyInk) private var ink
    @State private var tallest: CGFloat = 0
    /// The alert toast's height while one shows: the chat's end keeps that room (kb APP-1152).
    @State private var toastHeight: CGFloat = 0
    /// The pull and hold at the top of today's chat that opens the earlier days (the owner, 2026-12-04).
    @State private var pull = HoldPullState()
    /// VoiceOver can't feel for a pull: it keeps the way to earlier days as a row at today's top.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Where each thing he can open sits, so the chat's viewer grows out of the one he tapped (the owner, 2026-12-05).
    @State private var origins = ViewerOrigins()

    var body: some View {
        page.environment(\.viewerOrigins, origins)
    }

    @ViewBuilder private var page: some View {
        VStack(spacing: 0) {
            TopBar(chosen: .chat, waiting: waiting, onTab: { model.choose($0) }, onProfile: { model.show(.profile) },
                   temporary: temporaryToggle(model))
            // the temporary chat says what it is above everything in it
            let temporary = model.temporary
            if temporary != nil {
                TemporaryBanner(L.s("temporary_banner")).padding(.top, 10).accessibilityIdentifier("temporary-banner")
            }
            // while it starts, the working line under the bar (phonechat.temporary, APP-1192 IC-G20)
            if temporary == nil, model.ui.busy.contains("temporary") {
                StatusChip("Starting a temporary chat", mark: .working).padding(.top, 10).transition(.arrive)
                    .accessibilityIdentifier("temporary-starting")
            }
            // the app's one status line: small words on FERB's dark capsule, its tone's mark (kb PHN-660, PHN-661)
            if let (text, tone) = statusLine {
                StatusLine(text, tone: tone).padding(.top, 10).transition(.motionItem)
            }
            if let need = model.ui.macNeed {
                MacNeedCard(need: need, busy: model.ui.macLine != nil) { model.unlockMac() }
            }
            // Update fingerprint (PHN-849): the card while the Mac can't use this phone's Face ID / Touch ID key
            if let step = model.ui.fingerprint, temporary == nil {
                FingerprintCard(step: step, busy: model.ui.busy.contains("fingerprint")) { model.scanForFingerprint() }
                    .padding(.horizontal, 16).padding(.top, 12)
            }
            // two places, as FERB.app separates days (kb PHN-696): today's chat (only today's rows, the way to earlier
            // days a pull past its top held until the ring fills) or the earlier days (one continuous chat with a day's
            // start between days), never both
            let earlier = model.earlier
            let todayDay = chatDayOf(model.ui)
            // messages he sent with files go at the end, after the outbox, until their files are on the Mac (PHN-691)
            // made by the model when the rows change, off the main actor for a long chat (kb PHN-714)
            let places = model.places
            // the memory import's card last while one runs, never in the earlier days (kb MEM-456); a temporary chat
            // shows only itself (its messages with files on their way at its end, as the chat's: ORCH-715). Each
            // request that became a task is one slip (the redesign's re.phone.request); questions are on the composer.
            let requests = temporary?.requests ?? model.requests
            let rows = Requests.group(temporary.map { t in
                t.shown(model.ui.questions)
                    + model.outgoing.messages.filter(\.temporary).map { ChatRow.withFiles(key: "send:\($0.id)", item: $0) }
            } ?? ChatModel.shown(places, earlier: earlier, loose: [], importing: model.ui.status?.memoryImport, link: voiceOver), requests)
            // the earlier days, when there are any, are a pull and hold away from today's top (the owner, 2026-12-04:
            // "scroll down and hold for 1-2 seconds to go back"); never in them or in a temporary chat
            let canPull = !earlier && temporary == nil && ChatModel.hasEarlier(places)
            let endDay = ChatModel.dayAt(rows, rows.count - 1)
            // the day he is looking at and the latest messages' day: the sticky label and the way back (PHN-662, 663)
            let shownDay = { (s: ListScroll) -> Int? in
                s.topKey.flatMap { k in rows.firstIndex { $0.key == k } }.flatMap { ChatModel.dayAt(rows, $0) }
            }
            // the question the composer carries: this chat's own (a temporary chat's are only its own)
            let dock = earlier ? nil : dockedQuestion(model, model.ui.questions.filter { (temporary?.owns($0) ?? false) == (temporary != nil) })
            ZStack(alignment: .bottom) {
                if temporary != nil {
                    // an empty temporary chat: how it ends, where its conversation will be
                    if rows.isEmpty {
                        TemporaryEmpty(L.s("temporary_empty")).frame(maxHeight: .infinity).accessibilityIdentifier("temporary-empty")
                    }
                } else if rows.isEmpty && model.ui.conversation == nil && model.ui.link?.phase == .online {
                    // nothing stored yet and the first page on its way: the chat's own shape, never a blank screen (PHN-628)
                    ChatWaiting(L.s(model.ui.macLine == .slow ? "mac_slow" : "chat_loading")).frame(maxHeight: .infinity, alignment: .bottom)
                } else if rows.isEmpty && !earlier && model.ui.link?.phase == .online {
                    // a day with nothing said yet says so on the sky (re.phone.opening, Nothing said today)
                    VStack(spacing: 16) {
                        StatusCapsule("Today")
                        SkyNote("Nothing said today yet. What you ask FERB shows here; yesterday is a scroll away.")
                    }
                    .padding(.bottom, 140).frame(maxHeight: .infinity, alignment: .bottom)
                    .accessibilityIdentifier("chat-empty-today")
                } else if rows.isEmpty && !earlier && model.ui.link != nil {
                    // the Mac can't be reached and nothing is stored (re.phone.opening, Offline, nothing stored): the attention
                    // line and the note (the lead's ruling for IC-G19 over PHN-756 here; waiting rows keep their own line)
                    VStack(spacing: 12) {
                        if statusLine == nil { StatusLine(L.s("mac_asleep"), tone: .attention) }
                        SkyNote("Your chat shows here as soon as your Mac answers. You can write now: it waits on this phone and goes when your Mac wakes.")
                            .padding(.top, 20)
                    }
                    .padding(.bottom, 120).frame(maxHeight: .infinity, alignment: .bottom)
                    .accessibilityIdentifier("chat-empty-offline")
                }
                // the one list every conversation on the phone uses (kb PHN-826): follows the end, the jump control, the
                // keyboard; the chat adds its days, its slips and its toasts
                FollowingList(end: rows.last.map { last in
                                  // his own message always goes to the end (PHN-628)
                                  let mine: Bool = { switch last { case .outbox, .withFiles: true; default: false } }()
                                  return ListEnd(key: last.key, mine: mine, value: last)
                              },
                              keys: rows.map(\.key),
                              // with the way to today always there, the end keeps room for it (kb PHN-698)
                              padding: EdgeInsets(top: 16, leading: 16, bottom: earlier ? 64 : 12, trailing: 16),
                              // the Chat tab tapped on today's chat: to its end (kb PHN-662; in the earlier days it goes
                              // back to today, PHN-698); a tap on a quote: the quoted message, or the slip that holds it
                              // (kb APP-1146)
                              toEnd: model.chatToEnd, reveal: reveal(rows),
                              // the toasts take room of their own at the end: the last rows rise above them (kb APP-1152)
                              room: model.ui.alerts.isEmpty && model.ui.note == nil ? 0 : toastHeight,
                              pull: (pull, L.s("older_available"), L.s("older_hold"), L.s("older_let_go")),
                              jump: { s in
                                  let jump = ChatJump.of(atEnd: s.atEnd, unseen: s.unseen, shownDay: shownDay(s), endDay: endDay, earlier: earlier)
                                  if jump == .none { return nil }
                                  return ListJump(text: jump == .newMessage ? L.s("chat_new_message")
                                                    : jump == .day ? endDay.map { dayLabel($0, today: todayDay) }
                                                    : jump == .today ? L.s("day_today") : nil,
                                                  label: L.s(jump == .today ? "chat_to_today" : "chat_to_latest"),
                                                  action: jump == .today ? { model.backToToday() } : nil)
                              },
                              over: { s in
                                  // the day he is in, held at the top while he looks through the chat (kb PHN-663)
                                  if earlier, !s.atEnd, let day = shownDay(s), let top = s.topKey.flatMap({ k in rows.firstIndex { $0.key == k } }),
                                     !Self.isDay(rows[top]) {
                                      StickyDay(dayLabel(day, today: todayDay)).padding(.top, 8)
                                          .frame(maxHeight: .infinity, alignment: .top)
                                          .transition(.motionItem)
                                          .accessibilityIdentifier("sticky-day")
                                  }
                                  // FERB's notes and alerts float over the chat's foot as the one toast (kb APP-1109), with
                                  // room of their own at the list's end (kb APP-1152)
                                  FootToasts(model: model)
                                      .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { h in
                                          if h > 0 { toastHeight = h }
                                      }
                                      .padding(.horizontal, 16).padding(.bottom, 8)
                                      .frame(maxHeight: .infinity, alignment: .bottom)
                              }) {
                    ForEach(rows) { row in
                        // each row gets only what it draws: a streamed word re-evaluates its own row (kb PHN-714)
                        // a quotable bubble swipes to reply; his message shows what it quotes (kb APP-1146)
                        ChatRowView(model: model, row: row, today: todayDay, olderLoading: model.ui.busy.contains("older"),
                                    reply: (temporary?.replies ?? model.replies)[row.key], lit: model.quoteLit == row.key,
                                    replies: temporary?.replies ?? model.replies, quoteLit: model.quoteLit).id(row.key)
                            // only the earlier days load older pages; today's chat never does
                            .onAppear { if earlier, case .older(_, .available) = row { model.loadOlder() } }
                            .transition(.motionItem)  // a row that arrives rises in (kb PHN-624)
                    }
                }
                // the chat's height as answers fold to it (FERB.app's CollapsePolicy): the tallest it has been, so the
                // keyboard never folds or unfolds what is on screen; the earlier days' cards are a record (APP-769)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if h > tallest { tallest = h } }
                .environment(\.chatViewport, tallest)
                .environment(\.cardsLive, !earlier)
                .environment(\.questions, model.ui.questions)
                .environment(\.busy, model.ui.busy)
                .onChange(of: canPull, initial: true) { _, on in
                    pull.enabled = on
                    pull.onOpen = { [model] in model.openChat() }
                }
            }
            // a thing tapped in the chat opens here, a rounded box the chat's own size, over the chat only (the owner,
            // 2026-12-05): never a new screen or another app
            .overlay { ChatViewerHost(model: model) }
            // "Ask anything…" when nothing is said, "Add to this" in a conversation (phonechat.composer, APP-555)
            Composer(model: model, placeholder: rows.isEmpty ? "Ask anything…" : L.s("chat_placeholder"), picking: picking, dock: dock,
                     workRow: showsWorkRow(temporary: temporary != nil), onStop: earlier ? nil : stopAction(temporary: temporary != nil))
                .padding(.horizontal, 16).padding(.bottom, insets.bottom + 8)
                // FERB's answer arriving while he watches: a soft tap; a task finishing: success (phonechat.feel)
                .sensoryFeedback(.impact(flexibility: .soft), trigger: Self.lastAnswerKey(rows)) { old, new in old != nil && new != nil }
                .sensoryFeedback(.success, trigger: model.ui.running?.tasks.count ?? 0) { old, new in new < old }
        }
        .animation(FerbMotion.item.animation, value: statusLine?.0)
    }

    private static func isDay(_ row: ChatRow) -> Bool { if case .day = row { return true } else { return false } }

    /// The key of FERB's newest finished answer in the chat, if any.
    private static func lastAnswerKey(_ rows: [ChatRow]) -> String? {
        rows.last { if case .answer = $0 { return true } else { return false } }?.key
    }

    /// The row to bring into view: the asked one, or the slip that holds it (a row gathered into a slip has no place of
    /// its own in the list).
    private func reveal(_ rows: [ChatRow]) -> ListReveal? {
        guard let r = model.chatReveal else { return nil }
        if rows.contains(where: { $0.key == r.id }) { return ListReveal(id: r.id, n: r.n) }
        let slip = Requests.entry(r.id) + ":slip"
        if rows.contains(where: { $0.key == slip }) { return ListReveal(id: slip, n: r.n) }
        return nil
    }

    /// The running work row shows while anything runs, its slip in sight or not: the slips carry no live picture, so the
    /// work row's circles are where every running task is seen (APP-1180).
    private func showsWorkRow(temporary: Bool) -> Bool {
        (temporary ? model.temporaryRunning : model.ui.running) != nil
    }

    /// The composer's Stop while FERB works: one running task opens its short view (its Stop asks first), several the
    /// Tasks tab (Android's Main.kt, the same).
    private func stopAction(temporary: Bool) -> (() -> Void)? {
        guard let r = temporary ? model.temporaryRunning : model.ui.running, r.running else { return nil }
        return {
            let live = r.tasks.filter { !$0.paused && $0.taskId != nil }
            if live.count == 1 { model.showTask(live[0].taskId) } else { model.choose(.tasks) }
        }
    }

    /// The line under the tabs: only what the top bar's connection control cannot say (kb PHN-756). The link's state is
    /// the badge's (PHN-751), and each message that waits says so in its own row ("Waiting for your Mac"), so the line
    /// never speaks of the link. Left: the Mac's unlock once connected, and screen use.
    private var statusLine: (String, StatusTone)? {
        // the Mac asleep in a brief Power Nap wake says so in its own words first (kb SENSE-430)
        if let line = MacAsleep.line(model.ui.status, model.ui.link) { return (line, .info) }
        // the one thing about the link the control can't say: insomnia mode was on, so the Mac may be asleep (APP-981)
        if MacAsleep.shown(model.ui.status, model.ui.link, lost: model.ui.linkLost) { return (L.s("mac_asleep"), .info) }
        // not connected: the control in the top bar says it, the waiting rows say they wait
        if model.ui.link?.phase != .online { return nil }
        // PHN-641: the Mac's side after the app opened: words only, it clears by itself
        if model.ui.macLine == .opening { return (L.s("mac_opening"), .working) }
        if model.ui.macLine == .slow { return (L.s("mac_slow"), .working) }
        // FERB may use the Mac's screen until the owner is back (PHN-611; "Ask me again" is on the Mac tab)
        if model.ui.status?.screenUse?.active == true { return (L.s("screen_use_active"), .info) }
        return nil
    }
}

struct ChatRowView: View {
    @Bindable var model: AppModel
    let row: ChatRow
    @Environment(\.viewerOrigins) private var origins
    /// The chat's today and whether older pages are on their way, handed in: a row never reads the model's whole state.
    var today: Int
    var olderLoading: Bool
    /// What its bubble offers as a quote and what his message quotes (kb APP-1146), and whether it is lit up as the
    /// quoted message just now.
    var reply: RowReply? = nil
    var lit = false
    /// Every row's reply and the lit one: a slip draws the rows it holds with theirs.
    var replies: [String: RowReply] = [:]
    var quoteLit: String? = nil
    @Environment(\.skyInk) private var ink
    @Environment(\.inSlip) private var inSlip
    @Environment(\.ferbSurface) private var surface

    /// Whatever FERB says or did sits on FERB's dark surface; the owner's own messages stay white (kb PHN-734).
    private var fromFerb: Bool {
        switch row {
        case .owner, .outbox, .withFiles, .day, .earlierLink, .older: return false
        default: return true
        }
    }

    var body: some View {
        // its bubble swipes to reply and lights up as the quoted message (kb APP-1146)
        content.environment(\.onFerb, fromFerb)
            .bubbleReply(reply?.quote.map { q in BubbleReply(label: L.s("reply_action")) { model.reply(to: q) } }, lit: lit)
    }

    /// One of his message's files as its tile shows it: its kind from the Mac (else from its name), its second line as
    /// FERB.app's tile says it, a picture's own small picture.
    private func sentThing(_ path: String) -> SentThing {
        let name = ChatModel.fileName(path)
        let t = model.given[path]
        let ext = (name as NSString).pathExtension.lowercased()
        let kind = t.flatMap { $0.kind.isEmpty ? nil : $0.kind }
            ?? (["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp"].contains(ext) ? "picture"
                : ["mov", "mp4", "m4v", "avi", "mkv", "webm"].contains(ext) ? "video" : "document")
        let shown = t?.gone != true && t?.closed != true
        return SentThing(name: name, detail: Self.givenDetail(t), picture: shown && kind == "picture",
                         video: shown && kind == "video", image: model.givenPictures[path])
    }

    private func givenPiece(_ part: GivenPart) -> GivenPiece { FerbAppUI.givenPiece(part.kind, model: model) }

    /// One of his message's files in the chat's viewer, by its path on the Mac; a folder doesn't open.
    private func viewing(_ path: String) -> Viewing? {
        let t = model.given[path]
        if t?.kind == "folder" { return nil }
        return .macFile(path: path, name: ChatModel.fileName(path), size: Int64(t?.size ?? 0), closed: t?.closed ?? false, gone: t?.gone ?? false)
    }

    /// A paste or an address he gave, in the chat's viewer: the paste's whole words, the address's page.
    static func viewing(_ part: GivenPart, in text: String) -> Viewing {
        switch part.kind {
        case .link(let url, let site): return .link(url: url, name: site)
        case .paste(let first, _):
            let u = Array(text.utf16)
            let words = part.at.upperBound <= u.count ? String(decoding: u[part.at], as: UTF16.self) : first
            return .pasted(text: words, name: first)
        }
    }

    /// "12 pages · 2.1 MB", its size, "Folder", or that it is gone (Android's Main.kt `givenDetail`).
    static func givenDetail(_ t: GivenThing?) -> String {
        guard let t else { return "" }
        if t.gone { return L.s("given_gone") }
        if t.closed { return L.s("attach_on_mac") }
        if t.kind == "folder" { return L.s("given_folder") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(t.size), countStyle: .file)
        return [t.pages.map { L.plural("given_pages", Int($0)) }, size].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        switch row {
        case .owner(_, let text, let files, let note, let kept, let given):
            VStack(alignment: .trailing, spacing: 6) {
                let quote = reply?.quoting.map { quoteShown($0, model: model) }
                if files.isEmpty && given.isEmpty {
                    OwnerBubble(text, quote: quote, mark: kept.flatMap { k in k.undo.map { model.undoState($0).state == "undone" } == true ? nil : k.words })
                } else {
                    // what he gave, as the things they are (APP-1189, the redesign's PhoneThingBubble): what each file
                    // is comes from the Mac, asked as the row is drawn; till then each shows its name (Android's
                    // Main.kt `SentMessage`, the same). A paste or an address is its tile, its words out of the text
                    // (e3 §10d); an address's page is asked of the Mac as it is drawn (§10e)
                    let urls = given.compactMap { if case .link(let url, _) = $0.kind { return url } else { return nil } }
                    // a tap on any of them opens it in the chat's viewer (the owner, 2026-12-05)
                    SentThingsBubble(GivenPart.words(text, without: given), things: files.map { sentThing($0) },
                                     pieces: given.map { givenPiece($0) }, quote: quote,
                                     onThing: { i in if let v = viewing(files[i]) { origins?.tap("sent:\(row.key):\(i)"); model.view(v) } },
                                     onPiece: { i in origins?.tap("sent:\(row.key):piece:\(i)"); model.view(Self.viewing(given[i], in: text)) },
                                     thingOrigin: { i in "sent:\(row.key):\(i)" }, pieceOrigin: { i in "sent:\(row.key):piece:\(i)" })
                        .task(id: files) { model.askGiven(files) }
                        .task(id: urls) { model.askLinkPages(urls) }
                }
                if let note { StatusChip(note) }
                if let kept { KeptCapsule(model: model, kept: kept) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .ferb(_, let text):
            if inSlip { Text(text).phone(.body, .white).fixedSize(horizontal: false, vertical: true) } else { FerbBubble(text) }
        // "Answered below" (APP-580): one quiet grey line straight on the sky, as before the redesign and as FERB.app's
        // faint caption; never on a capsule (the owner, 2026-12-05)
        case .line(let key, let text, _, _) where key.hasSuffix(":below"):
            Text(text).type(14.5, .medium, ink.low)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
        case .line(_, let text, let quotes, let live):
            VStack(alignment: .leading, spacing: 4) {
                // the turn's live line: one line of its words, as FERB.app's LiveLineView, no time (kb APP-1156)
                // on FERB's compact capsule, never straight on the sky (phonechat.lines, Live line; PHN-660); no spinner
                // after its words (APP-1186)
                if live {
                    PhoneLiveLine(text).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(inSlip ? AnyShapeStyle(Color.clear) : AnyShapeStyle(surface), in: Capsule())
                } else { StatusChip(text) }
                ForEach(quotes, id: \.self) { Text($0).phone(.note, PhoneTone.onFerbDim) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        // FERB.app's status words and notices under a reply: small on FERB's dark capsule, "Delivered, with parts not
        // done" amber (kb PHN-773)
        case .small(let key, let text, let amber):
            if inSlip {
                Text(text).phone(.note, amber ? PhoneTone.amber : PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // "Draft · still responding" keeps its spinner (phonechat.lines, Small words)
                StatusChip(text, mark: key.hasSuffix(":draft") ? .working : .info, amber: amber).frame(maxWidth: .infinity, alignment: .leading)
            }
        case .task(let t):
            // a task this chat holds no slip for (a reply's): its own slip, as the request's
            TaskSlip(model: model, task: t)
        case .slip(_, let slip):
            SlipView(model: model, slip: slip, today: today, replies: replies, quoteLit: quoteLit)
        case .rich(let key, let blocks, let copy, let tail, let fold):
            FerbRichBubble(copy: copy) {
                RichBlocksView(blocks, look: .onBlack, key: key, fold: fold, more: L.s("show_all"), less: L.s("show_less"),
                               tail: tail.map { ($0, false) })
            }
        case .answer(let key, let ui):
            AnswerRow(model: model, key: key, a: ui)
        case .notice(let key, let text, let quotes, let ui):
            NoticeRow(key: key, text: text, quotes: quotes, ui: ui, onReview: { model.openReview() })
        case .results(_, let cards, let undo):
            VStack(spacing: 8) {
                ForEach(Array(cards.enumerated()), id: \.offset) { i, c in UndoableCard(model: model, card: c, target: i < undo.count ? undo[i] : nil) }
            }.padding(.trailing, inSlip ? 0 : 28)
        case .cards(_, let cards):
            Card {
                ForEach(Array(cards.enumerated()), id: \.offset) { i, c in
                    if i > 0 { Divide() }
                    if let taskId = c.taskId, let index = c.index {
                        TaskFileRow(model: model, line: c, taskId: taskId, index: index)
                    } else {
                        CardRow(title: c.title, detail: c.detail) {
                            if c.file { FileIcon(name: c.title, width: 26) } else { RowIcon(symbol: "doc") }
                        }
                    }
                }
            }
        case .typing:
            // FERB has his message and is on it: never a silent screen (kb PHN-628); only the dots (kb APP-1156)
            TypingDots()
        case .day(_, let day):
            DayDivider(dayLabel(day, today: today))
        // a question the chat holds: on the composer now (the redesign's re.phone.request); nothing in the scroll
        case .asking:
            EmptyView()
        case .outbox(_, let o):
            OutboxRow(model: model, item: o)
        case .withFiles(_, let m):
            WithFilesRow(model: model, m: m)
        case .earlierLink:
            EarlierLink(L.s("older_available")) { model.openChat() }.accessibilityIdentifier("earlier-link")
        // the memory import's live card (kb MEM-456): every word is the Mac's
        case .importProgress(_, let card):
            MemoryImportCard(title: card.title, rows: card.rows.map {
                MemoryImportRow(key: $0.key, name: $0.name, line: $0.line, detail: $0.detail, done: Int($0.done), total: Int($0.total),
                                count: $0.count, foundLine: $0.foundLine, note: $0.note)
            })
            .accessibilityIdentifier("memory-import")
        case .older(_, let state):
            if case .needsBetterPath = state {
                StatusChip(L.s("older_needs_better_path")).frame(maxWidth: .infinity)
            } else if olderLoading {
                // earlier messages on their way: a small loader at the top, no button (kb PHN-628, APP-806)
                StatusChip(L.s("chat_older_loading"), mark: .working).frame(maxWidth: .infinity).padding(.vertical, 4)
            } else {
                EarlierLink(L.s("older_available")) { model.loadOlder() }.padding(.vertical, 4)
            }
        }
    }
}

/// One request as one slip (the redesign's re.phone.request, re.phone.parts; kb APP-1161): FERB's acknowledgement at its
/// top for the request's whole life (the owner, 2026-12-05: "where did the ack res go??? it just vanished right after
/// this plan came - IT SHOULDNT"), its parts or its live line, what it came to, the sites and the small lines at its foot.
/// A request in parts has each running part's own live picture again (the owner, 2026-12-05: "didnt i had a per row live
/// preview for tasks in multi step things???"; PHN-726, PHN-731), asked for while it shows (FERB.app's RowPreview, the
/// work row's own rules: unlocked, in front, not on the shared relay), and the work row then leaves its task out
/// (APP-891); one ask's picture stays in the work row (APP-1180). A part's picture opens its step's short view, a running
/// part its task's (Watch live and Stop are there).
struct SlipView: View {
    @Bindable var model: AppModel
    let slip: SlipRow
    let today: Int
    var replies: [String: RowReply] = [:]
    var quoteLit: String? = nil

    var body: some View {
        let t = slip.anyTask
        let live: Bool = { switch slip.state { case .working, .asks, .paused: return true; default: return false } }()
        // each running part's own live picture (kb PHN-726), and each running step's under a waiting part (APP-895)
        let keys = live ? (slip.task.flatMap { c in c.taskId.map { task in c.watch.map { $0.map { Thumbnails.key(task, $0) } } } }) ?? [] : []
        let subKeys = live ? (slip.task.flatMap { c in c.taskId.map { task in c.subWatch.map { $0.map { $0.map { Thumbnails.key(task, $0) } } } } }) ?? [] : []
        let wanted = keys.compactMap { $0 } + subKeys.flatMap { $0.compactMap { $0 } }
        // the answer's sites once it came, else the ones reached so far while it works (e3 §9e)
        let answered = slip.outcome.flatMap { row -> [String] in if case .answer(_, let a) = row { return a.sites } else { return [] } }
        let sites = answered.isEmpty ? slip.request.sites : answered
        // "How it went ›" (re.phone.request): an ended request that reached sites opens its trail (e3 §9b)
        let trailId: String? = {
            guard let id = slip.request.taskId, !sites.isEmpty else { return nil }
            switch slip.state { case .working, .asks, .paused: return nil; default: return id }
        }()
        let parts = slip.task?.parts ?? []
        // the head of a finished request whose parts are not all done: "1 of 3 done" (the parts done by their kind,
        // Android's Slips.kt the same), never the tick
        let done = parts.filter { $0.kind == .done }.count
        PhoneSlip(slip.request.title.isEmpty ? (t?.headline ?? "") : slip.request.title, state: slip.state, words: Self.words,
                  hasParts: slip.task != nil,
                  partsNotDone: slip.state == .done && slip.task != nil && done < parts.count ? (done, parts.count) : nil,
                  hasFoot: !sites.isEmpty || !slip.foot.isEmpty || trailId != nil,
                  lead: slip.lead.map { row in
                      AnyView(ChatRowView(model: model, row: row, today: today, olderLoading: false, reply: replies[row.key], lit: quoteLit == row.key))
                  },
                  partsTint: slip.task?.tint ?? .none) {
            if let c = slip.task {
                PhonePartsList(parts: c.parts, cooled: { if case .paused = slip.state { return true } else { return false } }(),
                               watching: keys.map { $0 != nil }, pictures: keys.map { $0.flatMap { model.thumbnails.pictures[$0] } },
                               subWatching: subKeys.map { $0.map { $0 != nil } },
                               subPictures: subKeys.map { $0.map { $0.flatMap { model.thumbnails.pictures[$0] } } },
                               onPicture: { i in if i < c.watch.count { model.showTask(c.taskId, worker: c.watch[i]) } },
                               onPart: { _ in model.showTask(c.taskId, worker: nil) },
                               onSubPicture: { i, j in
                                   if i < c.subWatch.count, j < c.subWatch[i].count { model.showTask(c.taskId, worker: c.subWatch[i][j]) }
                               },
                               more: L.s("show_more"), less: L.s("show_less"),
                               doneFold: { n, titles in L.s("slip_done_fold", n, titles) })
            }
        } outcome: {
            if slip.typing { TypingDots() }
            ForEach(slip.outcome, id: \.key) { row in
                ChatRowView(model: model, row: row, today: today, olderLoading: false, reply: replies[row.key], lit: quoteLit == row.key)
            }
        } foot: {
            if !sites.isEmpty { SlipSites(sites: sites, onOpen: { h in if let u = Present.siteLink(h) { UIApplication.shared.open(u) } },
                                          onAll: { if let a = slip.outcome.first(where: { if case .answer = $0 { return true } else { return false } }) { model.show(.sites(row: a.key)) } }) }
            Spacer(minLength: 0)
            if !slip.foot.isEmpty {
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(slip.foot, id: \.key) { row in
                        if case .small(_, let text, let amber) = row {
                            Text(text).phone(.note, amber ? PhoneTone.amber : PhoneTone.onFerbDim).multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            if let trailId { SlipHowItWent(L.s("trail_title")) { model.showTrail(trailId) } }
        }
        .environment(\.inSlip, true)
        .onAppear { model.rowPictures(slip.request.entry, wanted) }
        .onChange(of: wanted) { _, now in model.rowPictures(slip.request.entry, now) }
        .onDisappear { model.rowPictures(slip.request.entry, []) }
    }

    /// The slip's words from the catalog.
    static var words: SlipWords {
        SlipWords(waiting: L.s("tasks_waiting"), paused: L.s("slip_paused"), updated: L.s("slip_updated"), failed: L.s("slip_failed"),
                  stopped: L.s("slip_stopped"), unfinished: L.s("slip_unfinished"),
                  count: { L.s("progress", $0, $1) }, partsDone: { L.s("slip_parts_done", $0, $1) },
                  more: L.s("show_more"), less: L.s("show_less"))
    }
}

/// A task row the chat holds no request for (a later reply's card): drawn as its own slip.
struct TaskSlip: View {
    @Bindable var model: AppModel
    let task: ChatTask
    var body: some View {
        let state: SlipState = task.live ? .working(done: task.done, total: task.total, line: task.status) : .done
        PhoneSlip(task.headline, state: state, words: SlipView.words, hasParts: true) {
            PhonePartsList(parts: task.parts, onPart: { _ in model.showTask(task.taskId) },
                           more: L.s("show_more"), less: L.s("show_less"))
        } outcome: {
            EmptyView()
        } foot: {
            EmptyView()
        }
    }
}

/// A quote as the chat and the message box show it (kb APP-1146; FERB.app's `speaker + ": " + line`, Android's): "You: …"
/// or "FERB: …" on one line, said to VoiceOver as what is replied to; a tap shows the quoted message.
@MainActor func quoteShown(_ q: ReplyQuote, model: AppModel) -> QuoteShown {
    QuoteShown(line: L.s(q.byOwner ? "reply_you" : "reply_ferb") + ": " + q.excerpt,
               label: L.s(q.byOwner ? "reply_to_yours" : "reply_to_ferb", q.excerpt),
               hint: L.s("reply_show"), onTap: { model.showQuoted(q) })
}

/// A file a finished task made, on its result card (Android's TaskFileRow): a tap opens it in the chat's viewer, which
/// fetches it (by the task and its place, never by a path read in the chat; PHN-535); the row says how far it got.
struct TaskFileRow: View {
    @Bindable var model: AppModel
    @Environment(\.viewerOrigins) private var origins
    let line: CardLine
    let taskId: String
    let index: Int

    var body: some View {
        let t = model.transfers.ofTask(taskId, index: UInt64(index))
        let state: TaskFileLine.State = {
            guard let t else { return .onMac(line.detail ?? "") }
            if t.phase == .done { return .here(L.s("tr_card_ready")) }
            if let p = t.problem { return .problem(p.text) }
            if t.phase == .running { return .getting(t.fraction, Self.bytes(t.done, of: t.total)) }
            return .paused(t.fraction)
        }()
        // "Paused. Tap to go on": its first word in soft blue (phonechat.answers)
        let paused = L.s("tr_card_paused")
        let cut = paused.firstIndex(of: ".") ?? paused.endIndex
        let from = "task-file:\(taskId):\(index)"
        TaskFileLine(name: line.title, state: state, pausedWords: (String(paused[..<cut]), String(paused[cut...])))
            .viewerOrigin(from, radius: PhoneRadius.chip)
            .pressable({
                origins?.tap(from)
                model.view(.taskFile(taskId: taskId, index: index, name: line.title, detail: line.detail))
            }, label: line.title)
    }

    /// "1.1 of 2.5 MB": what came of the whole, the unit said once (phonechat.answers).
    static func bytes(_ done: Int64, of total: Int64) -> String {
        guard total > 0 else { return ByteCountFormatter.string(fromByteCount: done, countStyle: .file) }
        let whole = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = total >= 1_000_000_000 ? .useGB : total >= 1_000_000 ? .useMB : .useKB
        f.includesUnit = false
        return f.string(fromByteCount: done) + " of " + whole
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// A message in the outbox (PHN-401; the redesign's phonechat.owner): his bubble at full colour at once, with nothing
/// under it while it goes (the owner, 2026-12-05: no sending line, no spinner, no dimming). A wait he should know of says
/// so on FERB's small dark capsule with Cancel: the phone's unlock, the Mac asleep or out of reach for the can't-reach
/// time (MacAsleep.waitShown). Not sent: the red-soft words with Remove and Try again.
struct OutboxRow: View {
    @Bindable var model: AppModel
    let item: OutboxItem

    var body: some View {
        let failed = item.state == "failed"
        let asleep = MacAsleep.waiting(model.ui.status, model.ui.link, lost: model.ui.linkLost)
        let waits = MacAsleep.waitShown(item.state, waitingFor: item.waitingFor, asleep: asleep, lost: model.ui.linkLost)
        // never the refusal's raw words (ORCH-789): "Not sent", and Try again beside Remove (APP-1165)
        let status: String = failed ? L.s("outbox_not_sent")
            // the Mac asleep (insomnia mode was on, APP-981, or it said so, SENSE-430) says so; else what it waits for
            : L.s(MacAsleep.waitingLine(item.waitingFor, asleep: asleep))
        VStack(alignment: .trailing, spacing: 6) {
            // on its way it says so to VoiceOver only; nothing is drawn for it
            OwnerBubble(item.text, quote: item.replyTo.map { quoteShown($0, model: model) })
                .modifier(GoingValue(going: failed || waits ? nil : L.s("outbox_sending")))
                .accessibilityIdentifier("outbox-bubble")
            // its words on FERB's small dark capsule, no spinner (the lab's OwnerJourney)
            let chip = Text(status).phone(.status, failed ? Lamps.redSoft : PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .ferbBackground(radius: 16)
                .frame(maxWidth: 260, alignment: .trailing)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("outbox-status")
            let remove = MiniPill(L.s(failed ? "outbox_remove" : "outbox_cancel")) { _ = model.ask(.removeUnsent(id: item.id)) }
            // the redesign's phonechat.owner (OwnerJourney): failed and asleep stack their line above what he can do,
            // Remove before Try again; waiting keeps Cancel beside its line
            if failed {
                VStack(alignment: .trailing, spacing: 6) {
                    chip
                    HStack(spacing: 6) {
                        remove
                        // what the Mac didn't take goes again as a new message (APP-1165); its working state while it goes
                        let retrying = model.ui.busy.contains("cancel:\(item.id)")
                        MiniPill(L.s("try_again"), primary: true, phase: retrying ? .working(L.s("try_again")) : .idle) { model.retryOutbox(item) }
                            .accessibilityIdentifier("outbox-retry")
                    }
                }
                .transition(.arrive)
            } else if waits && asleep && item.waitingFor != "unlock" {
                VStack(alignment: .trailing, spacing: 6) { chip; remove }.transition(.arrive)
            } else if waits {
                HStack(spacing: 6) { chip; remove }.transition(.arrive)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        // not sent: an error (phonechat.feel)
        .sensoryFeedback(.error, trigger: item.state == "failed") { old, new in !old && new }
    }
}

// ---- tasks -----------------------------------------------------------------------------------------------------

struct TasksView: View {
    @Bindable var model: AppModel
    @Environment(\.skyInk) private var ink

    var body: some View {
        let w = model.ui.work
        let asking = L.s("question_default_title")
        let groups = [(L.s("tasks_waiting"), w.waiting), (L.s("tasks_running"), w.running), (L.s("tasks_earlier"), Array(w.earlier.prefix(30)))]
            .filter { !$0.1.isEmpty }
        let online = model.ui.link?.phase == .online
        TasksPage(groups: groups.map { label, items in
            WorkGroup(label: label, rows: items.map {
                WorkRow(kind: $0.kind, title: $0.title.isEmpty ? asking : $0.title, detail: $0.detail,
                        done: $0.progress?.done, total: $0.progress?.total, paused: $0.paused)
            })
        }, waiting: nil, onTab: { model.choose($0) }, onProfile: { model.show(.profile) },
        onRow: { g, r in if g < groups.count, r < groups[g].1.count { open(model, groups[g].1[r]) } },
        // the lab's EmptySky: the sky's own ink, in the middle of the page (phonemore.tasks, Empty)
        empty: AnyView(EmptySky(L.s("tasks_empty"))),
        waitingGroup: w.waiting.isEmpty ? nil : 0,
        // the Mac's list on its way, nothing known yet: rows in the shape of tasks (never "Nothing yet" too early)
        loading: online && model.ui.macTasks == nil && model.ui.conversation == nil,
        // the Mac out of reach: the list is what the phone last heard, and says so (phonemore.tasks)
        note: model.ui.linkLost && !groups.isEmpty ? L.s("tasks_last_heard") : nil,
        count: { L.s("progress", $0, $1) }, pausedWord: L.s("slip_paused"))
    }
}

// ---- the Mac ---------------------------------------------------------------------------------------------------

struct MacView: View {
    @Bindable var model: AppModel
    let waiting: PhoneTab?

    var body: some View {
        let l = model.ui.link
        let online = l?.phase == .online
        // out of reach keeps the Mac, dimmed, with its amber mark: never the dashed "not paired yet" (phonemore.mac)
        let kind: LinkKind = online ? (l?.path == .direct ? .direct : l?.path == .ownRelay ? .ownRelay : .relay)
            : l?.phase == .connecting ? .connecting : .offline
        // the Mac's own name once it told it (kept by the library), else the lab's "Your Mac"
        let name = model.ui.mac?.name ?? L.s("mac_name")
        let status: String? = {
            if online, l?.path == .ownRelay { return L.s("mac_own_relay") }
            if online { return nil }   // the lab's own words: "Connected directly", "Through the shared relay"
            if l?.phase == .connecting { return L.s("mac_connecting") }
            // between tries no countdown (the redesign's phonemore.mac; APP-1156: no timers)
            if l?.retryInS != nil { return L.s("mac_retry_soon") }
            return L.s("mac_offline")
        }()
        let stopped = model.ui.status?.stopped == true
        // FERB on the Mac is stopped: the row says so, quiet and grey, with nothing to press: the stop is lifted on the
        // Mac (phonemore.mac, FERB stopped; APP-1192 over APP-1165's lift)
        let stoppedRow: (title: String, detail: String?)? = stopped ? (L.s("mac_stopped_title"), L.s("mac_stopped_line")) : nil
        let note: String? = {
            // the phone's own words: the link's carry its raw reason in brackets (ORCH-789)
            if case .ownFallback = l?.relay { return L.s("mac_own_fallback") }
            if l?.macOlder == true { return L.s("mac_mac_older") }
            if l?.macNewer == true { return L.s("mac_mac_newer") }
            // out of reach and not between tries: the lab's plain note, nothing to press (phonemore.mac, Can't be reached)
            if !online && l?.phase != .connecting && l?.retryInS == nil { return L.s("mac_no_answer") }
            return nil
        }()
        MacPage(link: kind, macName: name, ownRelay: l?.ownRelayUrl.map(hostOf), settingsDetail: L.s("mac_settings_detail").replacingOccurrences(of: "%@", with: Words.bioName),
                status: status, note: note, name: name, waiting: waiting,
                onTab: { model.choose($0) }, onProfile: { model.show(.profile) },
                onLink: { if online, l?.path == .publicRelay { model.show(.relay) } },
                onOwnRelay: { model.show(.ownRelay) }, onSettings: { model.openSettings() },
                onStopAll: { model.show(.stopAll) },
                notice: macNotices,
                // Terminal (HAND-730, PHN-857): while the phone library and the Mac's FERB carry terminals
                terminal: model.terminalShown ? (L.s("terminal_title"), L.bio("terminal_row_detail")) : nil,
                onTerminal: { model.openTerminal() },
                stopped: stoppedRow,
                noteAttention: note != nil && online,
                relayRow: online && l?.path == .publicRelay ? (L.s("conn_shared"), L.s("mac_relay_row")) : nil,
                unreachable: online ? nil : L.s("mac_stop_needs_mac"),
                terminalOpening: model.ui.busy.contains("terminal"))
    }
}

extension MacView {
    /// The cards above the Mac tab's rows: "until I'm back" (PHN-611) and "Keep my Mac working" (APP-980).
    var macNotices: AnyView? {
        let screenUse = model.ui.status?.screenUse?.active == true
        let insomnia = model.ui.status?.insomnia
        if !screenUse && insomnia == nil { return nil }
        return AnyView(VStack(spacing: 0) {
            if screenUse { ScreenUseCard(model: model) }
            if let insomnia { InsomniaCard(model: model, i: insomnia) }
        })
    }
}

/// FERB may use the Mac's screen until the owner is back (PHN-611): the line and "Ask me again" (the redesign's
/// phonemore.mac.cards, Screen use).
struct ScreenUseCard: View {
    @Bindable var model: AppModel
    var body: some View {
        // the lab's white paper card: the line in strong black, a grey "Ask me again" that says "Saving" while it works
        VStack(alignment: .leading, spacing: 12) {
            Text(L.s("screen_use_active")).phone(.strong, .black).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            PhonePill(L.s("screen_use_end"), look: .grey, phase: model.ui.busy.contains("screen-use") ? .working(L.s("screen_use_saving")) : .idle,
                      height: 44) { model.endScreenUse() }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneTone.paper, in: PhoneRadius.shape(PhoneRadius.card))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
}

/// A relay's address as the row shows it: its host.
func hostOf(_ url: String) -> String {
    var s = url
    if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
    return String(s.prefix { $0 != "/" && $0 != "?" })
}

/// Update fingerprint (PHN-849; owner 2026-11-28): this phone's Face ID / Touch ID changed, so the Mac can't use its
/// key; chat goes on. The redesign's phonechat.fingerprint (its NeedCard, PHN-645): a short title, what happened and
/// where on the Mac to turn checks back on, the update's problem on a light wash in the card's white ink, and one white
/// button, Scan the code, that is its own progress while the phone reaches the Mac; while the Mac asks the owner, FERB's
/// card with the six digits and "Waiting for your Mac" with the spinner after it. Never the pairing pages.
struct FingerprintCard: View {
    let step: FingerprintStep
    let busy: Bool
    var bio: Biometry = .current
    let onScan: () -> Void

    var body: some View {
        Group {
            switch step {
            case .changed(let problem):
                FerbCard(.asking, padding: 18) {
                    Text(Self.title(bio)).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(L.bio("fingerprint_changed", bio)).phone(.note, CardTint.asking.phoneInkDim).fixedSize(horizontal: false, vertical: true)
                    if let problem {
                        Text(problem.text).phone(.note, .white).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.08), in: PhoneRadius.shape(PhoneRadius.chip))
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    PhonePill(L.s("scan_title"), symbol: busy ? nil : "qrcode.viewfinder", look: .white,
                              phase: busy ? .working(L.s("pair_reaching")) : .idle, height: 48, action: onScan)
                        .padding(.top, 2)
                }
            case .waiting(let code?):
                FerbCard(padding: 18) {
                    Text(L.s("fingerprint_compare")).phone(.note, PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true)
                    PairingCode(code).padding(.vertical, 4)
                    StatusChip(L.s("fingerprint_waiting"), mark: .working).frame(maxWidth: .infinity)
                }
            case .waiting(nil):
                FerbCard(padding: 18) {
                    StatusChip(L.s("pair_reaching"), mark: .working).frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityIdentifier("fingerprint-card")
    }

    /// "Face ID checks are off": the phone's own kind, starting the line with a capital.
    static func title(_ bio: Biometry) -> String {
        let t = L.bio("fingerprint_changed_title", bio)
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

/// The Mac's side needs the owner's Face ID once (kb PHN-649, PHN-645: a clear card with one button, never a line to
/// find): FERB's dark card with what happened in plain words and one button that becomes its own progress.
struct MacNeedCard: View {
    let need: MacNeed
    let busy: Bool
    let onUnlock: () -> Void

    /// Unlock has been reaching the Mac for 6 s.
    @State private var slow = false
    /// Pictures of the card after those 6 s.
    var stillReaching = false

    var body: some View {
        // a deep amber tint, white words and one white button, its own progress: "Reaching your Mac", then "Still
        // reaching your Mac" after 6 s (phonechat.macneed, NeedCard; PHN-645)
        FerbCard(.asking) {
            Text(L.s("mac_needs_title")).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
            Text(Self.words(need)).phone(.note, CardTint.asking.phoneInkDim).fixedSize(horizontal: false, vertical: true)
            PhonePill(L.s("mac_needs_unlock"), symbol: busy ? nil : Words.bioSymbol, look: .white,
                      phase: busy ? .working(slow || stillReaching ? "Still reaching your Mac" : "Reaching your Mac") : .idle, height: 48, action: onUnlock)
                .padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.top, 12)
        .task(id: busy) {
            slow = false
            guard busy else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { slow = true }
        }
    }

    static func words(_ need: MacNeed) -> String {
        switch need {
        case .lapsed: L.s("mac_needs_lapsed")
        case .cancelled: L.s("mac_needs_cancelled")
        case .old: L.s("mac_needs_old")
        }
    }
}

/// A message he sent with files (kb PHN-691; Android's WithFilesRow): its files and words as his message, how it stands,
/// and what he can do: stop it while its files go; try again, send the words alone (when files can't go on this path)
/// or remove it.
struct WithFilesRow: View {
    @Bindable var model: AppModel
    let m: Sending
    @Environment(\.viewerOrigins) private var origins

    var body: some View {
        // not sent, for whatever reason, in the lab's amber (re.phone.given, Files not sent)
        let bad = m.phase == .failed || m.phase == .closed || m.phase == .stopped
        let asleep = MacAsleep.waiting(model.ui.status, model.ui.link, lost: model.ui.linkLost)
        // while it simply goes (its files uploading, then the message itself, or the link still connecting) nothing is
        // said under it: each file going carries its own ring (the owner, 2026-12-05); only a problem has a line
        let status: String? = {
            switch m.phase {
            case .uploading, .sending: return nil
            case .waitingLink:
                return asleep || model.ui.linkLost ? L.s(MacAsleep.waitingLine(nil, asleep: asleep)) : nil
            case .waitingPath: return m.note.map(\.text) ?? L.s("send_waiting_path")
            case .stopped: return L.s("send_stopped")
            case .locked: return L.s("send_locked")
            case .closed: return L.s("send_closed")
            case .failed: return L.s("outbox_failed", m.note.map(\.text) ?? "")
            }
        }()
        var actions: [(String, () -> Void)] = []
        switch m.phase {
        case .uploading, .sending: break
        case .waitingPath:
            if !m.text.trimmingCharacters(in: .whitespaces).isEmpty { actions.append((L.s("send_text_only"), { model.sendTextOnly(m.id) })) }
            actions.append((L.s("outbox_remove"), { _ = model.ask(.removeSending(id: m.id)) }))
        case .stopped, .closed:
            actions = [(L.s("send_try_again"), { model.retrySending(m.id) }), (L.s("outbox_remove"), { _ = model.ask(.removeSending(id: m.id)) })]
        case .failed:
            if m.note?.key != "send_files_gone" { actions.append((L.s("send_try_again"), { model.retrySending(m.id) })) }
            actions.append((L.s("outbox_remove"), { _ = model.ask(.removeSending(id: m.id)) }))
        case .waitingLink, .locked: if status != nil { actions = [(L.s("outbox_remove"), { _ = model.ask(.removeSending(id: m.id)) })] }
        }
        // a file still going: its ring on its own tile, how far its own bytes are (the whole message's share before its
        // transfer is listed); a tap stops the message. One already on the Mac has none.
        let moving = model.transfers.list
        let upload: FilesMessage.Upload? = m.phase != .uploading ? nil : FilesMessage.Upload(
            fractions: m.chips.map { c in c.onMac ? nil : (moving.first { $0.key == "\(m.id).\(c.key)" }?.fraction ?? m.fraction) },
            words: { L.s("send_progress", Int($0 * 100)) }, stopLabel: L.s("outbox_cancel"), stop: { model.stopSending(m.id) })
        // each file as its tile said it in the box: a PDF's pages and size (re.phone.given, "12 pages · 2.1 MB")
        return FilesMessage(files: m.chips.map { (name: $0.name, detail: Thumbnail.detail($0.path, $0.name, size: $0.size),
                                                    thumbnail: Thumbnail.of($0.path, $0.name)) },
                            text: m.text, status: status, bad: bad,
                            actions: actions, quiet: [L.s("outbox_remove"), L.s("outbox_cancel")], quote: m.replyTo.map { quoteShown($0, model: model) },
                            upload: upload, going: status == nil && m.phase != .uploading ? L.s("outbox_sending") : nil,
                            // the phone's own copy opens in the chat's viewer (the owner, 2026-12-05)
                            onFile: { i in
                                let c = m.chips[i]
                                origins?.tap("sending:\(m.id):\(i)")
                                model.view(.held(path: c.path, name: c.name, size: c.size))
                            },
                            fileOrigin: { i in "sending:\(m.id):\(i)" })
            .accessibilityIdentifier("sending")
    }
}

/// A small picture of a photo in the phone's own copy, made by ImageIO at thumbnail size; nil for other files or when
/// the copy can't be read (kept per path, so it is made once). A video's frame and length and a PDF's pages are read
/// off the main thread: the tile shows without them first and gains them when they are read (Observation redraws it).
@MainActor @Observable
final class Thumbnail {
    private static let shared = Thumbnail()
    private var made: [String: Image] = [:]
    private var lengths: [String: String] = [:]
    private var pageCounts: [String: Int] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    private static let kinds: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff"]
    private static let videos: Set<String> = ["mov", "mp4", "m4v"]

    /// A CGImage handed from the reading task to the main actor.
    private struct Picture: @unchecked Sendable { let cg: CGImage }

    static func isVideo(_ name: String) -> Bool { videos.contains((name as NSString).pathExtension.lowercased()) }

    /// Reads `what` once per key off the main thread, then keeps it with `keep` on the main actor.
    private static func once<T: Sendable>(_ key: String, _ what: @escaping @Sendable () -> T?, keep: @escaping @MainActor (T) -> Void) {
        guard !shared.asked.contains(key) else { return }
        shared.asked.insert(key)
        Task.detached(priority: .utility) {
            guard let got = what() else { return }
            await MainActor.run { keep(got) }
        }
    }

    /// A video's length as the redesign's tile says it ("0:42", "1:02:05"); nil for anything else, or until read.
    static func length(_ path: String, _ name: String) -> String? {
        guard isVideo(name) else { return nil }
        if let l = shared.lengths[path] { return l }
        once("length:" + path, {
            let s = Int(CMTimeGetSeconds(AVURLAsset(url: URL(fileURLWithPath: path)).duration).rounded())
            guard s > 0 else { return nil }
            return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        }, keep: { shared.lengths[path] = $0 })
        return nil
    }

    /// A document's detail as the redesign's tile says it: "12 pages · 2.1 MB" for a PDF (its size until its pages are
    /// counted), else its size.
    static func detail(_ path: String, _ name: String, size: Int64) -> String {
        let bytes = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        guard (name as NSString).pathExtension.lowercased() == "pdf" else { return bytes }
        once("pages:" + path, { PDFDocument(url: URL(fileURLWithPath: path))?.pageCount ?? 0 },
             keep: { shared.pageCounts[path] = $0 })
        let n = shared.pageCounts[path] ?? 0
        return n > 0 ? "\(n) \(n == 1 ? "page" : "pages") · \(bytes)" : bytes
    }

    static func of(_ path: String, _ name: String) -> Image? {
        let video = isVideo(name)
        guard video || kinds.contains((name as NSString).pathExtension.lowercased()) else { return nil }
        if let i = shared.made[path] { return i }
        once("picture:" + path, { video ? poster(path) : still(path) }, keep: { shared.made[path] = Image(decorative: $0.cg, scale: 3) })
        return nil
    }

    private nonisolated static func still(_ path: String) -> Picture? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 108,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { return nil }
        return Picture(cg: cg)
    }

    /// A video's first frame, as its poster.
    private nonisolated static func poster(_ path: String) -> Picture? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 312, height: 192)
        guard let cg = try? g.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return Picture(cg: cg)
    }
}

/// FERB's alerts as the one toast (kb APP-1105, APP-1109; the redesign's phone.toast and phonechat.toasts; FERB.app
/// ChatBody.swift AlertToastView; Android ui/Main.kt AlertToast): the newest one rises in with the amber lamp and its
/// words, "N alerts" (when more wait) and ×. It leaves by itself after six seconds in front of him (the model puts it
/// away on every device) unless the stack is open or his finger is on it. "N alerts" opens the stack: every waiting
/// alert, each with its own ×; tapping it again closes.
struct AlertToastView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let alerts = model.ui.alerts
        let open = model.ui.alertsOpen && alerts.count > 1
        ZStack {
            if let newest = alerts.last {
                Group {
                    if open {
                        // the stack opened is one card: its head, then every alert under a hairline (phonechat.toasts)
                        AlertStackCard(rows: alerts.reversed().map { AlertStackCard.Row(id: $0.id, words: $0.text) },
                                       countLabel: L.s("alerts_count", alerts.count), fewerLabel: "Show fewer",
                                       dismissLabel: L.s("alert_dismiss"), onFewer: { model.toggleAlerts() },
                                       onDismiss: { model.dismissAlert($0) })
                    } else {
                        PhoneToast(newest.text, kind: .alert(alerts.count),
                                   countLabel: alerts.count > 1 ? L.s("alerts_count", alerts.count) : nil,
                                   onCount: { model.toggleAlerts() },
                                   dismissLabel: L.s("alert_dismiss"), onDismiss: { model.dismissAlert(newest.id) }, lines: 2)
                            .accessibilityIdentifier("alert-row")
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in model.holdAlert(true) }.onEnded { _ in model.holdAlert(false) })
                .transition(reduce ? .opacity : .rise)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("alert-toast")
            }
        }
        .animation(reduce ? FerbMotion.reduced.animation : FerbMotion.enter.animation, value: alerts.map(\.id))
        .animation(reduce ? FerbMotion.reduced.animation : KitMotion.move, value: open)
    }
}

/// The work row above the message box (kb PHN-725; FERB.app ChatBody.swift WorkRowView): "1 active task" (no time), the
/// round live pictures of the first two tasks, "+N", "View tasks": a task whose parts show their own pictures in its slip
/// on screen has no circle here (APP-891: a picture shows once); one ask's slip has none, so its circle is here
/// (APP-1180). A picture opens the task's short view. Its pictures are asked for only while it is on screen (the model
/// adds the rest: unlocked, in front, not on the shared relay).
struct WorkRowFor: View {
    @Bindable var model: AppModel
    let r: RunningUi
    var body: some View {
        // a task whose card rows show their own pictures has no circle here (APP-891: a picture shows once)
        let shown = r.tasks.filter { $0.taskId.map { !model.tasksWithRowPictures.contains($0) } ?? true }
        let ids = Array(shown.compactMap(\.taskId).prefix(2))
        ActiveWorkRow(words: r.words, running: r.running,
                tasks: shown.map { t in WorkTask(id: t.entry, title: t.title, line: t.line, waiting: t.waiting, paused: t.paused,
                                                    picture: t.taskId.flatMap { model.thumbnails.pictures[$0] }) },
                viewTasks: L.s("work_view_tasks"),
                onPicture: { w in model.showTask(r.tasks.first { $0.entry == w.id }?.taskId) },
                onMore: { model.choose(.tasks) }, onViewTasks: { model.choose(.tasks) })
            .padding(.horizontal, 6)
            .onAppear { model.workRowShown(ids) }
            .onChange(of: ids) { _, now in model.workRowShown(now) }
            .onDisappear { model.workRowShown([]) }
            .accessibilityIdentifier("work-row")
    }
}

/// A result with the Mac's Undo (re.phone.results, e3 §12a, ORCH-825): the thing with Undo under it while it can go
/// back (the lab's `Verbs`, quiet; Face ID's mark only where Undo is signed, the library's `signed`, e3 §13a); once undone, the Mac's words in its place with Put it
/// back (the lab's slip `undone`: the sentence, then the verb); when it can no longer go back, the Mac's line under the
/// thing and no verb (the Mac lab's re.thing.undo "No longer possible"), or nothing. Where it stands is asked as it is
/// drawn. No `target`: the thing alone, as before.
struct UndoableCard: View {
    @Bindable var model: AppModel
    let card: ResultShown
    let target: UndoTarget?
    var body: some View {
        if let t = target {
            let st = model.undoState(t)
            let working = model.ui.busy.contains("undo:" + t.id)
            Group {
                if st.state == "undone" {
                    VStack(alignment: .leading, spacing: 14) {
                        if let words = st.words { Text(words).phone(.body, .white).fixedSize(horizontal: false, vertical: true) }
                        verb(L.s("undo_put_back"), signed: t.signed, look: .main, working: working) { model.undo(t, back: true) }
                    }
                    .transition(.arrive)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ResultCardView(card)
                        if st.state == "can" {
                            verb(L.s("undo"), signed: t.signed, look: .quiet, working: working) { model.undo(t) }
                        } else if let why = st.why {
                            Text(why).phone(.note, PhoneTone.onFerbDim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .animation(KitMotion.move, value: st.state)
            .accessibilityIdentifier("undo:" + t.id)
            .task(id: t.id) { model.askUndos([t.id]) }
        } else {
            ResultCardView(card)
        }
    }

    private func verb(_ words: String, signed: Bool, look: VerbLook, working: Bool, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            VerbPill(words, symbol: signed ? Words.bioSymbol : nil, look: look, phase: working ? .working(words) : .idle, action: action)
            Spacer(minLength: 0)
        }
    }
}

/// Under his bubble, what FERB kept from it (the redesign's re.phone.memory "Marked", "In FERB's words", "Undone"):
/// "Kept for next time" or "Kept: …" with Undo when the note card has the Mac's (Face ID first, e3 §12a), then the
/// Mac's words ("Not kept") as the lab draws them, with no verb; when it can no longer go back, the words stay and the
/// verb goes.
struct KeptCapsule: View {
    @Bindable var model: AppModel
    let kept: KeptMark
    var body: some View {
        let st = kept.undo.map { model.undoState($0) }
        if let t = kept.undo, let st, st.state == "undone" {
            StatusCapsule(st.words ?? L.s("undo_not_kept")).transition(.opacity)
                .accessibilityIdentifier("undo:" + t.id)
        } else {
            let can = st?.state == "can" && !(kept.undo.map { model.ui.busy.contains("undo:" + $0.id) } ?? false)
            StatusCapsule(kept.note.map { L.s("kept_words", $0) } ?? L.s("kept_next_time"),
                          action: can ? L.s("undo") : nil, actionSymbol: can && kept.undo?.signed == true ? Words.bioSymbol : nil,
                          onAction: can ? { if let t = kept.undo { model.undo(t) } } : nil)
                .accessibilityIdentifier("undo:" + (kept.undo?.id ?? ""))
                .task(id: kept.undo?.id) { if let t = kept.undo { model.askUndos([t.id]) } }
        }
    }
}

/// Under an answer, what it relied on from memory (ORCH-831), kept to one small line (the owner, 2026-12-05: "keep it
/// an expandable line so we're not flooded with the memory list"). One: its capsule (re.phone.memory "Used"). More: one
/// quiet "Used N memories" capsule with its chevron, which opens each in place as its own capsule with Change and closes
/// again; open or closed is kept per answer. One he forgot here is left out. None: nothing.
struct UsedCapsules: View {
    @Bindable var model: AppModel
    let key: String
    let used: [UsedShown]
    @Environment(\.ferbSurface) private var surface
    var body: some View {
        let shown = used.filter { !model.memoriesForgotten.contains($0.id) }
        if shown.count == 1, let one = shown.first {
            UsedCapsule(model: model, used: one)
        } else if shown.count > 1 {
            let open = model.memoriesOpen.contains(key)
            let words = L.s("memory_used_n", shown.count)
            HStack {
                HStack(spacing: 6) {
                    Text(words).font(PhoneInk.status.font).foregroundColor(PhoneTone.onFerbDim)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(PhoneTone.onFerbDim)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(surface, in: PhoneRadius.shape(17))
                .pressable({ withAnimation(KitMotion.move) { model.toggleMemories(key) } }, label: words)
                .accessibilityIdentifier("memory-used:" + key)
                Spacer(minLength: 16)
            }
            if open {
                ForEach(shown) { u in UsedCapsule(model: model, used: u) }
            }
        }
    }
}

/// Under an answer, a memory FERB used for it (re.phone.memory "Used"): "Because you said “…”" for his own words,
/// "Because FERB noticed “…”" for anything else, cut to one line (a tap on it shows it whole), with Change, which opens
/// the memory as the "What FERB keeps" sheet. Gone once he forgot it here.
struct UsedCapsule: View {
    @Bindable var model: AppModel
    let used: UsedShown
    @State private var whole: Bool
    init(model: AppModel, used: UsedShown, whole: Bool = false) {
        self.model = model
        self.used = used
        _whole = State(initialValue: whole)
    }
    var body: some View {
        if !model.memoriesForgotten.contains(used.id) {
            HStack {
                StatusCapsule("\u{201C}\(model.memoryWords[used.id] ?? used.words)\u{201D}",
                              lead: L.s(used.saidByOwner ? "because_you_said" : "because_ferb_noticed"),
                              action: L.s("memory_change"), onAction: { model.showMemory(used) })
                    .lineLimit(whole ? nil : 1)
                    .onTapGesture { withAnimation(KitMotion.move) { whole.toggle() } }
                    .accessibilityIdentifier("memory:" + used.id)
                Spacer(minLength: 16)
            }
        }
    }
}

/// A turn's answer as FERB.app draws it (kb PHN-723, PHN-724; ConversationTranscript.swift AnswerView).
struct AnswerRow: View {
    @Bindable var model: AppModel
    let key: String
    let a: AnswerUi
    @Environment(\.viewerOrigins) private var origins
    @State private var details = false
    @Environment(\.openURL) private var openURL
    /// In a slip the sites are at its foot, and the cards sit straight on it.
    @Environment(\.inSlip) private var inSlip
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(a.above.enumerated()), id: \.offset) { i, c in
                UndoableCard(model: model, card: c, target: i < a.aboveUndo.count ? a.aboveUndo[i] : nil).padding(.trailing, inSlip ? 0 : 28)
            }
            if a.bubble || !a.pictures.isEmpty {
                FerbRichBubble(copy: a.copy) {
                    let tail = a.gaps.map { (GapLines.label + " " + $0, true) }
                        + (a.note.map { [("Couldn't confirm: " + $0, true)] } ?? []) + a.lines.map { ($0, false) }
                    RichBlocksView(a.blocks, look: .onBlack, key: key, fold: .answer, more: L.s("show_all"), less: L.s("show_less"), tail: tail)
                    if !a.details.isEmpty {
                        // a white label with its chevron; it opens in place, the answer moving to make room (phonechat.answers)
                        Button { withAnimation(KitMotion.move) { details.toggle() } } label: {
                            HStack(spacing: 5) {
                                Text(L.s("answer_details"))
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                                    .rotationEffect(.degrees(details ? 180 : 0))
                            }
                            .font(PhoneInk.label.font).foregroundStyle(.white).frame(minHeight: 32)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if details { RichBlocksView(a.details, look: .onBlack, key: key + ":full").transition(.arrive) }
                    }
                    // the pictures FERB shows, under its words (e3 §10c, the redesign's re.given.phone "In FERB’s
                    // answer"): those the Mac holds; a picture of a window on the Mac stays out of screenshots; a
                    // one-time one the Mac no longer has is its place with FERB.app's line (ORCH-832), one that can't
                    // come here (the shared relay) is not drawn
                    ForEach(a.pictures) { p in
                        if let data = model.answerPictures[p.id] {
                            // a tap opens it in the chat's viewer, zoomable, grown out of it (the owner, 2026-12-05)
                            let from = "answer-picture:\(p.id)"
                            let open = { (id: String) in
                                origins?.tap(from)
                                model.view(.picture(id: id, name: p.name, window: p.window))
                            }
                            if p.window {
                                AnswerPictures([(p.id, data, p.name)], onTap: open).viewerOrigin(from, radius: PhoneRadius.chip).screenshotShielded()
                            } else {
                                AnswerPictures([(p.id, data, p.name)], onTap: open).viewerOrigin(from, radius: PhoneRadius.chip)
                            }
                            // ORCH-832: one-time (the Mac holds it only for now) until he keeps it; kept, the mark goes
                            if model.oneTimePictures.contains(p.id) {
                                HStack(spacing: 8) {
                                    Text(L.s("picture_one_time")).phone(.caption, PhoneTone.onFerbDim).lineLimit(1)
                                    Spacer(minLength: 0)
                                    MiniPill(L.s("picture_keep"),
                                             phase: model.keepingPictures.contains(p.id) ? .working(L.s("picture_keeping")) : .idle) {
                                        model.keepPicture(p.id)
                                    }
                                }
                            }
                        } else if model.picturesGone.contains(p.id) {
                            PictureGone().accessibilityIdentifier("picture-gone:\(p.id)")
                        }
                    }
                }
                .task(id: a.pictures.map(\.id)) { model.askPictures(a.pictures.map(\.id)) }
            }
            if !a.below.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(a.below.enumerated()), id: \.offset) { i, c in
                        if case let .secret(name, place, shownPlace) = c {
                            SecretRow(model: model, name: name, place: place, shownPlace: shownPlace)
                        } else {
                            UndoableCard(model: model, card: c, target: i < a.belowUndo.count ? a.belowUndo[i] : nil)
                        }
                    }
                }.padding(.trailing, inSlip ? 0 : 28)
            }
            UsedCapsules(model: model, key: key, used: a.used)
            if !a.sites.isEmpty && !inSlip {
                // a site opens the exact page FERB read when the Mac named it (e3 §9a `url`), else the site
                SitesChip(sites: a.sites, onOpen: { h in if let u = a.pageOf[h].flatMap(Present.webPage) ?? Present.siteLink(h) { openURL(u) } },
                          onAll: { model.show(.sites(row: key)) })
            }
            if !a.files.isEmpty {
                // the files FERB made on its own dark card, hairlines between them (phonechat.answers, Sites and files)
                FerbCard(padding: 12) {
                    VStack(spacing: 0) {
                        ForEach(Array(a.files.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1) }
                            if let taskId = c.taskId, let index = c.index {
                                TaskFileRow(model: model, line: c, taskId: taskId, index: index)
                            } else {
                                TaskFileLine(name: c.title, state: .onMac(c.detail ?? ""))
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.trailing, inSlip ? 0 : 28)
            }
            // what FERB offers to fix it (APP-1165), whatever the answer's status: buttons, never only words
            if let fix = a.fix { FixButtons(model: model, place: key, fix: fix).padding(.trailing, inSlip ? 0 : 28) }
        }
    }
}

/// A fix's buttons (APP-1165; the fix contract; Android's ui/Fix.kt), under what it fixes: each in FERB's own words, Try
/// again in the phone's, wrapping when they don't fit. The pressed one says it is working (its words and the spinner)
/// and the others wait for it (PHN-655, PHN-656); one that opened something on the Mac shows its tick a moment. Under
/// them, where they act: "Opens on your Mac", or that restarting FERB is done on the Mac (no button: the phone can't).
/// `place`: whose fix it is (one at a time per place); `look`: the first button's (white on FERB's dark in the chat,
/// black on a white card: `onPaper`).
struct FixButtons: View {
    @Bindable var model: AppModel
    let place: String
    let fix: FixShown
    var look: VerbLook = .main
    var second: VerbLook = .quiet
    var onPaper = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !fix.buttons.isEmpty {
                ReviewFlow(spacing: 8) {
                    ForEach(Array(fix.buttons.enumerated()), id: \.offset) { i, b in
                        VerbPill(b.words, look: i == 0 ? look : second, phase: model.fixPhase(place, i, b)) {
                            model.fix(b, at: place, index: i)
                        }
                        .accessibilityIdentifier("fix:\(place):\(i)")
                    }
                }
            }
            // on a white card the line is the card's grey words; in the chat, FERB's small status on its dark
            if let line = fix.line ?? (fix.onMac ? L.s("fix_on_mac") : nil) {
                if onPaper { Text(line).phone(.note, Ink.detail).fixedSize(horizontal: false, vertical: true) } else { StatusChip(line) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fix:\(place)")
    }
}

/// FERB's own message (FERB.app's NoticeView): a reminder's arrival is its one box; else its words in FERB's bubble with
/// the facts FERB remembered, the quotes with where they came from, and the page buttons.
struct NoticeRow: View {
    let key: String
    let text: String
    let quotes: [Quote]
    let ui: NoticeUi
    /// MEM-485: the day's note's Review (the list in a sheet); FERB.app's other pages the phone doesn't have (PHN-656).
    var onReview: (() -> Void)? = nil
    @Environment(\.inSlip) private var inSlip
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ui.above.enumerated()), id: \.offset) { _, c in
                // a reminder or timer going off is its one box (re.phone.notices)
                if case let .reminder(timer, title, _, due, _, _, _) = c {
                    ArrivalBox(kind: timer ? "Timer done" : "Reminder", title: title, when: due ?? "", timer: timer)
                        .padding(.trailing, inSlip ? 0 : 28)
                } else {
                    ResultCardView(c).padding(.trailing, inSlip ? 0 : 28)
                }
            }
            if !ui.boxSays {
                FerbRichBubble(copy: text) {
                    RichWords(richText(FerbDesign.RichBlock.plain(text), .onBlack), look: .onBlack, key: key)
                    ForEach(Array(ui.notes.enumerated()), id: \.offset) { _, c in ResultCardView(c) }
                    // Review is the white verb inside the note (re.phone.notices, The day's memory note)
                    if let label = ui.review {
                        VerbPill(label, look: .main, action: onReview).accessibilityIdentifier("review:open")
                    }
                    ForEach(Array(quotes.enumerated()), id: \.offset) { _, q in
                        NoticeQuoteView(words: q.text, origin: q.origin)
                    }
                }
            }
        }
    }
}

/// A saved secret the owner asked to see (kb GATE-634; FERB.app's SecretCardLive): Show asks the phone's own prompt,
/// then the Mac's signed `secrets.show`; the value shows 30 s in the draining ring with Copy and Hide, held only here
/// and dropped when it hides or the card leaves the screen. Copy puts it on the clipboard on this phone only, ending
/// after 30 s by itself.
struct SecretRow: View {
    @Bindable var model: AppModel
    let name: String
    let place: String
    let shownPlace: String?
    @State private var phase: SecretPhase = .kept
    @State private var copied = false

    var body: some View {
        // the ring drains smoothly while the value shows (the redesign's phonechat.secret); nothing ticks otherwise
        TimelineView(.animation(paused: !shownNow)) { context in
            SecretCardView(name: name, place: shownPlace, phase: phase, now: context.date, copied: copied,
                           bio: Words.bioName, bioSymbol: Words.bioSymbol, onShow: show, onCopy: copy, onHide: hide)
        }
        // copied: success (phonechat.feel)
        .sensoryFeedback(.success, trigger: copied) { old, new in !old && new }
        .task(id: phase) {
            guard case .shown(_, let until) = phase else { return }
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            if !Task.isCancelled { hide() }
        }
        .onDisappear(perform: hide)
    }

    private var shownNow: Bool {
        if case .shown = phase { return true }
        return false
    }

    private func show() {
        if case .asking = phase { return }
        phase = .asking
        let task = model.showSecret(place: place, name: name, shown: { value in
            copied = false
            phase = .shown(value: value, until: Date().addingTimeInterval(secretShowFor))
        }, failed: { why in
            phase = why.isEmpty ? .kept : .failed(why)
        })
        // a prompt closed (or no key) answers neither way: Show comes back as it was
        Task { await task.value; if case .asking = phase { phase = .kept } }
    }

    private func copy() {
        guard case .shown(let value, _) = phase else { return }
        UIPasteboard.general.setItems([["public.utf8-plain-text": value]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(secretShowFor)])
        copied = true
    }

    private func hide() {
        copied = false
        if case .shown = phase { phase = .kept }
    }
}
