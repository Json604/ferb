import SwiftUI
import NotchCore
import FerbKit

/// One open question as the band on the composer (APP-1161, re.ask.*: questions are answered where the owner types,
/// superseding APP-581's inline cards and APP-300's question in its row). Every line the daemon sends, in the shared
/// order (kb PHN-855, `cardLines`): who asks (GATE-566), the task's title when no slip above names it, "from the task",
/// the question with its basis behind the info icon (T-1346), the task's reason, the payment page, FERB's line on why
/// it asks, the exact thing in its well (GATE-513), the evidence, the answers with their keys (`QuestionDock`: Esc is
/// the safe answer, Return only a routine question's first, never a hard-to-undo one; shown only while FERB's panel
/// has the keyboard), the note under them (a terminal's: GATE-585), and a hidden input's own sealed field. The
/// composer under the band is the field for words (QuestionDockBand, ChatBody); a hidden value is typed only in the sealed
/// field, which takes the keyboard only on the owner's click (APP-581). Hidden values live only in this field and the
/// one answer RPC, never in NotchSession or task history. `inRow` is kept for the views that still ask for it: the
/// band is the same everywhere.
struct ApprovalView: View {
    @ObservedObject var model: NotchModel
    let approval: DaemonApproval
    var inRow = false
    /// FERB's panel holds the keyboard: the answers' key hints are true only then.
    var panelKey = false
    @State private var answer = ""
    @FocusState private var inputFocused: Bool
    @State private var evidenceOpen = false

    /// This question's own answer is on its way: only its own controls wait (another open question stays answerable).
    private var sending: Bool { model.isSending(approval) }

    /// The card's lines (kb PHN-855): what it shows and in which order, the same lines both phones draw. The task's
    /// title shows only when no slip in the shown chat names the task (the slip above carries it).
    private var parts: [CardPart] {
        CardPart.of(approval.cardLines(context: inRow || slipAbove ? nil : model.questionContext(approval), inRow: false))
    }

    private var slipAbove: Bool {
        guard let task = approval.taskID, !task.isEmpty else { return false }
        return model.shownArchive.turns.contains { $0.backendTaskID == task }
    }

    /// Answering by voice (re.ask.voice): what the owner is saying while he holds the keys, on the docked question.
    private var heard: String? {
        guard model.dictatingInComposer, model.dockedQuestion?.id == approval.id, !approval.isSecret else { return nil }
        let words = model.voiceTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : words
    }

    /// The answer his words name, lit before he lets go.
    private var heardAnswer: Int? { heard.flatMap { QuestionDock.voiceAnswer(approval, heard: $0) } }

    /// The line under the answers while he speaks: what letting go will do.
    private var voiceLine: String? {
        guard heard != nil, !approval.options.isEmpty else { return nil }
        if QuestionDock.hard(approval) {
            // voice never answers what can't be undone: the answer takes a click, his words stay
            let label = approval.optionLabel(0)
            let act = approval.progressLabel(0).map { "\($0) needs" } ?? "This needs"
            return "\(act) a click on \(label). Your words stay here."
        }
        if let index = heardAnswer { return "Let go to answer “\(approval.optionLabel(index))”." }
        return QuestionDock.takesWords(approval) ? "Let go to send this instead of an answer." : nil
    }

    /// The first part that answers (the buttons, the sealed field): the band's problem line stands above it.
    private var firstAnswerPart: Int? {
        parts.first { if case .line = $0 { return false } else { return true } }?.id
    }

    /// An answer that didn't reach FERB (with Try again), or the page's own refusal of a code (QU-G21).
    @ViewBuilder private var problem: some View {
        if let problem = model.dockProblems[approval.id] {
            Problem(problem.words, action: problem.retry == nil ? nil : "Try again") { model.retryDock(approval) }
                .transition(.arrive)
        } else if let again = approval.askedAgainLine {
            Problem(again).transition(.arrive)
        }
    }

    /// The phone can answer it too, said where it matters (re.ask.code, QU-G22): when a phone is paired (e2 §3.13: a
    /// paired phone is offered every kind, so the lab's "Only on this Mac" line is never drawn).
    @ViewBuilder private var phoneLine: some View {
        if approval.isSecret, approval.askedAgainLine == nil, model.dockProblems[approval.id] == nil, model.phonePaired {
            Text("Your phone can answer this too.").ink(.caption, .faint)
        }
    }

    /// The owner is typing words that will go to this question (or his own message over it).
    private var typing: Bool { !model.session.draft.isEmpty && model.dockedQuestion?.id == approval.id }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(parts) { part in
                // what didn't reach FERB, or a page's refusal, said right above where it is answered (re.ask.*)
                if part.id == firstAnswerPart { problem }
                draw(part)
            }
            if firstAnswerPart == nil { problem }
            phoneLine
            if let line = voiceLine {
                Text(line).ink(.caption, .dim).fixedSize(horizontal: false, vertical: true).transition(.arrive)
            } else if typing && model.dockState.mode == .open && QuestionDock.takesWords(approval) {
                Text("Return sends your words instead of an answer.").ink(.caption, .faint).transition(.arrive)
            } else if model.dockState.mode == .overDraft && model.dockedQuestion?.id == approval.id {
                Text("Return still sends your message. The buttons answer FERB.").ink(.caption, .faint)
                    .transition(.arrive)
            }
        }
        .animation(Motion.move, value: typing)
        .animation(Motion.quick, value: heardAnswer)
        .animation(Motion.move, value: model.dockProblems[approval.id])
        // Its sealed field takes keyboard focus only when the owner asks; a question arriving never moves focus. Once
        // asked, a panel focus request returns focus here rather than to the composer, until the field loses it.
        .onChange(of: model.questionFocus) { _, _ in takeRequestedFocus() }
        .onChange(of: model.focusRequest) { _, _ in takeRequestedFocus() }
        .onAppear(perform: takeRequestedFocus)
        .onChange(of: inputFocused) { _, focused in
            if !focused, model.questionFocus?.id == approval.id { model.questionFocus = nil }
        }
        .onChange(of: approval.id) { _, _ in answer = "" }
        .onChange(of: model.bodyVisible) { _, visible in if !visible { answer = ""; inputFocused = false } }
        .onDisappear {
            answer = ""
            if model.questionFocus?.id == approval.id { model.questionFocus = nil }
        }
    }

    /// One part of the band (the lines only decide which and in what order).
    @ViewBuilder private func draw(_ part: CardPart) -> some View {
        switch part {
        case .line(let line, _):
            draw(line)
        case .options(let labels, _):
            answers(labels)
        case .buttons(let decline, let send, _):
            if approval.capability == MemoryReview.capability {
                EmptyView()                          // the list's own Keep N / Keep none answer it (re.ask.review)
            } else if approval.isSecret {
                sealed(decline: decline, send: send)
            } else if let decline {
                // a typed question with no choices: Skip (its safe answer, Esc), the words go from the composer
                HStack(spacing: Space.s) {
                    DockAnswerButton(title: decline, key: model.dockKeyForDecline(approval, panelKey: panelKey),
                                     sending: sending && model.dockPressed[approval.id] == -1) {
                        model.dockPressed[approval.id] = -1
                        model.declineApproval(approval)
                    }
                    .disabled(sending)
                    Spacer(minLength: 0)
                }
                .padding(.top, Space.xxs)
            }
        }
    }

    @ViewBuilder private func draw(_ line: QuestionLine) -> some View {
        switch line.role {
        case .header:
            // GATE-566: the header the daemon sends by the question's structure
            HStack(spacing: Space.s) {
                Text(line.text).ink(.caption, weight: .medium, color: Lamp.amber).lineLimit(1)
                Spacer(minLength: 0)
                if model.dockedQuestion?.id == approval.id, let position = model.dockPosition {
                    QueueStepper(at: position.at, of: position.of) { model.stepDock($0) }
                }
            }
            .frame(minHeight: 16)
        case .context:
            Text(line.text).ink(.caption, .faint).lineLimit(2)
                .help("Task " + (approval.taskID ?? ""))
        case .fromTask:                              // D33, GATE-225: a task's question, tagged by structure
            Tag(line.text).accessibilityLabel("Question from the task")
        case .question:
            if approval.plainText {                  // FERB's own question: verbatim, never Markdown (D31)
                // GATE-513 (refining GATE-225): one question in plain words, why FERB asks under it, and the exact
                // thing approved in its own well. A long question or exact part (a command, rule 6) stays fully
                // shown in a capped-height block that scrolls, never behind a click.
                withBasis { ApprovalText(text: line.text, size: Ink.strong.size, bold: true) }
            } else {
                withBasis { StrongMarkdown(text: line.text) }
            }
        case .basis:
            EmptyView()                              // behind the info icon beside the question (withBasis)
        case .why:
            // The task's reason, its own words, as one small line right under the question (GATE-225; owner
            // 2026-11-27, T-1346: "the AI's reason is the best adn easy to undersatnd", so it comes first). Chat text
            // draws through FERB's own text view (APP-788); the lead marks it as the task's words (GATE-566).
            // re.ask.yes-no: a task's own question says its why plainly; FERB's checks keep "The task's reason:"
            // the lab's curly apostrophe; the shared card-lines fixture keeps its straight one
            NativeMessageText(approval.fromTask ? (approval.why ?? line.text)
                                  : line.text.replacingOccurrences(of: "The task's ", with: "The task’s "),
                              size: Ink.note.size, secondary: true)
        case .picture:                               // GATE-579: the payment page, once
            if approval.thing == nil {
                // re.ask.exact: a small picture that opens larger in place, never a page-wide one (APP-1192)
                QuestionPicture(model: model, approval: approval)
            }                                        // else beside the receipt, in its well (ExactThingView)
        case .review:
            // MEM-460: FERB's review of what an import brought in: its list, answered item by item here
            VStack(alignment: .leading, spacing: Space.s) {
                if approval.why == nil, !model.memoryReview.review.hint.isEmpty {
                    Text(model.memoryReview.review.hint).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                }
                MemoryReviewList(model: model.memoryReview, keys: panelKey && model.dockKeysShown(approval))
            }
        case .detail:
            if approval.plainText {
                ApprovalText(text: line.text, size: Ink.note.size, secondary: true)
            } else {
                // ORCH-623: what a plan's question is about (the checked answers of the steps before it), whole,
                // under it, as the answers themselves read
                MarkdownContent(line.text, size: Ink.note.size).equatable()
            }
        case .exact:
            // the exact thing drawn as what it is when the daemon says what it is (re.ask.exact, APP-1192);
            // else the words to the letter in the well (GATE-513)
            if let thing = approval.thing {
                ExactThingView(thing: thing, picture: approval.hasPicture
                                   ? AnyView(PaymentThumb(model: model, pictures: model.paymentPictures, approval: approval))
                                   : nil,
                               pictureProblem: approval.pictureProblem,
                               pictureMark: approval.hasPicture
                                   ? AnyView(QuestionPictureMark(pictures: model.paymentPictures, approval: approval, inWell: true))
                                   : nil)
            } else {
                ExactBox(text: line.text)
            }
        case .evidence:
            evidence
        case .note:                                  // GATE-566, GATE-585: what a Yes covers
            AnswerNote(line.text)
        case .field:
            EmptyView()                              // the composer's own field, or the sealed field (CardPart.buttons)
        case .option, .decline, .send:
            EmptyView()                              // drawn in their groups (CardPart)
        }
    }

    /// The answers on the band: two side by side, the likely one ivory; three to six as full rows whose words wrap,
    /// each with its digit. The key that answers each is written inside it while it does (QuestionDock); pressed, it
    /// becomes its own progress and the others wait (APP-910).
    @ViewBuilder private func answers(_ labels: [String]) -> some View {
        let dim = (typing && model.dockState.mode == .open && QuestionDock.takesWords(approval))
            || (heard != nil && heardAnswer == nil && !QuestionDock.hard(approval) && QuestionDock.takesWords(approval))
        Group {
            if approval.untilBack, labels.count == 2 {
                // re.ask.screen: the two answers side by side, "Yes, until I'm back at my Mac" a wide row under them
                // (a click only), then what it covers
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        ForEach(Array(labels.enumerated()), id: \.offset) { index, label in answer(label, index) }
                        Spacer(minLength: 0)
                    }
                    let pressed = sending && model.dockPressed[approval.id] == UntilBack.index
                    DockAnswerButton(title: UntilBack.label, rank: .regular, key: nil, sending: pressed, wide: true) {
                        model.dockUntilBack(approval)
                    }
                    .disabled(sending && !pressed)
                    Text(UntilBack.note).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                }
            } else if labels.count <= 2 {
                HStack(spacing: Space.s) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { index, label in answer(label, index) }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { index, label in answer(label, index, wide: true) }
                }
            }
        }
        .padding(.top, Space.xxs)
        .opacity(dim ? 0.4 : 1)
        .animation(Motion.quick, value: dim)
    }

    private func answer(_ label: String, _ index: Int, wide: Bool = false) -> some View {
        let pressed = sending && model.dockPressed[approval.id] == index
        // the act of deleting for good is red (re.ask.exact, QU-G10)
        let rank: ButtonRank = approval.destructiveIndex == index ? .destructive : (index == 0 ? .primary : .regular)
        return DockAnswerButton(title: label, rank: rank,
                                key: panelKey && heard == nil ? model.dockKey(approval, index: index) : nil,
                                sending: pressed, progress: approval.progressLabel(index), wide: wide,
                                lit: heardAnswer == index) {
            model.dockChoose(approval, index: index)
        }
        .disabled(sending && !pressed)
    }

    /// A hidden input's own field, inside the band and never the composer's (re.ask.code): no dictation, paste chips or
    /// drafts reach it; what is typed is never shown; it goes only through the sealed path to the one page or command
    /// (AGENTS.md rule 7). It takes the keyboard only when clicked, or on Tasks' Answer request (APP-581).
    private func sealed(decline: String?, send: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Tone.textFaint)
                ZStack(alignment: .leading) {
                    // the sealed field itself: it takes the keys and holds the value; what shows is only a count of
                    // it (re.ask.code: a code's boxes, a password's dots), never the value (AGENTS.md rule 7)
                    SecureField("", text: $answer)
                        .textFieldStyle(.plain)
                        .font(Ink.body.font)
                        .foregroundStyle(.clear)
                        .opacity(0.02)
                        .focused($inputFocused)
                        .privacySensitive()
                        .onSubmit(sendSecret)
                        .accessibilityLabel(approval.kind == "owner_login_code" ? "Private verification code" : "Private password or secret")
                    SealedLook(count: answer.count, length: approval.codeLength,
                               placeholder: approval.fieldLabel ?? (approval.kind == "owner_login_code" ? "Code" : "Type it here"),
                               focused: inputFocused, refused: approval.askedAgainLine != nil)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xs)
            .frame(minHeight: Metric.control + 6)
            // the exact thing's dark well (re.ask.code, Kit+RAsk SealedField), the owner's blue ring with the keyboard
            .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
            .overlay {
                if inputFocused {
                    Radius.shape(Radius.inner).strokeBorder(Lamp.blue.opacity(0.7), lineWidth: 1.5).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.focusQuestion(approval.id) }
            HStack(spacing: Space.s) {
                // pressed, it becomes its own progress: "Sending", or "Running" for the Mac password's command
                DockAnswerButton(title: send, rank: .primary, sending: sending,
                                 progress: approval.kind == "owner_admin_password" ? "Running" : "Sending") { sendSecret() }
                    .disabled(answer.isEmpty && !sending)
                if let decline {
                    DockAnswerButton(title: decline, key: panelKey ? model.dockKeyForDecline(approval, panelKey: true) : nil) {
                        answer = ""
                        model.declineApproval(approval)
                    }
                    .disabled(sending)
                }
                Spacer(minLength: 0)
            }
        }
        .animation(Motion.hover, value: inputFocused)
        // a refused code empties the boxes for the next one (re.ask.code "Refused")
        .onChange(of: approval.askedAgainLine) { _, again in if again != nil { answer = "" } }
    }

    /// "App-use evidence": what FERB tried before it asks for the screen, folded until opened.
    private var evidence: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button { evidenceOpen.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Tone.textFaint)
                        .rotationEffect(.degrees(evidenceOpen ? 90 : 0))
                    Text("App-use evidence").ink(.caption, weight: .medium, .dim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand("button")
            if evidenceOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(approval.evidence.enumerated()), id: \.offset) { _, line in
                        NativeMessageText(line, size: Ink.caption.size, secondary: true)
                    }
                }
                .padding(.leading, Space.m)
                .transition(.arrive)
            }
        }
        .animation(Motion.move, value: evidenceOpen)
    }

    /// The question, with the info icon on its baseline over code's line on whose value it is (T-1346); the line opens
    /// under the question, in place, under the pointer or on a click (re.ask.checks "Why it counts as yours").
    @ViewBuilder private func withBasis<Line: View>(@ViewBuilder _ line: () -> Line) -> some View {
        if let basis = approval.basis {
            QuestionBasisInPlace(model: model, text: basis, line: line())
        } else {
            line()
        }
    }

    private func takeRequestedFocus() {
        guard approval.isSecret, model.questionFocus?.id == approval.id, model.bodyVisible else { return }
        DispatchQueue.main.async {
            if model.questionFocus?.id == approval.id, model.bodyVisible { inputFocused = true }
        }
    }

    private func sendSecret() {
        guard !answer.isEmpty, !sending else { return }
        let value = answer
        answer = ""
        model.answerApproval(approval, text: value)
    }
}

/// The card's lines as ApprovalView lays them out: each line by itself, except the buttons, which stand together (the
/// options as one group; the decline and send beside each other under the field).
enum CardPart: Identifiable {
    case line(QuestionLine, Int)
    case options([String], Int)
    case buttons(decline: String?, send: String, Int)

    var id: Int {
        switch self {
        case .line(_, let i), .options(_, let i), .buttons(_, _, let i): return i
        }
    }

    static func of(_ lines: [QuestionLine]) -> [CardPart] {
        var out: [CardPart] = []
        var decline: String?
        for (i, line) in lines.enumerated() {
            switch line.role {
            case .option:
                if case .options(let labels, let at)? = out.last { out[out.count - 1] = .options(labels + [line.text], at) }
                else { out.append(.options([line.text], i)) }
            case .decline:
                decline = line.text
            case .send:
                out.append(.buttons(decline: decline, send: line.text, i))
                decline = nil
            default:
                out.append(.line(line, i))
            }
        }
        return out
    }
}

/// FERB's own words on a question card, word for word and selectable in FERB's own text view (APP-788); a long one
/// scrolls in a capped block.
private struct ApprovalText: View {
    let text: String
    let size: CGFloat
    var bold = false
    var secondary = false
    var body: some View {
        let line = NativeMessageText(text, size: size, secondary: secondary, bold: bold)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        if text.count > ApprovalLayout.longQuestionChars {
            ScrollView(.vertical) { line }.frame(maxHeight: ApprovalLayout.longQuestionHeight)
        } else {
            line
        }
    }
}

/// GATE-513: the exact thing the owner approves, in a code box: the same font as code in answers, word for word,
/// selectable, scrolling when long rather than hiding any of it.
struct ExactBox: View {
    let text: String
    var body: some View {
        let shown = NativeMessageText(text, size: Ink.note.size, monospaced: true).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.m).padding(.vertical, Space.s)
        Group {
            if text.count > ApprovalLayout.longQuestionChars || text.split(separator: "\n").count > 6 {
                ScrollView(.vertical) { shown }.frame(maxHeight: ApprovalLayout.longQuestionHeight)
            } else {
                shown
            }
        }
        // the kit's well for the exact thing (re.ask.exact's ExactWell): "this, to the letter"
        .background(.black.opacity(0.28), in: Radius.shape(Radius.inner))
        .accessibilityLabel("Exactly: " + text)
    }
}

/// What the sealed field shows of what is typed (re.ask.code): a code's boxes, one per digit wanted, the next one
/// waiting with the caret; or a dot per character and the caret. Only the count is known here, never the value: a typed
/// digit shows as a dot in its box, where the lab writes the digit (AGENTS.md rule 7: a code is never shown).
struct SealedLook: View {
    let count: Int
    let length: Int?
    let placeholder: String
    let focused: Bool
    var refused = false

    var body: some View {
        if let length {
            HStack(spacing: 6) {
                ForEach(0..<length, id: \.self) { index in
                    ZStack {
                        if index < count {
                            Circle().fill(refused ? Lamp.redSoft : Tone.text).frame(width: 7, height: 7).transition(.swap)
                        } else if index == count {
                            Capsule().fill(Lamp.blue).frame(width: 1.5, height: 16)
                        }
                    }
                    .frame(width: 30, height: 34)
                    .background(index == count ? Tone.fill2 : Tone.fill1, in: Radius.shape(Radius.chip + 1))
                    .overlay {
                        if index == count {
                            Radius.shape(Radius.chip + 1).strokeBorder(Lamp.blue.opacity(0.7), lineWidth: 1.5)
                        }
                    }
                }
            }
            .animation(Motion.quick, value: count)
        } else if count > 0 || focused {
            HStack(spacing: 4) {
                ForEach(0..<min(count, 40), id: \.self) { _ in Circle().fill(Tone.text).frame(width: 6, height: 6) }
                if focused { Capsule().fill(Lamp.blue).frame(width: 1.5, height: 15) }
            }
            .frame(minHeight: 20)
        } else {
            Text(placeholder).ink(.body, .faint)
        }
    }
}

/// A task's own question in its Markdown, in the question's strong weight (re.ask.*: `AskWords` is `.strong`).
private struct StrongMarkdown: View, Equatable {
    let text: String
    var body: some View {
        let made = NSMutableAttributedString(attributedString: MarkdownTextAttributes.make(text, size: Ink.strong.size))
        made.enumerateAttribute(.font, in: NSRange(location: 0, length: made.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            made.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), range: range)
        }
        return NativeMessageText(made)
    }
}

/// Display only: when FERB's own question scrolls inside its card instead of growing it.
enum ApprovalLayout {
    static let longQuestionChars = 360
    static let longQuestionHeight: CGFloat = 150
}
