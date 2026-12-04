import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// The redesign's notch, chat, requests, questions, peeks and cards as FERB.app draws them (T-1369, APP-1161), for the
/// owner to compare with the lab's pictures screen by screen. Each is the real view over the real model, drawn off
/// screen over FERB's black (no blur off screen) into the folder FERB_REDESIGN_SHOTS names, called like the lab's
/// pictures (`<screen id>--<state>.png`). Nothing is compared here: the Mac keeps no pixel goldens.
@MainActor
final class NotchRedesignShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    // MARK: The world the pictures live in

    static let table = "Find a table for four on Thursday at 8, near the office, and book it."
    static let week = "Get the week ready: Monday’s brief, pay the electricity bill, move the supplier call to Tuesday, and tell Sam about the venue."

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

    /// A turn the owner sent, answered with words (no task).
    private func plain(_ archive: inout ConversationArchive, _ asked: String, _ said: String, minutes: Double) {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.finish(id: id, answer: said, status: "done", artifacts: [])
    }

    /// A request FERB went and did: its plan, and its single ask's checklist or its parts' card.
    @discardableResult
    private func task(_ archive: inout ConversationArchive, _ asked: String, task: String, name: String,
                      planLine: String? = nil, checklist: [String]? = nil, states: [String: String] = [:],
                      parts: [(String, String, String?)]? = nil, minutes: Double = 2) -> UUID {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.bind(id: id, taskID: task)
        var details: [String: Any] = ["task_id": task, "name": name]
        if let planLine { details["plan_line"] = planLine; details["lines"] = [String]() }
        if let checklist {
            details["checklist"] = [
                "steps": checklist.enumerated().map { ["id": "s\($0.offset)", "label": $0.element,
                                                       "step_task_id": task + ".s\($0.offset)"] },
                "states": states.mapValues { ["status": $0, "seq": "2026-12-03T09:41:00.000000Z"] }]
        }
        if let parts {
            details["card"] = ["request_id": "r-" + task, "done": parts.filter { $0.1 == "done" }.count,
                               "total": parts.count,
                               "rows": parts.enumerated().map { index, part -> [String: Any] in
                                   var row: [String: Any] = ["part": "p\(index)", "label": part.0, "state": part.1,
                                                             "step": "s\(index)", "step_task_id": task + ".s\(index)",
                                                             "seq": "2026-12-03T09:41:0\(index).000000Z"]
                                   if let text = part.2 { row["text"] = text }
                                   return row
                               },
                               "steps": Dictionary(uniqueKeysWithValues: parts.enumerated().map { index, part in
                                   ("s\(index)", ["status": part.1 == "working" ? "running"
                                                    : (part.1 == "waiting" ? "waiting" : part.1),
                                                  "seq": "2026-12-03T09:41:0\(index).000000Z"] as [String: Any])
                               })]
        }
        archive.showPlan(id: id, text: planLine ?? "", details: details)
        return id
    }

    private func ask(_ model: NotchModel, _ fields: [String: Any]) {
        model.receiveBusEvent(["topic": "approval.requested", "data": fields])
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

    // MARK: Mac · Notch, Mac · Chat

    func testTheOpenNotchAndItsChat() throws {
        var archive = ConversationArchive()
        plain(&archive, "Remind me to call Sam about the venue at 4.", "Done. I’ll remind you at 4:00 PM to call Sam about the venue.", minutes: 9)
        plain(&archive, "Find a table for four on Thursday at 8, somewhere near the office, and book it.",
              "Booked. Lantern Kitchen, Thursday at 8 pm, a table for four under your name. It’s a six-minute walk from the office.", minutes: 6)
        plain(&archive, "Perfect, thank you.", "You’re welcome. I’ll remind you on Thursday at 7 to leave.", minutes: 4)
        let ready = model("shell")
        ready.savedConversation = archive
        try open(ready, "notch.shell--ready")

        let typed = model("composer-typed")
        typed.savedConversation = archive
        typed.session.draft = "Move the dinner to 8:30 if they can"
        try open(typed, "notch.chat.composer--typed")

        let empty = model("greeting")
        try open(empty, "notch.chat.greeting--today,-nothing-yet")

        let caveats = model("caveats")
        var gaps = ConversationArchive()
        let id = UUID()
        gaps.begin(id: id, request: "Compare the Kova 5 and the Arc 75 for a small room and write me a summary.", sources: [])
        gaps.finish(id: id, answer: "I’ve written the summary to Desktop/summary.txt and found one review of the Arc 75.\n\nNot done: the second review; every other site wanted an account.",
                    status: "done_with_gaps", artifacts: [])
        caveats.savedConversation = gaps
        try open(caveats, "notch.chat.ferb--status-and-caveats")
    }

    // MARK: Mac · What he gives FERB (re.given, re.given.sent, re.given.many)

    /// Invented files in a temporary folder: two pictures, a three-page PDF, a document and a folder.
    private func givenFiles() throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-given-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func picture(_ name: String, _ top: NSColor, _ bottom: NSColor) throws -> URL {
            let image = NSImage(size: CGSize(width: 600, height: 420), flipped: false) { rect in
                NSGradient(starting: top, ending: bottom)?.draw(in: rect, angle: -90)
                NSColor.white.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn: CGRect(x: 380, y: 260, width: 90, height: 90)).fill()
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let url = dir.appendingPathComponent(name)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
            return url
        }
        let beach = try picture("Beach.png", .systemTeal, .systemYellow)
        let dusk = try picture("Dusk.png", .systemPurple, .systemOrange)
        let pdf = dir.appendingPathComponent("Lease 2026.pdf")
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<3 { context.beginPDFPage(nil); context.endPDFPage() }
        context.closePDF()
        try (data as Data).write(to: pdf)
        let notes = dir.appendingPathComponent("Venue notes.docx")
        try Data(repeating: 65, count: 48_000).write(to: notes)
        let folder = dir.appendingPathComponent("Receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 0..<8 { try Data(repeating: 66, count: 120_000).write(to: folder.appendingPathComponent("r\(n).pdf")) }
        return [beach, dusk, pdf, notes, folder]
    }

    func testWhatHeGivesFerb() throws {
        let files = try givenFiles()
        var archive = ConversationArchive()
        func sent(_ words: String, _ sources: [URL], minutes: Double) {
            let id = UUID()
            archive.begin(id: id, request: words, sources: sources, date: Date().addingTimeInterval(-minutes * 60))
            archive.finish(id: id, answer: "Got it.", status: "done", artifacts: [])
        }
        sent("", [files[0]], minutes: 9)
        sent("Which of these is the lease?", [files[2]], minutes: 8)
        sent("Sort these for the trip and tell me what's missing.", files, minutes: 7)
        let chat = model("given-sent")
        chat.savedConversation = archive
        try open(chat, "re.given.sent--alone,-one,-many")

        try piece(VStack(alignment: .trailing, spacing: 12) {
            SentThingsBubble(words: "", files: [files[0]], model: chat, quote: { EmptyView() })
            SentThingsBubble(words: "Which of these is the lease?", files: [files[2]], model: chat, quote: { EmptyView() })
            SentThingsBubble(words: "", files: [files[0], files[3]], model: chat, quote: { EmptyView() }, width: 300)
        }.frame(maxWidth: .infinity, alignment: .trailing), "re.given.sent--each-alone")

        try piece(VStack(alignment: .leading, spacing: 12) {
            VisitedSitesView(sites: VisitedSites(hosts: ["lanternkitchen.example"]), model: chat)
            VisitedSitesView(sites: VisitedSites(hosts: ["tablemap.example", "cityeats.example", "reviews.example",
                                                         "lanternkitchen.example", "oldmill.example"]), model: chat)
        }.frame(maxWidth: .infinity, alignment: .leading), "re.sites--one-and-several")

        let composer = model("given-composer")
        composer.session.attach([files[0], files[2]])
        try open(composer, "re.given--two-things")

        let many = model("given-many")
        many.session.attach(files)
        many.holdPaste(String(repeating: "Line of the pasted brief about the venue and the budget.\n", count: 48), at: 0)
        many.session.draft = "Pack these for Thursday"
        try open(many, "re.given.many--more-than-fit")
    }

    // MARK: Mac · A request

    func testOneRequestAsOneSlip() throws {
        // Working: the single ask's steps, the count and track at the head, the live line and the Stop at the foot
        let working = model("request-working")
        var archive = ConversationArchive()
        task(&archive, Self.table, task: "T1", name: "A table for Thursday",
             checklist: ["Find places near the office", "Compare three places near the office", "Check Thursday at 8", "Book it"],
             states: ["s0": "done", "s1": "running"])
        working.savedConversation = archive
        working.runningTasks["T1"] = "A table for Thursday"
        working.stepLive["T1.s1"] = LiveProgress(text: "Comparing three places near the office", startedAt: Date())
        try open(working, "re.request--working")

        // Needs you: the slip waits; the question is on the composer
        let asks = model("request-needs-you")
        var waiting = ConversationArchive()
        task(&waiting, Self.table, task: "T1", name: "A table for Thursday",
             checklist: ["Find places near the office", "Compare three places near the office", "Check Thursday at 8", "Book it"],
             states: ["s0": "done", "s1": "done", "s2": "needs_you"])
        asks.savedConversation = waiting
        asks.runningTasks["T1"] = "A table for Thursday"
        ask(asks, ["approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                   "task_id": "T1", "title": "Your task has a question",
                   "reason": "Lantern Kitchen has 8:30, not 8. Hold the table at 8:30?",
                   "why": "The 8:00 tables are taken. 8:30 is by the window, and nothing is paid.",
                   "options": ["Hold it", "Find another place"]])
        try open(asks, "re.request--needs-you")

        // Done: what it came to, the steps folded at its foot
        let done = model("request-done")
        var finished = ConversationArchive()
        let turn = task(&finished, Self.table, task: "T1", name: "A table for Thursday",
                        checklist: ["Find places near the office", "Compare three places", "Check Thursday at 8", "Book it"])
        finished.finish(id: turn, answer: "Booked: Lantern Kitchen, Thursday at 8:00 PM, a table for four under your name. Six minutes’ walk from the office.",
                        status: "done", artifacts: [])
        done.savedConversation = finished
        try open(done, "re.request--done")
    }

    func testARequestInParts() throws {
        let parts: [(String, String, String?)] = [
            ("Monday’s brief", "done", "Ready: three decisions, nothing else needs you"),
            ("The electricity bill", "working", nil),
            ("The supplier call", "working", nil),
            ("Sam, about the venue", "waiting", nil)]
        let working = model("parts-working")
        var archive = ConversationArchive()
        task(&archive, Self.week, task: "T2", name: "Get the week ready", parts: parts)
        working.savedConversation = archive
        working.runningTasks["T2"] = "Get the week ready"
        working.stepLive["T2.s1"] = LiveProgress(text: "Opening Northgrid’s payment page", startedAt: Date())
        working.stepLive["T2.s2"] = LiveProgress(text: "Finding a time Maya can make on Tuesday", startedAt: Date())
        try open(working, "re.notch.parts--working")

        let asks = model("parts-asks")
        asks.savedConversation = archive
        asks.runningTasks["T2"] = "Get the week ready"
        ask(asks, ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                   "task_id": "T2", "source_task_id": "T2.s1", "title": "Check before FERB goes on",
                   "reason": "FERB: pay", "summary": "Pay $84.20 to Northgrid Energy?",
                   "detail": "Money leaves your account. Yes covers only this payment.",
                   "exact": "$84.20 → northgrid.example", "options": ["Yes", "No"],
                   "labels": ["Pay $84.20", "Don’t pay"], "picture": true,
                   "picture_problem": "FERB couldn’t capture the payment page."])
        try open(asks, "re.notch.parts--a-part-waits-for-you")

        let done = model("parts-done")
        var ended = ConversationArchive()
        let turn = task(&ended, Self.week, task: "T2", name: "Get the week ready", parts: [
            ("Monday’s brief", "done", "Monday’s brief is ready"),
            ("The electricity bill", "done", "Paid Northgrid $84.20; the receipt is in Mail"),
            ("The supplier call", "done", "Supplier call moved to Tuesday at 11; Maya accepted"),
            ("Sam, about the venue", "done", "Told Sam: Lantern Kitchen, Thursday at 8")])
        ended.finish(id: turn, answer: "All four are done.", status: "done", artifacts: [])
        done.savedConversation = ended
        try open(done, "re.notch.parts--all-done")
    }

    func testWhereARequestCanStand() throws {
        for (state, status, answer) in [("stopped", "stopped", "Stopped before booking; nothing was held."),
                                        ("not-finished", "interrupted", "FERB quit before it finished."),
                                        ("couldn’t", "failed", "The mail account needs to be reconnected before FERB can read the invoices. Nothing was moved.")] {
            let model = model("slip-\(state)")
            var archive = ConversationArchive()
            let turn = task(&archive, Self.table, task: "T3", name: "A table for Thursday")
            archive.finish(id: turn, answer: answer, status: status, artifacts: [])
            model.savedConversation = archive
            try open(model, state == "couldn’t" ? "re.notch.trouble--couldn’t" : "re.notch.slip--\(state)")
        }
        let paused = model("slip-paused")
        var archive = ConversationArchive()
        task(&archive, "Pay this month’s electricity bill.", task: "T4", name: "Pay the electricity bill")
        paused.savedConversation = archive
        paused.runningTasks["T4"] = "Pay the electricity bill"
        paused.pausedTasks = ["T4"]
        try open(paused, "re.notch.slip--paused")
    }

    // MARK: Mac · Questions

    func testQuestionsOnTheComposer() throws {
        let yesNo = model("ask-yes-no")
        var archive = ConversationArchive()
        task(&archive, Self.table, task: "T1", name: "A table for Thursday")
        yesNo.savedConversation = archive
        yesNo.runningTasks["T1"] = "A table for Thursday"
        ask(yesNo, ["approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "task_id": "T1", "title": "Your task has a question",
                    "reason": "Lantern Kitchen has 8:30, not 8. Hold the table at 8:30?",
                    "why": "The 8:00 tables are taken. 8:30 is by the window, and nothing is paid.",
                    "options": ["Hold it", "Find another place"]])
        try open(yesNo, "re.ask.yes-no--waiting")

        let choices = model("ask-choices")
        choices.savedConversation = archive
        choices.runningTasks["T1"] = "A table for Thursday"
        ask(choices, ["approval_id": "q-which", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                      "task_id": "T1", "title": "Your task has a question", "reason": "Three places have a table. Which one?",
                      "options": ["Lantern Kitchen · 8:00, by the window", "The Harbour Room · 8:30", "Old Mill · 7:45",
                                  "None of these: keep looking for somewhere quieter, with a table we can talk at"]])
        try open(choices, "re.ask.choices--four-choices")

        let typed = model("ask-typed")
        typed.savedConversation = archive
        typed.runningTasks["T1"] = "A table for Thursday"
        ask(typed, ["approval_id": "q-note", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "task_id": "T1", "title": "Your task has a question", "reason": "Anything Lantern Kitchen should know?",
                    "options": [String]()])
        try open(typed, "re.ask.typed--waiting")

        let code = model("ask-code")
        var bill = ConversationArchive()
        task(&bill, "Pay this month’s electricity bill.", task: "T5", name: "Pay the electricity bill")
        code.savedConversation = bill
        code.runningTasks["T5"] = "Pay the electricity bill"
        ask(code, ["approval_id": "q-code", "kind": "owner_login_code", "capability": "browser.login_code", "task_id": "T5",
                   "title": "Private — only the page gets this", "reason": "northgrid.example asks for a login code",
                   "summary": "northgrid.example asks for a login code",
                   "detail": "Type the code the site sent you. FERB enters it on that page once and doesn’t keep it; it never reaches the service FERB thinks with.",
                   "field_label": "Code", "decline_label": "Don’t enter", "send_label": "Enter code"])
        try open(code, "re.ask.code--code")

        let terminal = model("ask-terminal")
        var figma = ConversationArchive()
        task(&figma, "Update Figma.", task: "T6", name: "Update Figma")
        terminal.savedConversation = figma
        terminal.runningTasks["T6"] = "Update Figma"
        ask(terminal, ["approval_id": "q-run", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                       "task_id": "T6", "title": "Check before FERB goes on", "reason": "FERB: run",
                       "summary": "Run this command in Terminal?", "detail": "FERB types it into Terminal and presses Return.",
                       "exact": "brew upgrade --cask figma", "options": ["Yes", "No"], "labels": ["Run it", "Don’t run"],
                       "note": "Your Yes covers Terminal for the rest of this task."])
        try open(terminal, "re.ask.exact--running-a-command")

        let queue = model("ask-queue")
        queue.savedConversation = archive
        for (index, words) in ["Hold the table at 8:30?", "Send this to Sam?", "Run this command in Terminal?"].enumerated() {
            ask(queue, ["approval_id": "q-\(index)", "kind": "owner_question", "capability": "owner.ask",
                        "from_task": true, "title": "Your task has a question", "reason": words, "options": ["Yes", "No"]])
        }
        try open(queue, "re.ask.queue--three-waiting")

        let draft = model("ask-draft")
        draft.savedConversation = archive
        draft.runningTasks["T1"] = "A table for Thursday"
        draft.session.draft = "Also find a florist near Maya’s for Saturday morning"
        ask(draft, ["approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "task_id": "T1", "title": "Your task has a question",
                    "reason": "Lantern Kitchen has 8:30, not 8. Hold the table at 8:30?", "options": ["Hold it", "Find another place"]])
        try open(draft, "re.ask.draft--arrives-as-one-line")
    }

    // MARK: Mac · Notch, closed

    func testTheClosedNotch() throws {
        let plan = model("closed-plan")
        plan.acknowledgement.show("Four parts: Monday’s brief, the electricity bill, the supplier call, then Sam.")
        try closed(plan, "re.notch.closed--plan")
    }

    // MARK: Mac · Results, Memory, Arrivals and alerts

    func testCardsAndArrivals() throws {
        let model = model("cards")
        let reminder = try XCTUnwrap(ResultCard(["type": "event", "kind": "reminder", "what": "Call Sam about the venue",
                                                 "when": "2026-12-03T16:00:00+05:30"]))
        try piece(ResultCardView(card: reminder, turnID: UUID(), model: model), "re.thing.when--a-reminder")
        let paid = try XCTUnwrap(ResultCard(["type": "payment", "merchant": "Northgrid Energy", "site": "northgrid.example",
                                             "amount": "$84.20", "card": "Everyday card"]))
        try piece(ResultCardView(card: paid, turnID: UUID(), model: model), "re.thing.paid--paid")
        let sent = try XCTUnwrap(ResultCard(["type": "send", "kind": "mailbox_send", "recipient": "Sam",
                                             "site": "mail.example", "account": "you@studio.example"]))
        try piece(ResultCardView(card: sent, turnID: UUID(), model: model), "re.thing.sent--an-email")
        let note = try XCTUnwrap(ResultCard(["type": "note", "text": "Maya is vegetarian.", "item_id": "m-1"]))
        try piece(ResultCardView(card: note, turnID: UUID(), model: model), "re.memory.used--used")
        try piece(SecretCardView(name: "WiFi password", place: nil, phase: .locked), "cards.secret--kept")
        let due = try XCTUnwrap(ResultCard(["type": "reminder", "title": "Call Sam about the venue",
                                            "due": "2026-12-03T16:00:00+05:30"]))
        try piece(ReminderArrivalView(card: due, text: "Ask whether Friday still works for the venue."),
                  "cards.arrival.reminder--waiting-for-you")
        model.alerts = [OwnerAlert(id: "a-1", text: "Chrome’s extension was turned off. FERB can’t use the browser until it’s back on.",
                                   fromDaemon: false)]
        try piece(AlertToastView(model: model), "cards.toast--one")
    }
}
