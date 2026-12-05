import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// Every question on the composer in the states the redesign lab draws (re.ask.*, APP-1192), as FERB.app draws them:
/// the real notch over the real model, fed the question's fields as the daemon sends them, into the folder
/// FERB_REDESIGN_SHOTS names, called like the lab's pictures (`<screen id>--<state>.png`). Nothing is compared here.
@MainActor
final class QuestionShotsTests: XCTestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
    }

    // MARK: The lab's small world

    static let table = "Find a table for four on Thursday at 8, near the office, and book it."
    static let hold = "Lantern Kitchen has 8:30, not 8. Hold the table at 8:30?"
    static let holdWhy = "The 8:00 tables are taken. 8:30 is by the window, and nothing is paid."
    static let bill = "Pay this month’s electricity bill."

    private func model(_ name: String, rpc: DaemonRPCTransport = ScriptedRPC()) -> NotchModel {
        let model = NotchModel(rpc: rpc, preferences: scratchDefaults("ferb-questions-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    /// A request FERB went and did, waiting on its question.
    private func world(_ model: NotchModel, _ asked: String, task: String, name: String) {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-120))
        archive.bind(id: id, taskID: task)
        archive.showPlan(id: id, text: "", details: ["task_id": task, "name": name])
        model.savedConversation = archive
        model.runningTasks[task] = name
    }

    private func ask(_ model: NotchModel, _ fields: [String: Any]) {
        model.receiveBusEvent(["topic": "approval.requested", "data": fields])
    }

    private func pressed(_ model: NotchModel, _ id: String, _ index: Int) {
        model.sendingAnswers.insert(id)
        model.dockPressed[id] = index
    }

    private var holdQuestion: [String: Any] {
        ["approval_id": "q-hold", "kind": "owner_question", "capability": "owner.ask", "from_task": true, "task_id": "T1",
         "title": "Your task has a question", "reason": Self.hold, "why": Self.holdWhy,
         "options": ["Hold it", "Find another place"], "progress_labels": ["Holding", "Finding another place"]]
    }

    private var payment: [String: Any] {
        ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true, "task_id": "T5",
         "title": "Check before FERB goes on", "reason": "FERB: pay", "summary": "Pay $84.20 to Northgrid Energy?",
         "detail": "Money leaves your account. Yes covers only this payment.", "exact": "$84.20 → northgrid.example",
         "options": ["Yes", "No"], "labels": ["Pay $84.20", "Don’t pay"], "progress_labels": ["Paying", ""],
         "topic": "money", "hard": true,
         "thing": ["kind": "payment", "amount": "$84.20", "payee": "Northgrid Energy", "site": "northgrid.example",
                   "card": "Everyday card"]]
    }

    // MARK: Yes or no, choices, typed

    func testYesNo() throws {
        for state in ["waiting", "sending", "didn’t-reach-ferb", "no-longer-needed"] {
            let m = model("yes-no-\(state)")
            world(m, Self.table, task: "T1", name: "A table for Thursday")
            ask(m, holdQuestion)
            switch state {
            case "sending": pressed(m, "q-hold", 0)
            case "didn’t-reach-ferb":
                m.dockProblems["q-hold"] = DockProblem(words: m.dockProblemWords(m.dockedQuestion!, .choose(0)), retry: .choose(0))
            case "no-longer-needed":
                m.receiveBusEvent(["topic": "approval.resolved",
                                   "data": ["approval_id": "q-hold", "state": "superseded",
                                            "why": "Lantern Kitchen held the table without a card, so FERB is booking it."]])
            default: break
            }
            try open(m, "re.ask.yes-no--\(state)")
        }
    }

    func testChoices() throws {
        for state in ["four-choices", "sending", "didn’t-reach-ferb"] {
            let m = model("choices-\(state)")
            world(m, Self.table, task: "T1", name: "A table for Thursday")
            ask(m, ["approval_id": "q-which", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "task_id": "T1", "title": "Your task has a question", "reason": "Three places have a table. Which one?",
                    "why": "All are within ten minutes’ walk of the office.",
                    "options": ["Lantern Kitchen · 8:00, by the window", "The Harbour Room · 8:30", "Old Mill · 7:45",
                                "None of these: keep looking for somewhere quieter, with a table we can talk at, even if it’s a little further from the office"],
                    "progress_labels": ["Booking Lantern Kitchen", "Booking The Harbour Room", "Booking Old Mill", "Looking again"]])
            if state == "sending" { pressed(m, "q-which", 1) }
            if state == "didn’t-reach-ferb" {
                m.dockProblems["q-which"] = DockProblem(words: m.dockProblemWords(m.dockedQuestion!, .choose(1)), retry: .choose(1))
            }
            try open(m, "re.ask.choices--\(state)")
        }
    }

    func testTyped() throws {
        let words = "Maya is vegetarian, and Sam can’t have nuts"
        for state in ["waiting", "sending", "answered", "didn’t-reach-ferb"] {
            let m = model("typed-\(state)")
            world(m, Self.table, task: "T1", name: "A table for Thursday")
            ask(m, ["approval_id": "q-note", "kind": "owner_question", "capability": "owner.ask", "from_task": true,
                    "task_id": "T1", "title": "Your task has a question", "reason": "Anything Lantern Kitchen should know?",
                    "why": "They ask about allergies and seating when they hold a table.",
                    "hint": "Allergies, a high chair, a quiet corner…", "options": [String]()])
            switch state {
            case "sending":
                m.session.draft = words
                m.sendingAnswers.insert("q-note")
            case "didn’t-reach-ferb":
                m.session.draft = words
                m.dockProblems["q-note"] = DockProblem(words: m.dockProblemWords(m.dockedQuestion!, .typed(words)),
                                                       retry: .typed(words))
            case "answered":
                m.noteDockAnswer(m.dockedQuestion!, words: words, sending: false)
                m.resolveApproval("q-note")
            default: break
            }
            try open(m, "re.ask.typed--\(state)")
        }
        // QU-G4: after FERB.app starts again the answer comes back from the question's entry (e2 §3.2), under its card
        let again = model("typed-after-restart")
        world(again, Self.table, task: "T1", name: "A table for Thursday")
        var archive = try XCTUnwrap(again.savedConversation)
        XCTAssertTrue(archive.bindRequest(id: archive.turns[0].id, requestID: "R1"))
        again.savedConversation = archive
        again.runningTasks = [:]
        let entry = try XCTUnwrap(ChatEntry(["id": "q-entry", "kind": "question", "pos": 4, "rev": 2, "state": "answered",
                                             "open": false, "approval_id": "q-note", "request_id": "R1", "task_id": "T1",
                                             "body": ["kind": "owner_question", "secret": false,
                                                      "reason": "Anything Lantern Kitchen should know?",
                                                      "answer": ["state": "granted", "how": "words", "said": words]]]))
        again.restoreDockAnswers([entry])
        XCTAssertEqual(again.dockAnswers.map(\.words), [words])
        try open(again, "re.ask.typed--answered-after-a-restart")
    }

    func testInstead() throws {
        let m = model("instead-sending")
        world(m, Self.table, task: "T1", name: "A table for Thursday")
        var check = holdQuestion
        check["capability"] = "ferb.confirm"
        check["corrects"] = true
        check["from_task"] = false
        check["options"] = ["Yes", "No"]
        check["labels"] = ["Hold it", "Find another place"]
        ask(m, check)
        m.noteDockAnswer(m.dockedQuestion!, words: "Somewhere quieter, closer to Maya’s. Not Lantern Kitchen.", sending: true)
        m.resolveApproval("q-hold")
        try open(m, "re.ask.instead--sending")
    }

    // MARK: A code or a secret

    func testCodes() throws {
        for state in ["code", "sending", "refused", "a-secret", "mac-password", "entered"] {
            let rpc = ScriptedRPC()
            if state != "mac-password" { rpc.replies["phone.list"] = ["phones": [["id": "p1", "name": "Sam’s iPhone"]]] }
            let m = model("code-\(state)", rpc: rpc)
            world(m, state == "mac-password" ? "Install the macOS update tonight." : Self.bill, task: "T5",
                  name: state == "mac-password" ? "Install the macOS update" : "Pay the electricity bill")
            var code: [String: Any] = [
                // e2 §3.3: boxes only when the task named the code's boxes one by one (a hidden question, never
                // owner_login_code)
                "approval_id": "q-code", "kind": "owner_secret", "capability": "browser.secret", "task_id": "T5",
                "title": "Private — only the page gets this", "reason": "northgrid.example asks for a login code",
                "summary": "northgrid.example asks for a login code", "why": "The site sent a code to finish signing in.",
                "detail": "The page asks for “Enter the 6-digit code”. Type the code the site sent you (by email or text). FERB enters it on that page once and doesn’t keep it; it never reaches the service FERB thinks with.",
                "field_label": "Code", "decline_label": "Don’t enter", "send_label": "Enter code", "code_length": 6,
                "topic": "secret", "hard": true]
            if state == "refused" { code["again"] = ["refused": "The page says “That code has expired.” It has sent a new one."] }
            if state == "a-secret" {
                code = ["approval_id": "q-code", "kind": "owner_secret", "capability": "browser.secret", "task_id": "T5",
                        "title": "Private — only the page gets this", "reason": "airline.example: type your password or answer",
                        "summary": "airline.example: type your password or answer",
                        "why": "Sign in to check you in for Friday’s flight.",
                        "detail": "The page asks: “Password”. FERB types it into that page once and doesn’t keep it. It never reaches the service FERB thinks with.",
                        "field_label": "Type it here", "decline_label": "Don’t fill in", "send_label": "Fill in"]
            }
            if state == "mac-password" {
                code = ["approval_id": "q-code", "kind": "owner_admin_password", "capability": "terminal.admin", "task_id": "T5",
                        "title": "Private — only the command gets this", "reason": "Your Mac password, for the admin command",
                        "summary": "Your Mac password, for the admin command",
                        "detail": "macOS needs it to run the one command you just allowed as administrator. It goes only to that command and isn’t saved; it never reaches the service FERB thinks with.",
                        "exact": "softwareupdate --install --all", "field_label": "Mac password", "decline_label": "Cancel",
                        "send_label": "Run command"]
            }
            ask(m, code)
            if state == "sending" { m.sendingAnswers.insert("q-code") }
            if state == "entered" {
                m.noteDockAnswer(m.dockedQuestion!, words: DockAnswered.secretDots, sending: false)
                m.resolveApproval("q-code")
            }
            try open(m, "re.ask.code--\(state)")
        }
    }

    // MARK: The exact thing

    func testExact() throws {
        for state in ["paying", "a-one-time-page-picture", "the-page-couldn’t-be-captured", "the-total-changed", "paying-now", "sending-an-email",
                      "deleting-for-good", "running-a-command", "a-long-command"] {
            let m = model("exact-\(state)")
            var q = payment
            switch state {
            case "the-page-couldn’t-be-captured":
                world(m, Self.bill, task: "T5", name: "Pay the electricity bill")
                q["picture_problem"] = "FERB couldn’t capture the payment page."
            case "the-total-changed":
                world(m, Self.bill, task: "T5", name: "Pay the electricity bill")
                q["summary"] = "The total is now $91.20. Pay that instead?"
                q["detail"] = "Northgrid Energy added a $4.80 late fee after FERB showed you $84.20. Nothing was paid."
                q["labels"] = ["Pay $91.20", "Don’t pay"]
                q["thing"] = ["kind": "payment", "amount": "$91.20", "was": "$84.20", "payee": "Northgrid Energy",
                              "site": "northgrid.example", "card": "Everyday card"]
            case "sending-an-email":
                world(m, "Tell Sam the table’s booked, from the studio account.", task: "T5", name: "Tell Sam about Thursday")
                q = ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                     "task_id": "T5", "title": "Check before FERB goes on", "reason": "FERB: send",
                     "summary": "Send this to Sam?", "detail": "An email can’t be called back once it’s sent. Yes covers only this one.",
                     "exact": "sam@studio.example", "options": ["Yes", "No"], "labels": ["Send", "Don’t send"], "topic": "sending",
                     "thing": ["kind": "send", "verb": "send", "to": ["Sam <sam@studio.example>"], "place": "Mail",
                               "from": "you@studio.example", "subject": "Thursday at Lantern Kitchen",
                               "preview": "Hi Sam,\nA table for four is booked at Lantern Kitchen on Thursday at 8. It’s six minutes’ walk from the office, so we can go over together after the review. Maya is vegetarian; I’ve told them.",
                               "more_lines": 4, "attachments": 0]]
            case "deleting-for-good":
                world(m, "Delete the old installers in Downloads for good. I need the space.", task: "T5", name: "Clear the old installers")
                q = ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                     "task_id": "T5", "title": "Check before FERB goes on", "reason": "FERB: delete",
                     "summary": "Delete these 214 files for good?", "detail": "For good skips the Bin, so they can’t be brought back.",
                     "exact": "~/Downloads/Old installers (214 files)", "options": ["Yes", "No"],
                     "labels": ["Delete 214 files", "Keep them"], "topic": "deletion", "destructive": 0,
                     "thing": ["kind": "delete", "count": 214, "files": 214, "folders": 0, "bytes": 3_435_973_837,
                               "size": "3.2 GB", "more": 0,
                               "paths": ["Figma-124.2.dmg", "Zoom-6.2.pkg", "Xcode_16.xip", "Slack-4.41.dmg"]
                                   .map { "/Users/sam/Downloads/Old installers/" + $0 }]]
            case "running-a-command", "a-long-command":
                let long = state == "a-long-command"
                world(m, long ? "Clear out Homebrew’s old downloads and update everything." : "Update Figma.", task: "T5",
                      name: long ? "Tidy Homebrew" : "Update Figma")
                let command = long ? "brew update && brew upgrade --greedy && brew cleanup --prune=all -s && rm -rf \"$(brew --cache)\" && brew autoremove && brew doctor --verbose 2>&1 | tee ~/Desktop/brew-report.txt && brew bundle dump --force --file=~/Desktop/Brewfile && brew list --versions > ~/Desktop/brew-versions.txt && brew services list && brew config"
                    : "brew upgrade --cask figma"
                q = ["approval_id": "q-pay", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                     "task_id": "T5", "title": "Check before FERB goes on", "reason": "FERB: run",
                     "summary": "Run this command in Terminal?", "detail": "FERB types it into Terminal and presses Return.",
                     "exact": command, "options": ["Yes", "No"], "labels": ["Run it", "Don’t run"], "topic": "terminal",
                     "note": "Your Yes covers Terminal for the rest of this task.",
                     "thing": ["kind": "command", "command": command, "app": "Terminal", "folder": "/Users/sam",
                               "home": true, "as": "you"]]
            default:
                world(m, Self.bill, task: "T5", name: "Pay the electricity bill")
            }
            if state == "a-one-time-page-picture" {
                // ORCH-832: FERB's own check picture, one-time until he keeps it: its mark with Keep under the receipt
                q["picture"] = true
                q["pictures"] = [["id": "pic-q-pay", "from": "page", "kept": false]]
            }
            ask(m, q)
            if state == "a-one-time-page-picture", let approval = DaemonApproval(q) {
                m.paymentPictures.set(approval, image: Self.pagePicture())
            }
            if state == "paying-now" { pressed(m, "q-pay", 0) }
            try open(m, "re.ask.exact--\(state)")
        }
    }

    /// A payment page's picture, invented.
    private static func pagePicture() -> NSImage {
        NSImage(size: NSSize(width: 640, height: 480), flipped: false) { rect in
            NSColor(white: 0.96, alpha: 1).setFill()
            rect.fill()
            NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.85, alpha: 1).setFill()
            NSRect(x: 0, y: 410, width: 640, height: 70).fill()
            NSColor(white: 0.8, alpha: 1).setFill()
            for row in 0..<5 { NSRect(x: 48, y: 330 - row * 56, width: 420 - row * 40, height: 22).fill() }
            NSColor(calibratedRed: 0.1, green: 0.6, blue: 0.35, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 420, y: 40, width: 172, height: 54), xRadius: 10, yRadius: 10).fill()
            return true
        }
    }

    // MARK: Checks, the list, the screen

    func testChecks() throws {
        let m = model("checks-keep-going")
        world(m, Self.table, task: "T1", name: "A table for Thursday")
        ask(m, ["approval_id": "q-in", "kind": "owner_question", "capability": "plan.ask", "task_id": "T1",
                "title": "Your task needs a decision",
                "reason": "I’ve tried 5 times and haven’t got this done yet: A table for Thursday. Keep going?",
                "options": ["Yes", "No"], "options_only": true])
        try open(m, "re.ask.checks--keep-going?")

        let link = model("checks-link")
        world(link, "Start the venue notes from the template Maya sent.", task: "T2", name: "Start the venue notes")
        ask(link, ["approval_id": "q-link", "kind": "owner_question", "capability": "ferb.confirm", "corrects": true,
                   "task_id": "T2", "title": "Check before FERB goes on", "reason": "FERB: open",
                   "summary": "Open docs.example? The link includes “ceae41”",
                   "basis": "FERB treats “ceae41” as yours because it read it in your signed-in mail.example page.",
                   "why": "Open the notes template from Maya’s email so I can start the draft.",
                   "detail": "Opening this link shows it to docs.example. Yes also lets FERB open docs.example in later tasks.",
                   "exact": "https://docs.example/templates/ceae41", "options": ["Yes", "No"],
                   "labels": ["Open it", "Don’t open"], "topic": "link", "hard": false])
        try open(link, "re.ask.checks--a-link-with-something-of-yours")
    }

    func testReview() async throws {
        let review: [String: Any] = [
            "count": 5, "hint": "Untick anything that isn’t right. Only what is ticked is kept.",
            "all": [["answer": "approve", "label": "Approve all"], ["answer": "decline", "label": "Decline all"]],
            "some": "Approve {n}",
            "parts": [["part": "facts", "title": "Keep in mind", "hint": "", "answers": [], "all": [],
                       "groups": [["title": "People", "items": [
                           ["id": "a", "text": "Sam’s birthday is 14 March", "note": ""],
                           ["id": "b", "text": "Maya is vegetarian", "note": ""],
                           ["id": "c", "text": "Your lease renews on 1 February", "note": "From the lease you sent in October"],
                           ["id": "d", "text": "Lantern Kitchen is your usual place for groups", "note": "From three bookings"],
                           ["id": "e", "text": "You like briefs short, with decisions first", "note": ""]]]]]]]
        for state in ["loading", "all-ticked", "some-unticked", "none-ticked", "didn’t-reach-ferb"] {
            let rpc = ScriptedRPC()
            if state != "loading" { rpc.replies["memory.review"] = review }
            if state == "didn’t-reach-ferb" { rpc.failures["memory.review.all"] = DaemonRPCError.unavailable }
            let m = model("review-\(state)", rpc: state == "loading" ? SlowRPC() : rpc)
            var archive = ConversationArchive()
            let id = UUID()
            archive.begin(id: id, request: "Learn what you can from my mail.", sources: [], date: Date().addingTimeInterval(-120))
            archive.bind(id: id, taskID: "T9")
            archive.showPlan(id: id, text: "", details: ["task_id": "T9", "name": "Learning from your mail"])
            m.savedConversation = archive
            ask(m, ["approval_id": "q-review", "kind": "owner_question", "capability": "memory.review", "task_id": "T9",
                    "title": "FERB needs your answer", "reason": "Keep these about you?", "summary": "Keep these about you?",
                    "options": [String]()])
            if state != "loading" { await m.memoryReview.load() }
            if state == "some-unticked" || state == "didn’t-reach-ferb" { m.memoryReview.toggle("c"); m.memoryReview.toggle("e") }
            if state == "none-ticked" { for id in ["a", "b", "c", "d", "e"] { m.memoryReview.toggle(id) } }
            if state == "didn’t-reach-ferb" { await m.memoryReview.answerAll(approve: true) }
            try open(m, "re.ask.review--\(state)")
        }
    }

    func testScreen() throws {
        let ask1 = model("screen-ask")
        world(ask1, "Register me for Saturday’s 10K on the race site.", task: "T3", name: "Register for the 10K")
        ask(ask1, ["approval_id": "q-use", "kind": "owner_question", "capability": "ferb.confirm", "task_id": "T3",
                   "title": "Check before FERB goes on", "reason": "FERB: screen",
                   "summary": "Use your screen for a moment?",
                   "detail": "The race site only takes typing in the window in front. FERB moves the pointer and types there while you wait.",
                   "options": ["Yes", "No"], "labels": ["Use the screen", "Not now"], "topic": "screen", "hard": false,
                   "until_back": true])
        try open(ask1, "re.ask.screen--asking")

        let using = model("screen-using")
        world(using, "Register me for Saturday’s 10K on the race site.", task: "T3", name: "Register for the 10K")
        using.runningTasks["T3"] = "Register for the 10K"
        using.stepLive["T3"] = LiveProgress(text: "Typing your registration into the form in Safari", startedAt: Date())
        using.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T3", "active": true, "app": "Safari"]])
        try open(using, "re.ask.screen--using-your-screen")
        // under "until I'm back at my Mac" (GATE-615) his pointer or a key takes it back, so the band says so; the
        // task's own words for the call are its line
        let back = model("screen-using-until-back")
        world(back, "Register me for Saturday’s 10K on the race site.", task: "T3", name: "Register for the 10K")
        back.runningTasks["T3"] = "Register for the 10K"
        back.receiveBusEvent(["topic": "screen.until_back", "data": ["state": "started", "since": "2026-12-05T10:00:00Z"]])
        back.receiveBusEvent(["topic": "screen.use", "data": ["task_id": "T3", "active": true, "app": "Safari",
                                                             "tool": "mac.act", "why": "Typing your registration into the form in Safari"]])
        try open(back, "re.ask.screen--using-your-screen-until-back")

        let m = model("screen-phone")
        world(m, "File the receipts from this week’s mail.", task: "T3", name: "File this week’s receipts")
        ask(m, ["approval_id": "q-screen", "kind": "owner_question", "capability": "ferb.confirm", "task_id": "T3",
                "title": "Check before FERB goes on", "reason": "Your Mac is locked. Do this in Mail when you’re back?",
                "summary": "Your Mac is locked. Do this in Mail when you’re back?", "options": ["Yes", "No"]])
        // who answered is on the question's entry, which comes after `approval.resolved` (e2 §3.2)
        m.receiveBusEvent(["topic": "approval.resolved",
                           "data": ["approval_id": "q-screen", "state": "granted", "answer": "option",
                                    "choice": "Do it when I’m back"]])
        let entry = try XCTUnwrap(ChatEntry(["id": "q-entry", "kind": "question", "pos": 9, "rev": 2, "state": "answered",
                                             "open": false, "approval_id": "q-screen", "task_id": "T3",
                                             "body": ["kind": "owner_question", "secret": false,
                                                      "answer": ["state": "granted", "how": "option",
                                                                 "choice": "Do it when I’m back",
                                                                 "from": ["device": "phone", "name": "Sam’s iPhone",
                                                                          "app": "ios"]]]]))
        m.applyEntry(entry)
        try open(m, "re.ask.screen--answered-on-your-phone")
    }

    // MARK: Drawing (as NotchRedesignShotsTests draws the open notch)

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
        let root = NotchView(model: model, presentation: presentation).environment(\.colorScheme, .dark).background(Color.black)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: .darkAqua)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: canvas)
        let shot = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        shot.appearance = NSAppearance(named: .darkAqua)
        shot.backgroundColor = .black
        shot.contentView = host
        presentation.present(size: size, expanded: true, animate: false) {}
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(shot) {}
    }
}

/// A daemon that takes its time over the review's list: its rows' shapes stand in their places meanwhile.
private final class SlowRPC: DaemonRPCTransport, @unchecked Sendable {
    func call(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        if method == "memory.review" { try await Task.sleep(nanoseconds: 30_000_000_000) }
        return [:]
    }
    func stream(_ method: String, params: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { _ in }
    }
}
