import SwiftUI
import NotchCore

/// One open question, shown inline at the end of today's chat while the composer stays usable (spec §4.7), or inside
/// its card row (`inRow`, APP-300: the question and its buttons in the row of the ask it is about).
/// Hidden values live only in this field and the one answer RPC. Never in NotchSession or task history.
struct ApprovalView: View {
    @ObservedObject var model: NotchModel
    let approval: DaemonApproval
    var inRow = false
    @State private var answer = ""
    @FocusState private var inputFocused: Bool

    /// The card's box (APP-726, `DaemonApproval.answerBox`): FERB's own check-ins and runtime offers are buttons only
    /// (ORCH-536, ORCH-315); a task's question takes its buttons or the owner's words, in a row too; a safety check of a
    /// task takes Yes / No, or words for that task, sent as a correction and never as a Yes (GATE-510).
    private var box: DaemonApproval.AnswerBox { approval.answerBox }
    private var takesTypedAnswer: Bool { box != .none }
    /// This question's own answer is on its way: only its own controls wait (another open question stays answerable).
    private var sending: Bool { model.isSending(approval) }

    /// The card's lines (kb PHN-855): what it shows and in which order, the same lines both phones draw.
    private var parts: [CardPart] {
        CardPart.of(approval.cardLines(context: inRow ? nil : model.questionContext(approval), inRow: inRow))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: inRow ? 6 : 9) {
            ForEach(parts) { part in draw(part) }
        }
        .modifier(QuestionChrome(inRow: inRow) { model.focusQuestion(approval.id) })
        // Its field takes keyboard focus only when the owner asks; a question arriving never moves focus. Once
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

    /// One part of the card, drawn as it always was (the lines only decide which and in what order).
    @ViewBuilder private func draw(_ part: CardPart) -> some View {
        switch part {
        case .line(let line, _):
            draw(line)
        case .options:
            if inRow {
                // The row's choices side by side, the first one a little brighter (the mock's `.opts`).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { optionButtons }
                    VStack(alignment: .leading, spacing: 6) { optionButtons }
                }
                .padding(.top, 1)
            } else {
                ForEach(Array(approval.options.indices), id: \.self) { index in
                    Button(approval.optionLabel(index)) { model.chooseApproval(approval, index: index) }
                        .buttonStyle(FerbButtonStyle()).disabled(sending)
                }
            }
            if sending && !takesTypedAnswer {           // the buttons wait for this answer: say so (its Send says it)
                Text("Sending your answer…").font(.system(size: 10)).foregroundStyle(Palette.secondary)
            }
        case .buttons(let decline, let send, _):
            answerButtons(decline: decline, send: send)
        }
    }

    @ViewBuilder private func draw(_ line: QuestionLine) -> some View {
        switch line.role {
        case .header:
            // GATE-566: the header the daemon sends by the question's structure
            Label(line.text, systemImage: approval.isSecret ? "lock" : "questionmark.bubble")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondary)
        case .context:
            Text(line.text).font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(2)
                .help("Task " + (approval.taskID ?? ""))
        case .fromTask:                              // D33, GATE-225: a task's question, tagged by structure
            Text(line.text).font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.secondary)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(.white.opacity(0.07), in: Capsule())
                .accessibilityLabel("Question from the task")
        case .question:
            if approval.plainText {                  // FERB's own question: verbatim, never Markdown (D31)
                // GATE-513 (refining GATE-225): one question in plain words, why FERB asks under it, and the exact
                // thing approved in its own code box. A long question or exact part (a command, rule 6) stays fully
                // shown in a capped-height block that scrolls, never behind a click.
                withBasis { ApprovalText(text: line.text, size: 12.5, bold: true) }
            } else {
                withBasis {
                    MarkdownContent(line.text).equatable()
                        .font(.system(size: 12, weight: inRow ? .medium : .regular))
                }
            }
        case .basis:
            EmptyView()                              // behind the info icon beside the question (withBasis)
        case .why:
            // The task's reason, its own words, as one small line right under the question (GATE-225; owner
            // 2026-11-27, T-1346: "the AI's reason is the best adn easy to undersatnd", so it comes first, in the
            // card's text colour). Chat text draws through FERB's own text view (APP-788); the lead marks it as the
            // task's words (GATE-566).
            NativeMessageText(line.text, size: 11.5)
        case .picture:                               // GATE-579: the payment page, once
            PaymentPictureView(model: model, pictures: model.paymentPictures, approval: approval)
        case .review:
            // MEM-460: FERB's review of what an import brought in: its list, answered item by item here
            MemoryReviewList(model: model.memoryReview)
        case .detail:
            if approval.plainText {
                ApprovalText(text: line.text, size: 11.5, secondary: true)
            } else {
                // ORCH-623: what a plan's question is about (the checked answers of the steps before it), whole,
                // under it, as the answers themselves read
                MarkdownContent(line.text).equatable().font(.system(size: 11.5)).foregroundStyle(Palette.secondary)
            }
        case .exact:
            ExactBox(text: line.text)
        case .evidence:
            DisclosureGroup("App-use evidence") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(approval.evidence.enumerated()), id: \.offset) { _, line in
                        NativeMessageText(line, size: 11, secondary: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: 11)).foregroundStyle(Palette.secondary)
        case .note:                                  // GATE-566: what the 30-minute answer covers
            Text(line.text).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .field:
            if approval.isSecret {
                SecureField(line.text, text: $answer)
                    .ferbField()
                    .focused($inputFocused)
                    .privacySensitive()
                    .onSubmit(send)
                    .accessibilityLabel(approval.kind == "owner_login_code" ? "Private verification code" : "Private password or secret")
            } else {
                TextField(line.text, text: $answer)
                    .ferbField()
                    .focused($inputFocused).onSubmit(send)
                    .accessibilityLabel(box == .correction ? "Tell the task something else instead" : "Your answer")
            }
        case .option, .decline, .send:
            EmptyView()                              // drawn in their groups (CardPart)
        }
    }

    /// The question, with the info icon over code's line on whose value it is when the daemon sends one (T-1346).
    @ViewBuilder private func withBasis<Line: View>(@ViewBuilder _ line: () -> Line) -> some View {
        if let basis = approval.basis {
            HStack(alignment: .top, spacing: 6) {
                line()
                QuestionBasisInfo(model: model, text: basis)
            }
        } else {
            line()
        }
    }

    @ViewBuilder private var optionButtons: some View {
        ForEach(Array(approval.options.indices), id: \.self) { index in
            Button(approval.optionLabel(index)) { model.chooseApproval(approval, index: index) }
                .buttonStyle(FerbButtonStyle(primary: index == 0)).disabled(sending)
        }
    }

    private func answerButtons(decline: String?, send label: String) -> some View {
        HStack {
            if let decline {                                       // with choices, the choices already answer it
                Button(decline) {
                    answer = ""
                    model.declineApproval(approval)
                }.buttonStyle(FerbButtonStyle(quiet: true))
            }
            Spacer()
            Button(sending ? "Sending…" : label, action: send)
                .buttonStyle(FerbButtonStyle(primary: true)).disabled(answer.isEmpty || sending)
        }.disabled(sending)
    }

    private func takeRequestedFocus() {
        guard model.questionFocus?.id == approval.id, model.bodyVisible else { return }
        DispatchQueue.main.async {
            if model.questionFocus?.id == approval.id, model.bodyVisible { inputFocused = true }
        }
    }

    private func send() {
        guard !answer.isEmpty, !sending else { return }
        let value = answer
        answer = ""
        if box == .correction { model.correctApproval(approval, text: value) }
        else { model.answerApproval(approval, text: value) }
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

/// The question's own card at the end of the chat; inside a card row the row is its card.
private struct QuestionChrome: ViewModifier {
    let inRow: Bool
    let tapped: () -> Void

    func body(content: Content) -> some View {
        if inRow {
            content
        } else {
            content
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background {
                    // Clicking the card itself (not a control in it) is the owner choosing to answer it.
                    RoundedRectangle(cornerRadius: 15).fill(.white.opacity(0.10))
                        .onTapGesture(perform: tapped)
                }
                .padding(.trailing, 28)
        }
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
        let shown = NativeMessageText(text, size: 11.5, monospaced: true).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.vertical, 7)
        Group {
            if text.count > ApprovalLayout.longQuestionChars || text.split(separator: "\n").count > 6 {
                ScrollView(.vertical) { shown }.frame(maxHeight: ApprovalLayout.longQuestionHeight)
            } else {
                shown
            }
        }
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("Exactly: " + text)
    }
}

/// T-1346 (owner 2026-11-27: "the ferb treats line should go in an onhover icon"): code's line on why FERB counts a
/// value as yours, kept off the card behind a small info icon. Hovering the icon shows it in a popover; a click keeps
/// it open until the next click (or a click elsewhere), for a pointer that doesn't hover. The answer is unchanged.
struct QuestionBasisInfo: View {
    @ObservedObject var model: NotchModel
    let text: String
    @State private var hovering = false
    @State private var kept = false

    var body: some View {
        Button { kept.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("More about this question")
        .accessibilityValue(text)
        .popover(isPresented: Binding(get: { hovering || kept },
                                      set: { if !$0 { hovering = false; kept = false } }),
                 arrowEdge: .bottom) {
            QuestionBasisBubble(text: text)
        }
        .onChange(of: model.expanded) { _, expanded in if !expanded { hovering = false; kept = false } }
        .onDisappear { hovering = false; kept = false }
    }
}

/// What the info icon's popover holds: code's line, word for word.
struct QuestionBasisBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 250, alignment: .leading)
            .padding(.horizontal, 11).padding(.vertical, 9)
    }
}

/// Display only: when FERB's own question scrolls inside its card instead of growing it.
enum ApprovalLayout {
    static let longQuestionChars = 360
    static let longQuestionHeight: CGFloat = 150
}
