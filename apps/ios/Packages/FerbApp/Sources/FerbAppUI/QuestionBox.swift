import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI

// One of FERB's questions as the owner's redesign draws it (kb APP-1161; ~/Desktop/ferb-ui-redesign re.phone.request,
// phonechat.question.*): not in the scroll but on the composer, as one surface with the field, so it is answered where
// he types and an accidental back can't dismiss it (PHN-770's reason holds; the place moved, approved in APP-1161). It
// carries FERB.app's card line for line and in its order (kb PHN-855; ApprovalView.swift, ferb-mobile `question::lines`).
// On Home the same card answers in place, on its own (re.phone.home). Android: ui/QuestionBox.kt.

/// The open questions as the model merged them (their needs from the Mac's status), for the question's card.
struct QuestionsKey: EnvironmentKey { static let defaultValue: [Question] = [] }
/// What is on its way (`answer:<id>` while a card's answer is sent).
struct BusyKey: EnvironmentKey { static let defaultValue: Set<String> = [] }
/// Told which answer was pressed (its question and its words): the composer keeps "You answered: …" a moment after it.
struct AnsweredKey: EnvironmentKey { static let defaultValue: (@MainActor (String, String) -> Void)? = nil }
extension EnvironmentValues {
    var questions: [Question] { get { self[QuestionsKey.self] } set { self[QuestionsKey.self] = newValue } }
    var busy: Set<String> { get { self[BusyKey.self] } set { self[BusyKey.self] = newValue } }
    var answeredTold: (@MainActor (String, String) -> Void)? { get { self[AnsweredKey.self] } set { self[AnsweredKey.self] = newValue } }
}

/// The question the chat's composer carries: the one a notification or a row asked for when it still waits, else the
/// oldest; with its place among the ones that wait ("1 of 2").
@MainActor func dockedQuestion(_ model: AppModel, _ questions: [Question]) -> (Question, Int, Int)? {
    let open = questions.filter { !$0.clarify }
    guard !open.isEmpty else { return nil }
    let wanted = model.toQuestion.flatMap { t in open.firstIndex { $0.approvalId == t.id } } ?? 0
    return (open[wanted], wanted + 1, open.count)
}

/// The question's card: its header with the task's title (and "1 of 2"), the question with its info icon (T-1346), the
/// task's reason, why, the exact thing in its box, the evidence, the buttons with the Mac's words, the note. It stays
/// until answered anywhere or withdrawn; nothing dismisses it. The buttons act in place: a Yes that needs Face ID asks
/// for it when pressed (its line says so), No needs nothing. A hidden input is entered here: a code on the card's own
/// keypad (the system keyboard never sees it), anything else in a secure field; the app stays out of captures while its
/// field shows, and the value is cleared once sent (PHN-110, PHN-502). A typed answer is the composer's own field under
/// the card (`typed` is its words): Send there answers.
struct QuestionCard: View {
    @Bindable var model: AppModel
    let approvalId: String
    /// The transcript's words, shown alone while the live question isn't known.
    var title: String? = nil
    var reason: String? = nil
    /// "1 of 2" when several wait.
    var count: (Int, Int)? = nil
    /// The composer's words, for the typed answer's Skip and the field's hint.
    var typed: Binding<String>? = nil
    @Environment(\.questions) private var questions
    @Environment(\.busy) private var busySet
    @Environment(\.answeredTold) private var told
    @Environment(\.sendingWords) private var sendingWords
    @State private var secret = ""
    /// The answer he pressed: its words while it goes are the Mac's progress label for it (e3 §10a), when it names one.
    @State private var pressed: AnswerInput?
    @State private var digits: [UInt16] = []
    @State private var evidenceOpen = false
    /// T-1346: whether code's line on whose value it is shows under the question (a tap on the info icon toggles it).
    @State private var basisShown: Bool?
    /// Draws the card with that line already shown (the screenshot tests: a tap can't be drawn).
    var basisShownAtFirst = false
    private static let maxCode = 10

    var body: some View {
        let q = questions.first { $0.approvalId == approvalId }
        // MEM-460: the review's question closes when nothing is left to answer: a list read empty takes its card away
        // (never a question card with no list); it is read again whenever the card would show
        if q?.shown?.review == true, model.review.review?.parts.isEmpty == true {
            Color.clear.frame(height: 0).onAppear { model.loadMemoryReview() }
        } else {
            card(q)
        }
    }

    @ViewBuilder private func card(_ q: Question?) -> some View {
        let busy = busySet.contains("answer:\(approvalId)")
        let lines = q?.lines ?? []
        Group {
            if let q, !lines.isEmpty {
                // kb PHN-855: FERB.app's card, line for line and in its order; the phone adds only its own lines (the Face
                // ID line, "until I'm back", the private line, only on the Mac)
                let head = lines.prefix { Self.headRoles.contains($0.role) }
                self.head(Array(head))
                ForEach(Array(Self.parts(Array(lines.dropFirst(head.count))).enumerated()), id: \.offset) { _, part in
                    self.part(part, q, busy)
                }
            } else {
                // before the question is known: what it waits for, never a bare line
                // (phonechat.question.more, Before it is known: "Getting the details from your Mac" with the spinner)
                if let reason, !reason.isEmpty { AskHeader(reason, count: countWords) }
                Text(title ?? L.s("question_needs_answer")).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 7) {
                    Text("Getting the details from your Mac").phone(.note, dim)
                    Spin(size: 11, color: dim)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("question:\(approvalId)")
        .onDisappear { secret = ""; for i in digits.indices { digits[i] = 0 }; digits = [] }
        .sensoryFeedback(.warning, trigger: approvalId)
        // a medium tap when his answer goes (phonechat.feel); the Mac taking it is the chat's success
        .sensoryFeedback(.impact(weight: .medium), trigger: busy) { old, new in !old && new }
    }

    private var countWords: String? { count.flatMap { $0.1 > 1 ? L.s("question_count", $0.0, $0.1) : nil } }

    /// The lines drawn in the card's head, as FERB.app's card has them (ApprovalView.swift): the header, the task's
    /// title, the tag, the question, the task's reason right under it (T-1346), the payment page's line, then why.
    static let headRoles: Set<String> = ["header", "context", "from_task", "question", "basis", "why", "picture", "detail"]

    /// The lines under the head, the buttons standing together: the options as one part, the decline and send as one.
    enum Part {
        case line(QuestionLine)
        case options([String])
        case buttons(decline: String?, send: String)
    }

    static func parts(_ lines: [QuestionLine]) -> [Part] {
        var out: [Part] = []
        var decline: String?
        for l in lines {
            switch l.role {
            case "option":
                if case .options(let labels)? = out.last { out[out.count - 1] = .options(labels + [l.text]) } else { out.append(.options([l.text])) }
            case "decline": decline = l.text
            case "send": out.append(.buttons(decline: decline, send: l.text)); decline = nil
            default: out.append(.line(l))
            }
        }
        return out
    }

    /// The field's hint, when the question is answered by typing: the composer's own field shows it.
    static func fieldHint(_ q: Question?) -> String? {
        guard let q, !q.hidden, !q.onlyOnMac else { return nil }
        return q.lines.first { $0.role == "field" }?.text
    }

    private var dim: Color { CardTint.asking.phoneInkDim }

    @ViewBuilder private func part(_ part: Part, _ q: Question, _ busy: Bool) -> some View {
        switch part {
        case .line(let l):
            switch l.role {
            case "review": ReviewList(model: model, ink: CardInk(true))       // FERB's review of an import (kb MEM-460)
            case "exact":
                ExactBox(l.text).accessibilityLabel("Exactly: " + l.text)
            case "evidence":
                Button { withAnimation(KitMotion.move) { evidenceOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                            .rotationEffect(.degrees(evidenceOpen ? 90 : 0))
                        Text("App-use evidence")
                    }
                    .font(PhoneInk.label.font).foregroundStyle(.white)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                if evidenceOpen {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(l.text.components(separatedBy: "\n"), id: \.self) { Text($0).phone(.note, dim) }
                    }
                    .padding(.leading, 17)
                    .transition(.arrive)
                }
            case "note":
                if !q.onlyOnMac { Text(l.text).phone(.caption, dim).fixedSize(horizontal: false, vertical: true) }
            case "field":
                if q.onlyOnMac {
                    onlyOnMac(q)
                } else if q.hidden {
                    hiddenField(q, l.text)
                }
                // a typed answer is written in the composer's own field under the card (its hint is this line's words)
            default:
                Text(l.text).phone(.note, dim).fixedSize(horizontal: false, vertical: true)
            }
        case .options:
            // only on the Mac: its words stand where the answers would (the field says it when there is one)
            if q.onlyOnMac { if !Self.hasField(q) { onlyOnMac(q) } } else { answers(q, busy) }
        case .buttons(let decline, let send):
            if !q.onlyOnMac {
                if q.hidden { hiddenButtons(q, busy, decline: decline, send: send) } else { typedButtons(q, busy, decline: decline, send: send) }
            }
        }
    }

    private static func hasField(_ q: Question) -> Bool { q.lines.contains { $0.role == "field" } }

    /// Only on the Mac (phonechat.question.more): the laptop and the words in white on a faint wash, where the answers
    /// would be.
    @ViewBuilder private func onlyOnMac(_ q: Question) -> some View {
        if let problem = q.needs?.problem { Text(problem).phone(.note, dim).fixedSize(horizontal: false, vertical: true) }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "laptopcomputer").font(.system(size: 15, weight: .medium))
            Text(L.s("question_on_mac")).fixedSize(horizontal: false, vertical: true)
        }
        .font(PhoneInk.label.font)
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.08), in: PhoneRadius.shape(PhoneRadius.chip))
    }

    /// The head: the header in amber with the task's title beside it (and the count), the question in the card's
    /// heading, code's line on whose value it is behind a small info icon (a tap shows it, another hides it), why.
    @ViewBuilder private func head(_ lines: [QuestionLine]) -> some View {
        let header = lines.first { $0.role == "header" }?.text
        let context = lines.first { $0.role == "context" }?.text
        let basis = lines.first { $0.role == "basis" }?.text
        // D33, GATE-225: a task's question, tagged by structure; the tag sits beside the header (both phones)
        let tag = lines.first { $0.role == "from_task" }?.text
        if header != nil || context != nil || tag != nil || countWords != nil {
            AskHeader(header ?? L.s("question_default_title"), context: context, count: countWords, tag: tag)
        }
        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in headLine(l, hasBasis: basis != nil) }
    }

    @ViewBuilder private func headLine(_ l: QuestionLine, hasBasis: Bool) -> some View {
        switch l.role {
        case "header", "context", "from_task": EmptyView()
        case "question":
            if hasBasis {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l.text).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation(KitMotion.move) { basisShown = !(basisShown ?? basisShownAtFirst) } } label: {
                        Image(systemName: (basisShown ?? basisShownAtFirst) ? "info.circle.fill" : "info.circle").font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white).frame(width: 44, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.s("question_more"))
                }
            } else {
                Text(l.text).phone(.heading, .white).fixedSize(horizontal: false, vertical: true)
            }
        case "basis":
            if basisShown ?? basisShownAtFirst {
                Text(l.text).phone(.note, .white).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.08), in: PhoneRadius.shape(PhoneRadius.chip))
                    .transition(.arrive)
            }
        case "why": Text(l.text).phone(.note, .white).fixedSize(horizontal: false, vertical: true)
        // the payment page (GATE-579): the phone shows why it couldn't be captured
        case "picture":
            if !l.text.isEmpty { Text(l.text).phone(.note, dim).fixedSize(horizontal: false, vertical: true) }
        default: Text(l.text).phone(.note, dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Mac's buttons, as the phone lays them out (phonechat.question.yesno, .choose): the gateway's No hugs its word on
    /// a quiet wash and Yes fills the rest in white, with the Face ID line above them where the Yes takes it; while the
    /// answer is on its way Yes carries it in its own words and No steps back. Any further option is a quiet pill under
    /// them, "until I'm back" with its note under it; other choices are all the same quiet pill, so none looks chosen.
    @ViewBuilder private func answers(_ q: Question, _ busy: Bool) -> some View {
        let choices = q.choices
        let labels = choices.map { ($0.input, $0.label) }
        let act: (AnswerInput) -> (() -> Void)? = { input in
            busy ? nil : {
                pressed = input
                told?(q.approvalId, labels.first { $0.0 == input }?.1 ?? "")
                _ = model.answer(q.approvalId, input)
            }
        }
        // the pressed answer's words while it goes: the Mac's for it ("Paying"), else the place's ("Holding it"), else
        // the app's
        let going = pressed.flatMap(q.progress) ?? sendingWords ?? L.s("question_sending")
        if q.yesNo {
            let no = choices[0], yes = choices[1]
            let strong = q.needsProof && q.needs?.fingerprint == true
            // the phone's own line just above the answers with its symbol, in the card's dim ink, said only where the Mac's
            // status says the Yes takes the strong key (PHN-417; phonechat.question.yesno "Yes asks for Face ID")
            if strong {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: Words.bioSymbol).font(.system(size: 14, weight: .medium))
                    Text(L.bio("question_yes_fingerprint")).fixedSize(horizontal: false, vertical: true)
                }
                .font(PhoneInk.note.font).foregroundStyle(dim)
                .accessibilityElement(children: .combine)
            }
            // Yes first, in white, filling the row; No after it on the card's wash (the redesign's AskBody; both phones)
            HStack(spacing: 8) {
                // while the answer goes Yes says so in full, taking the room first; the others dim (the lab's AskBody,
                // Android's the same)
                VerbPill(yes.label, symbol: strong ? Words.bioSymbol : nil, look: .main,
                         phase: busy ? .working(going) : .idle, grows: true, action: act(yes.input))
                    .layoutPriority(busy ? 1 : 0)
                VerbPill(no.label, look: .wash, grows: busy, action: act(no.input)).opacity(busy ? 0.45 : 1)
            }
            .padding(.top, 4)
            ForEach(Array(choices.dropFirst(2).enumerated()), id: \.offset) { _, c in
                VerbPill(c.label, look: .wash, grows: true, action: act(c.input)).opacity(busy ? 0.45 : 1)
            }
            if q.untilBack {
                VerbPill(L.s("until_back_yes"), look: .wash, grows: true, action: act(.untilBack)).opacity(busy ? 0.45 : 1)
                Text(L.s("until_back_note")).phone(.caption, dim).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            // every choice the same quiet pill in one row, so none looks chosen before he chooses
            // (phonechat.question.choose); one under another only when the row can't hold them
            let pills = ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
                PhonePill(c.label, look: .onColour, height: 44, action: busy ? nil : act(c.input)).opacity(busy ? 0.45 : 1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { pills }
                VStack(spacing: 8) { pills }
            }
            .padding(.top, 4)
            if busy { StatusChip(going, mark: .working) }
        }
    }

    /// The typed answer's buttons (FERB.app's): Skip where the question has no choices, in the card; Send is the
    /// composer's own, under it (a correction goes as words for the task beside a safety check's buttons, GATE-510).
    @ViewBuilder private func typedButtons(_ q: Question, _ busy: Bool, decline: String?, send: String) -> some View {
        if let decline {
            HStack(spacing: 8) {
                VerbPill(decline, look: .wash, action: busy ? nil : { _ = model.answer(q.approvalId, .words(text: "")) })
                if busy { StatusChip(L.s("question_sending"), mark: .working) }
                Spacer(minLength: 0)
            }
        } else if busy {
            StatusChip(L.s("question_sending"), mark: .working)
        }
    }

    /// A hidden input's field (PHN-110, PHN-502): a code on the card's own keypad (the system keyboard never sees it),
    /// anything else in a secure field; the app stays out of captures while it shows.
    @ViewBuilder private func hiddenField(_ q: Question, _ placeholder: String) -> some View {
        Group {
            if q.isCode {
                Text(placeholder).phone(.note, dim)
                SecretCodeBoxes(filled: digits.count, length: max(6, min(Self.maxCode, digits.count + 1)))
                SecretKeypad(bottomInset: 0) { k in
                    if k == "⌫" { if !digits.isEmpty { digits[digits.count - 1] = 0; digits.removeLast() } }
                    else if digits.count < Self.maxCode, let u = k.utf16.first { digits.append(u) }
                }
            } else {
                SecureField("", text: $secret, prompt: Text(placeholder).foregroundColor(dim))
                    .font(PhoneInk.body.font).foregroundStyle(.white).tint(.white).textContentType(.password)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(.white.opacity(0.12), in: PhoneRadius.shape(PhoneRadius.chip))
            }
        }
        .onAppear { model.hiddenShown(q.approvalId, true) }
        .onDisappear { model.hiddenShown(q.approvalId, false) }
    }

    /// The phone's own private line, then the Mac's decline and send for a hidden input; the value is cleared once sent.
    @ViewBuilder private func hiddenButtons(_ q: Question, _ busy: Bool, decline: String?, send: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "lock.fill")
            Text("Private: it goes straight to your Mac and is not kept on this phone.")
        }
        .phone(.caption, dim)
        HStack(spacing: 8) {
            VerbPill(send, look: .main, phase: busy ? .working(sendingWords ?? L.s("question_sending")) : .idle, grows: true,
                     action: (q.isCode ? digits.isEmpty : secret.isEmpty) ? nil : {
                if q.isCode {
                    _ = model.answerHidden(q.approvalId, units: &digits)
                } else {
                    var units = Array(secret.utf16)
                    secret = ""
                    _ = model.answerHidden(q.approvalId, units: &units)
                }
            })
            .layoutPriority(busy ? 1 : 0)
            .opacity((q.isCode ? digits.isEmpty : secret.isEmpty) && !busy ? 0.45 : 1)
            VerbPill(decline ?? L.s("private_decline"), look: .wash, grows: busy, action: busy ? nil : {
                secret = ""
                _ = model.answer(q.approvalId, .words(text: ""))
            })
            .opacity(busy ? 0.45 : 1)
        }
    }
}

/// The question as Home answers it in place (re.phone.home's Needs you; approved in APP-1161): the same card on FERB's
/// dark surface under the deep amber tint, on its own.
struct HomeQuestion: View {
    @Bindable var model: AppModel
    let q: Question
    let count: (Int, Int)
    var body: some View {
        VStack(spacing: 0) {
            FerbCard(.asking, padding: 18) {
                QuestionCard(model: model, approvalId: q.approvalId, title: q.title, reason: q.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : q.reason, count: count)
            }
            // a second question waits behind the first, as a stacked edge: one amber card at a time (re.phone.home)
            if count.1 > 1 {
                UnevenRoundedRectangle(bottomLeadingRadius: PhoneRadius.inner, bottomTrailingRadius: PhoneRadius.inner, style: .continuous)
                    .fill(Lamp.amber.opacity(0.16))
                    .frame(height: 10)
                    .padding(.horizontal, 18)
                    .accessibilityHidden(true)
            }
        }
        .environment(\.questions, model.ui.questions)
        .environment(\.busy, model.ui.busy)
        // the pressed answer on Home says "Holding it" (re.phone.home, Sending)
        .environment(\.sendingWords, "Holding it")
    }
}

private struct SendingWordsKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The words a pressed answer says while it goes to the Mac, where they differ from the catalog's.
    var sendingWords: String? {
        get { self[SendingWordsKey.self] }
        set { self[SendingWordsKey.self] = newValue }
    }
}
