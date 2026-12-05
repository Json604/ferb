import SwiftUI
import NotchCore
import FerbKit

extension View {
    /// An item a scroll request can bring forward: a marker view the transcript list finds it by once its row is built
    /// (APP-806, APP-815: a nested item is brought by its own place).
    func transcriptAnchor(_ id: String) -> some View {
        self.id(id).background(AnchorMark(id: id))
    }
}

/// The transcript's built items by id, as their marker views registered them.
@MainActor
final class AnchorMarks {
    private var views: [String: Weak] = [:]
    private struct Weak { weak var view: NSView? }

    func register(_ id: String, _ view: NSView) {
        views[id] = Weak(view: view)
        if views.count > 400 { views = views.filter { $0.value.view?.window != nil } }
    }
    func view(_ id: String) -> NSView? { views[id]?.view.flatMap { $0.window != nil ? $0 : nil } }
}

private struct AnchorMarksKey: EnvironmentKey {
    static let defaultValue: AnchorMarks? = nil
}
extension EnvironmentValues {
    var transcriptMarks: AnchorMarks? {
        get { self[AnchorMarksKey.self] }
        set { self[AnchorMarksKey.self] = newValue }
    }
}

/// A view as large as the item it marks, registered under the item's id.
private struct AnchorMark: NSViewRepresentable {
    let id: String
    @Environment(\.transcriptMarks) private var marks

    final class Mark: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    func makeNSView(context: Context) -> Mark { Mark() }
    func updateNSView(_ view: Mark, context: Context) { marks?.register(id, view) }
}

/// The transcript's follow state and its list. A reference, so scrolling never re-renders the transcript.
@MainActor
private final class TranscriptPlace {
    var follow = TranscriptFollow()
    /// When FERB last moved the view itself (a newest entry, an item brought forward): earlier entries come in only
    /// after the owner scrolled since (APP-806).
    var ferbScrolledAt = Date.distantPast
    let marks = AnchorMarks()
    lazy var list = TranscriptList(marks: marks)
    /// Where the view was as the chat began to close (before the notch's spring moved it by parts of a point).
    var closing: TranscriptList.Anchor?

    /// Once the notch's spring is over (APP-557: 300 ms), the view exactly where `anchor` says, unless it went farther.
    func settle(to anchor: TranscriptList.Anchor) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in list.settle(to: anchor) }
    }
}

/// What the control at the transcript's foot shows (APP-1148): whether the view is at the end, something new below,
/// a pill (APP-720), and what a click does. The transcript writes it; the chat body draws the control from it, centred
/// above the composer and stacked over the alert toast (APP-1109). Observed by the control alone: reaching or leaving
/// the end redraws that control, never the transcript (APP-800).
@MainActor
final class TranscriptFoot: ObservableObject {
    @Published private(set) var end = TranscriptEnd()
    /// Something arrived below while the owner was scrolled up (set only on a change: a write redraws the control).
    @Published private(set) var unseen = false
    /// An item that arrived out of view, named (APP-720).
    @Published private(set) var pill: TranscriptPill?

    func setUnseen(_ value: Bool) { if unseen != value { unseen = value } }
    func setPill(_ value: TranscriptPill?) { if pill != value { pill = value } }
    /// The transcript's answer to a click.
    var go: (TranscriptJump) -> Void = { _ in }

    func observe(offset: CGFloat, contentHeight: CGFloat, viewport: CGFloat) {
        var next = end
        if next.observe(offset: offset, contentHeight: contentHeight, viewport: viewport, at: Date()) { end = next }
    }

    func goingDown() { end.goingDown(at: Date()) }

    /// A transcript shown afresh (another day, the other host): nothing carried over from the last one.
    func reset() {
        if end != TranscriptEnd() { end = TranscriptEnd() }
        setUnseen(false)
        setPill(nil)
    }
}

/// The control over the chat's foot (APP-1148): a pill (APP-720), "New message", the arrow alone, or nothing at the end.
struct TranscriptFootControl: View {
    @ObservedObject var foot: TranscriptFoot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let jump = foot.end.jump(unseen: foot.unseen, pill: foot.pill, at: Date())
        ZStack {
            if jump != .none {
                TranscriptJumpButton(title: jump.text, systemImage: jump.up ? "arrow.up" : "arrow.down",
                                     does: jump.toLatest ? TranscriptJumpButton.toLatest : nil) {
                    foot.go(jump)
                }
            }
        }
        .animation(reduceMotion ? nil : Motion.quick, value: jump)
    }
}

/// Whether the shown day has entries before the first one shown, and whether they are on their way (APP-806).
struct EarlierEntries: Equatable {
    var more = false
    var loading = false
}

/// The top of a day while the daemon's page of earlier entries is on its way (APP-806): a small loader, no button
/// (the kit's LoadingEarlier).
private struct EarlierLoader: View {
    var body: some View {
        LoadingEarlier()
            .frame(height: 24)
            .accessibilityLabel("Loading earlier messages")
    }
}

struct ConversationTranscript: View {
    let entries: [TranscriptEntry]
    /// Earlier entries of the shown day (APP-806).
    var earlier = EarlierEntries()
    /// Open questions, shown after the newest entry; they are live state and never enter history.
    var questions: [DaemonApproval] = []
    /// The owner's words for questions (re.ask.typed, re.ask.instead, re.ask.code), each after the entry it was given
    /// after: live state, never history.
    var answers: [DockAnswered] = []
    /// The memory import's live card (MEM-456), after the questions: live state, never history.
    var memoryImport: MemoryImportCard?
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Shown by the sticky window rather than the notch (ChatWindowView sets it).
    @Environment(\.chatInWindowHost) private var inWindow
    /// The control at the chat's foot (APP-1148), drawn by the chat body.
    let foot: TranscriptFoot
    /// The height of what floats over the chat's foot now (an alert's toast): the end keeps that much room (APP-1152).
    var footRoom: CGFloat = 0
    @State private var place = TranscriptPlace()

    /// The list's rows: the space under the fade, the loader while an earlier page comes, the entries, the questions.
    private var rows: [TranscriptRow] {
        // One box per timer, reminder and schedule: drawn only at its last entry (APP-769)
        let moved = CardBoxes.moved(entries)
        // RQ-G13: a message that changed a running request shows in that request's slip, not on its own
        let leads = Set(entries.compactMap { entry -> String? in
            if case let .turn(turn, _) = entry, (turn.steers ?? []).isEmpty == false { return turn.backendTaskID }
            return nil
        })
        var shown = entries.filter { entry in
            if case let .turn(turn, _) = entry, let lead = turn.steeredInto { return !leads.contains(lead) }
            return true
        }
        // RQ-G21: a long day folds its earlier requests into one line until it is opened
        var fold: [TranscriptRow] = []
        let earlier = model.earlierToday
        if earlier.requests > 0 && !model.expandedText.isOpen(NotchModel.earlierTodayFold) {
            let ids = Set(earlier.ids)
            shown.removeAll { ids.contains($0.id) }
            fold = [.earlierToday(earlier.requests)]
        }
        return [.top] + (self.earlier.loading ? [.loader] : []) + fold
            + shown.flatMap { entry -> [TranscriptRow] in
                [.entry(entry, hidden: moved[entry.id] ?? [])]
                    + answers.filter { $0.afterEntry == entry.id }.map { TranscriptRow.answer($0) }
            }
            + answers.filter { $0.afterEntry == nil }.map { TranscriptRow.answer($0) }
            + questions.map { .question($0) } + (memoryImport.map { [.memoryImport($0)] } ?? []) + [.bottom]
    }

    var body: some View {
        // The transcript gives up the docked question's band's room (APP-1161): read through the band's own object, so
        // only this redraws as the band changes height, never the rows
        DockBandReader(band: model.dockBand) { list }
    }

    private var list: some View {
        // An AppKit list (APP-815): every row's height is known before a frame is drawn, so the view can go anywhere at
        // once (the scroll thumb dragged to either end) and shows what is there; rows are built only near the view
        // (owner 2026-11-09: "when i pressed on 8nov(prev day) - it is laggggin sooooo much"; "i still saw blank screen
        // whiel usign teh scroll indicato to go fastly to top or bottom").
        TranscriptListView(list: place.list, rows: rows, viewport: model.chatTranscriptHeight,
                           content: { [model] row in Self.content(row, model: model) },
                           scrolled: { offset, height, viewport in scrolled(offset, height, viewport) })
            .frame(height: model.chatTranscriptHeight)
            .mask {
                // Fade the content itself into the existing native glass. A material
                // overlay here creates a visible gray rectangle over the messages.
                VStack(spacing: 0) {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.08), location: 0.15),
                        .init(color: .black.opacity(0.35), location: 0.38),
                        .init(color: .black.opacity(0.72), location: 0.65),
                        .init(color: .black.opacity(0.94), location: 0.85),
                        .init(color: .black, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
                    Rectangle().fill(.black)
                }
            }
            // A question the owner chose to answer is brought into view with its field.
            .onChange(of: model.questionFocus) { _, request in
                guard let request else { return }
                bring(TranscriptTarget.question(request.id), animated: !reduceMotion, anchor: .bottom)
            }
            .onChange(of: model.scrollRequests) { _, _ in consume() }
            .onChange(of: model.viewingToday) { _, today in if today { consume() } }
            .onChange(of: entries) { old, new in
                // Earlier entries coming in above (APP-806) are no new message: the view stays where the owner is
                if new.count > old.count, new.last?.id == old.last?.id, new.first?.id != old.first?.id,
                   new.suffix(old.count).map(\.id) == old.map(\.id) { return }
                followNewest()
            }
            .onChange(of: questions) { _, _ in followNewest() }
            .onChange(of: answers) { old, new in if new.count > old.count { followNewest() } }
            .onChange(of: memoryImport == nil) { _, gone in if !gone { followNewest() } }
            .onChange(of: footRoom) { _, room in makeRoom(room) }
            // The notch closing and opening again leaves the view where the owner had it, to the point (its spring
            // moves it by parts of a point as it goes)
            .onChange(of: model.bodyVisible) { _, visible in
                if !visible {
                    place.closing = place.list.mark()
                } else if let anchor = place.closing {
                    place.closing = nil
                    place.settle(to: anchor)
                }
            }
            .onAppear {
                // The control at the chat's foot answers for this transcript (APP-1148)
                foot.reset()
                foot.go = { jump in go(jump) }
                // Show more: the text opens downwards from where it is, never followed to the end
                model.textOpening = NotchModel.TextOpening(owner: ObjectIdentifier(place)) { [place] target in
                    place.follow.hold()
                    place.list.holdTop(place.list.holder(of: target) ?? target)
                }
                // The chat moved to the other host (APP-745): back where the owner left it.
                let resume = model.transcriptResume
                model.transcriptResume = nil
                if let request = model.questionFocus {
                    place.list.reveal(TranscriptTarget.question(request.id), holder: nil, anchor: .bottom, animated: false)
                } else if let resume, !resume.following, let top = resume.topEntry {
                    place.follow.resume(following: false)
                    place.follow.scrolledByFERB(at: Date(), settle: 0.3)
                    if let offset = resume.offset {
                        place.list.resume(top, offset: offset)
                        place.settle(to: TranscriptList.Anchor(key: top, offset: offset, end: false))
                    } else {
                        place.list.reveal(top, holder: nil, anchor: .top, animated: false)
                    }
                    // what arrived below while the chat was down: "New message", as the follow rules show it (APP-1148)
                    if let newest = resume.newest, entries.last.map({ TranscriptTarget.entry($0.id) }) != newest {
                        foot.setUnseen(true)
                    }
                } else {
                    place.list.toEnd(animated: false)
                }
                place.list.setEndRoom(footRoom, animated: false)
                consume()
            }
            .onDisappear {
                if model.textOpening?.owner == ObjectIdentifier(place) { model.textOpening = nil }
                // When the chat moved to the other host, or the closed notch shows something else in its place (FERB's
                // words, a reminder, the drop place: NotchView mounts no chat body then) and the chat comes back as he
                // left it, the same rows at the same place (owner 2026-12-05: "the noth open close doesnt keep where it
                // was scrolled till"); a day, Tasks or history switch keeps today's behaviour.
                let moved = model.chatInWindow != inWindow
                guard moved || (!inWindow && !model.bodyVisible) else { return }
                if moved {
                    model.transcriptResume = TranscriptResume(following: place.follow.following,
                                                              topEntry: place.follow.following ? nil : place.list.topEntry())
                    return
                }
                // where it was as the notch began to close, before its spring moved it
                let closing = place.closing.flatMap { anchor in anchor.end ? nil : anchor.key.map { ($0, anchor.offset) } }
                let at = closing ?? place.list.topEntry().flatMap { key in place.list.offset(of: key).map { (key, $0) } }
                model.transcriptResume = TranscriptResume(
                    following: place.follow.following, topEntry: place.follow.following ? nil : at?.0,
                    offset: at?.1, newest: entries.last.map { TranscriptTarget.entry($0.id) })
            }
    }

    /// The list moved, its content changed or its own height did (APP-720): the follow rules, the earlier page near the
    /// top (APP-806), the pills. `viewport`: the list's height as laid out, which the chat's other rows change (the work
    /// row, a docked question's band, a long draft in the window's composer).
    private func scrolled(_ offset: CGFloat, _ height: CGFloat, _ shown: CGFloat) {
        let viewport = shown > 0 ? shown : model.chatTranscriptHeight
        if place.follow.observe(offset: offset, contentHeight: height, viewport: viewport, at: Date()) {
            // pinned to the end: the report after the move says where the view is (none in between shows the arrow)
            toBottom(animated: false)
            return
        }
        // Within a screen of the top: earlier entries come in (APP-806)
        // (only once the owner scrolled, or when the day so far doesn't fill two screens: never as it opens)
        if offset < viewport, earlier.more, !earlier.loading,
           (place.follow.ownerScrolledAt ?? .distantPast) > place.ferbScrolledAt || height < 2 * viewport {
            model.loadEarlier()
        }
        if offset + viewport >= height - TranscriptFollow.bottomSlack { foot.setUnseen(false) }
        foot.observe(offset: offset, contentHeight: height, viewport: viewport)
        // A pill goes once its item is in view.
        if let shown = foot.pill, let frame = frame(of: shown.target), frame.minY >= -1, frame.minY < viewport - 8 {
            foot.setPill(nil)
        }
    }

    private func frame(of target: String) -> CGRect? {
        place.list.frame(of: target, holder: place.list.holder(of: target))
    }

    /// An alert's toast came, went or changed its height over the chat's foot (APP-1152): the end makes room for it. The
    /// view going with it is FERB's own scroll: following the newest stays as it was, and the way back to the latest
    /// doesn't show on the way.
    private func makeRoom(_ room: CGFloat) {
        let following = place.follow.following
        place.follow.scrolledByFERB(at: Date(), settle: 0.6)
        if following { foot.goingDown() }
        place.list.setEndRoom(room, animated: !reduceMotion) { [place] in
            if following { place.follow.follow() }
        }
    }

    /// One row of the list, as the transcript draws it.
    @MainActor
    private static func content(_ row: TranscriptRow, model: NotchModel) -> AnyView {
        switch row {
        case .top, .bottom: return AnyView(Color.clear)
        case .loader: return AnyView(EarlierLoader())
        case let .earlierToday(requests): return AnyView(EarlierTodayLine(requests: requests, model: model))
        case let .question(question):
            return AnyView(ApprovalView(model: model, approval: question)
                .frame(maxWidth: ChatSide.width, alignment: .leading)
                .transcriptAnchor(TranscriptTarget.question(question.id)))
        case let .answer(answer):
            return AnyView(DockAnswerBubble(answer: answer).transcriptAnchor("dock-answer-" + answer.id))
        case let .memoryImport(card):
            return AnyView(MemoryImportCardView(card: card)
                .frame(maxWidth: ChatSide.width, alignment: .leading)
                .transcriptAnchor(MemoryImportCardView.anchor))
        case let .entry(entry, hidden):
            let shown: AnyView
            switch entry {
            case let .turn(turn, answeredBelow):
                shown = AnyView(TurnView(turn: turn, answeredBelow: answeredBelow, hidden: hidden, model: model))
            case let .reply(reply, turn):
                shown = AnyView(LateReplyView(reply: reply, turn: turn, hidden: hidden, model: model)
                    .frame(maxWidth: ChatSide.width, alignment: .leading))
            case let .notice(notice):
                shown = AnyView(NoticeView(notice: notice, hidden: hidden, model: model)
                    .frame(maxWidth: ChatSide.width, alignment: .leading))
            }
            // Another day's chat is a record: its cards draw without live state (APP-769)
            return AnyView(shown.transcriptAnchor(TranscriptTarget.entry(entry.id))
                .environment(\.cardsLive, model.viewingToday))
        }
    }

    /// The foot's control clicked (APP-1148): a pill brings its item; the arrow and "New message" go to the latest
    /// message (animated within two screens, else at once: TranscriptList.move) and follow it again.
    private func go(_ jump: TranscriptJump) {
        switch jump {
        case .none:
            break
        case let .pill(shown):
            foot.setPill(nil)
            bring(shown.target, animated: !reduceMotion)
        case .latest, .newMessage:
            foot.setUnseen(false)
            place.follow.follow()
            foot.goingDown()
            toBottom(animated: !reduceMotion)
        }
    }

    /// New entries: pinned to the bottom while following, else the "New message" control. The owner's own message
    /// (a `.sent` request not applied yet) is no news to him: `consume` takes him to the end.
    private func followNewest() {
        if place.follow.following {
            toBottom(animated: false)
            foot.setUnseen(false)
        } else if model.scrollRequests.contains(where: { $0.generation > model.scrollHandled && $0.reason == .sent }) {
            foot.setUnseen(false)
        } else if foot.pill == nil {
            foot.setUnseen(true)
        }
    }

    /// The model's scroll requests not applied yet, once each (APP-720): the most urgent one that scrolls brings its
    /// item's top into view; the others become one pill or nothing. The owner's own message or answer (`.sent`, the
    /// most urgent) takes the view to the end and follows the newest again. Requests wait while another day is shown
    /// (history), then apply to today's chat.
    private func consume() {
        let pending = model.scrollRequests.filter { $0.generation > model.scrollHandled }
        guard let newest = pending.last, model.viewingToday else { return }
        model.scrollHandled = newest.generation
        // After this update's rows are in the list, so a new item has its place.
        DispatchQueue.main.async {
            var scroll: (TranscriptScrollRequest.Reason, String, Bool)?
            var end: Bool?
            for request in pending {
                let target = frame(of: request.target).map { $0.minY...max($0.minY, $0.maxY) }
                switch place.follow.decide(request, target: target,
                                           viewport: model.chatTranscriptHeight, reduceMotion: reduceMotion, at: Date()) {
                case .none:
                    break
                case let .scroll(target, animated):
                    if scroll.map({ request.reason >= $0.0 }) ?? true { scroll = (request.reason, target, animated) }
                case let .end(animated):
                    end = animated
                case let .pill(shown):
                    foot.setPill(TranscriptPill.merged(foot.pill, shown))
                    foot.setUnseen(false)
                }
            }
            if let animated = end {
                // the owner's own message or answer: the end, followed from there (the arrow hides on the way)
                place.follow.follow()
                foot.setUnseen(false)
                if animated { foot.goingDown() }
                toBottom(animated: animated)
            } else if let (_, target, animated) = scroll {
                if foot.pill?.target == target { foot.setPill(nil) }
                bring(target, animated: animated)
            }
        }
    }

    private func bring(_ target: String, animated: Bool, anchor: UnitPoint = .top) {
        place.follow.scrolledByFERB(at: Date(), settle: animated ? 0.6 : 0.15)
        place.ferbScrolledAt = Date().addingTimeInterval(animated ? 0.6 : 0.15)
        place.list.reveal(target, holder: place.list.holder(of: target), anchor: anchor, animated: animated)
    }

    /// To the end, following from there: the settle outlasts the list's 0.3 s glide, so none of its frames counts as
    /// the owner's scrolling (one that did stopped the following and held back FERB's next answer for 10 s).
    private func toBottom(animated: Bool) {
        place.follow.scrolledByFERB(at: Date(), settle: animated ? 0.6 : 0.1, toEnd: true)
        place.ferbScrolledAt = Date().addingTimeInterval(animated ? 0.6 : 0.1)
        place.list.toEnd(animated: animated)
    }
}

/// The owner's request, then FERB's substantive plan, connection line, question and answer.
/// Canned transport acknowledgements stay archived but are not presented (owner, 2026-10-29). A running task's steps
/// reach the live line under its plan when no card row or checklist line shows them (APP-1159, superseding 2026-10-24's
/// "only the N active tasks row"; ConversationArchive.showTaskLine).
/// Several asks (ORCH-319): the first reply's bubble, then the card, whose rows and footer are the answer.
/// How wide a message gets (owner 2026-11-09: "the space between ferb res and my msg shodl increase with reply boxes adn
/// ohther boxes not affected"): what it has in the chat at its standard width (440 pt less the chat's 25 pt sides). A
/// wider chat keeps FERB's messages on the left and the owner's on the right at this size, the extra width between them.
enum ChatSide {
    static let width: CGFloat = ChatWindowFrames.standardSize.width - 50
}

private struct TurnView: View {
    let turn: ConversationTurn
    let answeredBelow: Bool
    /// The boxes a later entry draws (APP-769).
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if turn.preview {
                // The intro's suggested task (kb area app): how FERB would do it, nothing done.
                Label("Preview · nothing here is done", systemImage: "eye")
                    .font(Ink.caption.font).foregroundStyle(Tone.textFaint)
            }
            RequestView(turn: turn, model: model, show: { model.showIdentifier($0, turnID: turn.id) })
            // RQ-G23 (re.notch.slip "Picking up"): a task carried on from another day says so once, in code's words
            if let picking = turn.pickingUp { ChatLine(picking) }
            // under the owner's bubble, on the chat's whole width (not FERB's capped side), so it stays at the right
            // edge at every chat width
            if let lead = turn.mergedInto {
                let turns = model.shownArchive.turns
                let leadIndex = turns.firstIndex { $0.requestID == lead }
                MergedLabel(lead: leadIndex.map { turns[$0] },
                            leadIsAbove: (leadIndex ?? 0) < (turns.firstIndex { $0.id == turn.id } ?? 0))
            }
            if NotchModel.isSlip(turn) {
                // APP-1161 (re.request): a request FERB did something for is one slip that changes in place
                // at most a message's width with its reply gutter in it, as FERB's side always was: a wider chat
                // leaves the card as it was at the standard width (APP-816), so a resize never re-wraps its words
                RequestSlip(turn: turn, answeredBelow: answeredBelow, hidden: hidden, model: model)
                    .frame(maxWidth: ChatSide.width, alignment: .leading)
            } else {
                ferbSide.frame(maxWidth: ChatSide.width, alignment: .leading)
            }
        }
    }

    /// FERB's side of the turn, at most a message's width (ChatSide).
    private var ferbSide: some View {
        VStack(alignment: .leading, spacing: 7) {
            // APP-1156: while FERB works out its reply, the dots alone
            if turn.showsTyping { TypingDots() }
            FirstReplyView(turn: turn, model: model)
            if let cards = turn.receiptCards {
                ResultCardsView(cards: CardBoxes.shown(cards, hiding: hidden), turnID: turn.id, model: model,
                                keptAtBubble: turn.taskGoal == nil)
            }
            if let checklist = turn.checklist, turn.card == nil {
                StepChecklistView(checklist: checklist, turn: turn, model: model)      // APP-894
            }
            if let card = turn.card {
                TurnCardView(card: card, turn: turn, model: model)
                // Step 8e: the task's cards (payments, sends, links, files) under its card's footer.
                if let cards = turn.cards {
                    ResultCardsView(cards: CardBoxes.shown(cards, hiding: hidden), turnID: turn.id, model: model,
                                    keptAtBubble: turn.taskGoal == nil)
                }
            }
            ForEach(Array((turn.parts ?? []).enumerated()), id: \.offset) { _, part in    // parts saved before cards
                if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    FerbBubble { MarkdownContent(part).equatable() }
                }
            }
            // A question FERB asked stays here unless it was itself shown below.
            if let question = turn.question,
               !model.shownArchive.repliesBelow(turn.id).contains(where: { $0.part == .question }) {
                FerbBubble { MarkdownContent(question).equatable() }
            }
            if answeredBelow {
                Text("Answered below").ink(.caption, .faint)
            } else {
                AnswerView(turn: turn, answerEntry: turn.answerEntryID, hidden: hidden, model: model)
            }
            // The turn's one live line, last on FERB's side, under what FERB said so far (APP-1153): a connection line,
            // a hand-off's planning line under its ack, a lookup's line under a reply still being written, the task's
            // own line under its plan (APP-1159); never a line under the dots but a connection's (APP-1156)
            if let live = turn.shownLiveLine { LiveLineView(progress: live) }
        }
    }
}

/// The owner's message on the right. A task this chat didn't send has no owner message: its goal is FERB's
/// description, shown on FERB's side.
private struct RequestView: View {
    let turn: ConversationTurn
    @ObservedObject var model: NotchModel
    /// The owner's "Let the AI see" for an identifier kept sealed from this message (GATE-602).
    var show: ((String) -> Void)? = nil

    /// The memories kept from this message (its answer's note cards), drawn here rather than as cards.
    private var notes: [ResultCard] {
        guard turn.taskGoal == nil else { return [] }
        return ((turn.receiptCards ?? []) + (turn.cards ?? [])).filter { $0.type == "note" }
    }

    var body: some View {
        if let goal = turn.taskGoal {
            // a task this chat didn't send (scheduled, from the phone): its name, no bubble (notch.chat.owner)
            Text(goal.isEmpty ? "A task from earlier" : "A task from earlier: " + goal).ink(.caption, .faint)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            let shown = turn.shownGiven         // his pasted links and long pastes as things, his words without them
            HStack {
                Spacer(minLength: 0)
                // the free space on its left is the message's too, for its reply arrow (QuotableBubble); the owner's
                // blue, the kit's corner (APP-576, notch.chat.owner)
                if turn.sources.isEmpty && shown.things.isEmpty {
                    quotable(VStack(alignment: .leading, spacing: 6) {
                        // the message it quotes (a reply), above his words
                        if let quote = turn.replyTo { SentQuoteLine(quote: quote, model: model) }
                        NativeMessageText(KeptLines.marked(turn.request, notes: notes))
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                    .background(Lamp.blue, in: Radius.shape(Radius.surface))
                    .help(turn.createdAt.formatted(date: .omitted, time: .shortened)))
                    .frame(maxWidth: ChatSide.width, alignment: .trailing)     // as wide as at the standard width
                } else {
                    // what he gave as the things they are, his words under them (re.given.sent, the lab's ThingBubble)
                    quotable(SentThingsBubble(words: shown.words, files: turn.sources, model: model, quote: {
                        if let quote = turn.replyTo { SentQuoteLine(quote: quote, model: model) }
                    }, hasQuote: turn.replyTo != nil, width: min(336, ChatSide.width - QuotableBubble.gutter - 2 * Space.s),
                       given: shown.things, sentAt: turn.createdAt)
                    .help(turn.createdAt.formatted(date: .omitted, time: .shortened)))
                    .frame(maxWidth: ChatSide.width, alignment: .trailing)
                }
            }
            // on its way: there at once, a little dim, until FERB has it (re.given.sent "Still sending")
            .opacity(model.sendingTurns.contains(turn.id) ? 0.6 : 1)
            .animation(Motion.quick, value: model.sendingTurns.contains(turn.id))
            // sent while FERB couldn't be reached: it goes when FERB is back (re.notch.trouble "Offline, a message waits")
            if model.waitingTurns.contains(turn.id) {
                Text("Sends when FERB is back").ink(.caption, .faint)
                    .frame(maxWidth: ChatSide.width, alignment: .trailing)
                    .transition(.arrive)
            }
            // couldn't be sent: why, under it, with Try again (re.given.sent "Couldn’t send")
            if let why = model.unsentTurns[turn.id] {
                HStack(spacing: Space.s) {
                    Spacer(minLength: 40)
                    Text(why).ink(.caption, color: Lamp.redSoft).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { model.tryAgain(turn.id) }.buttonStyle(.ferb(.regular, compact: true))
                }
                .frame(maxWidth: ChatSide.width, alignment: .trailing)
                .transition(.arrive)
            }
            // RQ-G24 (re.memory.kept): what FERB kept from his words, one quiet line under them with Undo; no card
            if !notes.isEmpty { KeptLines(notes: notes, message: turn.request, model: model) }
            // A secret FERB hid in the message (task 11): code's reminder under it (notch.chat.owner, "A secret in
            // your message")
            if let notice = turn.hiddenNotice {
                HStack {
                    Spacer(minLength: 28)
                    // FERB's note under his message, faint and trailing, no mark (notch.chat.owner, HiddenNote)
                    Text(notice).ink(.caption, .faint).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: ChatSide.width - 28, alignment: .trailing)
                }
                // GATE-602: the owner may let the AI see one kept identifier; it lasts until taken back in Settings
                ForEach(turn.sealed ?? [], id: \.name) { kept in
                    HStack {
                        Spacer(minLength: 28)
                        if kept.shown {
                            Text("FERB can read “\(kept.name)” now.").ink(.caption, .faint)
                        } else if let show {
                            Button("Let FERB read “\(kept.name)”") { show(kept.name) }
                                .buttonStyle(.ferb(.quiet, compact: true))
                                .help("FERB stops hiding this value from the service it thinks with, until you change it in Settings → Data.")
                        }
                    }
                    .frame(maxWidth: ChatSide.width - 28, alignment: .trailing)
                }
            }
        }
    }
}

extension RequestView {
    /// The owner's bubble with the free space on its left, where its reply arrow shows once its entry id is known.
    @ViewBuilder func quotable<Bubble: View>(_ bubble: Bubble) -> some View {
        if let reply = model.bubbleReply(entryID: turn.entryID, kind: "message", owner: true, text: turn.request) {
            bubble.modifier(QuotableBubble(quote: reply.quote, side: .owner, model: model))
        } else {
            bubble.padding(.leading, QuotableBubble.gutter)
        }
    }
}

/// A late entry (L6): a one-line quote of its request, then FERB's question or the answer. A later answer said right
/// under its own turn (APP-914) needs no quote.
private struct LateReplyView: View {
    let reply: ConversationReply
    let turn: ConversationTurn
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !model.shownArchive.followsItsTurn(reply) {
                // a late answer quotes its request in one line (APP-580; notch.chat.ferb, "Late answers")
                HStack(spacing: 5) {
                    Image(systemName: "arrowshape.turn.up.left").font(.system(size: 9, weight: .semibold))
                    Text(turn.quote.isEmpty ? "A task from earlier" : turn.quote).lineLimit(1).truncationMode(.tail)
                }
                .font(Ink.caption.font).foregroundStyle(Tone.textFaint)
                .padding(.leading, Space.xs)
                .help(turn.taskGoal ?? turn.request)
                .accessibilityLabel("Reply to: " + (turn.quote.isEmpty ? "a task from earlier" : turn.quote))
            }
            // a later answer (APP-914) is its own entry; otherwise the reply shows its turn's answer
            let answerEntry = reply.said != nil ? reply.entryID : turn.answerEntryID
            if reply.part == .question, let question = turn.question {
                // The question was shown here; the final answer follows it unless it went further below.
                FerbBubble { MarkdownContent(question).equatable() }
                if !model.shownArchive.repliesBelow(turn.id).contains(where: { $0.part == .answer }) {
                    AnswerView(turn: turn, answerEntry: answerEntry, hidden: hidden, model: model)
                }
            } else {
                AnswerView(turn: turn, answerEntry: answerEntry, hidden: hidden, model: model)
            }
        }
    }
}

/// A background message, with typed reminder cards above it and attributed outside text kept as a quote. A timer's or
/// reminder's arrival is its one box (APP-769): no bubble repeats it, and a reminder's own words show inside the box.
struct NoticeView: View {
    let notice: ConversationNotice
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            let boxSays = CardBoxes.boxSays(notice)
            ForEach(Array(CardLayout.above(CardBoxes.shown(notice.cards ?? [], hiding: hidden)).enumerated()),
                    id: \.offset) { _, card in
                ReminderCard(card: card, words: CardBoxes.words(notice), model: model).padding(.trailing, 28)
            }
            if !boxSays { message }
        }
        .help((notice.noticedAt ?? notice.createdAt).formatted(date: .omitted, time: .shortened))
    }

    private var message: some View {
        FerbBubble(reply: model.bubbleReply(entryID: notice.sourceEntryID, kind: "notice", owner: false,
                                            text: notice.text)) {
            VStack(alignment: .leading, spacing: 6) {
                NativeMessageText(notice.text)
                // What FERB learned, each confirmed or turned down here.
                ForEach(notice.proposals ?? [], id: \.id) { proposal in
                    if proposal.kind == "guess" {
                        GuessRow(notice: notice, proposal: proposal, model: model)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            NativeMessageText(proposal.text, size: Ink.note.size)
                            if let decision = proposal.decision {
                                NoticeResult(words: decision == "confirmed" ? "Confirmed" : "Marked not right")
                            } else {
                                HStack(spacing: Space.s) {
                                    Button("Confirm") { model.decideLearning(noticeID: notice.id, proposalID: proposal.id, confirm: true) }
                                        .buttonStyle(.ferb(.regular, compact: true))
                                    Button("Not right") { model.decideLearning(noticeID: notice.id, proposalID: proposal.id, confirm: false) }
                                        .buttonStyle(.ferb(.quiet, compact: true))
                                }
                            }
                        }
                        .noticeRow()
                    }
                }
                // Step 12c: its cards (an import's examples as note cards) and a button for each page it names. More than
                // one (a burst told as one notice, MEM-463) is a list that opens.
                NoticeNotes(cards: (notice.cards ?? []).filter { $0.type == "note" }, model: model)
                // a page to open: Review the one regular button, the others quiet (re.notch.notices)
                HStack(spacing: Space.s) {
                    ForEach(Array(CardLayout.pages(notice.cards ?? []).enumerated()), id: \.offset) { _, card in
                        if card.page == "memory" {
                            Button(card.line ?? "Open the Memory page") { model.onOpenMemory?(card.importedFrom) }
                                .buttonStyle(.ferb(.quiet, compact: true))
                        } else if card.page == ResultCard.reviewPage {
                            // MEM-485: the day's note opens the review list, the Memory page's To check
                            Button(card.line ?? "Review") { model.openReview() }
                                .buttonStyle(.ferb(.regular, compact: true))
                        } else if card.page == "phone" {
                            Button(card.line ?? PhoneWords.openPhoneSettings) { model.onOpenPhone?() }
                                .buttonStyle(.ferb(.quiet, compact: true))
                        }
                    }
                }
                ForEach(Array(notice.quotes.enumerated()), id: \.offset) { _, quote in
                    // words from outside, as a quote with where they came from (re.notch.notices)
                    VStack(alignment: .leading, spacing: 3) {
                        NativeMessageText(quote.text, size: Ink.note.size)
                        if !quote.origin.isEmpty {
                            Text(quote.origin).ink(.caption, .faint)
                        }
                    }
                    .padding(.leading, Space.s)
                    .overlay(alignment: .leading) { Capsule().fill(Tone.textFaint).frame(width: 2) }
                    .accessibilityLabel("Quote from \(quote.origin): \(quote.text)")
                }
            }
        }
        .help((notice.noticedAt ?? notice.createdAt).formatted(date: .omitted, time: .shortened))
    }
}

/// One of FERB's older guesses (L36): Keep, Drop, or the owner's own words saved instead.
private struct GuessRow: View {
    let notice: ConversationNotice
    let proposal: LearningProposal
    @ObservedObject var model: NotchModel
    @State private var words = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NativeMessageText(proposal.text, size: Ink.note.size)
            if let decision = proposal.decision {
                NoticeResult(words: ["kept": "Kept", "dropped": "Dropped", "edited": "Saved in your words"][decision] ?? decision)
            } else {
                HStack(spacing: Space.s) {
                    Button("Keep") {
                        model.decideGuess(noticeID: notice.id, proposalID: proposal.id, action: "keep", text: nil)
                    }.buttonStyle(.ferb(.regular, compact: true))
                    Button("Drop") {
                        model.decideGuess(noticeID: notice.id, proposalID: proposal.id, action: "drop", text: nil)
                    }.buttonStyle(.ferb(.quiet, compact: true))
                }
                // the lab's quiet field (re.notch.notices, "Older guesses"): fill1, no border
                TextField("", text: $words, prompt: Text("Or type it in your own words…").foregroundStyle(Tone.textFaint))
                    .textFieldStyle(.plain)
                    .font(.system(size: Ink.note.size))
                    .foregroundStyle(Tone.text)
                    .padding(.horizontal, Space.s)
                    .frame(maxWidth: .infinity, minHeight: Metric.control, alignment: .leading)
                    .background(Tone.fill1, in: Radius.shape(Radius.control))
                    .onSubmit {
                        let typed = words.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !typed.isEmpty else { return }
                        model.decideGuess(noticeID: notice.id, proposalID: proposal.id, action: "edit", text: typed) { ok in
                            if ok { words = "" }       // a refused edit keeps the typed words to fix
                        }
                    }
            }
        }
        .noticeRow()
    }
}

/// What the owner answered to a notice's row, in the buttons' place (re.notch.notices): a dim tick and the words.
struct NoticeResult: View {
    let words: String
    var body: some View {
        HStack(spacing: 5) {
            Tick(size: 9, color: Tone.textDim, drawsIn: false)
            Text(words).ink(.caption, .dim)
        }
        .transition(.arrive)
    }
}

extension View {
    /// One thing in a notice to answer, in its own inner box (re.notch.notices, NoticeRow).
    func noticeRow() -> some View {
        padding(Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.fill1, in: Radius.shape(Radius.inner))
    }
}

/// The turn's one live line, its words only (APP-1156: no seconds count), replaced in place and removed when the answer
/// arrives (L8, fix wave 7): a connection line (offline, reconnected), or a `planning` line in the engine's words: a
/// hand-off's planning line under its ack (ORCH-747), a lookup's line under a reply still being written (ORCH-766), or a
/// task's own line under its plan, in code's words from its tool calls (APP-1159). A planning or task line's words fade
/// from one to the next; under Reduce Motion they change without the fade.
struct LiveLineView: View {
    let progress: LiveProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let change = Self.wordChange(planning: progress.planning || progress.task, reduceMotion: reduceMotion)
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                // a planning or task line sweeps while it shows (the kit's Shimmer); a connection line stays plain
                ShimmerText(progress.text, .caption, color: Tone.textDim, live: progress.planning || progress.task)
                    .id(progress.text)
                    // the kit's LiveLine change (re.notch): the old words lift away and the new ones rise in, blurred
                    .transition(change == nil ? .identity
                                : .asymmetric(insertion: .modifier(active: Arrives(shown: false, rise: 5, blur: 3), identity: Arrives(shown: true)),
                                              removal: .modifier(active: Arrives(shown: false, rise: -5, blur: 3), identity: Arrives(shown: true))))
            }
            // the sweep alone shows the work is at it: no spinner after the words (the owner, 2026-12-04, APP-1186)
        }
        .animation(change, value: progress.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.planning || progress.task ? progress.text : "Connection: " + progress.text)
    }

    /// How one line's words give way to the next: a short fade for a planning line's; none under Reduce Motion, nor
    /// for a connection line (drawn as before).
    static func wordChange(planning: Bool, reduceMotion: Bool) -> Animation? {
        planning && !reduceMotion ? Motion.enter : nil
    }
}

struct AnswerView: View {
    @Environment(\.inSlip) private var inSlip
    let turn: ConversationTurn
    /// The engine's id of the answer shown (its reply arrow's quote); nil: it offers no reply.
    var answerEntry: String?
    /// The boxes a later entry draws (APP-769): their cards aren't drawn here; their lines still leave the text.
    var hidden: Set<String> = []
    @ObservedObject var model: NotchModel

    /// What the body draws, worked out from the turn once per body rather than once per read (each read parsed the
    /// whole answer again; a long chat redraws many answers).
    private struct Parts {
        /// The answer's own lines drawn on their own (ORCH-319), cut from its text.
        let split: AnswerParts
        let visibleParts: SitesContactedParts
        let fullParts: SitesContactedParts
        let displayedSites: String
        let codeLines: [String]
        /// Typed cards (step 8e): each drawn in place of the line it stands for; a turn saved before cards has none.
        let cards: [ResultCard]
        let drawn: [ResultCard]
        let cardFiles: Set<String>

        init(turn: ConversationTurn, hidden: Set<String>) {
            split = AnswerParts(answer: turn.visibleAnswer, note: turn.note, lines: turn.codeLines ?? [])
            let codeSites = split.lines.first { $0.hasPrefix("Sites contacted:") }.map {
                $0.dropFirst("Sites contacted:".count).trimmingCharacters(in: .whitespaces)
            }
            visibleParts = SitesContactedParts(split.body)
            fullParts = SitesContactedParts(turn.answer)
            displayedSites = codeSites ?? (visibleParts.sites.isEmpty ? fullParts.sites : visibleParts.sites)
            cards = turn.cards ?? []
            drawn = CardBoxes.shown(cards, hiding: hidden)
            cardFiles = Set(CardLayout.files(cards).compactMap(\.path))
            codeLines = CardLayout.remaining(split.lines.filter { !$0.hasPrefix("Sites contacted:") }, cards)
        }

        /// A collapsed answer's own lines ("Couldn't confirm", code's lines) stay in view under the fade.
        var collapsedLines: NSAttributedString? {
            let gaps = GapLines(visibleParts.answer).reasons          // code's "Not done:" lines too (APP-978)
            guard split.note != nil || !codeLines.isEmpty || !gaps.isEmpty else { return nil }
            return MarkdownTextAttributes.annotations(note: split.note, lines: codeLines, gaps: gaps)
        }
    }

    var body: some View {
        let parts = Parts(turn: turn, hidden: hidden)
        let split = parts.split, visibleParts = parts.visibleParts, fullParts = parts.fullParts
        let displayedSites = parts.displayedSites, codeLines = parts.codeLines, cards = parts.cards
        let drawn = parts.drawn, cardFiles = parts.cardFiles, collapsedLines = parts.collapsedLines
        // A card's rows and footer are the answer; its text is kept for history, voice and older clients.
        if !turn.answer.isEmpty && turn.card == nil {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(CardLayout.above(drawn).enumerated()), id: \.offset) { _, card in
                    ReminderCard(card: card, model: model).padding(.trailing, 28)  // a reminder: FERB's text under it
                }
                // Nothing left once the cards say their lines (a timer's "Timer set"): no empty bubble
                let details = turn.displayText != nil && turn.visibleAnswer != turn.answer
                // what didn't happen (ORCH-789) is under the bubble in the dim ink, not inside it (notch.chat.ferb)
                // a comparison card draws the answer's table as the comparison; the words keep the rest (APP-1192)
                let compares = drawn.contains { $0.type == "comparison" }
                let table = compares ? AnswerTable.first(in: visibleParts.answer) : nil
                let words = CardLayout.bubble(table != nil ? AnswerTable.removingFirst(from: visibleParts.answer)
                                              : visibleParts.answer, cards, note: split.note, lines: [])
                // a long answer in a request's slip is a document with Read (APP-1192, re.thing.answers, way A)
                let long = inSlip && !details && turn.status != "failed" && words.map {
                    LongAnswer.isLong($0, width: model.bodyWidth - 72, viewport: model.preferredTranscriptHeight)
                } == true
                // RQ-G5, T18 (re.sites "In an answer"): its links as the pages they are, never a raw address
                let linked = words.map { AnswerLinks.split($0, titles: AnswerLinks.titles(cards)) }
                let shown = linked.flatMap { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.text }
                let chips = linked?.chips ?? []
                if long, let words {
                    LongAnswerThing(answer: LongAnswer(title: turn.taskName ?? turn.taskGoal ?? "FERB’s answer", words: words,
                                                       from: turn.sources.count == 1 ? turn.sources[0].lastPathComponent : nil))
                } else if shown != nil || !chips.isEmpty {
                    FerbBubble(reply: model.bubbleReply(entryID: answerEntry, kind: "answer", owner: false,
                                                        text: turn.visibleAnswer)) {
                        VStack(alignment: .leading, spacing: Space.s) {
                            if let shown, inSlip && turn.status == "failed" {
                                // a request that failed as a whole: the reason in the failure's red (re.notch.trouble)
                                NativeMessageText(shown, size: Ink.note.size, markdown: true, color: Palette.redSoftText)
                            } else if let shown {
                                // An answer taller than the chat area shows about half of it, the rest on Show more:
                                // the same text (APP-719, APP-725). The threshold follows the height the owner set
                                // (APP-587). One pair of words for every fold (notch.chat.ferb, APP-1192).
                                CollapsibleText(key: ExpansionState.key(turn: turn.id, item: "answer"),
                                                kind: .answer(viewport: model.preferredTranscriptHeight),
                                                target: TranscriptTarget.answer(turn: turn.id),
                                                more: "Show more", model: model, whenCollapsed: collapsedLines) {
                                    MarkdownContent(shown, note: split.note).equatable()
                                }
                            }
                            if !chips.isEmpty { AnswerSiteChips(chips: chips, model: model) }
                        }
                    }
                }
                if !codeLines.isEmpty {
                    NativeMessageText(MarkdownTextAttributes.annotations(note: nil, lines: codeLines))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.xs + 3)
                        .padding(.top, 2)
                }
                if details {
                    // the rest of what FERB said, under the answer, opening in place (notch.chat.ferb, Details)
                    DetailsFold(key: ExpansionState.key(turn: turn.id, item: "details"),
                                target: TranscriptTarget.answer(turn: turn.id), model: model) {
                        MarkdownContent(DetailsWords.rest(of: fullParts.answer, after: visibleParts.answer),
                                        size: Ink.note.size, secondary: true).equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                let cardsView = ResultCardsView(cards: drawn, turnID: turn.id, model: model, keptAtBubble: turn.taskGoal == nil)
                    .environment(\.answerTable, table).environment(\.requestName, turn.taskName)
                if inSlip && turn.status == "failed" && (CardLayout.below(drawn).count + CardLayout.files(drawn).count) > 0 {
                    // what was already done when it couldn't finish stays as things, under a hairline (re.thing.failed)
                    AlreadyDone { cardsView }
                } else {
                    cardsView
                }
                // RQ-G25 (re.memory.used): what FERB relied on from memory for this answer (ORCH-831), as one line
                UsedMemoryLines(turn: turn.id, uses: turn.usedMemory ?? [], model: model)
                // a turn from before link cards; only plain hosts are sites (the line is a count today, "2 sites", as
                // slipSites reads it)
                let olderSites = VisitedSites(displayedSites).all.filter { VisitedSites.link($0) != nil }
                if !olderSites.isEmpty && CardLayout.links(cards).isEmpty && !inSlip {
                    VisitedSitesView(sites: VisitedSites(hosts: olderSites), model: model)
                }
            }
            .transcriptAnchor(TranscriptTarget.answer(turn: turn.id))
        }
        if turn.showsDraftLine {
            // the kit's ChatLine with its spinner after the words (notch.chat.ferb; APP-1186 keeps this one)
            HStack(spacing: 6) {
                Text("Draft, still answering").ink(.caption, .faint)
                Spinner(size: 9, color: Tone.textFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Space.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Draft, still answering")
        }
        if let notice = turn.responseNotice {
            // the draft stopped before its final answer: one grey line, the kit's ChatLine (notch.chat.ferb)
            Text(notice).ink(.caption, .faint).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Space.xs)
        }
        if turn.responseNotice == nil && !["done", "working", "merged"].contains(turn.status) && turn.card == nil
            && !turn.preview, let word = Self.statusWord(turn.status, inSlip: inSlip) {
            // ORCH-651: a task delivered with gaps says so in words, beside the answer's "Not done:" lines; a small
            // word on a quiet capsule (PHN-773). In a slip its head already says how it ended.
            StatusWord(text: word, color: turn.status == "done_with_gaps" ? Lamp.amber
                       : (turn.status == "failed" ? Lamp.redSoft : Tone.textDim))
        }
        if turn.offersReport { ReportRow(turn: turn, model: model) }
        // APP-1165: the fix beside the answer, whatever its status; an answer saved before fixes keeps its offer of
        // another service (ORCH-315), drawn by the same row
        if let fix = turn.shownFix { FixRow(fix: fix, turn: turn, model: model) }
        // files without a card (APP-1192, re.thing.files): one look for a file, in a slip the thing, else the answer's file
        let files = turn.artifacts.filter { !cardFiles.contains($0.path) }
        if inSlip && files.count > 1 {
            FilesThing(urls: files, model: model)
        } else {
            ForEach(files, id: \.self) { url in
                if inSlip { FileThing(url: url, model: model) } else { AnswerFile(url: url, model: model) }
            }
        }
    }
}

extension AnswerView {
    /// The status word under an answer, never a raw engine word (PHN-773): what was delivered with gaps, and how a
    /// request ended otherwise. Inside a slip only the gaps' words show: the slip's head says the rest.
    static func statusWord(_ status: String, inSlip: Bool) -> String? {
        switch status {
        case "done_with_gaps": return "Delivered, with parts not done"
        case _ where inSlip: return nil
        case "failed": return "Couldn’t finish"
        case "stopped": return "Stopped by you"
        case "interrupted": return "Stopped when FERB restarted"
        default: return nil                       // never a raw engine word (notch.chat.ferb)
        }
    }
}

/// A neutral FERB message on the left (APP-576): frosted, the kit's bubble fill and corner. With `reply` (its entry id
/// is known) it can be replied to: the arrow sits in the free space on its right. Inside a request's slip
/// (APP-1161) it gives up its own surface: the slip is the one object, and its reply arrow is the slip's.
struct FerbBubble<Content: View>: View {
    var reply: BubbleReply? = nil
    @ViewBuilder let content: Content
    @Environment(\.inSlip) private var inSlip

    var body: some View {
        if inSlip {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Group {
                if let reply {
                    bubble.modifier(QuotableBubble(quote: reply.quote, side: .ferb, model: reply.model,
                                                   cornerRadius: Radius.surface))
                } else {
                    bubble.padding(.trailing, QuotableBubble.gutter)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var bubble: some View {
        content
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            .background(Tone.fill2, in: Radius.shape(Radius.surface))
    }
}

private struct SitesContactedParts {
    let answer: String
    let sites: String

    init(_ source: String) {
        guard let range = source.range(of: #"(?m)^Sites contacted:\s*(.+)$"#, options: .regularExpression) else {
            answer = source
            sites = ""
            return
        }
        let line = String(source[range])
        sites = line.replacingOccurrences(of: #"^Sites contacted:\s*"#, with: "",
                                          options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        answer = String(source[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A notice's note cards (MEM-463): one shows as it is; more are a list that opens ("Show all N" / "Show less"), so a
/// burst of facts told as one notice stays one line in the chat.
struct NoticeNotes: View {
    let cards: [ResultCard]
    @ObservedObject var model: NotchModel
    @State private var open: Bool

    init(cards: [ResultCard], model: NotchModel, open: Bool = false) {
        self.cards = cards
        self.model = model
        _open = State(initialValue: open)
    }

    var body: some View {
        if cards.count == 1, let card = cards.first {
            NoteCard(card: card, model: model)
        } else if cards.count > 1 {
            // one shows, then "Show all N" opens the rest in place (re.notch.notices, "Notes")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array((open ? cards : Array(cards.prefix(1))).enumerated()), id: \.offset) { _, card in
                    NoteCard(card: card, model: model)
                }
                Hoverable(radius: Radius.chip, rest: .clear, action: { withAnimation(Motion.move) { open.toggle() } }) { hover in
                        HStack(spacing: 4) {
                            Text(open ? MemoryReview.showLess : MemoryReview.showAll(cards.count))
                                .ink(.label, hover ? .primary : .dim)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Tone.textFaint).rotationEffect(.degrees(open ? 180 : 0))
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                }
                .padding(.leading, -6)
                .accessibilityLabel(open ? MemoryReview.showLess : MemoryReview.showAll(cards.count))
            }
        }
    }
}

/// RQ-G24: under the owner's bubble, each memory kept from it: "Kept for next time" (or "Kept: <FERB's words>") with a
/// quiet Undo that sets it aside (`memory.retract`, which can be brought back on the Memory page), then "Not kept".
struct KeptLines: View {
    let notes: [ResultCard]
    let message: String
    @ObservedObject var model: NotchModel
    @State private var busy: Set<String> = []

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.xxs) {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                HStack(spacing: Space.s) {
                    Text(note.keptLine(in: message)).ink(.caption, .faint)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if note.keptUndoable, let id = note.itemID {
                        Button("Undo") {
                            busy.insert(id)
                            model.retractMemory(itemID: id) { _ in busy.remove(id) }
                        }
                        .buttonStyle(.ferb(.quiet, compact: true))
                        .disabled(busy.contains(id))
                    }
                }
                .transition(.arrive)
            }
        }
        .frame(maxWidth: ChatSide.width, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(Motion.quick, value: notes.map(\.state))
    }

    /// His words in white with the kept part marked as a reader marks a line (white 26%, no underline: re.memory.kept).
    static func marked(_ message: String, notes: [ResultCard]) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: NativeMessageText(message, size: Ink.body.size,
                                                                                 color: .white).text)
        for note in notes where note.keptUndoable {
            guard let range = note.keptRange(in: message) else { continue }
            let span = NSRange(range, in: message)
            guard span.location != NSNotFound, NSMaxRange(span) <= text.length else { continue }
            text.addAttribute(.backgroundColor, value: NSColor.white.withAlphaComponent(0.26), range: span)
        }
        return text
    }
}

/// RQ-G21 (re.notch.finished "A long day"): the day's earlier requests folded into one line that opens on a click.
struct EarlierTodayLine: View {
    let requests: Int
    @ObservedObject var model: NotchModel

    var body: some View {
        Button { model.expandedText.toggle(NotchModel.earlierTodayFold) } label: {
            HStack(spacing: Space.s) {
                Text(EarlierToday.line(requests)).ink(.caption, .faint)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Tone.textFaint)
                Spacer()
            }
            .padding(.leading, Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        .accessibilityHint("Shows the requests from earlier today")
    }
}

/// RQ-G5, T18: the pages an answer links to, each its site's icon and the page's name (the kit's SiteChip); a click
/// opens it.
struct AnswerSiteChips: View {
    let chips: [AnswerLinks.Chip]
    @ObservedObject var model: NotchModel

    var body: some View {
        FlowRow(spacing: 6) {
            ForEach(chips, id: \.url) { chip in
                Button { if let url = URL(string: chip.url) { model.openURL(url) } } label: {
                    SiteChip(chip.host, title: chip.title)
                }
                .buttonStyle(.plain)
                .pointingHand()
                .accessibilityLabel("Open \(chip.title ?? chip.host)")
            }
        }
    }
}

/// RQ-G25 (re.memory.used) with ORCH-831: the memories an answer relied on, kept to one small line under it (the owner,
/// 2026-12-05: "keep it an expandable line so we're not flooded with the memory list"). One: the lab's line itself. More:
/// one quiet "Used N memories" line with its chevron, which opens each in place as its own line with Change and closes
/// again; open or closed is kept per answer (`expandedText`). None: nothing.
struct UsedMemoryLines: View {
    let turn: UUID
    let uses: [AnswerMemory]
    @ObservedObject var model: NotchModel

    var body: some View {
        if uses.count == 1, let use = uses.first {
            UsedMemoryLine(use: use, model: model)
        } else if uses.count > 1 {
            let key = ExpansionState.key(turn: turn, item: "memory")
            let open = model.expandedText.isOpen(key)
            let words = "Used \(uses.count) memories"
            Hoverable(radius: Radius.chip, rest: .clear, action: { withAnimation(Motion.move) { model.expandedText.toggle(key) } }) { hover in
                HStack(spacing: 4) {
                    Text(words).ink(.caption, hover ? .dim : .faint)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Tone.textFaint).rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.horizontal, 6)
                .frame(height: 20)
            }
            .padding(.leading, Space.m - 6)   // its words under a line's, past the hover's own inset
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(words)
            .accessibilityValue(open ? "Open" : "Closed")
            if open {
                ForEach(uses, id: \.id) { use in UsedMemoryLine(use: use, model: model) }
            }
        }
    }
}

/// RQ-G25 (re.memory.used): under an answer FERB gave with something it remembers, the memory ("Because you said “…”",
/// or "Because FERB noticed “…”" when they aren't his words) on one line with Change; changed in place (Save, Forget this), forgotten only after he saw what goes.
struct UsedMemoryLine: View {
    let use: AnswerMemory
    @ObservedObject var model: NotchModel
    @State private var editing: String?
    @State private var forgetting: [String]?
    @State private var busy = false
    @State private var whole: Bool

    init(use: AnswerMemory, model: NotchModel, editing: String? = nil, forgetting: [String]? = nil, whole: Bool = false) {
        self.use = use
        self.model = model
        _whole = State(initialValue: whole)
        _editing = State(initialValue: editing)
        _forgetting = State(initialValue: forgetting)
    }

    var body: some View {
        Group {
            if let going = forgetting {
                forgetQuestion(going)
            } else if editing != nil {
                changeCard
            } else if let state = use.state {
                HStack(spacing: Space.s) {
                    Text(state == "forgotten" ? "“\(use.words)”" : "\(lead)“\(use.words)”")
                        .ink(.caption, .faint).strikethrough(state == "forgotten", color: Tone.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(state == "forgotten" ? "Forgotten" : "Kept · corrected").ink(.caption, weight: .medium, .dim)
                }
                .padding(.leading, Space.m)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    // one line; a click on the words shows them whole (and cuts them again)
                    (Text(lead).foregroundColor(Tone.textFaint)
                        + Text("“\(use.words)”").foregroundColor(Tone.textDim))
                        .font(Ink.caption.font)
                        .lineLimit(whole ? nil : 1).truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: whole)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(Motion.move) { whole.toggle() } }
                        .pointingHand()
                    Spacer(minLength: 0)
                    Button("Change") { editing = use.words }.buttonStyle(.ferb(.quiet, compact: true))
                }
                .padding(.leading, Space.m)
            }
        }
        .animation(Motion.move, value: editing != nil)
        .animation(Motion.move, value: forgetting != nil)
    }

    /// "Because you said " for his own words (e1 §8 `origin` owner_stated); "Because FERB noticed " for any other
    /// origin (inferred, observed, third_party: the owner, 2026-12-05, "it noticed i wrote whatever, just state that").
    private var lead: String { use.saidByOwner ? "Because you said " : "Because FERB noticed " }

    private var changeCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("What FERB keeps").ink(.caption, .faint)
            FerbKit.FerbField("", text: Binding(get: { editing ?? "" }, set: { editing = $0 }))
                .onSubmit(save)
            HStack(spacing: Space.s) {
                Button("Save", action: save).buttonStyle(.ferb(.primary, compact: true))
                    .disabled(busy || (editing ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Forget this") {
                    busy = true
                    model.forgetPlan(itemID: use.id) { plan in busy = false; if let plan { forgetting = plan } }
                }
                .buttonStyle(.ferb(.quiet, compact: true)).disabled(busy)
            }
        }
        .card()
    }

    private func forgetQuestion(_ going: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Forget this? FERB deletes:").ink(.strong)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(going.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Circle().fill(Tone.textFaint).frame(width: 4, height: 4)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                        Text(line).ink(.note, .dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Your message stays in the chat. FERB won’t learn this again.").ink(.caption, .faint)
            HStack(spacing: Space.s) {
                // forgetting deletes (MEM-2): it asks first, the act in red, Return never answers it, Esc keeps it
                Button("Forget") {
                    busy = true
                    model.forgetMemory(itemID: use.id) { _ in busy = false; forgetting = nil; editing = nil }
                }
                .buttonStyle(.ferb(.destructive, compact: true)).disabled(busy)
                Button { forgetting = nil } label: { HStack(spacing: 6) { Text("Keep it"); KeyHint("esc") } }
                    .buttonStyle(.ferb(.regular, compact: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .card()
    }

    private func save() {
        guard let words = editing?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return }
        busy = true
        model.correctMemory(itemID: use.id, text: words) { ok in
            busy = false
            if ok { editing = nil }
        }
    }
}
