import FerbAppModel
import FerbDesign
import FerbMobile
import SwiftUI

// One of FERB's questions as a box in the chat, as FERB.app draws it (kb PHN-770; ApprovalView.swift, placed by
// ConversationTranscript.swift:205-208 at the end of the chat and TurnCardView.swift:298-301 in its row). Android:
// ui/QuestionBox.kt.

/// The open questions as the model merged them (their needs from the Mac's status), for the boxes in the chat.
struct QuestionsKey: EnvironmentKey { static let defaultValue: [Question] = [] }
/// What is on its way (`answer:<id>` while a box's answer is sent).
struct BusyKey: EnvironmentKey { static let defaultValue: Set<String> = [] }
extension EnvironmentValues {
    var questions: [Question] { get { self[QuestionsKey.self] } set { self[QuestionsKey.self] = newValue } }
    var busy: Set<String> { get { self[BusyKey.self] } set { self[BusyKey.self] = newValue } }
}

/// The question's card: its header, the question with its info icon (T-1346), the task's reason, why, the exact thing,
/// the evidence, the buttons with the Mac's words, the note, and the typed answer's box. It stays until answered anywhere or withdrawn (the
/// transcript closes it); nothing dismisses it. The buttons act in place: a Yes that needs Face ID asks for it when
/// pressed, No needs nothing. A hidden input is entered here: a code on the lab's own keypad (the system keyboard never
/// sees it), anything else in a SecureField; the app stays out of captures while its field shows, and the value is
/// cleared once sent (PHN-110, PHN-502). `title`/`reason` are the transcript's words, shown alone while the live
/// question isn't known (FERB.app then draws the words only, TurnCardView.swift:302-305).
struct QuestionBox: View {
    @Bindable var model: AppModel
    let approvalId: String
    let title: String?
    let reason: String?
    @Environment(\.questions) private var questions
    @Environment(\.busy) private var busySet
    @State private var words = ""
    @State private var secret = ""
    @State private var digits: [UInt16] = []
    @State private var evidenceOpen = false
    /// T-1346: whether code's line on whose value it is shows under the question (a tap on the info icon toggles it).
    @State private var basisShown: Bool?
    /// Draws the box with that line already shown (the screenshot tests: a tap can't be drawn).
    var basisShownAtFirst = false
    private static let maxCode = 10
    private let ink = CardInk(true)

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
        VStack(alignment: .leading, spacing: 8) {
            if let q, !lines.isEmpty {
                // kb PHN-855: FERB.app's card, line for line and in its order (ferb-mobile `question::lines`); the
                // phone adds only its own lines (the Face ID line, "until I'm back", the private line, only on the Mac)
                let head = lines.prefix { Self.headRoles.contains($0.role) }
                self.head(Array(head))
                ForEach(Array(Self.parts(Array(lines.dropFirst(head.count))).enumerated()), id: \.offset) { _, part in
                    self.part(part, q, busy)
                }
                if busy { Text("Sending your answer…").type(13, .regular, ink.secondary) }
            } else {
                head([QuestionLine(role: "header", text: reason ?? ""), QuestionLine(role: "question", text: title ?? L.s("question_needs_answer"))]
                    .filter { !$0.text.isEmpty })
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.trailing, 28)
        .environment(\.onFerb, true)
        .accessibilityIdentifier("question:\(approvalId)")
        .onDisappear { words = ""; secret = ""; for i in digits.indices { digits[i] = 0 }; digits = [] }
    }

    /// The lines drawn beside the asking mark, as FERB.app's card has them (ApprovalView.swift): the header, the task's
    /// title, the tag, the question, the task's reason right under it (T-1346, owner 2026-11-27: "the AI's reason is the
    /// best adn easy to undersatnd"), the payment page's line, then why FERB asks.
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

    @ViewBuilder private func part(_ part: Part, _ q: Question, _ busy: Bool) -> some View {
        switch part {
        case .line(let l):
            switch l.role {
            case "review": ReviewList(model: model, ink: ink)       // FERB's review of an import (kb MEM-460)
            case "exact":
                Text(l.text).font(.system(size: 14.5, design: .monospaced)).foregroundStyle(ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(ink.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Exactly: " + l.text)
            case "evidence":
                Button { evidenceOpen.toggle() } label: { Text((evidenceOpen ? "▾ " : "▸ ") + "App-use evidence").type(13.5, .medium, ink.secondary) }
                    .buttonStyle(.plain)
                if evidenceOpen {
                    ForEach(l.text.components(separatedBy: "\n"), id: \.self) { Text($0).type(13.5, .regular, ink.secondary).padding(.leading, 12) }
                }
            case "note":
                if !q.onlyOnMac { Text(l.text).type(13, .regular, ink.secondary).fixedSize(horizontal: false, vertical: true) }
            case "field":
                if q.onlyOnMac {
                    onlyOnMac(q)
                } else if q.hidden {
                    hiddenField(q, l.text)
                } else {
                    ZStack(alignment: .leading) {
                        if words.isEmpty { Text(l.text).type(16, .regular, ink.faint) }
                        TextField("", text: $words, axis: .vertical).lineLimit(1...4).type(16, .regular, ink.primary).tint(ink.primary)
                            .accessibilityLabel(Text(l.text))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 48)
                    .background(ink.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            default:
                Text(l.text).type(14.5, .regular, ink.secondary).fixedSize(horizontal: false, vertical: true)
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

    private func onlyOnMac(_ q: Question) -> some View {
        Text([q.needs?.problem, L.s("question_on_mac")].compactMap { $0 }.joined(separator: "\n\n")).type(14.5, .regular, ink.secondary)
    }

    /// The head's lines beside the asking mark. Code's line on whose value it is (`basis`) sits behind a small info
    /// icon by the question; a tap shows it under the question and another hides it (FERB.app shows it on hover).
    private func head(_ lines: [QuestionLine]) -> some View {
        let basis = lines.first { $0.role == "basis" }?.text
        return HStack(alignment: .top, spacing: 8) {
            Mark(kind: .asking)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    headLine(l, hasBasis: basis != nil)
                }
            }
        }
    }

    @ViewBuilder private func headLine(_ l: QuestionLine, hasBasis: Bool) -> some View {
        switch l.role {
        case "header": Text(l.text).type(13, .medium, ink.secondary)
        case "context": Text(l.text).type(13, .regular, ink.secondary).lineLimit(2)
        // D33, GATE-225: a task's question, tagged by structure
        case "from_task":
            Text(l.text).type(11.5, .medium, ink.secondary).padding(.horizontal, 7).padding(.vertical, 1)
                .background(ink.fill, in: Capsule())
        case "question":
            if hasBasis {
                HStack(alignment: .top, spacing: 8) {
                    Text(l.text).type(16.5, .semibold, ink.primary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { basisShown = !(basisShown ?? basisShownAtFirst) } label: {
                        Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(ink.secondary)
                            .padding(.top, 2).frame(minWidth: 28, minHeight: 28, alignment: .top).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.s("question_more"))
                }
            } else {
                Text(l.text).type(16.5, .semibold, ink.primary).fixedSize(horizontal: false, vertical: true)
            }
        case "basis":
            if basisShown ?? basisShownAtFirst {
                Text(l.text).type(13.5, .regular, ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(ink.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        case "why": Text(l.text).type(14.5, .regular, ink.primary).fixedSize(horizontal: false, vertical: true)
        // the payment page (GATE-579): the phone shows why it couldn't be captured
        case "picture":
            if !l.text.isEmpty { Text(l.text).type(14.5, .regular, ink.secondary).fixedSize(horizontal: false, vertical: true) }
        default: Text(l.text).type(14.5, .regular, ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The Mac's buttons, as the phone lays them out: the gateway's No and Yes side by side (the Face ID line over them
    /// where the Yes takes it), any further option under them, then "until I'm back" (PHN-610); other choices one under
    /// another, the first dark.
    @ViewBuilder private func answers(_ q: Question, _ busy: Bool) -> some View {
        let choices = q.choices
        let act: (AnswerInput) -> (() -> Void)? = { input in busy ? nil : { _ = model.answer(q.approvalId, input) } }
        if q.yesNo {
            let no = choices[0], yes = choices[1]
            // the phone's own line, said only where the Mac's status says the Yes takes the strong key
            if q.needsProof && q.needs?.fingerprint == true {
                HStack(spacing: 6) {
                    Image(systemName: "faceid")
                    Text(L.bio("question_yes_fingerprint"))
                }.type(13.5, .regular, ink.secondary)
            }
            HStack(spacing: 10) {
                Pill(title: no.label, kind: .grey, height: 44, fill: false, onClick: act(no.input))
                Pill(title: yes.label, kind: .black, height: 44, onClick: act(yes.input)).frame(maxWidth: .infinity).layoutPriority(1)
            }
            ForEach(Array(choices.dropFirst(2).enumerated()), id: \.offset) { _, c in Pill(title: c.label, kind: .grey, height: 44, onClick: act(c.input)) }
            if q.untilBack {
                Pill(title: L.s("until_back_yes"), kind: .grey, height: 44, onClick: act(.untilBack))
                Text(L.s("until_back_note")).type(13.5, .regular, ink.secondary)
            }
        } else {
            ForEach(Array(choices.enumerated()), id: \.offset) { i, c in Pill(title: c.label, kind: i == 0 ? .black : .grey, height: 44, onClick: act(c.input)) }
        }
    }

    /// The typed box's buttons (FERB.app's): Skip where the question has no choices, and Send, which sends his words
    /// as the answer, or as words for the task beside a safety check's buttons (`chat.correct`, GATE-510).
    private func typedButtons(_ q: Question, _ busy: Bool, decline: String?, send: String) -> some View {
        HStack(spacing: 10) {
            if let decline {
                Pill(title: decline, kind: .grey, height: 44, fill: false, onClick: busy ? nil : { _ = model.answer(q.approvalId, .words(text: "")) })
            }
            Pill(title: send, kind: .black, height: 44,
                 onClick: busy || words.trimmingCharacters(in: .whitespaces).isEmpty ? nil : {
                     let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
                     _ = model.answer(q.approvalId, q.shown?.answerBox == "correction" ? .correct(text: text) : .words(text: text))
                     words = ""
                 })
        }
    }

    /// A hidden input's field (PHN-110, PHN-502): a code on the lab's own keypad (the system keyboard never sees it),
    /// anything else in a SecureField; the app stays out of captures while it shows.
    @ViewBuilder private func hiddenField(_ q: Question, _ placeholder: String) -> some View {
        Group {
            if q.isCode {
                Text(placeholder).type(13.5, .regular, ink.secondary)
                SecretCodeBoxes(filled: digits.count, length: max(6, min(Self.maxCode, digits.count + 1)))
                SecretKeypad(bottomInset: 0) { k in
                    if k == "⌫" { if !digits.isEmpty { digits[digits.count - 1] = 0; digits.removeLast() } }
                    else if digits.count < Self.maxCode, let u = k.utf16.first { digits.append(u) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                SecureField("", text: $secret, prompt: Text(placeholder).foregroundColor(ink.faint))
                    .font(.system(size: 17)).foregroundStyle(ink.primary).textContentType(.password)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(ink.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        .type(13.5, .regular, ink.secondary)
        HStack(spacing: 10) {
            Pill(title: decline ?? L.s("private_decline"), kind: .grey, height: 44, fill: false, onClick: busy ? nil : {
                secret = ""
                _ = model.answer(q.approvalId, .words(text: ""))
            })
            Pill(title: send, kind: .black, height: 44, onClick: busy || (q.isCode ? digits.isEmpty : secret.isEmpty) ? nil : {
                if q.isCode {
                    _ = model.answerHidden(q.approvalId, units: &digits)
                } else {
                    var units = Array(secret.utf16)
                    secret = ""
                    _ = model.answerHidden(q.approvalId, units: &units)
                }
            })
        }
    }
}
