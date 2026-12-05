import SwiftUI
import UniformTypeIdentifiers
import NotchCore
import FerbKit

/// FERB's one chat body: the transcript with its slips, the work row, the composer with its attachments and the
/// question docked on it (APP-1161), dictation, the attached-context list, Tasks and the activity feed. The notch and
/// the sticky window (APP-745) both show this view over the same NotchModel, so there is one conversation, never two;
/// only the host that holds the chat now mounts it (`NotchModel.chatInWindow`), so a draft, attachments and the
/// transcript's place move with it. Drawn with the design kit (T-1369): its type, fills, corners and motion.
struct ChatBodyView: View {
    @ObservedObject var model: NotchModel
    /// The notch animates content changes with its spring; the window cross-fades only when FERB is animating.
    var animates = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composerFocused: Bool
    /// The way back to the latest message (APP-1148): the transcript writes it, the chat's foot draws it.
    @StateObject private var foot = TranscriptFoot()
    /// The alert toast's height while one shows, and the gap kept above it: the chat's end keeps that room (APP-1152).
    @State private var toastHeight: CGFloat = 0
    /// FERB's panel holds the keyboard: the docked question's key hints are true only then. Held, never observed here:
    /// only the band redraws when it changes.
    @State private var panelKey = PanelKeyState()
    /// A long answer opened to read (re.thing.answers "Reading it").
    @ObservedObject private var reader = AnswerReader.shared
    static let toastGap: CGFloat = 4
    /// The greeting's room above an empty chat's composer (notch.chat.greeting: 44).
    static let greetingHeight: CGFloat = 44

    var body: some View {
        content
            .id(contentID)
            .transition(contentTransition)
            .animation(animates ? Motion.quick : nil, value: contentID)
            // a file opened in the chat: a rounded box over the chat's own frame, at whatever size the chat is, so the
            // notch or the sticky window never resizes for it (FileViewerSpot)
            .fileViewer(model.fileViewer)
            // while it is open the composer under it takes no typing; closed, the composer has the keys back as before
            .onReceive(model.fileViewer.$content.map { $0 != nil }.removeDuplicates().dropFirst()) { open in
                if open { composerFocused = false } else { focusInput() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if model.followsToday {
                    model.selectedDay = Calendar.current.startOfDay(for: Date())
                    model.onBackgroundChange?(true)
                }
            }
            .onAppear { focusInput() }
            .onChange(of: model.focusRequest) { _, _ in focusInput() }
            .onChange(of: model.session.draft) { _, _ in
                model.preservePasteProvenance()
                if model.expanded && composerFocused && (NSApp.keyWindow is NotchPanel || NSApp.keyWindow is ChatWindowPanel) {
                    model.onInteraction?()
                }
            }
            .onChange(of: model.composerHeight) { _, _ in model.composerChanged() }
            .onChange(of: model.bodyVisible) { _, visible in
                if !visible {
                    composerFocused = false
                    model.fileViewer.pause()           // the chat folded away: what plays in its box stops
                }
            }
            .panelIsKey(panelKey)
    }

    private func focusInput() {
        composerFocused = model.bodyVisible && !model.showingSources && (model.viewingToday || model.inTemporaryChat)
            && !model.showingActivity
            && model.canCompose && model.questionFocus == nil
    }

    private var contentID: String {
        if model.showingTasks { return "tasks" }
        if model.showingSources { return "sources" }
        if model.showingActivity { return "activity" }
        return model.session.phase == .listening && model.listeningPlace == .panel ? "listening" : "conversation"
    }

    private var contentTransition: AnyTransition {
        reduceMotion ? .opacity : .modifier(active: NotchContentTransition(progress: 0),
                                            identity: NotchContentTransition(progress: 1))
    }

    @ViewBuilder private var content: some View {
        if model.showingTasks { TaskListView(model: model) }
        else if model.showingSources { sources }
        else if model.showingActivity {
            VStack(spacing: Space.m) {
                ActivityFeed(session: model.session)
                HStack {
                    Button("Back", action: model.toggleActivity).buttonStyle(.ferb(.quiet, compact: true))
                    Spacer()
                    if model.session.phase == .working {
                        Button("Stop this task", action: model.stopWork).buttonStyle(.ferb(.regular, compact: true))
                    }
                }
            }
        } else {
            if model.session.phase == .listening && model.listeningPlace == .panel { listening }
            else { conversation }
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 9) {
            // The temporary chat's banner in the days' place: it shows on no day (TemporaryChatModel.swift); while it
            // starts or ends, the banner says so (notch.chat.temporary)
            if model.inTemporaryChat || model.temporaryToggling {
                // ending it asks first in the banner's place once it holds messages (APP-1168)
                if model.askingFirst == .endTemporary {
                    AskFirst(NotchAsk.endTemporary) { model.answerAsk($0) }
                } else if model.temporaryToggling {
                    HStack(spacing: 6) {
                        LiveLine(model.inTemporaryChat ? NotchModel.temporaryChatEnding : NotchModel.temporaryChatStarting,
                                 tone: .dim)
                        Spinner(size: 9, color: Tone.textDim)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Metric.controlCompact)
                } else {
                    TemporaryChatBanner()
                }
            } else { ChatDaysBar(model: model) }
            if let problem = model.temporaryProblem {
                Problem(problem, action: "Try again") { model.toggleTemporaryChat() }
            }
            if !model.viewingToday && !model.inTemporaryChat && !model.showingHistory {
                DayHeader(day: model.selectedDay, requests: model.historySummaries[model.shownDay]?.requests)
            }
            if let localSettingReply = model.localSettingReply {
                // A setting changed by asking (notch.chat.composer, "A setting changed"): said beside a green tick,
                // in FERB's own text view (APP-788)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Tick(size: 9, color: Lamp.green)
                    NativeMessageText(localSettingReply, size: Ink.caption.size, secondary: true)
                }
                .padding(.leading, Space.xs)
            }
            Group {
                if let reading = reader.reading {
                    // a long answer opened: the notch is a page to read, the chat one click away (re.thing.answers)
                    AnswerReaderView(answer: reading, model: model)
                        .frame(maxWidth: .infinity).frame(height: model.chatTranscriptHeight, alignment: .top)
                        .transition(.opacity)
                } else if model.showingHistory && !model.inTemporaryChat {
                    // History (re.notch.days): the days by what they came to, in the chat's own height
                    // the room the composer would take is the list's too: History draws no composer (re.notch.days)
                    HistoryList(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if model.showsTranscript {
                    // the open questions are on the composer (APP-1161), never in the transcript
                    ConversationTranscript(entries: model.visibleEntries, earlier: model.earlierEntries,
                                           questions: [], answers: model.viewingToday ? model.dockAnswers : [],
                                           memoryImport: model.inlineMemoryImport,
                                           model: model, foot: foot,
                                           footRoom: toastHeight > 0 ? toastHeight + Self.toastGap : 0)
                } else if model.shownDayLoading {
                    // its first page on its way: the shape of what is coming, in the chat's own height (APP-806,
                    // re.notch.days "Loading a day": never an empty sentence); any day opens as its conversation
                    DockBandReader(band: model.dockBand) {
                        VStack(alignment: .leading, spacing: Space.m) {
                            Spacer(minLength: 0)
                            DaySkeletons()
                        }
                        .frame(maxWidth: .infinity).frame(height: model.chatTranscriptHeight)
                    }
                    .accessibilityLabel("Loading messages")
                } else if model.connectionTroubleLine != nil && model.viewingToday && !model.inTemporaryChat
                            && !model.daemonLink.everConnected {
                    // FERB not there yet: the day's slips as their shapes, and the line under them (re.notch.trouble)
                    VStack(alignment: .leading, spacing: Space.m) {
                        Spacer(minLength: 0)
                        ConnectingSkeletons()
                    }
                    .frame(maxWidth: .infinity).frame(height: model.chatTranscriptHeight)
                } else if !model.viewingToday {
                    EmptyDayView(day: model.selectedDay)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // FERB's alerts float over the chat's foot as a toast (APP-1109) with room of their own (APP-1152): at the
            // end the newest lines rise above it as it comes. The way back to the latest message (APP-1148) is centred
            // just above the composer, and rises above the toast while one shows.
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    if model.showsTranscript { TranscriptFootControl(foot: foot) }
                    // the toast keeps its place laid out while hidden (it fades and slides); only a shown one lifts
                    // the control and takes room, as does what changed after an update (cards.update)
                    VStack(spacing: 0) {
                        if let note = model.updateNote {
                            UpdateNoteView(note: note) { model.updateNote = nil }
                                .padding(.horizontal, 2).padding(.bottom, 6)
                                .transition(.asymmetric(
                                    insertion: .modifier(active: Arrives(shown: false, rise: 14),
                                                         identity: Arrives(shown: true)),
                                    removal: .opacity.combined(with: .offset(y: 8))))
                        }
                        AlertToastView(model: model)
                            .frame(height: model.alerts.isEmpty ? 0 : nil, alignment: .bottom)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { toastHeight = $0 }
                }
                // the chat makes room for it with the list's own spring (cards.toast)
                .animation(Motion.move, value: model.alerts.isEmpty)
                .animation(model.updateNote == nil ? Motion.exit : Motion.move, value: model.updateNote)
            }
            if model.promptError == NotchModel.receiveFailed {
                // a dropped file FERB couldn't get: said in red where it happened, with the way out (notch.chat.composer
                // "Couldn’t attach", the kit's Problem)
                Problem(NotchModel.receiveFailed, action: "Choose a file…") { model.promptError = nil; model.chooseFiles() }
                    .transition(.arrive)
            } else if let error = model.promptError {
                // what couldn't be confirmed or saved, said where it was sent, in quiet amber (re.notch.trouble), with
                // the buttons that fix it beside it (APP-1165)
                HStack(alignment: .center, spacing: Space.s) {
                    NativeMessageText(error, size: Ink.note.size, color: Palette.amberText)
                    PromptFixRow(model: model)
                }
                .padding(.horizontal, Space.xs)
            }
            if let line = model.introLine {
                // The tour goes on in the open chat (its preview, its controls): FERB's line above the composer.
                IntroNarrationView(line: line, cameraSpace: 0, act: model.introActions,
                                   inset: IntroNarrationView.chatInset,
                                   typed: $model.introTyped, voice: model.voiceSignal)
                    .background(Tone.fill1, in: Radius.shape(Radius.surface))
            }
            if model.showsInsomniaLine { InsomniaLineView(model: model) }
            if model.showsWorkRow { WorkRowView(model: model) }
            if !model.showingHistory || model.inTemporaryChat { ConnectionLine(model: model) }
            if model.showingHistory && !model.inTemporaryChat {
                EmptyView()                              // History draws no composer (re.notch.days)
            } else if model.viewingToday || model.inTemporaryChat { composer.disabled(!model.canCompose) }
            else if !model.showsTranscript && !model.shownDayLoading {
                // a day with nothing said (notch.chat.greeting)
                Button("Continue in Today") { model.selectDay(Date()) }
                    .buttonStyle(.ferb(.regular)).frame(maxWidth: .infinity)
            } else {
                HStack(spacing: Space.s) {
                    Spacer()
                    Button("Continue in Today") { model.selectDay(Date()) }.buttonStyle(.ferb(.regular))
                }
            }
        }
    }

    /// The composer (APP-572, notch.chat.composer): the greeting above an empty chat, and the one place to type. While
    /// a question waits it docks on the composer (APP-1161): its band on top, the composer's own field under it.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !model.showsTranscript && model.inTemporaryChat {
                // the empty temporary chat says how it ends, in the greeting's place
                Text(NotchModel.temporaryChatEmpty)
                    .ink(.note, .dim).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Self.greetingHeight)
            } else if !model.showsTranscript {
                Text("Go ahead. I’m here.").ink(.heading, weight: .medium, .dim)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.greetingHeight)
            }
            // The band of a docked question above the composer's field, one rounded surface: the field stays in the
            // same place whether a question is docked or not, so its text view (caret, input method, keyboard) is never
            // rebuilt as a question comes and goes
            VStack(alignment: .leading, spacing: 0) {
                if let question = model.dockedQuestion {
                    QuestionDockBand(model: model, question: question, panelKey: panelKey)
                } else if let screen = model.screenInUse {
                    // re.ask.screen "Using your screen": not amber, nothing is asked
                    ScreenInUseBand(model: model, screen: screen)
                    Hairline()
                } else if let gone = model.dockLetGo {
                    // re.ask.yes-no "No longer needed": the band lets go of its amber, says why, then folds by itself
                    QuestionLetGoBand(model: model, letGo: gone)
                    Hairline()
                }
                // a question answered only with its buttons (a check-in) shows no field under it (re.ask.checks
                // "Keep going?"); the field stays mounted, folded, so its keys (Return, a typed word) still work and
                // it opens again with the first letter typed
                composerBox(docked: model.dockedQuestion != nil || model.dockLetGo != nil || model.screenInUse != nil)
                    .frame(height: model.dockHidesField ? 0 : nil, alignment: .top)
                    .opacity(model.dockHidesField ? 0 : 1)
                    .clipped()
                    .accessibilityHidden(model.dockHidesField)
            }
            .clipShape(Radius.shape(Radius.surface))
            .ferbGlass(in: Radius.shape(Radius.surface))
            .animation(Motion.move, value: model.dockState)
            .animation(Motion.move, value: model.dockedQuestion?.id)
            .animation(Motion.enter, value: model.dockLetGo)
        }
    }

    /// The field with everything it can hold: the quote being replied to, files and held pastes, and the paperclip,
    /// microphone and Send in one slot that swaps in place. `docked`: under a question's band, which draws the
    /// surface around both.
    private func composerBox(docked: Bool) -> some View {
        VStack(spacing: 0) {
            // the message he is replying to (a quote), until he sends, presses Esc or its ✕
            if let quote = model.shownComposerQuote {
                ComposerQuoteLine(quote: quote, model: model)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
            if !model.session.attachments.isEmpty || !model.heldPastes.isEmpty || !model.receivingFiles.isEmpty {
                attachedContext
            }
            if model.dictatingInComposer {
                dictatingField
            } else {
                typingField
            }
        }
        // APP-504: in with a small bounce, out critically damped; Reduce Motion cross-fades
        .animation(reduceMotion ? .easeOut(duration: 0.15)
                   : .spring(duration: 0.35, bounce: model.shownComposerQuote == nil ? 0 : 0.15),
                   value: model.shownComposerQuote)
        // under a question's band the field is the band's quiet ground; alone it brightens a step while it has the
        // keyboard. Only the fill changes, never the views around the field (APP-896)
        .background { if docked { Tone.fill1 } }
        .overlay {
            if !docked {
                Radius.shape(Radius.surface).fill(composerFocused ? Tone.fill2 : Tone.fill1).allowsHitTesting(false)
            } else if composerFocused && model.dockedQuestion != nil {
                // under a question, the owner's blue ring marks where his words go (re.ask.typed "Typing")
                Radius.shape(Radius.surface - 2).strokeBorder(Lamp.blue.opacity(0.7), lineWidth: 1.5).padding(1)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.hover, value: composerFocused)
    }

    /// The field while the owner dictates into it (voice.places; VOICE.md): the words fill it, the newest white, and
    /// Silk lies on its bottom edge behind them, rising from the middle, at 85% so the words stay the brightest thing
    /// in it; the microphone is filled ivory and finishes the dictation. A click on the words goes back to typing.
    private var dictatingField: some View {
        HStack(alignment: .center, spacing: Space.s) {
            // finishing: the words, then a spinner after them (notch.chat.composer, "Finishing"); until the
            // microphone's first sound, that it is getting ready (notch.chat.composer, Mic getting ready)
            HStack(spacing: Space.s) {
                if !model.voiceReady && model.heardWords.isEmpty {
                    LiveLine("Getting the microphone ready", tone: .faint)
                } else {
                    HeardText(words: model.heardWords, lines: 1)
                }
                if model.voiceFinishing { Spinner(size: 9, color: Tone.textDim).transition(.opacity) }
            }
            .padding(.leading, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { model.edit() }
            .accessibilityHint("Type instead")
            // the microphone in amber finishes the dictation; while the last words are written it stays, faded
            IconButton("mic.fill", label: model.voiceFinishing ? "Finishing" : "Finish dictation · release ⌘⌥",
                       filled: true, tint: Lamp.amber, action: model.finishVoice)
                .opacity(model.voiceFinishing ? 0.5 : 1)
                .disabled(model.voiceFinishing)
                .padding(.bottom, 1)
                .animation(Motion.quick, value: model.voiceFinishing)
        }
        .padding(.horizontal, 6)
        .frame(height: model.composerHeight - 6)
        .frame(minHeight: 36)
        .background(alignment: .bottom) {
            // taller and unclipped, its light thinning away above the field rather than stopping at the field's edge
            // (owner 2026-12-05: "expand the silk upwards more and remove the border", APP-1230)
            ListeningSilk(listening: model.voiceSignal, height: 30, anchor: .bottom)
                .padding(.horizontal, 8)
                .opacity(0.85)
        }
    }

    private var typingField: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 2) {
                IconButton("paperclip", label: "Attach files", size: 24, action: model.chooseFiles)
                    .padding(.bottom, 3)
                ChatInput(model: model)
                    .frame(maxWidth: .infinity)
                    .frame(height: model.composerHeight - 6)
                    .overlay(alignment: .topLeading) {
                        if model.session.draft.isEmpty {
                            Text(model.composerPlaceholder).ink(.body, .faint)
                                .padding(.top, 6).allowsHitTesting(false)
                                .lineLimit(1)
                        }
                    }
                ZStack {
                    if model.dockSendingWords {
                        // a typed answer on its way: the send key is its own progress (re.ask.typed "Sending")
                        Spinner(size: 11, color: Tone.text)
                            .frame(width: 24, height: 24)
                            .background(Tone.text.opacity(0.17), in: Circle())
                            .accessibilityLabel("Sending")
                            .transition(.swap)
                    } else if model.canSend {
                        IconButton("arrow.up", label: "Send · Return. New line · Shift-Return", filled: true,
                                   tint: Tone.text, action: model.startWork)
                            .accessibilityLabel("Submit request")
                            .transition(.swap)
                    } else {
                        IconButton("mic", label: "Dictate · hold right ⌘ and ⌥", action: model.startDictation)
                            .accessibilityLabel("Start dictation")
                            .transition(.swap)
                    }
                }
                .padding(.bottom, 3)
                .animation(Motion.quick, value: model.canSend)
                .animation(Motion.quick, value: model.dockSendingWords)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 36)
        }
    }

    private var attachedContext: some View {
        VStack(spacing: 0) {
            // a long paste he clicked, open above the row to read and edit before sending (re.given.open, APP-1143); a
            // file opens in the viewer's box over the chat and a link in the browser, as once sent
            if let shown = model.shownHeldPaste {
                ShownPasteView(paste: shown, model: model)
            }
            // what he gave, as the things they are: one row of 52-point things (re.given, re.given.many)
            ComposerThingRow(model: model)
                .padding(.horizontal, Space.s)
                .frame(height: NotchModel.thingRowHeight)
        }
        .frame(height: model.attachmentStripHeight)
    }

    /// The listening panel (cards.voice, voice.notch; VOICE.md): the voice as Silk across the panel, drawn from the
    /// microphone and still in silence; "Getting the microphone ready" until its first sound; the words so far under it,
    /// the newest white (a long dictation drops its start, never its end); the held keys as keys; Type instead, and Done,
    /// which becomes its own progress while the last words are written. If listening couldn't go on, the panel says why
    /// in red with the way on.
    private var listening: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let problem = model.voiceProblem {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(problem.text).ink(.body, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Space.s) {
                        if problem.opensSettings {
                            Button("Open Settings") {
                                if let url = problem.settingsAddress { NSWorkspace.shared.open(url) }
                            }
                            .buttonStyle(.ferb(.primary, compact: true))
                        } else {
                            Button("Try again") { model.retryVoice() }.buttonStyle(.ferb(.primary, compact: true))
                        }
                        Button { model.edit() } label: { Label("Type instead", systemImage: "keyboard") }
                            .buttonStyle(.ferb(.quiet, compact: true))
                    }
                }
                .transition(.arrive)
            } else {
                ListeningSilk(listening: model.voiceSignal, height: 46)
                    .padding(.horizontal, 34)
                    .opacity(!model.voiceReady ? 0.4 : model.voiceFinishing ? 0.5 : 1)
                    .animation(Motion.quick, value: model.voiceFinishing)
                    .animation(Motion.quick, value: model.voiceReady)
                if model.voiceReady {
                    HeardText(words: model.heardWords)
                } else {
                    LiveLine("Getting the microphone ready", tone: .dim)
                        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                }
                HStack(spacing: Space.s) {
                    if model.voiceIsHeld {
                        HStack(spacing: Space.xs) {
                            Text("Release").ink(.caption, .faint)
                            Keycap("⌘"); Keycap("⌥")
                            Text("to finish").ink(.caption, .faint)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { model.edit() } label: { Label("Type instead", systemImage: "keyboard") }
                        .buttonStyle(.ferb(.quiet, compact: true))
                        .opacity(model.voiceFinishing ? 0.4 : 1)
                    ActionButton("Done", phase: model.voiceFinishing ? .working("Finishing") : .idle, rank: .primary,
                                 compact: true, action: model.finishVoice)
                        .accessibilityLabel("Finish dictation")
                }
            }
        }
        .padding(.vertical, Space.xs)
        .animation(Motion.move, value: model.voiceProblem)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                SectionCaption(text: "Attached context")
                Spacer()
                Button("Done", action: model.toggleSources).buttonStyle(.ferb(.quiet, compact: true))
            }
            ScrollView {
                VStack(spacing: Space.s) {
                    ForEach(model.session.attachments, id: \.self) { url in
                        HStack(spacing: Space.s) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().scaledToFit().frame(width: 20, height: 24)
                            Text(url.lastPathComponent).ink(.note).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            IconButton("xmark", label: "Remove \(url.lastPathComponent)", size: 22) {
                                model.removeAttachment(url)
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Add files…", action: model.chooseFiles).buttonStyle(.ferb(.regular, compact: true))
                Spacer()
                Text("Files are shared when you submit").ink(.micro, .faint)
            }
        }
    }
}

/// The composer's own surface (APP-785: the even heavy smear behind it, with the kit's fill on it, one step lighter
/// while it has the keyboard). Under a question's band the dock draws it.
/// The work row under the chat (re.notch.watch): "N active tasks", the round pictures and View tasks; no time
/// (APP-1156, APP-1158). The spinner turns only while work runs; a loop kept between its rounds is standing work (L31);
/// a paused task is counted apart, with the pause mark when nothing runs (APP-901).
struct WorkRowView: View {
    @ObservedObject var model: NotchModel
    /// A task's round picture drawn as under the pointer (the shot tests).
    var pointing: String? = nil
    /// A task's short view drawn open (the shot tests).
    var opened: String? = nil

    var body: some View {
        // re.notch.watch's WorkLine: [the pause glyph whenever a task is paused, else the spinner] its words, then at the
        // right the round pictures, "+N" and View tasks
        HStack(spacing: Space.s) {
            if model.pausedTaskCount > 0 { PausedGlyph(size: 13) }
            else if model.hasRunningWork { Spinner(size: 11, color: Tone.textDim) }
            Text(model.workRowText).ink(.caption, .dim).lineLimit(1)
            Spacer(minLength: 0)
            if model.hasRunningWork || model.pausedTaskCount > 0 { TaskActivityBubble(model: model, pointing: pointing, opened: opened) }
            Button("View tasks", action: model.toggleTasks).buttonStyle(.ferb(.quiet, compact: true))
        }
        .padding(.horizontal, Space.xs)
    }
}

/// FERB's alerts as a toast over the chat's foot (APP-1105, APP-1152; cards.toast): the newest one rises in with the
/// kit's arrival and leaves faster than it came; its lamp says the kind (cards.toast.kinds), then its words, "N alerts"
/// and × on its first line. It leaves by itself after six seconds in front of the owner (put away on every device)
/// unless it needs him, and waits while the pointer is on it or the stack is open. "N alerts" opens the stack: the
/// newest on top, the older ones under it between hairlines, the count reading "Fewer" (APP-1192).
struct AlertToastView: View {
    @ObservedObject var model: NotchModel
    @State private var hovering = false

    var body: some View {
        let alerts = model.alerts
        ZStack(alignment: .bottom) {
            if !alerts.isEmpty {
                stack(alerts)
                    .transition(.asymmetric(
                        insertion: .modifier(active: Arrives(shown: false, rise: 14), identity: Arrives(shown: true)),
                        removal: .opacity.combined(with: .offset(y: 8))))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 2).padding(.bottom, 6)
        .ferbHover(label: "toast") { hovering = $0 }
        .allowsHitTesting(!alerts.isEmpty)
        // it rises with the kit's move and leaves faster than it came
        .animation(alerts.isEmpty ? Motion.exit : Motion.move, value: alerts.isEmpty)
        .task(id: lapseKey) {
            guard let id = OwnerAlerts.toast(alerts)?.id, model.bodyVisible, !model.alertsExpanded, !hovering else { return }
            do { try await Task.sleep(for: .seconds(OwnerAlerts.toastSeconds)) } catch { return }
            model.alertToastLapsed(id)
        }
    }

    private var lapseKey: String {
        "\(OwnerAlerts.toast(model.alerts)?.id ?? "")|\(model.bodyVisible)|\(model.alertsExpanded)|\(hovering)"
    }

    private func stack(_ alerts: [OwnerAlert]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.alertsExpanded {
                let newestFirst = Array(alerts.reversed())
                ForEach(Array(newestFirst.enumerated()), id: \.element.id) { index, alert in
                    if index > 0 { Hairline().padding(.leading, Space.xl) }
                    row(alert, lines: 4, top: index == 0, count: alerts.count)
                        .transition(.arrive)
                }
            } else if let newest = OwnerAlerts.toast(alerts) {
                row(newest, lines: 3, top: true, count: alerts.count)
            }
        }
        .padding(.vertical, Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.floating, in: Radius.shape(Radius.surface))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .animation(Motion.move, value: model.alertsExpanded)
        .animation(Motion.move, value: alerts)
    }

    private static func lamp(_ alert: OwnerAlert) -> Color {
        switch OwnerAlerts.kind(alert) {
        case .warning: return Lamp.amber
        case .news: return Lamp.blue
        case .couldnt: return Lamp.red
        }
    }

    private func hasButton(_ alert: OwnerAlert) -> Bool {
        alert.card?.page == "phone" || model.alertFixes[alert.id] != nil
    }

    /// One alert: the lamp, its words (a button under them when it has one), then on the top row the count (with more
    /// waiting) and the one ×.
    private func row(_ alert: OwnerAlert, lines: Int, top: Bool, count: Int) -> some View {
        let button = hasButton(alert)
        return HStack(alignment: button ? .top : .center, spacing: Space.s) {
            LampDot(Self.lamp(alert), size: 7, glow: true)
                .padding(.top, button ? 6 : 0)
            VStack(alignment: .leading, spacing: Space.s) {
                Text(alert.text)
                    .ink(.note)
                    .lineLimit(lines).truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(alert.text).textSelection(.enabled)
                // the way on sits under the words, so a long alert keeps all of them
                if alert.card?.page == "phone" {
                    Button(alert.card?.line ?? PhoneWords.openPhoneSettings) { model.onOpenPhone?() }
                        .buttonStyle(.ferb(.regular, compact: true))
                }
                if let fix = model.alertFixes[alert.id] {
                    // a problem In place found, with In place's own button (APP-1173)
                    Button(fix.label) { fix.run() }.buttonStyle(.ferb(.regular, compact: true))
                }
            }
            .padding(.vertical, button ? 2 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            if top && count > 1 {
                AlertCountChip(open: model.alertsExpanded, count: count) { model.alertsExpanded.toggle() }
            }
            if top {
                IconButton("xmark", label: "Dismiss", size: 20) { model.dismissAlert(alert.id) }
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
    }
}

/// The toast's count: "N alerts" with the checklist's chevron (right, turning down as the stack opens), "Fewer" while
/// open; it brightens under the pointer with the hand, as every button does (cards.toast).
private struct AlertCountChip: View {
    let open: Bool
    let count: Int
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Text(open ? "Fewer" : "\(count) alerts").monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .font(.system(size: Ink.micro.size, weight: .medium))
            .foregroundStyle(hovered ? Tone.text : Tone.textDim)
            .padding(.horizontal, Space.s)
            .frame(minHeight: 20)
            .background(hovered ? Tone.fill2 : Tone.fill1, in: Capsule())
            .contentShape(Capsule())
            .animation(Motion.hover, value: hovered)
        }
        .buttonStyle(.plain)
        .ferbHover(pointing: true, label: "button") { hovered = $0 }
        .accessibilityLabel(open ? "Show fewer alerts" : "Show all \(count) alerts")
    }
}

/// Insomnia mode is on (APP-980; cards.insomnia, "Line in the notch"): the daemon's line and the owner's End, as the
/// work row is drawn.
struct InsomniaLineView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        // End while a task runs asks first, in the line's place (APP-1168)
        if model.askingFirst == .endInsomnia {
            AskFirst(NotchAsk.endInsomnia) { model.answerAsk($0) }
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: Space.s) {
            // the mode named by its glyph (cards.insomnia, "Line in the notch")
            Image(systemName: "lock.display").font(.system(size: Ink.caption.size, weight: .semibold))
                .foregroundStyle(Tone.textDim)
            Text(model.insomniaLine).ink(.caption, .dim)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Space.xs)
            if model.insomniaAsksOK {       // APP-1162: macOS waits for his OK to FERB's helper
                Button(InsomniaWords.openLoginItems, action: model.openLoginItemsForInsomnia)
                    .buttonStyle(.ferb(.quiet, compact: true))
            }
            ActionButton(InsomniaWords.end, phase: model.insomniaEnding ? .working("Ending") : .idle, rank: .quiet,
                         compact: true, action: model.askEndInsomnia)
        }
        .padding(.leading, Space.xs)
    }
}

/// What the notch asks before something hard to undo the owner pressed (APP-1168), with its words.
enum NotchAsk: Equatable {
    case endTemporary
    case endInsomnia

    var question: String {
        switch self {
        case .endTemporary: return "End this temporary chat? Its messages won’t be kept."
        case .endInsomnia: return "Turn off Keep my Mac working? A task is still running, and it can’t go on while your Mac sleeps."
        }
    }
    var keep: String {
        switch self {
        case .endTemporary: return "Keep chatting"
        case .endInsomnia: return "Keep it on"
        }
    }
    var act: String {
        switch self {
        case .endTemporary: return "End chat"
        case .endInsomnia: return "Turn off"
        }
    }
}

/// The notch's question before something hard to undo (the owner, 2026-12-03, APP-1168), in place of the line it is
/// about: the kit's ConfirmSheet made to fit the notch, as the memory card's Forget asks. What goes in a line or two; the
/// safe answer first, the act second and red; no key answers it.
struct AskFirst: View {
    let ask: NotchAsk
    let answer: (Bool) -> Void

    init(_ ask: NotchAsk, answer: @escaping (Bool) -> Void) {
        self.ask = ask
        self.answer = answer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ask.question).ink(.label).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(ask.keep) { answer(false) }.buttonStyle(.ferb(.regular, compact: true))
                Button(ask.act) { answer(true) }.buttonStyle(.ferb(.destructive, compact: true))
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .transition(.opacity)
    }
}

/// "ferb." with its lamp (APP-564; the kit's Wordmark), the header's title in the notch and in the window: the lamp
/// breathes amber while FERB works, holds amber while it needs the owner, green when done.
struct ChatTitle: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        Wordmark(mood: mood, size: 14)
            .accessibilityLabel("FERB")
            .accessibilityValue(statusLabel)
            .help(statusLabel)
    }

    /// FERB's state while the notch is open (notch.shell): amber working or asking, green done. The closed marker's
    /// acknowledged phase (`indicatorPhase`) is ready whenever the notch is open, so the live phase is read here.
    private var mood: Mood {
        switch model.hasRunningWork ? .working : model.displayPhase {
        case .working: return .working
        case .attention: return .asks
        case .result: return .done
        case .listening: return .listening
        default: return .ready
        }
    }

    private var statusLabel: String {
        switch model.displayPhase {
        case .ready: return "Ready"
        case .draft: return "Ready to submit"
        case .listening: return "Listening"
        case .working: return "Working"
        case .attention: return "Needs attention"
        case .result: return "Done"
        case .stopped: return "Stopped"
        }
    }
}

private struct ChatInWindowHostKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The view is shown by the sticky window, not the notch (APP-745).
    var chatInWindowHost: Bool {
        get { self[ChatInWindowHostKey.self] }
        set { self[ChatInWindowHostKey.self] = newValue }
    }
}
