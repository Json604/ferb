import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// Answers in steps (ORCH-319, 20), drawn as the approved mock (demo/answers-in-steps): the first
/// reply's bubble with the plan line, the turn card with one row per ask and its footer, the typing
/// dots. Not the mock's pink dashed explanation labels or "code" chips.

/// FERB's first reply: code's receipts, then the plan line and code's lines under it ("Working in …"); the asks answered
/// at once only when there is no card (with one, each is its own row, APP-755). While the plan streams, its words so far stand where the plan line will be.
struct FirstReplyView: View {
    @Environment(\.inSlip) private var inSlip
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel
    /// With the acknowledgement, code's lines under it ("Working in Safari"): only while the request is at work, so an
    /// ended request doesn't still say where it is working.
    var planLines = true

    var body: some View {
        if !turn.firstReplySays {
            EmptyView()                                     // nothing left to say: no empty bubble
        } else if inSlip {
            // FERB's acknowledgement stays at the top of its request's card for the request's whole life, at work or
            // ended, its parts and steps shown or not, as its first reply's bubble stood above the card before the
            // redesign (the owner, 2026-12-05: "where did the ack res go??? it just vanished right after this plan came
            // - IT SHOULDNT"; the lab drew none, re.request). What FERB already answered at once and code's receipts
            // stay before it.
            let said = turn.shownDirect.map { MarkdownTextAttributes.make($0, size: 12) }
                + CardLayout.remaining(turn.receipts ?? [], turn.receiptCards ?? []).map { NativeMessageText($0).text }
                + acknowledgement
            // a little more room before the parts, so his request's parts don't read as the words' own lines
            if !said.isEmpty {
                NativeMessageText(MessageTextAttributes.joined(said)).padding(.bottom, turn.card != nil ? Space.xs : 0)
            }
        } else if let line = turn.shownPlanLine {
            // a receipt drawn as its card (step 8e) isn't said again here; with a card, a part answered at once is only
            // its row (APP-755)
            let direct = turn.shownDirect, lines = turn.planLines ?? []
            let receipts = CardLayout.remaining(turn.receipts ?? [], turn.receiptCards ?? [])
            FerbBubble(reply: reply(direct + receipts + [line] + lines)) {
                folding {
                    NativeMessageText(MessageTextAttributes.joined(
                        direct.map { MarkdownTextAttributes.make($0, size: 12) }
                        + receipts.map { NativeMessageText($0).text }
                        + (line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [NativeMessageText(line).text])
                        + lines.map { NativeMessageText($0, secondary: true).text }
                    ))
                }
            }
        } else if let plan = turn.shownPlan {
            FerbBubble(reply: reply([plan])) { folding { NativeMessageText(plan) } }  // saved before the plan line was its own field
        } else if let streaming = turn.streamingPlan, !streaming.isEmpty {
            FerbBubble { PlanLineBlock(line: streaming, lines: []) }
        }
    }

    /// The acknowledgement as the first reply's bubble says it: the plan line, code's lines under it in secondary (a
    /// turn saved before the plan line was its own field: its plan). With its parts or steps in the card, the plan's
    /// own list of steps isn't said again above them (`withoutStatedSteps`).
    private var acknowledgement: [NSAttributedString] {
        func says(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let line = turn.shownPlanLine {
            let lines = (planLines ? turn.planLines ?? [] : []).filter(says)
            let shown = turn.card != nil || turn.checklist != nil ? Self.withoutStatedSteps(lines) : lines
            return (says(line) ? [NativeMessageText(line).text] : [])
                + shown.map { NativeMessageText($0, secondary: true).text }
        }
        if let plan = turn.shownPlan, says(plan) { return [NativeMessageText(plan).text] }
        if let streaming = turn.streamingPlan, says(streaming) { return [NativeMessageText(streaming).text] }
        return []
    }

    /// Code's lines without the plan's stated list of steps (D24, L3: the plan event's `lines` open with its one line
    /// ending in a colon, "Here's the plan; I'm starting now. Reply to change anything:", then a "- " line per step), for
    /// a card whose parts or steps already show them. Every other line (the estimates, what it may send without asking,
    /// how a loop ends, where it works) stays.
    static func withoutStatedSteps(_ lines: [String]) -> [String] {
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasSuffix(":"),
              lines.count > 1, lines[1].hasPrefix("- ") else { return lines }
        return Array(lines.dropFirst().drop { $0.hasPrefix("- ") })
    }

    /// The first reply's reply arrow, once its plan entry's id is known: quoting its words.
    private func reply(_ lines: [String]) -> BubbleReply? {
        let words = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return model.bubbleReply(entryID: turn.planEntryID, kind: "plan", owner: false, text: words.joined(separator: " "))
    }

    /// APP-911 (owner 2026-11-14: "why doesnt it follow the show more logic we have for other things??? IT SHOULD
    /// FOLLOW IT"): a long plan folds as a long answer does (APP-725): taller than the chat area, it shows about half
    /// that height with Show all; the same text either way.
    private func folding<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        CollapsibleText(key: ExpansionState.key(turn: turn.id, item: "plan"),
                        kind: .answer(viewport: model.preferredTranscriptHeight),
                        target: TranscriptTarget.entry(turn.id), more: "Show more", model: model, content: content)
    }
}

/// The plan and its supporting lines share the reply bubble.
struct PlanLineBlock: View {
    let line: String
    let lines: [String]

    var body: some View {
        NativeMessageText(MessageTextAttributes.joined([NativeMessageText(line).text]
            + lines.map { NativeMessageText($0, secondary: true).text }))
    }
}

/// FERB has the message and is reading it: three dots in a bubble where the answer will be, from the acknowledgement
/// until its first words, with no words under them (APP-1156). The kit's dots and bubble (FerbKit's TypingBubble), the
/// mock's blink (APP-300).
struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(Tone.textDim)
                        .frame(width: 5, height: 5)
                        .opacity(reduceMotion ? 0.6 : Self.blink(t - Double(index) * 0.2))
                }
            }
            .frame(height: 12)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .background(Tone.fill2, in: Radius.shape(Radius.surface))
        .accessibilityLabel("FERB is reading")
    }

    /// The mock's blink: faint, bright at 40 % of each 1.2 s cycle, faint again by 80 %.
    static func blink(_ t: Double) -> Double {
        let f = (t.truncatingRemainder(dividingBy: 1.2) + 1.2).truncatingRemainder(dividingBy: 1.2) / 1.2
        if f < 0.4 { return 0.25 + 0.75 * f / 0.4 }
        if f < 0.8 { return 1 - 0.75 * (f - 0.4) / 0.4 }
        return 0.25
    }
}

/// Under a message FERB read together with another (ORCH-318): that message's reply answers both.
struct MergedLabel: View {
    let lead: ConversationTurn?
    let leadIsAbove: Bool

    var body: some View {
        HStack {
            Spacer(minLength: 28)
            Text(lead == nil ? "Read together with your other message"
                 : "Read together with your message " + (leadIsAbove ? "above" : "below"))
                .ink(.caption, .faint)
        }
        // under the owner's bubble at every chat height: the row takes the whole width, so the label sits right
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The turn card's parts, drawn in the request's slip (APP-1161) as the card drew them before the redesign (the owner,
/// 2026-12-05: "these ticks and lines are not good. trace back the original we had before redesign, it was really
/// clean"; TurnCardView at d9a2103d): a part per ask in the owner's order, each its name in small grey semibold with
/// what it says now under it and no mark before it (APP-718), a thin line across the whole card above each part
/// (APP-1225), an ask answered in the first reply too (a done part with its answer, so the parts and "N of M" always
/// agree: ORCH-543). The slip carries the acknowledgement at its top, the status line at its bottom (APP-1188) and the
/// colour of its parts (APP-621, APP-1225).
struct TurnCardView: View {
    let card: TurnCard
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel
    /// What the request came to, as cards: a link, payment or file FERB's records tie to one part (`part`, e1 7) is
    /// drawn under that part (re.notch.parts "One opened", RS-G38).
    var things: [ResultCard] = []
    @Environment(\.inSlip) private var inSlip

    /// A part's room at its sides and above and below it, as the card had before the redesign (CardRowView at
    /// d9a2103d: 11 at the sides, 9 above and below); in the slip its sides are the slip's own, so its words start where
    /// the acknowledgement's do.
    static let rowGap: CGFloat = 9
    private var rowSide: CGFloat { inSlip ? Space.m : 11 }

    /// A card drawn under its part rather than after the parts.
    static func placed(_ thing: ResultCard, in card: TurnCard) -> Bool {
        guard ["payment", "file"].contains(thing.type), let part = thing.facts.part else { return false }
        return card.shownRows.contains { $0.part == part }
    }

    var body: some View {
        let questions = model.rowQuestions(turn)
        let rows = card.shownRows
        let running = model.isRunning(task: card.taskID)
        // A row still working in a turn that ended without its footer (interrupted, or read from history) isn't moving.
        let live = running || ["working", "needs_user", "previewRunning"].contains(turn.status)
        let displays = rows.map { display($0, rows: rows, live: live, questions: questions) }
        let feeders = feederLines(rows, displays, live: live)
        // APP-888: a working part shows its own step's live picture, while its task runs (never a preview's look-only run)
        let watches = running && !turn.preview
        // With many parts, those already done fold into one line at the top while the rest move ("3 done: …")
        let doneIndexes = rows.indices.filter { displays[$0].kind == .done }
        let foldsDone = live && rows.count > 5 && doneIndexes.count >= 2 && !model.expandedText.isOpen(doneKey)
        let shown = rows.indices.filter { !(foldsDone && doneIndexes.contains($0)) }
        // the parts one under another, a line across the card above each, as the card drew them before the redesign
        // (the owner, 2026-12-05: "i liked hte line separtation between rows for multi step", APP-1225); the line above
        // the first stands where the old card's own top edge did, between the acknowledgement and the parts
        VStack(alignment: .leading, spacing: 0) {
            if foldsDone {
                PartLine()
                Button { model.toggleExpanded(doneKey, target: TranscriptTarget.answer(turn: turn.id)) } label: {
                    HStack(spacing: 6) {
                        Text("\(doneIndexes.count) done: " + doneIndexes.map { rows[$0].label }.joined(separator: ", "))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(CardRowView.labelInk).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                            .foregroundStyle(CardRowView.labelInk)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, rowSide).padding(.vertical, Self.rowGap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
            ForEach(shown, id: \.self) { index in
                let row = rows[index]
                PartLine()
                CardRowView(row: row, display: displays[index], questions: questions[row.part] ?? [], turnID: turn.id,
                            model: model, watch: watches ? RowPreview.watch(row, displays[index]) : nil)
                    .padding(.horizontal, rowSide).padding(.vertical, Self.rowGap)
                    .background {
                        // where a finished card scrolls to (its end), now that it has no footer: its last part
                        if card.finished, card.headline == nil, index == shown.last {
                            Color.clear.transcriptAnchor(TranscriptTarget.footer(turn: turn.id))
                        }
                    }
                    .transcriptAnchor(TranscriptTarget.row(turn: turn.id, part: row.part))
                let partThings = things.filter { Self.placed($0, in: card) && $0.facts.part == row.part }
                if !partThings.isEmpty {
                    ResultCardsView(cards: partThings, turnID: turn.id, model: model)
                        .padding(.horizontal, rowSide).padding(.bottom, Self.rowGap).transition(.arrive)
                }
                if let lines = feeders[row.part], !lines.isEmpty {
                    // APP-895: the steps this row waits on that answer no row, each with its own line and live picture
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(lines, id: \.line.id) { item in
                            ChecklistLineView(line: item.line, task: card.taskID, model: model,
                                              preview: watches && item.preview)
                        }
                    }
                    .padding(.horizontal, rowSide).padding(.bottom, Self.rowGap).padding(.top, -3)
                }
            }
            // no "N of M done" footer (re.notch.parts, APP-300 superseded by APP-1192): after the parts only the foot;
            // a stop's or a failure's own sentence stays, in its colour, under a line as the old footer's headline was
            if card.finished, let headline = card.headline {
                PartLine()
                Text(headline).font(.system(size: 12))
                    .foregroundStyle(turn.status == "failed" ? Lamp.redSoft : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, rowSide).padding(.top, 8).padding(.bottom, 5)
                    .transcriptAnchor(TranscriptTarget.footer(turn: turn.id))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // in the slip its lines run from edge to edge of the card, as the old card's did; the slip's own gap above the
        // first line is the room the old card's top padding gave
        .padding(.horizontal, inSlip ? -Space.m : 0)
        .overlay(alignment: .bottom) {
            // a finished card with no part shown still has its end
            if card.finished, rows.isEmpty { Color.clear.frame(height: 1).transcriptAnchor(TranscriptTarget.footer(turn: turn.id)) }
        }
    }

    private var doneKey: String { ExpansionState.key(turn: turn.id, item: "done-parts") }

    /// APP-895 (owner 2026-11-12: "did you not fix the one row each having its own preview circle???"): under a row
    /// still waiting, the steps it waits on that answer no row, as checklist lines; a step shared by two rows shows its
    /// live picture under the first only (APP-891: a preview shows once).
    private func feederLines(_ rows: [CardRow], _ displays: [RowDisplay], live: Bool)
        -> [String: [(line: ChecklistLine, preview: Bool)]] {
        guard live else { return [:] }
        var shown = Set<String>(), out: [String: [(line: ChecklistLine, preview: Bool)]] = [:]
        for (index, row) in rows.enumerated() where displays[index].kind == .waiting {
            out[row.part] = card.feeders(of: row).map { step in
                let line = ChecklistLine.make(step: step, state: card.steps[step.id], ended: nil, live: true,
                                              liveLine: model.stepLive[step.stepTaskID],
                                              asking: StepChecklistView.asks(model.pendingApprovals, step.stepTaskID),
                                              loop: StepChecklistView.round(card.steps[step.id],
                                                                            model.standingWork[card.taskID]))
                return (line, line.isRunning && shown.insert(step.id).inserted)
            }
        }
        return out
    }

    private func display(_ row: CardRow, rows: [CardRow], live: Bool, questions: [String: [DaemonApproval]]) -> RowDisplay {
        let step = row.step.flatMap { card.steps[$0] }
        let loop: LoopRound? = step?.loop == true ? model.standingWork[card.taskID].map { work in
            LoopRound(rounds: work.rounds, nextCheck: work.lastRoundEnd.map { $0.addingTimeInterval(work.gapSeconds) })
        } : nil
        return RowDisplay.make(row: row, steps: card.steps, rows: rows, live: live,
                               hasQuestion: !(questions[row.part] ?? []).isEmpty,
                               liveLine: row.stepTaskID.flatMap { model.stepLive[$0] }, loop: loop, plan: card.plan)
    }

    /// The footer's done line in semibold, code's lines after it in secondary, one selectable text.
    static func footerText(line: String?, lines: [String]) -> NSAttributedString {
        let said = NSMutableAttributedString(attributedString: NativeMessageText(line ?? "", size: 12, bold: true).text)
        if !lines.isEmpty {
            said.append(NativeMessageText("   " + lines.joined(separator: "   "), size: 11, secondary: true).text)
        }
        return said
    }
}

/// One ask as one part of the slip, as the card drew it before the redesign (CardRowView at d9a2103d, APP-718): its
/// name in small grey semibold (the UPDATED tag after it once updated), and under it what it says now in code's words
/// (RowDisplay): the live line while it works, the reason in red when it couldn't, what it came to when done, in amber
/// what it waits for. No mark before it. A question about it waits on the composer (APP-1161). A done or failed part
/// shows its first lines with the rest on Show more (APP-719). Its room around it is the card's (TurnCardView).
struct CardRowView: View {
    let row: CardRow
    let display: RowDisplay
    let questions: [DaemonApproval]
    let turnID: UUID
    @ObservedObject var model: NotchModel
    /// APP-888: the step task id whose live picture this part shows while its step works; nil: none.
    var watch: String? = nil

    /// A part's name and its live words: the grey the card's rows had before the redesign (the system's secondary
    /// label on FERB's dark glass), the kit's faint ink.
    static let labelInk = Tone.textFaint

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(row.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.labelInk)
                if display.kind == .updated { UpdatedTag() }
                Spacer(minLength: 0)
                // APP-888: a working part's own live picture at the right of its name, as before the redesign
                if let watch {
                    RowPreview(model: model, preview: model.preview(task: row.taskID, worker: watch), label: row.label,
                               task: row.taskID)
                }
            }
            content.padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.label + ", " + Self.stateName(display.kind))
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch display.kind {
            case .preview:
                Text("Preview: I'd do this step").font(.system(size: 12)).foregroundStyle(.tertiary)
            case .previewRunning:
                Text("Preview: as if working…").font(.system(size: 12)).foregroundStyle(.tertiary)
            case .failed:
                collapsible { NativeMessageText(row.text ?? "Couldn’t do it.", size: 12, color: Palette.redSoftText) }
            case .wontRun:
                NativeMessageText(display.words ?? "", size: 12, color: Palette.redSoftText)
            case .stopped:
                // ORCH-613 (owner 2026-11-11: "should we have a stoped by me color???"): the owner's decision, in the
                // neutral secondary colour a stopped task has, never the failure's red; the card keeps no tint for it
                if let text = row.text { collapsible { NativeMessageText(text, size: 12, secondary: true) } }
                else { Text("Stopped by you").font(.system(size: 12)).foregroundStyle(Self.labelInk) }
            case .done, .updated:
                if let text = row.text { collapsible { MarkdownContent(text, size: 12).equatable() } }
            case .gaps:
                // ORCH-651: what was delivered, then code's "Not done:" lines, never collapsed away
                Text(display.words ?? "").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.amber)
                if let text = row.text { MarkdownContent(text, size: 12).equatable() }
            case .needsYou, .paused:
                if let text = row.text {
                    MarkdownContent(text, size: 12).equatable()
                } else if let question = questions.first {
                    // The question itself waits on the composer (APP-1161); the part names what it waits for
                    Text(question.visibleReason).font(.system(size: 12)).foregroundStyle(Palette.amber).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let question = row.question {
                    // Its approval isn't open here (answered elsewhere, or the chat is catching up): the words only.
                    Text(verbatim: question.text).font(.system(size: 12)).foregroundStyle(Palette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let words = display.words {
                    Text(words).font(.system(size: 12)).foregroundStyle(Palette.amber)
                }
            default:
                RowStateLine(display: display, visible: model.bodyVisible)
            }
            if let note = row.note {
                (Text("Couldn’t confirm: ").fontWeight(.semibold).foregroundStyle(Palette.amber)
                    + Text(note).foregroundStyle(Self.labelInk)).font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let why = row.why, display.kind == .updated {
                Text(why.hasPrefix("Updated") ? why : "Updated: " + why)
                    .font(.system(size: 11.5)).foregroundStyle(Palette.chatBlue)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let chosen = row.chosen {
                Text("You chose " + chosen).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
    }

    private func collapsible<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        CollapsibleText(key: ExpansionState.key(turn: turnID, item: row.part), kind: .row,
                        target: TranscriptTarget.row(turn: turnID, part: row.part), more: "Show more", model: model,
                        content: content)
    }

    static func stateName(_ kind: RowDisplay.Kind) -> String {
        [.waiting: "waiting", .starting: "starting", .running: "working", .checking: "checking the result",
         .retrying: "trying again", .needsYou: "asks you", .paused: "paused", .done: "done", .updated: "updated",
         .failed: "couldn't do", .wontRun: "won't run", .stopped: "stopped by you", .notFinished: "not finished", .loop: "watching", .gaps: "delivered, with parts not done",
         .working: "working", .preview: "preview, nothing done", .previewRunning: "preview, nothing done"][kind]
            ?? kind.rawValue
    }
}

/// The line across the card between its parts (and above the first), as the card drew it before the redesign: one
/// point of white at 7 %, the whole card's width (APP-1225).
struct PartLine: View {
    var body: some View { Rectangle().fill(.white.opacity(0.07)).frame(height: 1).allowsHitTesting(false) }
}

/// An updated part's tag after its name, as before the redesign (APP-300's "updated tag").
private struct UpdatedTag: View {
    var body: some View {
        Text("UPDATED")
            .font(.system(size: 9.5, weight: .bold)).tracking(0.5)
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .background(Palette.chatBlue, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A part's state words in code's words, in the card's grey at the size they had before the redesign: no leading icon
/// (APP-628, refined by APP-718), no clock (APP-752), and no spinner after them (APP-1186): a working part's words
/// sweep instead (APP-1169).
struct RowStateLine: View {
    let display: RowDisplay
    let visible: Bool

    var body: some View {
        HStack(spacing: 6) {
            // a retrying row is one line (APP-724); its middle gives way so the attempt and the live line's end stay.
            // A working row's words sweep (the kit's Shimmer), stopped while out of view.
            ShimmerText(display.words ?? "", .note, color: CardRowView.labelInk,
                        lines: display.kind == .retrying ? 1 : 2,
                        truncation: display.kind == .retrying ? .middle : .tail,
                        live: display.spinner, paused: !visible)
            // no spinner after the words: the sweep shows they're live (the owner, 2026-12-04, APP-1186)
        }
    }
}

/// A text shown to its first lines with a fade and Show more / Show less (APP-719), when `CollapsePolicy` says it is
/// long enough for its `kind` (APP-725); the same text either way. The control is explicit (selection on the text keeps
/// working, APP-637). Collapsing keeps the item's top in view. Its height is final the first time it is laid out
/// (APP-809): the text view measures its text at the width it gets and folds itself in the same pass, its control and
/// the lines kept under a collapsed text drawn by it too, never a full height then a fold.
struct CollapsibleText<Content: View>: View {
    let key: String
    let kind: CollapsePolicy.Kind
    let target: String
    let more: String
    @ObservedObject var model: NotchModel
    /// Shown under the fade only while collapsed: lines that must stay visible but sit at the text's end.
    var whenCollapsed: NSAttributedString? = nil
    @ViewBuilder let content: () -> Content

    static var lineHeight: CGFloat { ceil(NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: Ink.body.size))) }

    var body: some View {
        let model = model, key = key, target = target
        content().environment(\.messageTextFold, MessageFold(
            kind: kind, open: model.expandedText.isOpen(key), more: more, tail: whenCollapsed,
            lineHeight: Self.lineHeight, toggle: { model.toggleExpanded(key, target: target) }))
    }
}


/// A one-ask answer's own lines (ORCH-319): "Couldn't confirm" and code's lines other than the sites (which keep their
/// chip). A checker's evidence is never one of them (ORCH-540).
struct AnswerLinesView: View {
    let note: String?
    let lines: [String]

    var body: some View {
        // the same text the open answer ends with (MarkdownContent's annotations), in FERB's own text view (APP-788)
        if note != nil || !lines.isEmpty {
            NativeMessageText(MarkdownTextAttributes.annotations(note: note, lines: lines))
        }
    }
}


/// APP-888 (owner 2026-11-11: "shoud we add one to each in their rows as they start streaming???"), back on the owner's
/// word of 2026-12-05 ("didnt i had a per row live preview for tasks in multi step things??? ... FIX THAT TOO"): a working
/// part of a request in parts shows its own step's live picture (`tasks.preview` with the part's step task id, DMN-404),
/// a small round picture with a thin amber ring at the right of the part's name, as it was before the redesign. Live
/// only while the chat shows and isn't stepped aside (APP-407); while it is on screen the work row leaves its task's
/// picture out (APP-891). APP-912: a click opens the work row's short view (TaskShortView, hidden from screen sharing,
/// APP-406) for this step, with its Detach activity window. A request with one ask keeps its picture in the work row
/// only (APP-1180).
struct RowPreview: View {
    @ObservedObject var model: NotchModel
    let preview: TaskPreview
    let label: String
    /// The task whose work-row picture this part stands for while it is on screen (APP-891).
    var task: String = ""
    @State private var id = UUID()
    @State private var onScreen = false
    @State private var open = false

    /// The step task id a part watches: one whose step is working now (starting, running, retrying, checking); none
    /// for a part answered at once or already settled.
    static func watch(_ row: CardRow, _ display: RowDisplay) -> String? {
        guard let step = row.stepTaskID, !step.isEmpty, !row.direct, !row.isSettled,
              [.starting, .running, .retrying, .checking, .working].contains(display.kind) else { return nil }
        return step
    }

    /// The step this picture shows, as the short view and its window take it.
    var subject: PreviewSubject { PreviewSubject(taskID: preview.taskID, step: preview.worker, label: label) }

    var body: some View {
        Button { open = true } label: {
            // the small round picture the part had before the redesign: 22 across with a thin amber ring
            TaskVideoView(preview: preview, compact: true, active: model.expanded && !model.isYielded)
                .frame(width: 22, height: 22)
                .clipShape(Circle())
                .overlay(Circle().stroke(Palette.amber.opacity(0.65), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        .help(label)
        .accessibilityLabel("Live preview of " + label)
        .accessibilityHint("Shows it larger")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            TaskShortView(model: model, subject: subject) { open = false }
                .background(TaskPreviewWindow(model: model, hidesFromCapture: true))
        }
        .onChange(of: model.previewDismissalRevision) { _, _ in open = false }
        .onChange(of: model.expanded) { _, expanded in if !expanded { open = false } }
        // APP-891: while this part's picture is on screen in the open chat, the work row leaves its task out
        .background(OnScreenReader { visible in onScreen = visible })
        .onChange(of: onScreen && model.expanded && !model.isYielded, initial: true) { _, shown in
            model.rowPreview(id, task: task, onScreen: shown)
        }
        .onDisappear { model.rowPreview(id, task: task, onScreen: false) }
    }
}
