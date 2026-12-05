import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// What FERB gives back, drawn as the thing it is (APP-1192, the lab's re.thing.* and re.given.answers): the real
/// views over the real model, in the open notch, into the folder FERB_REDESIGN_SHOTS names, called like the lab's
/// pictures (`<screen id>--<state>.png`), for the owner to compare. Nothing is compared here: the Mac keeps no pixel
/// goldens. Invented data only.
@MainActor
final class ResultThingsShotsTests: XCTestCase {
    private var folder: URL?
    private var scratch: URL!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FERB_REDESIGN_SHOTS"], !dir.isEmpty else {
            throw XCTSkip("FERB_REDESIGN_SHOTS")
        }
        folder = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: dir), withIntermediateDirectories: true)
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ferb-things-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: The world

    private func model(_ name: String) -> NotchModel {
        let model = NotchModel(rpc: ScriptedRPC(), preferences: scratchDefaults("ferb-things-\(name)"))
        model.onPresentationChange = { _ in }
        model.onBackgroundChange = { _ in }
        model.isNotchDocked = true
        model.hasHardwareNotch = true
        model.handleWidth = 185
        model.cutoutHeight = 32
        model.availableSurfaceSize = CGSize(width: 1400, height: 900)
        return model
    }

    private func iso(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(offset))
    }

    /// A finished request whose outcome is `cards` (its words are the cards' own lines, so no bubble).
    private func request(_ asked: String, name: String, cards: [[String: Any]], status: String = "done",
                         answer: String? = nil, artifacts: [URL] = [], task: String = "T1") -> ConversationArchive {
        var archive = ConversationArchive()
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-120))
        archive.bind(id: id, taskID: task)
        archive.showPlan(id: id, text: "", details: ["task_id": task, "name": name])
        let parsed = cards.enumerated().compactMap { index, card -> ResultCard? in
            var card = card
            if card["line"] == nil && card["type"] as? String != "link" { card["line"] = "card \(index)" }
            return ResultCard(card)
        }
        let words = answer ?? parsed.compactMap(\.line).joined(separator: "\n")
        archive.finish(id: id, answer: words, status: status, artifacts: artifacts)
        if let index = archive.turns.firstIndex(where: { $0.id == id }) { archive.turns[index].cards = parsed }
        return archive
    }

    private func shoot(_ name: String, _ archive: ConversationArchive, prepare: (NotchModel) -> Void = { _ in }) throws {
        let model = model(name)
        model.savedConversation = archive
        prepare(model)
        try open(model, name)
    }

    // Files on this Mac, made for the pictures
    private func pdf(_ name: String, pages: Int = 2, in sub: String = "Lease") throws -> URL {
        let dir = scratch.appendingPathComponent(sub, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.white.cgColor); context.fill(box)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(CGRect(x: 60, y: 690, width: 300, height: 22))
            for line in 0..<18 {
                context.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
                context.fill(CGRect(x: 60, y: 640 - line * 28, width: line % 4 == 3 ? 280 : 480, height: 9))
            }
            _ = page
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func picture(_ name: String, hue: CGFloat) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        let image = NSImage(size: NSSize(width: 640, height: 420), flipped: false) { rect in
            NSGradient(starting: NSColor(hue: hue, saturation: 0.45, brightness: 0.95, alpha: 1),
                       ending: NSColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.45, alpha: 1))?.draw(in: rect, angle: -90)
            NSColor(white: 1, alpha: 0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: 150, y: 260, width: 70, height: 70)).fill()
            NSColor(hue: hue + 0.5, saturation: 0.4, brightness: 0.35, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 640, height: 140)).fill()
            return true
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    // MARK: re.thing.when

    /// The owner's answer (2026-12-05 23:42): its sources, three on one patent site and two on one company's site, stay
    /// in its text as links, each its own page (APP-1234); the sites row says 7 sites. In the chat at its narrowest and wide.
    func testAnAnswersPagesFitAndAreEachTheirOwn() throws {
        let answer = """
        Here is what I found on electronic money patents and on AI in cancer care.

        Sources:
        - https://patents.google.com/patent/JP5788612B2/en
        - https://patents.google.com/patent/US20140074691A1/en
        - https://patents.google.com/patent/WO2013046437A1/en
        - https://global.rakuten.com/corp/news/update/2024/0611_01.html
        - https://global.rakuten.com/corp/innovation/ai-cancer/
        - https://arxiv.org/abs/2411.11234
        """
        let cards: [[String: Any]] = [
            ["type": "link", "host": "patents.google.com",
             "title": "JP5788612B2 - Electronic money system, electronic value transfer method, portable terminal, and program"],
            ["type": "link", "host": "global.rakuten.com",
             "title": "Leveraging the Power of AI in the Treatment of Cancer | Rakuten Group, Inc."],
            ["type": "link", "host": "arxiv.org", "title": "FocusMAE: Gallbladder Cancer Detection from Ultrasound Videos"],
            ["type": "link", "host": "www.j-platpat.inpit.go.jp"], ["type": "link", "host": "en.wikipedia.org"],
            ["type": "link", "host": "www.nature.com"], ["type": "link", "host": "www.google.com"]]
        for (width, name) in [(360, "narrow"), (560, "wide")] as [(CGFloat, String)] {
            var archive = ConversationArchive()
            let id = UUID()
            archive.begin(id: id, request: "Find the patents on electronic money transfer and what Rakuten does with AI in cancer care.",
                          sources: [], date: Date().addingTimeInterval(-120))
            archive.finish(id: id, answer: answer, status: "done", artifacts: [])
            if let index = archive.turns.firstIndex(where: { $0.id == id }) {
                archive.turns[index].cards = cards.compactMap { ResultCard($0) }
            }
            try shoot("re.sites--in-an-answer-\(name)", archive) { $0.resizePanel(width: width, transcriptHeight: 420) }
        }
    }

    func testWhen() throws {
        try shoot("re.thing.when--a-booking", request("Find a table for four on Thursday at 8, near the office, and book it.",
            name: "A table for Thursday", cards: [
                ["type": "booking", "by": "worker", "place": "Lantern Kitchen", "when": iso(5 * 86400), "detail": "table for four",
                 "foot": "Under your name · six minutes’ walk", "address": "14 Mill Lane"],
                ["type": "link", "host": "lanternkitchen.example"], ["type": "link", "host": "tablemap.example"],
                ["type": "link", "host": "cityeats.example"], ["type": "link", "host": "reviews.example"]]))
        try shoot("re.thing.when--an-event", request("Put the supplier call in my calendar, Friday at 11 for half an hour.",
            name: "Supplier call on Friday", cards: [
                ["type": "event", "kind": "calendar", "id": "e-1", "what": "Supplier call", "when": iso(2 * 86400),
                 "end": iso(2 * 86400 + 1800), "calendar": "Work", "detail": "no one invited", "by": "worker"]]))
        try shoot("re.thing.when--a-reminder", request("Remind me to call Maya about Thursday at 6:30.",
            name: "Remind me to call Maya", cards: [
                ["type": "event", "kind": "reminder", "id": "r-1", "what": "Call Maya about Thursday", "when": iso(2 * 3600 - 30),
                 "undo": ["id": "u-r1", "state": "can"]]]))
        try shoot("re.thing.when--a-reminder,-soon", request("Remind me to call Maya about Thursday at 6:30.",
            name: "Remind me to call Maya", cards: [
                ["type": "event", "kind": "reminder", "id": "r-1", "what": "Call Maya about Thursday", "when": iso(10 * 60 - 30),
                 "undo": ["id": "u-r1", "state": "can"]]]))
        try shoot("re.thing.when--a-repeating-reminder", request("Every night at 10 until Friday, remind me to take the bins out.",
            name: "Bins, every night", cards: [
                ["type": "event", "kind": "reminder", "id": "r-2", "what": "Take the bins out", "when": iso(3600),
                 "repeat": "every day at 10:00 PM, until Fri 5 Dec", "until": iso(4 * 86400 + 600),
                 "days": [true, true, true, true, true, false, false], "undo": ["id": "u-r2", "state": "can"]]]))
        try shoot("re.thing.when--a-timer", request("Ten minute timer for the pasta.", name: "Pasta timer", cards: [
            ["type": "event", "kind": "timer", "id": "t-1", "what": "Pasta", "when": iso(462), "started": iso(-138)]])) { model in
            model.timerRecords["t-1"] = TimerRecord(state: .running)
        }
        try shoot("re.thing.when--a-timer,-rung", request("Ten minute timer for the pasta.", name: "Pasta timer", cards: [
            ["type": "event", "kind": "timer", "id": "t-2", "what": "Pasta", "when": iso(-5), "started": iso(-605)]])) { model in
            model.timerRecords["t-2"] = TimerRecord(state: .fired)
        }
        try shoot("re.thing.when--a-schedule", request("Every weekday at 8, give me the morning brief.",
            name: "Morning brief on weekdays", cards: [
                ["type": "event", "kind": "schedule", "id": "s-1", "what": "Morning brief", "when": iso(86400),
                 "repeat": "every weekday at 8:00 AM", "days": [true, true, true, true, true, false, false],
                 "undo": ["id": "u-s1", "state": "can"]]]))
        try shoot("re.thing.when--a-schedule-changed", request("Make the morning brief 7:30 and put the weather first.",
            name: "Morning brief", cards: [
                ["type": "event", "kind": "schedule", "id": "s-1", "what": "Morning brief", "when": iso(86400),
                 "changed": true, "repeat": "every weekday at 7:30 AM", "was_repeat": "every weekday at 8:00 AM",
                 "was_request": "Calendar, mail, then decisions", "request": "Weather first, then calendar, mail and decisions",
                 "next_run": iso(86400), "days": [true, true, true, true, true, false, false],
                 "undo": ["id": "u-s2", "state": "can"]]]))
        try shoot("re.thing.when--your-schedules", request("What have I got scheduled?", name: "Your schedules", cards: [
            ["type": "schedules", "count": 3, "schedules": [
                ["id": "s-1", "name": "Morning brief", "repeat": "every weekday at 7:30 AM", "state": "active", "next_run": iso(86400)],
                ["id": "s-2", "name": "Bins, every night", "repeat": "every day at 10:00 PM, until Fri 5 Dec", "state": "active",
                 "next_run": iso(3 * 3600)],
                ["id": "s-3", "name": "Invoices to the accountant", "repeat": "first Monday of the month at 9:00 AM",
                 "state": "paused"]]]]))
    }

    // MARK: re.thing.sent, re.thing.paid

    func testSentAndPaid() throws {
        let lease: [String: Any] = ["path": "/tmp/Lease agreement.pdf", "name": "Lease agreement.pdf", "size": 2202009, "pages": 12]
        try shoot("re.thing.sent--an-email", request("Email Sam the venue for Thursday and the lease, from my work account.",
            name: "Email to Sam", cards: [
                ["type": "send", "kind": "mailbox_send", "recipient": "Sam", "app": "com.apple.mail",
                 "account": "your work account", "subject": "Thursday: venue and lease", "address": "sam@harbourco.example",
                 "first_lines": "Hi Sam, dinner is at Lantern Kitchen on Thursday at 8, six minutes from the office. I’ve attached the lease; the clause about the sign outside is on page 4, and I’d like your read on it before we sign.",
                 "attachments": [lease]]]))
        try shoot("re.thing.sent--a-message", request("Tell Maya I’m running ten minutes late.", name: "Message to Maya", cards: [
            ["type": "send", "kind": "send", "recipient": "Maya", "app": "com.apple.MobileSMS",
             "words": "Running ten minutes late, start without me. Table’s under my name."]]))
        try shoot("re.thing.sent--a-reply", request("Reply to Sam with the lease.", name: "Reply to Sam", cards: [
            ["type": "send", "kind": "reply", "recipient": "Sam", "app": "com.apple.mail", "account": "your work account",
             "subject": "Re: Can you send the lease?", "thread": true,
             "first_lines": "Here it is. The sign clause is on page 4; everything else matches what we agreed on Tuesday.",
             "attachments": [lease]]]))
        try shoot("re.thing.sent--a-call", request("Call Lantern Kitchen and move Thursday to 8:30.", name: "Call Lantern Kitchen", cards: [
            ["type": "send", "kind": "call", "recipient": "Lantern Kitchen", "site": "lanternkitchen.example",
             "outcome": "Moved to 8:30 PM", "said": "they said yes"],
            ["type": "link", "host": "lanternkitchen.example"]]))
        try shoot("re.thing.paid--paid", request("Pay the deposit for Thursday.", name: "Deposit for Thursday", cards: [
            ["type": "payment", "merchant": "Lantern Kitchen", "site": "lanternkitchen.example", "amount": "$40.00",
             "card": "Everyday card", "purpose": "Deposit for Thursday’s table", "url": "https://lanternkitchen.example/r/1"],
            ["type": "link", "host": "lanternkitchen.example"]]))
        try shoot("re.thing.paid--through-another-site", request("Pay the deposit for Thursday.", name: "Deposit for Thursday", cards: [
            ["type": "payment", "merchant": "Lantern Kitchen", "site": "tablemap.example", "amount": "$40.00",
             "card": "Everyday card", "purpose": "Deposit", "receipt": "https://tablemap.example/r/1"],
            ["type": "link", "host": "tablemap.example"]]))
        try shoot("re.thing.paid--a-refund", request("Ask Northgrid to refund the double charge.", name: "Refund from Northgrid", cards: [
            ["type": "refund", "by": "worker", "merchant": "Northgrid Energy", "amount": "$84.20",
             "detail": "To your Everyday card · in 3 to 5 days", "reason": "The November bill was charged twice",
             "url": "https://northgrid.example/refund"],
            ["type": "link", "host": "northgrid.example"]]))
        try shoot("re.thing.paid--amount-not-read", request("Pay the deposit for Thursday.", name: "Deposit for Thursday", cards: [
            ["type": "payment", "merchant": "Lantern Kitchen", "site": "lanternkitchen.example", "card": "Everyday card",
             "purpose": "Deposit for Thursday’s table", "receipt": "https://lanternkitchen.example/r/1"],
            ["type": "link", "host": "lanternkitchen.example"]]))
    }

    // MARK: re.thing.files

    func testFiles() throws {
        let summary = try pdf("Lease summary.pdf")
        try shoot("re.thing.files--a-file", request("Summarise the lease in two pages and save it next to the lease.",
            name: "Lease summary", cards: [["type": "file", "kind": "document", "path": summary.path,
                                            "name": summary.lastPathComponent, "pages": 2, "made": true,
                                            "undo": ["id": "u-f1", "state": "can"]]]))
        let invoices = try ["Invoice 1041 · Harbour Co.pdf", "Invoice 1042 · Northgrid.pdf", "Invoice 1043 · Mill Lane.pdf",
                            "Invoice 1044 · Print Shop.pdf"].map { try pdf($0, pages: 1, in: "Invoices/November") }
        try shoot("re.thing.files--several-files", request("Turn this month’s invoices into PDFs.", name: "November invoices as PDFs",
            cards: invoices.map { ["type": "file", "path": $0.path, "name": $0.lastPathComponent] }))
        let moves: [String: Any] = ["type": "moves", "from": "Downloads", "count": 38, "undo": ["id": "u-m1", "state": "can"],
            "folders": [["name": "Pictures", "count": 14, "names": ["IMG_2041.jpeg", "Lantern menu.png"]],
                        ["name": "Documents", "count": 11, "names": ["Lease agreement.pdf", "Sign drawings.pdf"]],
                        ["name": "Installers", "count": 8, "names": ["Zoom.pkg", "Printer driver.dmg"]],
                        ["name": "Spreadsheets", "count": 3, "names": ["Budget 2027.numbers", "Desks.csv", "Rota.xlsx"]],
                        ["name": "Archives", "count": 2, "names": ["Photos from Maya.zip", "Old site.zip"]]]]
        try shoot("re.thing.files--tidied", request("Tidy my Downloads.", name: "Tidy Downloads", cards: [moves]))
        let gone = scratch.appendingPathComponent("Lease/Old summary.pdf")
        try shoot("re.thing.files--moved-since", request("Summarise the lease in two pages.", name: "Lease summary", cards: [
            ["type": "file", "path": gone.path, "name": gone.lastPathComponent]]))
    }

    // MARK: re.thing.answers, re.thing.pictures

    func testAnswersAndPictures() throws {
        let table = """
        Three under $650 that suit calls at your desk.

        | | Arc Desk | Riser Two | Oakline |
        |---|---|---|---|
        | Price | $519 | $389 | $629 |
        | Height | 64–129 cm | 71–121 cm | 62–127 cm |
        | Motors | Two | One | Two |
        | Noise | Quiet | Hums | Quiet |
        | Warranty | 10 years | 5 years | 15 years |
        """
        try shoot("re.thing.answers--a-comparison", request("Compare three standing desks under $650 for me.",
            name: "Three standing desks", cards: [
                ["type": "comparison", "by": "worker", "title": "Three desks, compared", "pick": "Arc Desk", "line": "",
                 "reason": "I’d pick the Arc Desk: two quiet motors and ten years’ cover for $110 less than the Oakline. The Riser Two is cheapest but hums, and you take calls at your desk."]],
            answer: table))
        try shoot("re.thing.answers--a-list", request("What do I need to bring to the lease signing?", name: "For the lease signing", cards: [
            ["type": "list", "by": "worker", "title": "For the lease signing",
             "items": ["The signed lease, both copies", "Sam’s deposit cheque", "Your ID for the landlord",
                       "The sign drawings from Maya", "Keys to the old office"]]]))
        let room = try picture("Back room.png", hue: 0.07)
        try shoot("re.thing.pictures--one-picture", request("Save me a picture of the back room at Lantern Kitchen.", name: "The back room",
            cards: [["type": "file", "kind": "picture", "path": room.path, "name": room.lastPathComponent,
                     "title": "The back room at Lantern Kitchen", "detail": "Seats twelve · its own door to the garden",
                     "from": "lanternkitchen.example"],
                    ["type": "link", "host": "lanternkitchen.example"]]))
        let rooms = try (0..<5).map { try picture("Room \($0).png", hue: [0.58, 0.07, 0.75, 0.45, 0.98][$0]) }
        let hosts = ["lanternkitchen.example", "tablemap.example", "cityeats.example"]
        try shoot("re.thing.pictures--a-gallery", request("Save pictures of private rooms near the office that seat twelve.",
            name: "Private rooms for twelve", cards: rooms.enumerated().map { index, url in
                ["type": "file", "kind": "picture", "path": url.path, "name": url.lastPathComponent, "from": hosts[index % 3]]
            } + hosts.map { ["type": "link", "host": $0] }))
        // a picture FERB showed him (e2 §1: a `picture` card; its bytes by id, `pictures.get`), and one FERB no longer
        // holds: its shape
        let shown = try picture("Shown page.png", hue: 0.33)
        // ORCH-832: kept (he asked to keep it, or tapped Keep): drawn as any picture
        ShownPictures.shared.set("pic-shot-1", path: shown.path)
        try shoot("re.thing.pictures--a-picture-ferb-showed", request("Show me the booking page before you pay.",
            name: "The booking page", cards: [["type": "picture", "id": "pic-shot-1", "from": "page",
                                               "site": "lanternkitchen.example", "line": "The booking page, before paying"]]))
        // ORCH-832: one-time (the default): its mark with Keep
        ShownPictures.shared.set("pic-shot-once", path: shown.path, oneTime: true)
        try shoot("re.thing.pictures--a-one-time-picture", request("Show me the booking page before you pay.",
            name: "The booking page", cards: [["type": "picture", "id": "pic-shot-once", "from": "page",
                                               "site": "lanternkitchen.example", "line": "The booking page, before paying"]]))
        ShownPictures.shared.setGone("pic-shot-gone")
        try shoot("re.thing.pictures--a-picture-no-longer-held", request("Show me the booking page before you pay.",
            name: "The booking page", cards: [["type": "picture", "id": "pic-shot-gone", "from": "page",
                                               "site": "lanternkitchen.example", "line": "The booking page, before paying"]]))
        let poster = try picture("Walk through.mov", hue: 0.95)
        try shoot("re.thing.pictures--a-video", request("Save the video of the inside of Lantern Kitchen.", name: "Inside Lantern Kitchen",
            cards: [["type": "file", "kind": "video", "path": poster.path, "name": poster.lastPathComponent,
                     "title": "Walking through Lantern Kitchen", "from": "lanternkitchen.example"],
                    ["type": "link", "host": "lanternkitchen.example"]]))
    }

    func testLongAnswer() throws {
        let words = """
        ## In short
        You’d rent the ground floor at 14 Mill Lane for three years from 1 February, at $2,100 a month, rising 3% each year. Two things need your eye before you sign.

        ## The sign outside
        Any sign needs the landlord’s written yes first (clause 9.2, page 4). Ask for it now, in the lease, rather than after.

        ## Leaving early
        You can leave after the first year with three months’ notice, but it costs four months’ rent on top (clause 14).

        ## Repairs
        The landlord fixes the roof, walls and pipes; you fix everything inside, including the shop front glass.

        ## Money up front
        A deposit of three months’ rent, held by the landlord’s agent and paid back within 30 days of leaving, less any repairs.

        ## Insurance
        You insure the shop’s contents and the glass; the landlord insures the building and passes a share of its cost to you each year, about $40 a month at today’s price.
        """
        func lease() -> ConversationArchive {
            var archive = ConversationArchive()
            let id = UUID()
            archive.begin(id: id, request: "What am I agreeing to here? Plain words, please.",
                          sources: [URL(fileURLWithPath: "/tmp/Lease agreement.pdf")], date: Date().addingTimeInterval(-120))
            archive.bind(id: id, taskID: "T9")
            archive.showPlan(id: id, text: "", details: ["task_id": "T9", "name": "The lease, in plain words"])
            archive.finish(id: id, answer: words, status: "done", artifacts: [])
            return archive
        }
        try shoot("re.thing.answers--a-long-answer", lease()) { model in model.preferredTranscriptHeight = 300 }
        try shoot("re.thing.answers--reading-it", lease()) { model in
            model.preferredTranscriptHeight = 300
            AnswerReader.shared.reading = LongAnswer(title: "The lease, in plain words", words: words, from: "Lease agreement.pdf")
        }
        AnswerReader.shared.reading = nil
    }

    // MARK: re.thing.failed

    func testEndings() throws {
        try shoot("re.thing.failed--couldn’t-do-it", request("Book Lantern Kitchen for Thursday at 8 and email Sam the details.",
            name: "A table for Thursday", cards: [
                ["type": "draft", "by": "worker", "recipient": "Sam", "what": "Thursday dinner",
                 "note": "FERB will fill in the time once it’s booked"],
                ["type": "link", "host": "lanternkitchen.example"]],
            status: "failed", answer: "Lantern Kitchen is full at 8 on Thursday. It has a table at 9:15, or at 8 on Friday."))
        // RS-G40: the engine's one label for a retry is "Try Again"; a result draws the lab's "Try again"
        var retry = request("Pay the parking permit on the council’s site.", name: "The parking permit", cards: [],
                            status: "failed", answer: "Couldn’t: the council’s site was down, so nothing was paid.")
        retry.turns[retry.turns.count - 1].fix = Fix(kind: "retry", label: "Try Again")
        try shoot("re.thing.failed--couldn’t,-try-again", retry)
        let moves: [String: Any] = ["type": "moves", "from": "Downloads", "count": 38, "moved": 21,
            "undo": ["id": "u-m2", "state": "can"],
            "folders": [["name": "Pictures", "count": 9, "names": ["IMG_2041.jpeg", "Lantern menu.png", "Scan 3.png"]],
                        ["name": "Documents", "count": 7, "names": ["Lease agreement.pdf", "Sign drawings.pdf", "Rota.pdf"]],
                        ["name": "Installers", "count": 3, "names": ["Zoom.pkg", "Printer driver.dmg"]],
                        ["name": "Archives", "count": 2, "names": ["Photos from Maya.zip", "Old site.zip"]]]]
        try shoot("re.thing.failed--stopped-by-you", request("Tidy my Downloads.", name: "Tidy Downloads", cards: [moves],
                                                              status: "stopped"))
    }

    // MARK: re.thing.undo

    func testUndo() throws {
        let reminder: (String, String?, String?) -> [String: Any] = { state, words, why in
            var undo: [String: Any] = ["id": "u-r1", "state": state]
            if let words { undo["words"] = words }
            if let why { undo["why"] = why }
            return ["type": "event", "kind": "reminder", "id": "r-1", "what": "Call Maya about Thursday",
                    "when": state == "gone" ? self.iso(-60) : self.iso(2 * 3600 - 30), "undo": undo]
        }
        let asked = "Remind me to call Maya about Thursday at 6:30."
        try shoot("re.thing.undo--undo-on-offer", request(asked, name: "Remind me to call Maya", cards: [reminder("can", nil, nil)]))
        try shoot("re.thing.undo--undoing", request(asked, name: "Remind me to call Maya", cards: [reminder("can", nil, nil)])) { _ in
            ResultUndo.shared.set("u-r1", .undoing)
        }
        try shoot("re.thing.undo--undone", request(asked, name: "Remind me to call Maya", cards: [reminder("can", nil, nil)])) { _ in
            ResultUndo.shared.set("u-r1", .undone("Removed"))
        }
        try shoot("re.thing.undo--putting-it-back", request(asked, name: "Remind me to call Maya", cards: [reminder("can", nil, nil)])) { _ in
            ResultUndo.shared.set("u-r1", .puttingBack)
        }
        ResultUndo.shared.set("u-r1", .can)
        try shoot("re.thing.undo--no-longer-possible", request(asked, name: "Remind me to call Maya",
                                                               cards: [reminder("gone", nil, "Nothing to take back: it has gone off.")])) { _ in
            ResultUndo.shared.set("u-r1", .gone("Nothing to take back: it has gone off."))
        }
        ResultUndo.shared.set("u-r1", .can)
        // e1 5: files moved and a file made, taken back in the words FERB sends
        let moves: [String: Any] = ["type": "moves", "from": "Downloads", "count": 38, "undo": ["id": "u-m9", "state": "can"],
            "folders": [["name": "Pictures", "count": 14, "names": ["IMG_2041.jpeg"]],
                        ["name": "Documents", "count": 11, "names": ["Lease agreement.pdf"]],
                        ["name": "Installers", "count": 8, "names": ["Zoom.pkg"]],
                        ["name": "Spreadsheets", "count": 3, "names": ["Desks.csv"]],
                        ["name": "Archives", "count": 2, "names": ["Old site.zip"]]]]
        try shoot("re.thing.undo.rule--files-moved-back", request("Tidy my Downloads.", name: "Tidy Downloads", cards: [moves])) { _ in
            ResultUndo.shared.set("u-m9", .undone("Moved back"))
        }
        let changed = "You’ve changed 3 of these files since, so they can’t all go back. The list shows where each one is."
        try shoot("re.thing.undo.rule--files-changed-since", request("Tidy my Downloads.", name: "Tidy Downloads", cards: [moves])) { _ in
            ResultUndo.shared.set("u-m9", .gone(changed))
        }
        let summary = try pdf("Lease summary.pdf")
        try shoot("re.thing.undo.rule--a-made-file-in-the-bin", request("Summarise the lease in two pages and save it next to the lease.",
            name: "Lease summary", cards: [["type": "file", "kind": "document", "path": summary.path, "name": summary.lastPathComponent,
                                            "pages": 2, "made": true, "undo": ["id": "u-f9", "state": "can"]]])) { _ in
            ResultUndo.shared.set("u-f9", .undone("Removed"))
        }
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
        try draw(NotchView(model: model, presentation: presentation), size: canvas, name: name) {
            presentation.present(size: size, expanded: true, animate: false) {}
        }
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
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        host.layoutSubtreeIfNeeded()
        guard host.bounds.width > 1, host.bounds.height > 1 else { return XCTFail("\(name) drew nothing") }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), name)
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: try XCTUnwrap(folder).appendingPathComponent(name + ".png"))
        withExtendedLifetime(window) {}
    }
}
