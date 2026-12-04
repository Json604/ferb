#if canImport(UIKit)
import FerbAppModel
import FerbCore
import FerbDesign
import FerbMobile
import SwiftUI
import XCTest
@testable import FerbAppUI

/// The redesign's tab pages as the real app draws them over the real model (kb APP-1192, T-1373): Tasks, Files, the Mac
/// tab, Watch live, the camera and Terminal in the states the owner's lab draws (`phonemore.*`), named as the lab's
/// pictures (`<screen-id>--<state>.png`) and written to `FERB_TABS_SHOTS` to lie beside them. Not a check: it runs only
/// when the folder is given (TEST_RUNNER_FERB_TABS_SHOTS through xcodebuild) and compares nothing. The data is invented.
@MainActor
final class TabsShotsTests: XCTestCase {
    private var rig: Rig!
    private var folder: URL?

    override func setUp() async throws {
        folder = ProcessInfo.processInfo.environment["FERB_TABS_SHOTS"].map { URL(fileURLWithPath: $0) }
        try XCTSkipIf(folder == nil, "tab pictures only when FERB_TABS_SHOTS is set")
        rig = Rig()
    }

    override func tearDown() async throws { rig?.tearDown() }

    /// A full-screen page (Watch live, the camera) goes where the app puts it: PhoneScreen's sheet layer, over the sky.
    private func writeCover<V: View>(_ name: String, hour: Double = 12.5, @ViewBuilder _ page: () -> V) {
        write(name, hour: hour, cover: true, page)
    }

    private func write<V: View>(_ name: String, hour: Double = 12.5, cover: Bool = false, @ViewBuilder _ page: () -> V) {
        guard let folder else { return }
        let built = page()
        let content = Group {
            if cover { PhoneScreen(moment: .lab(hour), glide: false, sheet: { built }) { Color.clear } }
            else { PhoneScreen(moment: .lab(hour), glide: false) { built } }
        }
            .frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: AnyView(content))
        renderer.proposedSize = ProposedViewSize(PhoneInsets.labSize)
        renderer.scale = 2
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name + ".png")) }
    }

    // MARK: data

    private func turn(_ entry: String, task: String, name: String, status: String, answer: String? = nil) -> Item {
        .turn(turn: TurnItem(entry: entry, at: 0, legacy: false, clientId: nil, requestId: "r-\(entry)", taskId: task, from: "owner",
                             taskName: name, status: status, statusInferred: false, notice: nil, mergedInto: nil, question: nil,
                             answeredBelow: false,
                             answer: answer.map { AnswerView(text: $0, displayText: nil, status: status, verified: false, artifacts: [], note: nil,
                                                              lines: nil, cards: nil, runtimeSwitch: nil, fix: nil) },
                             card: nil, checklist: nil, firstReply: nil, parts: [], goal: nil,
                             words: OwnerWords(text: name, files: [], hidden: [], sealed: [], hiddenNotice: nil)))
    }

    private func live(_ entry: String, _ line: String, state: String = "running") -> FerbMobile.LiveView {
        FerbMobile.LiveView(entry: entry, requestId: "r-\(entry)", state: state, typing: false, streamingPlan: nil, streamingReply: nil, replyNotice: nil,
                 line: nil, activity: nil, rows: [], checklist: [], openQuestions: [], current: line)
    }

    private func row(_ id: String, _ name: String, _ status: String, answer: String = "", done: UInt32? = nil, total: UInt32? = nil) -> TaskRow {
        TaskRow(taskId: id, name: name, goal: "", status: status, createdAt: nil, updatedAt: nil, answer: answer, stepsDone: done, stepsTotal: total)
    }

    private func question(_ id: String, task: String, title: String) -> QuestionItem {
        QuestionItem(entry: "e-\(id)", approvalId: id, requestId: "r-\(id)", taskId: task, state: "open", open: true,
                     bodyJson: #"{"kind":"owner_question","title":"\#(title)","reason":"FERB: this pays. Go ahead?","options":["Yes","No"],"capability":"ferb.confirm"}"#,
                     shown: "end_of_chat", row: nil)
    }

    static let invoice = "The site asked for a code sent by text, and none arrived. Ask again when your phone can get texts, or download it from the billing page yourself."

    /// A model on the Tasks tab with the Mac's list `rows`, the chat's turns and live lines, and the open questions.
    private func tasksModel(_ rows: [TaskRow]?, items: [Item] = [], live: [FerbMobile.LiveView] = [], questions: [QuestionItem] = [],
                            link: LinkStatus? = nil) async -> AppModel {
        rig.phone.link = link ?? FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.view = TranscriptView(conversation: "c1", items: items, questions: questions, live: live, outbox: [], older: .complete)
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil, insomnia: nil)
        if let rows { rig.phone.tasks = .ok(TaskPage(tasks: rows, more: false)) }
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        vm.choose(.tasks)
        if rows != nil { await eventually("the Mac's list") { vm.ui.macTasks != nil } }
        await settle()
        return vm
    }

    // MARK: Tasks (phonemore.tasks)

    func testTasks() async {
        let items = [turn("e0", task: "t0", name: "Pay the electricity bill", status: "needs_user"),
                     turn("e1", task: "t1", name: "Compare standing desks", status: "working"),
                     turn("e2", task: "t2", name: "Book a table for Friday", status: "working")]
        let lines = [live("e1", "Comparing price and delivery"), live("e2", "Checking times for four at 8 PM")]
        let rows = [row("t1", "Compare standing desks", "working", done: 1, total: 3),
                    row("t2", "Book a table for Friday", "working", done: 2, total: 4),
                    row("t3", "Back up the thesis folder", "done", answer: "Copied to the external drive"),
                    row("t4", "Download the October invoice", "failed", answer: Self.invoice)]
        let q = [question("ap-1", task: "t0", title: "Asks before paying $84.20 to Northgrid Energy")]
        var vm = await tasksModel(rows, items: items, live: lines, questions: q)
        write("phonemore.tasks--three-groups") { TasksView(model: vm) }
        write("phonemore.tasks--three-groups-night", hour: 22.5) { TasksView(model: vm) }

        rig.tearDown(); rig = Rig()
        vm = await tasksModel([row("t5", "Plan the weekend in Lisbon", "working", done: 3, total: 8),
                               row("t6", "Order printer ink", "paused"),
                               row("t3", "Back up the thesis folder", "done", answer: "Copied to the external drive"),
                               row("t7", "Clean up Downloads", "done", answer: "214 files moved to Archive")],
                              items: [turn("e5", task: "t5", name: "Plan the weekend in Lisbon", status: "working"),
                                      turn("e6", task: "t6", name: "Order printer ink", status: "working")],
                              live: [live("e5", "Comparing flights from three sites"), live("e6", "Goes on when your Mac wakes", state: "paused")])
        write("phonemore.tasks--long-work") { TasksView(model: vm) }

        rig.tearDown(); rig = Rig()
        vm = await tasksModel([row("t4", "Download the October invoice", "failed", answer: Self.invoice),
                               row("t8", "Renew the car insurance", "failed",
                                   answer: "The insurer’s page stopped answering halfway through. Nothing was paid. Ask FERB again later."),
                               row("t3", "Back up the thesis folder", "done", answer: "Copied to the external drive"),
                               row("t7", "Clean up Downloads", "done", answer: "214 files moved to Archive")])
        write("phonemore.tasks--failed-in-full") { TasksView(model: vm) }

        rig.tearDown(); rig = Rig()
        vm = await tasksModel([])
        write("phonemore.tasks--empty") { TasksView(model: vm) }

        rig.tearDown(); rig = Rig()
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.view = nil
        rig.phone.tasks = .failed(.Offline(detail: "no", linkCode: nil))
        vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        vm.choose(.tasks)
        await settle()
        write("phonemore.tasks--loading") { TasksView(model: vm) }

        rig.tearDown(); rig = Rig()
        vm = await tasksModel(rows, items: items, live: lines, questions: q)
        rig.phone.link = FakePhone.status(.stopped, paired: true, path: .direct)
        await eventually("lost") { vm.ui.linkLost }
        write("phonemore.tasks--mac-out-of-reach") { TasksView(model: vm) }
    }

    // MARK: the Mac tab (phonemore.mac, phonemore.mac.cards)

    private func macModel(_ link: LinkStatus, stopped: Bool = false, insomnia: Insomnia? = nil, screenUse: Bool = false) async -> AppModel {
        rig.phone.link = link
        rig.phone.view = emptyView()
        if let insomnia { rig.phone.insomnia = insomnia }
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: stopped, questions: [], running: [], results: [],
                                       screenUse: screenUse ? ScreenUse(active: true, since: nil, phone: "phone-1", phoneName: "Invented iPhone", canOffer: true) : nil,
                                       insomnia: insomnia)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        vm.choose(.mac)
        await settle()
        return vm
    }

    private func insomnia(on: Bool, line: String = "", warnings: [InsomniaWarning] = [], notice: InsomniaNotice? = nil,
                          helper: InsomniaHelper? = nil) -> Insomnia {
        var i = rig.phone.insomnia
        i.on = on
        i.variant = on ? "shield" : nil
        i.line = line
        i.warnings = warnings
        i.notice = notice
        i.helper = helper
        return i
    }

    func testMac() async {
        var vm = await macModel(FakePhone.status(.online, paired: true, path: .direct))
        write("phonemore.mac--connected-directly") { MacView(model: vm, waiting: nil) }
        rig.tearDown(); rig = Rig()
        vm = await macModel(FakePhone.status(.stopped, paired: true, path: .direct))
        write("phonemore.mac--can’t-be-reached") { MacView(model: vm, waiting: nil) }
        rig.tearDown(); rig = Rig()
        vm = await macModel(FakePhone.status(.online, paired: true, path: .direct), stopped: true)
        write("phonemore.mac--ferb-stopped") { MacView(model: vm, waiting: nil) }
        rig.tearDown(); rig = Rig()
        var older = FakePhone.status(.online, paired: true, path: .direct)
        older.macOlder = true
        vm = await macModel(older)
        write("phonemore.mac--notes") { MacView(model: vm, waiting: nil) }

        let line = "Covered and working. Ends 10 minutes after FERB’s work is done."
        let cards: [(String, Insomnia, Bool)] = [
            ("keep-working:-off", insomnia(on: false), false),
            ("keep-working:-on", insomnia(on: true, line: line), false),
            ("someone’s-at-your-mac", insomnia(on: true, line: line, notice: InsomniaNotice(id: "n1", kind: "touched", at: nil,
                text: "The trackpad was touched twice while the screen was covered.", app: nil, count: 2)), false),
            ("an-app-opened", insomnia(on: true, line: line, notice: InsomniaNotice(id: "n2", kind: "activation", at: nil,
                text: "Mail came to the front while the screen was covered.", app: "Mail", count: 1)), false),
            ("warnings", insomnia(on: true, line: line,
                warnings: [InsomniaWarning(id: "w1", kind: "battery_low", text: "Your Mac’s battery is at 12%. Plug it in, or it sleeps soon.", at: nil)],
                helper: InsomniaHelper(state: "failed", error: nil,
                                       problem: "FERB’s helper on your Mac can’t cover the screen: it needs Accessibility in System Settings.", fix: nil)), false),
            ("screen-use", insomnia(on: false), true),
        ]
        for (state, i, screen) in cards {
            rig.tearDown(); rig = Rig()
            vm = await macModel(FakePhone.status(.online, paired: true, path: .direct), insomnia: i, screenUse: screen)
            write("phonemore.mac.cards--\(state)") { MacView(model: vm, waiting: nil) }
        }
    }

    // MARK: Watch live (phonemore.live) and the Mac's camera (phonemore.camera)

    /// An invented picture of a screen (a window on a desktop), as JPEG bytes.
    private func screenJpeg(_ size: CGSize = CGSize(width: 640, height: 400)) -> Data {
        UIGraphicsImageRenderer(size: size).image { c in
            UIColor(red: 0.22, green: 0.3, blue: 0.45, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill(); c.fill(CGRect(x: 60, y: 50, width: size.width - 120, height: size.height - 100))
            UIColor(white: 0.85, alpha: 1).setFill(); c.fill(CGRect(x: 60, y: 50, width: size.width - 120, height: 24))
        }.jpegData(compressionQuality: 0.8)!
    }

    private func liveModel() async -> AppModel {
        rig.phone.link = FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.view = emptyView()
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil, insomnia: nil)
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        vm.watchLive("t1")
        await eventually("sink") { rig.phone.preview != nil }
        return vm
    }

    func testLive() async {
        let line = "Comparing the tariff on octopus.energy with last year’s bill"
        var vm = await liveModel()
        writeCover("phonemore.live--waiting-for-the-first-picture", hour: 22.5) { LiveView(model: vm, insets: .lab) }
        rig.phone.preview?.frame(frame: PreviewFrame(jpeg: screenJpeg(), seq: 1, state: "running", line: line, fresh: true, busy: false, gone: false, emptyText: nil))
        await eventually("frame") { vm.live.view?.frame != nil }
        writeCover("phonemore.live--watching", hour: 22.5) { LiveView(model: vm, insets: .lab) }
        for (code, state) in [("closed", "the-preview-stopped"), ("needs_unlock", "unlock-to-watch"), ("needs_better_path", "not-on-the-shared-relay")] {
            rig.tearDown(); rig = Rig()
            vm = await liveModel()
            rig.phone.preview?.ended(code: code, detail: nil)
            await eventually("ended") { vm.live.view?.ended != nil }
            writeCover("phonemore.live--\(state)", hour: 22.5) { LiveView(model: vm, insets: .lab, bio: .faceID) }
        }
    }

    private func cameraModel(notice: InsomniaNotice? = nil) async -> AppModel {
        let i = insomnia(on: true, line: "Covered and working.", notice: notice)
        let vm = await macModel(FakePhone.status(.online, paired: true, path: .direct), insomnia: i)
        vm.showCamera()
        await eventually("sink") { rig.phone.camera != nil }
        return vm
    }

    func testCamera() async {
        var vm = await cameraModel()
        writeCover("phonemore.camera--starting", hour: 22.5) { CameraView(model: vm, insets: .lab) }
        rig.phone.camera?.frame(frame: CameraFrame(jpeg: screenJpeg(CGSize(width: 640, height: 480)), seq: 1, state: "live", text: nil))
        await eventually("frame") { vm.camera.view?.frame != nil }
        writeCover("phonemore.camera--live", hour: 22.5) { CameraView(model: vm, insets: .lab) }
        rig.tearDown(); rig = Rig()
        vm = await cameraModel(notice: InsomniaNotice(id: "n1", kind: "touched", at: nil,
                                                       text: "The cover came up 1 minute ago. The Mac is still unlocked under it.", app: nil, count: 1))
        rig.phone.camera?.frame(frame: CameraFrame(jpeg: screenJpeg(CGSize(width: 640, height: 480)), seq: 1, state: "live", text: nil))
        await eventually("frame") { vm.camera.view?.frame != nil }
        writeCover("phonemore.camera--someone’s-at-your-mac", hour: 22.5) { CameraView(model: vm, insets: .lab) }
        for (code, state) in [("closed", "the-camera-stopped"), ("needs_unlock", "unlock-to-see-it"), ("needs_better_path", "not-on-the-shared-relay")] {
            rig.tearDown(); rig = Rig()
            vm = await cameraModel()
            rig.phone.camera?.ended(code: code, detail: code == "needs_better_path" ? "Your Mac’s camera crosses only a direct connection or your own relay, not the shared relay." : nil)
            await eventually("ended") { vm.camera.view?.ended != nil }
            writeCover("phonemore.camera--\(state)", hour: 22.5) { CameraView(model: vm, insets: .lab, bio: .faceID) }
        }
        rig.tearDown(); rig = Rig()
        vm = await cameraModel()
        rig.phone.camera?.frame(frame: CameraFrame(jpeg: nil, seq: nil, state: "denied",
            text: "FERB isn’t allowed to use your Mac’s camera. You can allow it in System Settings > Privacy & Security > Camera."))
        await eventually("denied") { vm.camera.view?.state == "denied" }
        writeCover("phonemore.camera--not-allowed", hour: 22.5) { CameraView(model: vm, insets: .lab) }
    }

    // MARK: the task's short view (phonemore.sheet.task)

    func testTaskSheet() async {
        let frame = UIImage(data: screenJpeg())
        let task = WorkTask(id: "t1", title: "Compare standing desks", line: "Comparing price and delivery", picture: frame)
        func sheet(_ t: WorkTask, title: String = "Compare standing desks", empty: String? = nil, stopping: Bool = false, stopped: Bool = false,
                   asking: Bool = false, question: String? = nil) -> some View {
            PhoneScreen(moment: .lab(12.5), glide: false, sheet: {
                Sheet(bottomInset: PhoneInsets.lab.bottom, onDismiss: {}) {
                    SheetTitle(title, onClose: {})
                    TaskShortView(task: t, empty: empty, onWatch: {}, onStop: {}, stopping: stopping, stopped: stopped, asking: asking,
                                  done: 1, total: 3, count: { L.s("progress", $0, $1) }, words: stopWords, watchTitle: L.s("live_title"),
                                  question: question)
                        .padding(.top, 4)
                }
            }) { Color.clear }
        }
        func put<V: View>(_ name: String, _ v: V) {
            guard let folder else { return }
            let r = ImageRenderer(content: AnyView(v.frame(width: PhoneInsets.labSize.width, height: PhoneInsets.labSize.height).stillMotion()))
            r.proposedSize = ProposedViewSize(PhoneInsets.labSize)
            r.scale = 2
            if let d = r.uiImage?.pngData() { try? d.write(to: folder.appendingPathComponent(name + ".png")) }
        }
        put("phonemore.sheet.task--running", sheet(task))
        put("phonemore.sheet.task--waiting-for-the-first-picture", sheet(WorkTask(id: "t1", title: task.title, line: task.line)))
        put("phonemore.sheet.task--stop,-are-you-sure", sheet(task, asking: true))
        put("phonemore.sheet.task--stopping", sheet(task, stopping: true))
        put("phonemore.sheet.task--stopped", sheet(task, stopped: true))
        put("phonemore.sheet.task--asks-you", sheet(WorkTask(id: "t1", title: task.title, line: "", waiting: true, picture: frame),
                                                     title: L.s("task_short_question_title"), question: "Pay $84.20 to Northgrid Energy?"))
    }

    // MARK: Files (phonemore.files, .files.search, .files.folder, .files.transfers)

    private let day: TimeInterval = 86_400
    private func entry(_ name: String, in folder: String, dir: Bool = false, size: UInt64 = 0, daysAgo: Double = 0, locked: Bool = false) -> FileEntry {
        FileEntry(name: name, path: "\(folder)/\(name)", dir: dir, link: false, size: size,
                  modified: Int64(Date().timeIntervalSince1970 - daysAgo * day), locked: locked)
    }
    private func found(_ name: String, _ path: String, dir: Bool = false, size: UInt64 = 0, source: String = "", daysAgo: Double = 0,
                       task: String? = nil) -> FoundFile {
        FoundFile(name: name, path: path, dir: dir, size: size, modified: Int64(Date().timeIntervalSince1970 - daysAgo * day), source: source,
                  at: nil, taskId: task.map { _ in "t1" }, taskName: task)
    }
    private func folder(_ path: String, _ entries: [FileEntry], total: Int? = nil, cut: Bool = false, next: String? = nil, locked: Bool = false) -> Folder {
        Folder(path: path, parent: "~", locked: locked, entries: entries, total: UInt64(total ?? entries.count), cut: cut, from: 0, next: next)
    }
    private func padded(_ n: Int, _ path: String) -> [FileEntry] { (0..<n).map { entry("f\($0).txt", in: path, size: 10) } }

    private var recentThree: RecentFiles {
        RecentFiles(files: [found("Thesis draft v7.docx", "~/Documents/Thesis draft v7.docx", size: 48_000, source: "made"),
                            found("Lease agreement (signed).pdf", "~/Downloads/Lease agreement (signed).pdf", size: 1_100_000, source: "fetched", daysAgo: 3),
                            found("Standing desks compared.xlsx", "~/Documents/Standing desks compared.xlsx", size: 96_000, source: "made",
                                  task: "Compare standing desks")],
                    skipped: 0)
    }

    private func filesModel(link: LinkStatus? = nil, recent: RecentFiles? = nil, counts: Bool = true, hold: Bool = false,
                            transfers: [FileTransfer] = [], batches: [TransferBatch] = []) async -> AppModel {
        rig.phone.link = link ?? FakePhone.status(.online, paired: true, path: .direct)
        rig.phone.view = emptyView()
        rig.phone.status = PhoneStatus(locked: false, words: true, stopped: false, questions: [], running: [], results: [], screenUse: nil, insomnia: nil)
        rig.phone.recent = recent ?? recentThree
        if counts {
            rig.phone.folders["~/Desktop"] = folder("~/Desktop", padded(38, "~/Desktop"))
            rig.phone.folders["~/Documents"] = folder("~/Documents", padded(112, "~/Documents"))
        }
        if hold { rig.phone.filesGate = Latch(); rig.phone.recentGate = Latch() }
        let vm = rig.model()
        rig.session.unlocked()
        await eventually("main") { vm.ui.gate == .main }
        await vm.refresh()?.value
        vm.choose(.files)
        if !hold { await vm.filesOpened()?.value }
        vm.transfers.setForPreview(transfers, batches: batches)
        await settle()
        return vm
    }

    private func files(_ name: String, _ vm: AppModel, hour: Double = 12.5) {
        write(name, hour: hour) { FilesView(model: vm, insets: .lab, waiting: nil, picking: Picking()) }
    }

    func testFiles() async {
        // the three places: Downloads' count is the one its folder gives
        var vm = await filesModel()
        files("phonemore.files--places-and-recent", vm)
        rig.tearDown(); rig = Rig()
        vm = await filesModel(hold: true)
        _ = vm.filesOpened()
        await settle()
        files("phonemore.files--loading", vm)
        rig.phone.filesGate?.release(); rig.phone.recentGate?.release()
        rig.tearDown(); rig = Rig()
        vm = await filesModel()
        rig.phone.filesGate = Latch()
        _ = vm.openFolder("~/Documents")
        await settle()
        files("phonemore.files--opening-a-place", vm)
        rig.phone.filesGate?.release()
        rig.tearDown(); rig = Rig()
        vm = await filesModel(recent: RecentFiles(files: [], skipped: 0))
        files("phonemore.files--nothing-recent-yet", vm)
        rig.tearDown(); rig = Rig()
        vm = await filesModel(recent: RecentFiles(files: [found("Thesis draft v7.docx", "~/Documents/Thesis draft v7.docx", source: "made")], skipped: 2))
        files("phonemore.files--some-left-out", vm)
        rig.tearDown(); rig = Rig()
        var shared = FakePhone.status(.online, paired: true, path: .publicRelay)
        shared.bulkAllowed = false
        vm = await filesModel(link: shared)
        files("phonemore.files--not-on-the-shared-relay", vm)
        rig.tearDown(); rig = Rig()
        vm = await filesModel()
        await vm.openFolder("~/Downloads").value
        await settle()
        files("phonemore.files--couldn’t-open", vm)
    }

    func testFilesSearch() async {
        let invoices = [found("Invoice October.pdf", "~/Downloads/Invoice October.pdf", size: 220_000),
                        found("Invoices", "~/Documents/Bills/Invoices", dir: true),
                        found("Invoice template.numbers", "~/Documents/Work/Invoice template.numbers", size: 96_000)]
        func page(_ files: [FoundFile], path: String = "~", cut: Bool = false, incomplete: Bool = false, next: String? = nil) -> FoundFiles {
            FoundFiles(path: path, query: "invoice", files: files, looked: 20_000, skipped: 0, cut: cut, incomplete: incomplete, from: 0, next: next)
        }
        let cases: [(String, FoundFiles?)] = [
            ("looking", nil), ("found", page(invoices, next: "p2")), ("nothing-found", page([])),
            ("many-found", page(invoices, cut: true)), ("stopped-early", page(invoices, incomplete: true)),
        ]
        for (state, answer) in cases {
            rig.tearDown(); rig = Rig()
            let vm = await filesModel()
            if let answer { rig.phone.found = answer } else { rig.phone.searchGate = Latch() }
            _ = vm.search("invoice")
            await settle()
            files("phonemore.files.search--\(state)", vm)
            rig.phone.searchGate?.release()
        }
    }

    func testFilesFolder() async {
        let docs = "~/Documents"
        let rows = [entry("Flat", in: docs, dir: true), entry("Lease agreement (signed).pdf", in: docs, size: 1_100_000, daysAgo: 3),
                    entry("Budget 2026.numbers", in: docs, size: 96_000, daysAgo: 1), entry("Wedding speech draft.docx", in: docs, size: 38_000, daysAgo: 22)]
        func open(_ f: Folder, gate: Bool = false) async -> AppModel {
            rig.tearDown(); rig = Rig()
            let vm = await filesModel()
            rig.phone.folders[f.path] = f
            await vm.openFolder(f.path).value
            await settle()
            return vm
        }
        var vm = await open(folder(docs, rows))
        files("phonemore.files.folder--rows", vm)
        // going into Flat while its rows are on their way
        rig.phone.filesGate = Latch()
        _ = vm.openFolder("\(docs)/Flat")
        await settle()
        files("phonemore.files.folder--loading", vm)
        rig.phone.filesGate?.release()
        vm = await open(folder(docs, []))
        files("phonemore.files.folder--empty", vm)
        let taxes = "~/Taxes"
        vm = await open(folder(taxes, [entry("Tax return 2025.pdf", in: taxes, size: 1, locked: true), entry("P60 from work.pdf", in: taxes, size: 1, locked: true),
                                       entry("Receipts", in: taxes, dir: true, locked: true)], locked: true))
        files("phonemore.files.folder--files-that-ask-first", vm)
        vm = await open(folder(docs, rows, total: 212, cut: true, next: "p2"))
        files("phonemore.files.folder--long-folder", vm)
        vm = await open(folder(docs, rows))
        vm.transfers.setForPreview([FileTransfer(key: "f1", way: .fetch, name: "Lease agreement (signed).pdf", local: "/tmp/x.pdf",
                                                 macPath: "\(docs)/Lease agreement (signed).pdf", done: 1, total: 1_100_000)])
        await settle()
        files("phonemore.files.folder--opening-a-file", vm)
    }

    func testTransfers() async {
        let mb: Int64 = 1_000_000
        let lease = { (done: Int64, phase: Phase, problem: Note?) in
            FileTransfer(key: "s1", way: .send, name: "Lease agreement (signed).pdf", local: "/tmp/lease.pdf", done: done, total: 3_800_000,
                         phase: phase, problem: problem, batch: "b1")
        }
        let photos = (1...3).map { i in
            FileTransfer(key: "p\(i)", way: .send, name: "IMG_00\(i).heic", local: "/tmp/p\(i).heic", done: i < 3 ? 2_800_000 : 500_000,
                         total: 2_800_000, phase: i < 3 ? .done : .running, batch: "b2")
        }
        let cases: [(String, [FileTransfer], [TransferBatch])] = [
            ("sending-one-file", [lease(1_300_000, .running, nil)], [TransferBatch(key: "b1", way: .send)]),
            ("sending-photos", photos, [TransferBatch(key: "b2", way: .send)]),
            ("paused", [lease(2_300_000, .paused, nil)], [TransferBatch(key: "b1", way: .send)]),
            ("failed", [lease(2_300_000, .failed, Note("err_mac_said", "Your Mac can’t be reached right now. FERB keeps what was sent and goes on from there."))],
             [TransferBatch(key: "b1", way: .send)]),
            ("waiting-for-a-better-path", photos.map { var t = $0; t.done = 0; t.phase = .waitingPath; return t }, [TransferBatch(key: "b2", way: .send)]),
            ("sent", [lease(3_800_000, .done, nil)], [TransferBatch(key: "b1", way: .send)]),
            ("fetching", [FileTransfer(key: "f1", way: .fetch, name: "Budget 2026.numbers", local: "/tmp/b.numbers", done: 40_000, total: 96_000)], []),
            ("fetched", [FileTransfer(key: "f1", way: .fetch, name: "Budget 2026.numbers", local: "/tmp/b.numbers", done: 96_000, total: 96_000, phase: .done)], []),
            ("folder-fetch", (0..<14).map { i in FileTransfer(key: "g\(i)", way: .fetch, name: "file\(i).pdf", local: "/tmp/g\(i)", done: i < 5 ? mb : 0,
                                                              total: mb, phase: i < 5 ? .done : .running, batch: "b3") },
             [TransferBatch(key: "b3", way: .fetch, folder: "Flat")]),
        ]
        for (state, list, batches) in cases {
            rig.tearDown(); rig = Rig()
            let vm = await filesModel(transfers: list, batches: batches)
            files("phonemore.files.transfers--\(state)", vm)
        }
    }

    // MARK: Terminal (phonemore.terminal.list, .terminal.way, .terminal.new)

    func testTerminal() async {
        let rows = TerminalSample.rows
        func list(_ name: String, rows: [TerminalRowData] = rows, waiting: String? = nil, opening: Bool = false) {
            writeCover(name, hour: 22.5) {
                TerminalListPage(title: L.s("terminal_title"), rows: rows, banner: nil, empty: L.s("terminal_empty"), waiting: waiting,
                                 newTitle: L.s("terminal_new"), opening: opening, insets: .lab, spoken: TerminalScreensFor.spoken)
            }
        }
        list("phonemore.terminal.list--terminals")
        list("phonemore.terminal.list--reconnecting", waiting: L.s("terminal_reconnecting"))
        list("phonemore.terminal.list--opening", rows: [], waiting: L.s("terminal_opening"), opening: true)
        list("phonemore.terminal.list--none-open", rows: [])
        writeCover("phonemore.terminal.list--closing", hour: 22.5) {
            ZStack {
                TerminalListPage(title: L.s("terminal_title"), rows: rows, banner: nil, empty: "", newTitle: L.s("terminal_new"), insets: .lab,
                                 spoken: TerminalScreensFor.spoken)
                Confirm(title: L.s("terminal_close_title"), text: L.s("terminal_close_text"), act: L.s("terminal_close"), insets: .lab,
                        busy: true, working: L.s("terminal_closing"), symbol: "xmark", close: {}) {}
            }
        }
        writeCover("phonemore.terminal.way--locked-again", hour: 22.5) { TerminalLockedPage(insets: .lab, bio: .faceID, onClose: {}) }
    }
}
#endif
