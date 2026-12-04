import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The notch and the chat's own states as FERB.app draws them (APP-1192, agent notch): FERB's replies, the greeting and
/// days, the composer's states, the shell, the pill and the menu bar, named like the lab's pictures
/// (`<screen id>--<state>.png`) in the folder FERB_REDESIGN_SHOTS names. Nothing is compared here.
@MainActor
final class NotchChatShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-redesign-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    // MARK: Drawing

    /// The open notch (its title row and the chat column) over FERB's black, at the chat's default width. Laid out
    /// once first, so what reports its own height (the question's band on the composer) is in the notch's size.
    private func open(_ model: NotchModel, _ name: String) throws {
        model.expand()
        let first = NotchPresentation()
        let warm = NSHostingView(rootView: NotchView(model: model, presentation: first).environment(\.colorScheme, .dark))
        let warmSize = CGSize(width: model.bodyWidth + 16, height: model.cutoutHeight + model.bodyHeight + 212)
        warm.frame = CGRect(origin: .zero, size: warmSize)
        first.backdrop.frame = warm.frame
        let window = NSWindow(contentRect: warm.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = warm
        first.present(size: CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight), expanded: true,
                      animate: false) {}
        for _ in 0..<4 { warm.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
        withExtendedLifetime(window) {}
        let presentation = NotchPresentation()
        let size = CGSize(width: model.bodyWidth, height: model.cutoutHeight + model.bodyHeight)
        let canvas = CGSize(width: size.width + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
    }

    /// The closed notch with what it says (a peek, the plan's line), over FERB's black.
    private func closed(_ model: NotchModel, _ name: String) throws {
        let presentation = NotchPresentation()
        let size = model.surfaceSize
        let canvas = CGSize(width: max(size.width, 440) + 16, height: size.height + 12)
        presentation.backdrop.frame = CGRect(origin: .zero, size: canvas)
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
    }

    /// A piece of the chat at the chat's width over the notch's black.
    private func piece<V: View>(_ view: V, _ name: String, model: NotchModel? = nil) throws {
        let root = view.frame(width: ChatSide.width).padding(Metric.chatSide)
        try draw(root, size: nil, name: name) {}
    }

    private func draw<V: View>(_ view: V, size: CGSize?, name: String, prepare: () -> Void) throws {
        let root = view.environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        if size != nil { host.sizingOptions = [] }
        let frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
        host.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = host                                     // never ordered front
        prepare()
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        if size == nil { host.frame = CGRect(origin: .zero, size: host.fittingSize) }
        host.layoutSubtreeIfNeeded()
        guard host.bounds.width > 1, host.bounds.height > 1 else { return XCTFail("\(name) drew nothing") }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }

    // MARK: FERB's messages (notch.chat.ferb, notch.chat.owner)

    private func turn(_ archive: inout ConversationArchive, _ asked: String, _ said: String, status: String = "done",
                      minutes: Double, edit: (inout ConversationTurn) -> Void = { _ in }) {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.finish(id: id, answer: said, status: status, artifacts: [])
        if let index = archive.turns.firstIndex(where: { $0.id == id }) { edit(&archive.turns[index]) }
    }

    func testFerbsMessages() throws {
        var formatting = ConversationArchive()
        turn(&formatting, "Which monitor should I get?", """
        ### Three monitors under $400

        - **Kova 5**, $349: the flattest low end; best for a small room.
        - **Arden S4**, $299: bright, good for voice.
        - **Pell 6**, $389: needs a bigger desk.

        Full review on [soundguide.example](https://soundguide.example)
        """, minutes: 8)
        turn(&formatting, "And the table?", """
        I added this to your shell: `alias gs="git status --short"`

        > Delivery moves to Mondays from January.

        | Monitor | Price | Size |
        |---|---:|---:|
        | Kova 5 | $349 | 5 in |
        | Arden S4 | $299 | 4 in |
        """, minutes: 6)
        let one = model("ferb-formatting")
        one.savedConversation = formatting
        try open(one, "notch.chat.ferb--formatting")

        var details = ConversationArchive()
        turn(&details, "Book Lantern Kitchen for Thursday.", "Booked: Lantern Kitchen, Thursday at 8:30, a table for four.",
             minutes: 9) { turn in
            turn.displayText = "Booked: Lantern Kitchen, Thursday at 8:30, a table for four."
            turn.answer = "Booked: Lantern Kitchen, Thursday at 8:30, a table for four.\n\nConfirmation LK-2291 · under your name · the 8:00 tables were taken, so 8:30 by the window."
        }
        turn(&details, "Remind me to call Maya at 3, and that the venue is Lantern Kitchen.",
             "Noted: the venue is Lantern Kitchen.\n\nI couldn’t set the reminder “call Maya” at 3 AM: that time has already passed. Nothing is scheduled for it. Could you ask again?", minutes: 5) { turn in
            turn.codeLines = ["I couldn’t set the reminder “call Maya” at 3 AM: that time has already passed. Nothing is scheduled for it. Could you ask again?"]
        }
        var interrupted = details
        let id = UUID()
        interrupted.begin(id: id, request: "Which monitor for a small room?", sources: [])
        interrupted.append(id: id, delta: "The best of the three for a small room is probably the Kova 5, for its flat low end…")
        interrupted.abortReply(id: id, reason: "")
        let two = model("ferb-details")
        two.savedConversation = interrupted
        let first = try XCTUnwrap(two.conversation.turns.first?.id)
        two.expandedText.toggle(ExpansionState.key(turn: first, item: "details"))
        try open(two, "notch.chat.ferb--details-and-what-didn’t-happen")

        var ended = ConversationArchive()
        turn(&ended, "Compare the Kova 5 and the Arc 75.", "I stopped before comparing.", status: "stopped", minutes: 9)
        turn(&ended, "Read the invoices.", "The mail account needs to be reconnected.", status: "failed", minutes: 7)
        turn(&ended, "Sort the receipts.", "FERB quit before it finished.", status: "interrupted", minutes: 5)
        let three = model("ferb-ended")
        three.savedConversation = ended
        try open(three, "notch.chat.ferb--status-and-caveats-ended")

        var earlier = ConversationArchive()
        earlier.recordRecovered(taskID: "T9", goal: "Bring me a short brief every weekday",
                                answer: "Here’s this morning’s brief: two decisions waiting, the supplier call moved to 11, and Sam’s venue answer is in.",
                                status: "done", artifacts: [], displayText: nil, verified: true, at: Date().addingTimeInterval(-120))
        let four = model("ferb-earlier")
        four.savedConversation = earlier
        try open(four, "notch.chat.owner--a-task-from-earlier")
    }

    // MARK: The greeting, days and History (notch.chat.greeting, notch.chat.temporary, re.notch.days)

    private func pastDay(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: Date()))!
    }

    func testGreetingDaysAndHistory() throws {
        let loading = model("greeting-loading")
        loading.dayWindows[loading.shownDay] = DayWindow(loading: true)
        try open(loading, "notch.chat.greeting--loading-today")

        let quiet = model("greeting-quiet")
        quiet.historyDays = [pastDay(1), pastDay(2), pastDay(3)]
        quiet.selectDay(pastDay(3), focus: false)
        try open(quiet, "notch.chat.greeting--another-day,-nothing-said")

        let temporary = model("greeting-temporary")
        temporary.temporaryChat = TemporaryChat(reply: ["on": true, "id": "t-1", "rev": 1, "started_at": "2026-12-04T09:00:00Z"])
        try open(temporary, "notch.chat.greeting--temporary-chat")

        let starting = model("temporary-starting")
        starting.temporaryToggling = true
        try open(starting, "notch.chat.temporary--starting")

        let failed = model("temporary-failed")
        var morning = ConversationArchive()
        turn(&morning, "Remind me to call Sam about the venue at 4.", "Done. I’ll remind you at 4:00 PM to call Sam about the venue.", minutes: 9)
        failed.savedConversation = morning
        failed.temporaryProblem = NotchModel.temporaryChatStartFailed
        try open(failed, "notch.chat.temporary--couldn’t-start")

        let yesterday = pastDay(1)
        // the day's rows as `tasks.list {day}` sends them (e1 §9, piece 6): each member only when true
        let rows: [[String: Any]] = [
            ["task_id": "t-1", "name": "Get the week ready", "status": "cancelled", "answer": "Stopped, as you asked.",
             "steps": ["done": 1, "total": 4], "stopped": ["by": "you", "why": "stopped by you"], "can_carry_on": true],
            ["task_id": "t-2", "name": "The electricity bill", "status": "running",
             "asks": ["approval_id": "ap-9", "summary": "Pay Northgrid $84.20?"]],
            ["task_id": "t-3", "name": "Morning brief", "status": "done", "answer": "Three decisions; sign the lease by Friday"],
            ["task_id": "t-4", "name": "A table for Thursday", "status": "done", "answer": "Lantern Kitchen, Thursday at 8, a table for four",
             "sites": ["lanternkitchen.example", "tablemap.example"]],
            ["task_id": "t-5", "name": "The parking permit", "status": "failed",
             "answer": "Couldn’t: the council’s site was down, so nothing was paid", "sites": ["council.example"],
             "fix": ["kind": "retry", "label": "Try Again"]],
            // the global stop ended it: failed, FERB's stop, its fix; and one that ended on his No: no `stopped`
            ["task_id": "t-6", "name": "Flights for the conference", "status": "failed", "answer": "FERB was stopped.",
             "stopped": ["by": "ferb", "why": "FERB was stopped"], "fix": ["kind": "retry", "label": "Try Again"]],
            ["task_id": "t-7", "name": "A reply to the landlord", "status": "cancelled", "answer": "Not sent, as you said."]]
        let read = rows.compactMap { DayOutcome(task: $0) }
        XCTAssertEqual(read.map(\.verb), ["do_the_rest", "answer", nil, nil, "try_again", "try_again", nil])
        XCTAssertEqual(read[0].outcome, "Stopped by you; three parts not done")
        XCTAssertEqual(read[1].askID, "ap-9")
        XCTAssertEqual(read[6].state, .interrupted)
        let days = model("days-yesterday")
        days.selectDay(yesterday, focus: false)
        days.dayOutcomes[yesterday] = read
        try open(days, "re.notch.days--left-unfinished")

        let dayLoading = model("days-loading")
        dayLoading.selectDay(yesterday, focus: false)
        dayLoading.dayWindows[dayLoading.shownDay] = DayWindow(loading: true)
        try open(dayLoading, "re.notch.days--loading-a-day")

        let history = model("days-history")
        history.historyDays = [pastDay(1), pastDay(3), pastDay(4), pastDay(7)]
        history.historySummaries = [
            pastDay(1): DaySummary(requests: 5, titles: ["A table for Thursday", "The lease", "A reply to Maya", "Morning brief", "The parking permit"],
                                   sites: ["lanternkitchen.example", "council.example"]),
            pastDay(3): DaySummary(requests: 3, titles: ["The supplier’s quote", "A reminder to call Maya", "The morning brief"],
                                   sites: ["supplier.example"])]
        history.showingHistory = true
        try open(history, "re.notch.days--history")

        let none = model("days-history-none")
        none.showingHistory = true
        try open(none, "re.notch.days--history,-nothing-yet")
    }

    // MARK: When FERB isn't there (re.notch.trouble)

    func testConnectionTrouble() throws {
        let connecting = model("trouble-connecting")
        connecting.watchesConnection = true
        try open(connecting, "re.notch.trouble--connecting")

        var morning = ConversationArchive()
        turn(&morning, "Remind me to call Sam about the venue at 4.", "Done. I’ll remind you at 4:00 PM to call Sam about the venue.", minutes: 9)
        let reconnecting = model("trouble-reconnecting")
        reconnecting.savedConversation = morning
        reconnecting.watchesConnection = true
        reconnecting.daemonLink.succeeded()
        reconnecting.daemonLink.failed(unreachable: false)
        try open(reconnecting, "re.notch.trouble--reconnecting")

        // a message sent while FERB is away waits, dim, with "Sends when FERB is back" under it
        var waiting = morning
        let held = UUID()
        waiting.begin(id: held, request: "And remind me to call Maya at 5.", sources: [], date: Date())
        let offline = model("trouble-offline")
        offline.savedConversation = waiting
        offline.sendingTurns = [held]
        offline.waitingTurns = [held]
        offline.watchesConnection = true
        offline.daemonLink.succeeded()
        offline.daemonLink.failed(unreachable: true)
        offline.daemonLink.failed(unreachable: true)
        try open(offline, "re.notch.trouble--offline,-a-message-waits")
    }

    // MARK: The pill and the closed notch (notch.pill, re.notch.closed)

    private func drawView(_ view: NSView, size: CGSize, name: String) throws {
        let canvas = NSView(frame: CGRect(x: 0, y: 0, width: size.width + 40, height: size.height + 30))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = NSColor(calibratedRed: 0.16, green: 0.12, blue: 0.3, alpha: 1).cgColor
        view.frame = CGRect(x: 20, y: 15, width: size.width, height: size.height)
        canvas.addSubview(view)
        let window = NSWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = canvas
        for _ in 0..<4 { canvas.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }

    func testThePill() throws {
        let working = model("pill-working")
        working.isNotchDocked = false
        working.runningTasks["T1"] = "A table for Thursday"
        try drawView(FerbIndicatorControl(model: working), size: CGSize(width: 58, height: 30), name: "notch.pill--working")

        let asks = model("pill-asks")
        asks.isNotchDocked = false
        asks.pendingApprovals = [try XCTUnwrap(DaemonApproval(["approval_id": "q-1", "kind": "owner_question",
                                                               "reason": "Hold the table at 8:30?"]))]
        try drawView(FerbIndicatorControl(model: asks), size: CGSize(width: 58, height: 30), name: "notch.pill--needs-you")

        let paused = model("pill-paused")
        paused.isNotchDocked = false
        paused.daemonPaused = true
        try drawView(FerbIndicatorControl(model: paused), size: CGSize(width: 58, height: 30), name: "notch.pill--paused")

        let ack = model("closed-ack")
        ack.acknowledgement.append("Got it. Getting the week ready", turn: UUID())
        try closed(ack, "re.notch.closed--acknowledgement")

        let plan = model("closed-plan-long")
        plan.acknowledgement.show("Four parts: Monday’s brief, the electricity bill, the supplier call, then Sam. After that I’ll check the venue’s deposit terms, tell Maya the time, and put the call on your calendar with the notes from last week.")
        try closed(plan, "re.notch.closed--plan-long")
    }

    // MARK: FERB's notices (re.notch.notices)

    func testNotices() throws {
        var confirm = ConversationArchive()
        _ = confirm.addNotice(id: "n-1", text: "I noticed two things this week. Are they right?", proposals: [
            LearningProposal(id: "p-1", text: "You book tables for groups at Lantern Kitchen.", decision: "confirmed"),
            LearningProposal(id: "p-2", text: "You like briefs short, with decisions first.")])
        let one = model("notices-confirm")
        one.savedConversation = confirm
        try open(one, "re.notch.notices--to-confirm")

        var guesses = ConversationArchive()
        _ = guesses.addNotice(id: "guesses:b-1", text: "Some older guesses I still use. Keep the right ones.", proposals: [
            LearningProposal(id: "g-1", text: "Maya’s office is on Mill Street.", decision: "kept", kind: "guess"),
            LearningProposal(id: "g-2", text: "Sam prefers calls to email.", kind: "guess")])
        let two = model("notices-guesses")
        two.savedConversation = guesses
        try open(two, "re.notch.notices--older-guesses")

        var quote = ConversationArchive()
        _ = quote.addNotice(id: "n-3", text: "Maya replied about Thursday.", quotes: [
            NoticeQuote(text: "“8:30 is perfect. Can we sit away from the kitchen?”", origin: "From Maya’s email")])
        let three = model("notices-quote")
        three.savedConversation = quote
        try open(three, "re.notch.notices--words-from-outside")
    }
}
