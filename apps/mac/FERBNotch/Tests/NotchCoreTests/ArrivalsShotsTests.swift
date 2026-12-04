import AppKit
import SwiftUI
import XCTest
import FerbKit
@testable import FERBNotch
@testable import NotchCore

/// Arrivals, alerts, updates, timers, voice, the pointer and the cover as FERB.app draws them (APP-1192), for the owner
/// to compare with the lab's pictures (cards.*, voice.*, setup.updates*). Each is the real view over the real model,
/// drawn off screen over FERB's black into the folder FERB_REDESIGN_SHOTS names, called like the lab's pictures
/// (`<screen id>--<state>.png`). Nothing is compared here: the Mac keeps no pixel goldens.
@MainActor
final class ArrivalsShotsTests: XCTestCase {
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

    /// A turn the owner sent, answered with words (no task).
    private func plain(_ archive: inout ConversationArchive, _ asked: String, _ said: String, minutes: Double) {
        let id = UUID()
        archive.begin(id: id, request: asked, sources: [], date: Date().addingTimeInterval(-minutes * 60))
        archive.finish(id: id, answer: said, status: "done", artifacts: [])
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

    // MARK: cards.toast, cards.toast.kinds, cards.update

    private func chatWithAlerts(_ name: String, _ alerts: [OwnerAlert], open: Bool = false) throws {
        let model = model(name)
        var archive = ConversationArchive()
        plain(&archive, "Export the launch video in 4K.", "Exporting now. It’s a long one, so it runs in the background.", minutes: 2)
        model.savedConversation = archive
        model.alerts = alerts
        model.alertsExpanded = open
        try self.open(model, name)
    }

    func testTheToast() throws {
        let hot = OwnerAlert(id: "alert:hot", text: "Your Mac is getting hot. FERB slowed its work down until it cools.", fromDaemon: true)
        let battery = OwnerAlert(id: "alert:battery", text: "Your Mac’s battery is at 18%. Plug it in so FERB can keep working.", fromDaemon: true)
        let updated = OwnerAlert(id: "update-0.27.2", text: "Updated to 0.27.2", fromDaemon: false)
        let pair = OwnerAlert(id: "phone-pair-r1", text: "“Sam’s iPhone” wants to pair with FERB. Compare its code and answer in Settings → Phone.",
                              fromDaemon: false, card: ResultCard(["type": "page", "page": "phone", "line": "Open Settings → Phone"]))
        try chatWithAlerts("cards.toast--one", [hot])
        try chatWithAlerts("cards.toast--several", [updated, battery, hot])
        try chatWithAlerts("cards.toast--stack-open", [updated, battery, hot], open: true)
        try chatWithAlerts("cards.toast--with-a-button", [pair])
        try chatWithAlerts("cards.update--updated", [updated])
        try chatWithAlerts("cards.update--waits-for-a-task", [OwnerAlert(id: "update-waiting-0.27.2", text: "FERB 0.27.2 installs when this finishes: booking the table.", fromDaemon: false)])
        try chatWithAlerts("cards.update--couldn’t-install", [OwnerAlert(id: UpdatePlan.installFailedID + "1", text: UpdatePlan.installFailedLine, fromDaemon: false)])
        try chatWithAlerts("cards.update--ready", [OwnerAlert(id: "update-ask-0.27.2", text: UpdatePlan.askLine(version: "0.27.2") + " Install it from FERB's menu or Settings → General → Updates.", fromDaemon: false)])
    }

    // MARK: cards.failure-report

    func testTheFailureReport() throws {
        let report = try XCTUnwrap(FailureReport(["path": "/tmp/FERB-report.txt", "subject": "FERB report"]))
        let states: [(String, ReportState?)] = [
            ("couldn’t-do-it", nil), ("preparing", .preparing), ("ready", .ready(report)), ("sending", .sending(report)),
            ("sent", .sent), ("couldn’t-send", .unsent(report, reason: "the connection dropped.")),
            ("couldn’t-prepare", .failed("x")),
        ]
        for (state, report) in states {
            let model = model("report-" + state)
            var archive = ConversationArchive()
            let id = UUID()
            archive.begin(id: id, request: "Collect this week’s studio invoices.", sources: [], date: Date().addingTimeInterval(-60))
            archive.bind(id: id, taskID: "task-invoices")
            archive.finish(id: id, answer: "Couldn’t collect the invoices: the studio’s mail account needs signing in again before FERB can read it. Sign in to it in Mail, then ask again.",
                           status: "failed", artifacts: [])
            model.savedConversation = archive
            model.reports[id] = report
            try open(model, "cards.failure-report--" + state)
        }
    }

    // MARK: cards.timer, cards.timer.closed

    private func iso(_ seconds: Double) -> String { ISO8601DateFormatter().string(from: Date().addingTimeInterval(seconds)) }

    private func timerCard(_ name: String, endsIn: Double, ranFor: Double = 600, id: String) -> ResultCard {
        ResultCard(["type": "event", "kind": "timer", "what": name, "when": iso(endsIn), "started": iso(endsIn - ranFor), "id": id])!
    }

    func testTheTimer() throws {
        let model = model("timer")
        try piece(ResultCardView(card: timerCard("Tea", endsIn: 41, id: "t1"), turnID: UUID(), model: model), "cards.timer--running")
        try piece(ResultCardView(card: timerCard("Tea", endsIn: 600, id: "t2"), turnID: UUID(), model: model), "cards.timer--set")
        // AV-G13: the time comes from FERB's `timer.changed` (DMN-626), in the engine's own shape
        let cancelled = Date().addingTimeInterval(-120)
        model.receiveTimerChange(["timer_id": "t3", "kind": "timer", "state": "cancelled",
                                  "cancelled_at": ISO8601DateFormatter().string(from: cancelled)])
        XCTAssertEqual(model.timerRecords["t3"]?.cancelledAt?.timeIntervalSince1970 ?? 0, cancelled.timeIntervalSince1970, accuracy: 1)
        try piece(ResultCardView(card: timerCard("Tea", endsIn: 300, id: "t3"), turnID: UUID(), model: model), "cards.timer--cancelled")
        // e1 5: put back, it runs again with no cancel time
        model.receiveTimerChange(["timer_id": "t3", "kind": "timer", "state": "running"])
        XCTAssertNil(model.timerRecords["t3"]?.cancelledAt)
        model.timerRecords["t4"] = TimerRecord(state: .fired)
        try piece(ResultCardView(card: timerCard("Tea", endsIn: -2, id: "t4"), turnID: UUID(), model: model), "cards.timer--done")
        try piece(ResultCardView(card: timerCard("Tea", endsIn: -3600, id: "t5"), turnID: UUID(), model: model)
                    .environment(\.cardsLive, false), "cards.timer--another-day")
        model.timerCancelFailed.insert("t6")
        try piece(ResultCardView(card: timerCard("Pasta", endsIn: 531, id: "t6"), turnID: UUID(), model: model), "cards.timer--couldn’t-cancel")
        let ended = try XCTUnwrap(ResultCard(["type": "reminder", "kind": "timer", "title": "Tea", "timer_id": "t4",
                                              "due": iso(-2), "started": iso(-602)]))
        try arrival(ended, text: "Your timer is up.", "cards.timer.closed--ended", model: model)
    }

    // MARK: cards.arrival.reminder

    private func arrival(_ card: ResultCard, text: String, _ name: String, model: NotchModel) throws {
        try draw(ReminderArrivalView(card: card, text: text, model: model).frame(width: model.bodyWidth), size: nil, name: name) {}
    }

    func testTheReminderArrival() throws {
        let model = model("arrival")
        let water = try XCTUnwrap(ResultCard(["type": "reminder", "title": "Water break", "due": iso(-10), "timer_id": "r1"]))
        try arrival(water, text: "Take a break and get some water.", "cards.arrival.reminder--waiting-for-you", model: model)
        let board = try XCTUnwrap(ResultCard(["type": "reminder", "title": "Check the team’s board", "due": iso(-10),
                                              "repeat": "every weekday", "next_run": iso(86_400), "timer_id": "r2"]))
        try arrival(board, text: "Check the team’s board", "cards.arrival.reminder--repeating", model: model)
        let bins = try XCTUnwrap(ResultCard(["type": "reminder", "title": "Take the bins out", "due": iso(-10),
                                             "repeat": "every day at 10:00 PM, until Fri 5 Dec", "until": iso(4 * 86_400 + 3600),
                                             "timer_id": "r3"]))
        try arrival(bins, text: "Take the bins out", "cards.arrival.reminder--repeating,-until-a-day", model: model)
        let brief = try XCTUnwrap(ResultCard(["type": "reminder", "kind": "schedule", "schedule_id": "s1", "title": "Morning brief",
                                              "due": iso(-10), "repeat": "every weekday at 9"]))
        try arrival(brief, text: "Two meetings: the design review at 11 and Sam at 3. One email needs you, from the landlord about parking. Dry and 14° all day.",
                    "cards.arrival.reminder--scheduled-result", model: model)
        try piece(ReminderCard(card: water, words: "Take a break and get some water.", model: model),
                  "cards.arrival.reminder--opened-into-the-chat")
    }

    // MARK: cards.voice

    private func listening(_ name: String, ready: Bool, words: String = "", held: Bool = false, finishing: Bool = false,
                           problem: Error? = nil) throws {
        let model = model(name)
        model.expand()
        model.session.beginVoicePreview()
        model.voiceReady = ready
        model.voiceTranscript = words
        model.voiceIsHeld = held
        model.voiceFinishing = finishing
        if let problem { model.voiceProblem = VoiceProblem(problem) }
        try open(model, name)
    }

    private func voiceError(_ text: String, pane: String) -> Error {
        NSError(domain: "FERBVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: text, FixPanes.paneInfo: pane])
    }

    func testTheListeningPanel() throws {
        try listening("cards.voice--getting-ready", ready: false)
        try listening("cards.voice--listening", ready: true)
        try listening("cards.voice--hearing-words", ready: true, words: "remind me to call Maya at four about the lease")
        try listening("cards.voice--held-keys", ready: true, words: "remind me to call Maya at four", held: true)
        try listening("cards.voice--finishing", ready: true, words: "remind me to call Maya at four", finishing: true)
        try listening("cards.voice--couldn’t-hear", ready: true, problem: NSError(domain: "x", code: 2))
        try listening("cards.voice--no-microphone", ready: true,
                      problem: voiceError("Allow Microphone access for FERB in System Settings → Privacy & Security.", pane: "microphone"))
        try listening("cards.voice--language-not-available", ready: true,
                      problem: voiceError("Speech recognition is unavailable for your current language. Try again or type your request.", pane: "dictation"))
    }

    // MARK: cards.update (What changed), cards.shield, cards.insomnia, cards.guide

    func testWhatChangedAfterAnUpdate() throws {
        let model = model("cards.update--what-changed")
        var archive = ConversationArchive()
        plain(&archive, "What’s on this afternoon?", "Here’s the afternoon brief. Two things need you before 5.", minutes: 2)
        model.savedConversation = archive
        model.updateNote = UpdateNoteContent(version: "0.27.2", changes: UpdatePlan.changes(
            "<ul><li>Questions you answer on your phone now show here too.</li><li>Timers grow out of the notch and fold "
            + "back into it.</li><li>Sending a report shows how far it has got.</li></ul>"))
        try open(model, "cards.update--what-changed")
    }

    func testTheCoverWords() throws {
        let size = CGSize(width: 1000, height: 260)
        let state = ShieldLookState()
        state.line = "Sorting the 214 files in Downloads into folders by kind and month, then tidying the Desktop"
        try draw(CoverWords(state: state, firstName: "Sam"), size: size, name: "cards.shield--resting") {}
        let asking = ShieldLookState()
        asking.line = state.line
        asking.asking = true
        try draw(CoverWords(state: asking, firstName: "Sam"), size: size, name: "cards.shield--touch-id") {}
        let failed = ShieldLookState()
        failed.line = state.line
        failed.failed = true
        try draw(CoverWords(state: failed, firstName: "Sam"), size: size, name: "cards.shield--touch-id-failed") {}
        try draw(CoverElsewhere(firstName: "Sam"), size: CGSize(width: 1000, height: 300),
                 name: "cards.shield--other-display") {}
    }

    func testTheInsomniaLine() throws {
        let model = model("cards.insomnia")
        model.insomniaStatus = InsomniaStatus(["on": true, "since": "2026-11-20T15:00:00+05:30", "line": "Keeping your Mac working · 2 tasks running"])
        try piece(InsomniaLineView(model: model), "cards.insomnia--line-in-the-notch")
        model.insomniaEnding = true
        try piece(InsomniaLineView(model: model), "cards.insomnia--ending")
    }

    func testTheGuideBubble() throws {
        try draw(InstructionBubble(line: IntroLine(text: "Drag FERB into the list",
                                                   detail: "It’s how macOS lets FERB keep working in the background."))
                    .padding(Space.l), size: nil, name: "cards.guide--pointing") {}
    }
}
