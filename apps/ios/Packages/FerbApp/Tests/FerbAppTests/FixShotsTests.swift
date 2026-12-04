#if canImport(UIKit)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The fixes as the iPhone draws them (APP-1165), against goldens of their own (Screenshots/app/fix): an answer's
/// buttons under FERB's words in the chat at noon and at night, the Mac tab with FERB stopped, and Keep my Mac working
/// with its helper waiting for his OK and the cover down. The words are the engine's and the Mac's own.
@MainActor
final class FixShotsTests: XCTestCase {
    private var rig: Rig!

    override func setUp() async throws { rig = Rig() }
    override func tearDown() async throws { rig.tearDown() }

    private func fix(_ kind: String, _ label: String, retry: Bool = false, pane: String? = nil, role: String? = nil,
                     choices: [String] = [], labels: [String] = []) -> Fix {
        Fix(kind: kind, label: label, retry: retry, pane: pane, app: nil, runtime: nil, role: role, choices: choices, labels: labels,
            tab: nil, page: nil, browser: nil, folder: nil, pair: false)
    }

    /// His message and FERB's answer that ended failed, with the engine's fix under it.
    private func failed(_ entry: String, _ words: String, _ answer: String, _ fix: Fix) -> Item {
        .turn(turn: TurnItem(entry: entry, at: 0, legacy: false, clientId: nil, requestId: "r-\(entry)", taskId: nil, from: "owner",
                             taskName: nil, status: "failed", statusInferred: false, notice: nil, mergedInto: nil, question: nil,
                             answeredBelow: false,
                             answer: AnswerView(text: answer, displayText: nil, status: "failed", verified: false, artifacts: [], note: nil,
                                                lines: nil, cards: nil, runtimeSwitch: nil, fix: fix),
                             card: nil, checklist: nil, firstReply: nil, parts: [], goal: nil,
                             words: OwnerWords(text: words, files: [], hidden: [], sealed: [], hiddenNotice: nil)))
    }

    private func screen<V: View>(_ page: V, hour: Double = 12.5) -> some View {
        PhoneScreen(moment: .lab(hour), glide: false) { page }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height)
            .stillMotion()
    }

    private func shot<V: View>(_ page: V, _ name: String, hour: Double = 12.5) {
        AppSnapshot.assert(screen(page, hour: hour), size: PhoneInsets.labSize, path: "app/fix/\(name).png")
    }

    /// One button per service in the engine's words, a place on the Mac with Try again beside it and "Opens on your
    /// Mac" under it, and FERB's restart said in words (no button).
    // decision: APP-1165, PHN-416
    func testGoldenAnAnswersFixIsItsButtonsUnderFerbsWords() {
        let view = TranscriptView(conversation: "c1", items: [
            failed("e1", "Summarise my unread mail", "Claude isn't signed in for FERB on your Mac.",
                   fix("use_runtime_and_continue", "Use Codex", role: "worker", choices: ["codex", "gemini_api"],
                       labels: ["Use Codex", "Use the Google API"])),
            failed("e2", "Record my screen for a minute", "FERB needs Screen Recording to see your screen.",
                   fix("open_pane", "Allow Screen Recording…", retry: true, pane: "screen_recording")),
            failed("e3", "Open my notes", "FERB on your Mac stopped answering.", fix("restart_ferb", "Restart FERB")),
        ], questions: [], live: [], outbox: [], older: .complete)
        let rows = ChatModel.rows(view)
        XCTAssertEqual(rows.filter { if case .answer(_, let ui) = $0 { return ui.fix != nil } else { return false } }.count, 3)
        let m = rig.model()
        let chat = VStack(spacing: 12) { ForEach(rows) { ChatRowView(model: m, row: $0, today: 0, olderLoading: false) } }
            .padding(.horizontal, 16).padding(.top, 72).frame(maxHeight: .infinity, alignment: .top)
        for (hour, name) in [(12.5, "noon"), (22.5, "night")] { shot(chat, "answers-\(name)", hour: hour) }
    }

    /// FERB stopped on the Mac, the Mac in reach: the stopped row, quiet and grey, with nothing to press (the redesign's
    /// phonemore.mac, FERB stopped: the stop is lifted on the Mac).
    // decision: APP-1192, PHN-416
    func testGoldenTheMacTabSaysFerbIsStopped() async {
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.status = phoneStatus(stopped: true)
        rig.phone.view = emptyView()
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        await eventually("stopped") { vm.ui.status?.stopped == true }
        shot(MacView(model: vm, waiting: nil), "mac-stopped-noon")
    }

    /// Keep my Mac working on, its helper waiting for his OK (Open Login Items… opens on the Mac) and the cover down
    /// (Lock my Mac from here).
    // decision: APP-1165, APP-1162, PHN-416
    func testGoldenKeepMyMacWorkingOffersLoginItemsAndLockMyMac() async {
        var i = rig.phone.insomnia
        i.on = true
        i.variant = "shield"
        i.line = "Keeping your Mac working · 1 task running · battery 64%"
        i.helper = InsomniaHelper(state: "requires_approval", error: nil,
                                  problem: "To keep your Mac working with the lid closed on battery, allow FERB in System Settings → General → Login Items on your Mac.",
                                  fix: fix("open_pane", "Open Login Items…", pane: "login_items"))
        i.warnings = [InsomniaWarning(id: "w-cover", kind: "shield_down",
                                      text: "The cover isn't showing on your Mac's screen, so anyone at your Mac could use it. FERB keeps working; you can lock your Mac from here.",
                                      at: nil)]
        rig.phone.insomnia = i
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil,
                                       insomnia: i)
        rig.phone.view = emptyView()
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        await eventually("on") { vm.ui.status?.insomnia?.on == true }
        // the card alone, where the Mac tab draws it (the whole tab is taller than the screen with it)
        shot(InsomniaCard(model: vm, i: vm.ui.status!.insomnia!).padding(.top, 72).frame(maxHeight: .infinity, alignment: .top),
             "insomnia-helper-cover-noon")
    }
}
#endif
