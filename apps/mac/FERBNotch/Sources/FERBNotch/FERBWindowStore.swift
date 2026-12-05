import AppKit
import SwiftUI
import NotchCore

/// The FERB window's five places (T-1369, APP-1161, the redesign's sidebar): four for what FERB does, then one for all
/// of Settings. No headings and no counts; a lamp sits on a place only while it needs the owner.
enum FERBSection: Hashable, CaseIterable, Identifiable {
    case today, history, week, memory, settings

    var id: FERBSection { self }

    var title: String {
        switch self {
        case .today: return "Today"
        case .history: return "History"
        case .week: return "Week ahead"
        case .memory: return "Memory"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .history: return "clock.arrow.circlepath"
        case .week: return "calendar"
        case .memory: return "brain"
        case .settings: return "gearshape"
        }
    }
}

/// Settings' ten tabs, in the bar's order (T-1369, APP-1161: Settings as tabs). In place comes first and answers one
/// question: is everything FERB needs here? Account is one step inside General, Privacy and Stored data inside Data,
/// Advanced inside About.
enum SettingsTab: Hashable, CaseIterable, Identifiable {
    case inPlace, general, notch, sound, ai, browsers, permissions, phone, data, about

    var id: SettingsTab { self }

    /// The tab's name in the bar (FerbKit's `SettingsTabs.all`, the same words in the same order).
    var title: String {
        switch self {
        case .inPlace: return "In place"
        case .general: return "General"
        case .notch: return "Notch"
        case .sound: return "Sound"
        case .ai: return "AI"
        case .browsers: return "Browsers"
        case .permissions: return "Permissions"
        case .phone: return "Phone"
        case .data: return "Data"
        case .about: return "About"
        }
    }

    init?(title: String) {
        guard let tab = SettingsTab.allCases.first(where: { $0.title == title }) else { return nil }
        self = tab
    }
}

/// The FERB window's data (L34 Phase E): each page reads the daemon when it opens, and each button is one RPC. Nothing
/// here decides anything; a refusal is shown as FERB's own words.
@MainActor
final class FERBWindowStore: ObservableObject {
    /// Seconds the app waits: a runtime's tiny check call, a diagnostic file's health check, the full self-test.
    static let runtimeWait = 60
    static let checkWait = 600                       // five real calls through the connection (T-1069)
    static let diagnosticWait = 60
    static let healthWait = 120

    let rpc: DaemonRPCTransport
    let records = TaskRecordFiles()
    /// The window's place for an open file: a box over the page it was opened from (FileViewerSpot).
    let viewer = FileViewerSpot()
    /// Opens a file the owner asked to see (a task's record, the diagnostic file's View File) in FERB's viewer, over
    /// the page; tests replace it.
    lazy var open: (URL) -> Void = { [unowned self] in self.viewer.show($0) }

    @Published var tasks: [TaskHistoryRow] = []
    @Published var moreTasks = false
    /// History's search (the redesign's re.window.history, APP-1182): the words in its box, kept while a request found
    /// by it is open; what FERB's `tasks.search` found so far; a batch on its way; which search is the current one (an
    /// answer to an earlier one is dropped). WindowPlacesStore.swift drives them.
    @Published var historySearch = ""
    @Published var found: HistoryFound?
    @Published var searching = false
    var searchGeneration = 0
    /// Requests opened that no list holds (a search found one older than the loaded pages), by id.
    @Published var opened: [String: TaskHistoryRow] = [:]
    @Published var schedules: [ScheduleRow] = []
    @Published var reminders: [ReminderRow] = []
    @Published var notices: [NoticeRow] = []
    @Published var activeMemory: [MemoryRow] = []
    @Published var coreProfile = CoreProfileView()
    @Published var importStatus: MemoryImportStatus?
    /// The memory import's live card at the top of the Memory page while an import goes on (MEM-456).
    @Published var importLive: MemoryImportCard?
    /// Each source's last import, for the Memory page (MEM-456).
    @Published var importRuns: [MemoryImportLastRun] = []
    /// What FERB brought in from other assistants, by memory id: scope and offer (MEM-442..444).
    @Published var importedLines: [String: ImportedLine] = [:]
    @Published var importEstimate: MemoryImportEstimate?
    /// MEM-460: FERB's review of what an import brought in (the chat's card shares it: Application sets the notch's).
    lazy var memoryReview = MemoryReviewModel(rpc: rpc)
    /// The Memory page shows only facts imported from this source (a memory import notice's page card); nil: all.
    @Published var memoryFilter: String?
    // Step 12c: Settings → About and Settings → Data.
    @Published var about: AboutDocument?
    @Published var restoreRows: [RestoreRow] = []
    @Published var restoreLine: String?
    @Published var savedSecrets: [SavedSecretRow] = []
    @Published var projects: [ProjectFolderRow] = []
    @Published var settings = SettingsSnapshot()
    @Published var banners: [String: Bool] = [:]
    /// Whether the last read of the settings and of the banner switches answered: a page shows "Unknown" instead of a
    /// default for one that didn't (APP-884).
    @Published private(set) var settingsKnown = false
    @Published private(set) var bannersKnown = false
    @Published var health: [HealthLine] = []
    @Published var stopped = false
    /// When the owner stopped everything and what that stopped (`ping`'s `stopped_at`, `stopped_tasks`,
    /// `stopped_questions`; WN-G9), when FERB says.
    @Published var stopFacts: StopFacts?
    @Published var recordingPaused = false
    @Published var watchers: [String] = []
    /// The places that need the owner now: an amber lamp on their sidebar row (the redesign's sidebar), set by the page
    /// that knows (Today: a question waits; Settings: In place found something to fix).
    @Published var placeLamps: Set<FERBSection> = []
    /// The Settings tabs that need the owner now: an amber lamp after the tab's name.
    @Published var settingsLamps: Set<SettingsTab> = []
    // MARK: Window pages (Today, History, Week ahead, Memory; their actions are in WindowPlacesStore.swift)
    /// When FERB last answered what a place shows (`.today`: the list of requests, which History and a request's page
    /// read too; `.week`: schedules and reminders; `.memory`: what it keeps). Until then the place shows the shapes of
    /// what is coming; while FERB isn't answering, Today keeps its last page and says when it was true.
    @Published var answeredAt: [FERBSection: Date] = [:]
    // MARK: -
    /// Why the last request failed, in FERB's words (or the connection's); nil after a request that worked.
    @Published var problem: String?
    /// The result of the last action, one line ("Paused: …", "codex answered.").
    @Published var note: String?
    /// Where Send diagnostics to developer stands, under its button: prepared, sent, or not sent and kept.
    @Published var diagnostic: ReportState?
    /// RUN-439: the connection being checked now, and each connection's own last result (never shown under another)
    @Published private(set) var checkingRuntimeName: String?
    @Published private(set) var checkResults: [String: CheckResult] = [:]
    var checkingRuntime: Bool { checkingRuntimeName != nil }
    @Published private(set) var checkingHealth = false
    @Published private(set) var healthProblem: String?

    /// ST-G58: when FERB.app last ran Check FERB (its own fact: it starts `doctor.check`), kept in its own preferences
    /// when it has them (`defaults`; none in tests), for the resting "Last checked …".
    @Published private(set) var lastCheckedAt: Date?
    private let defaults: UserDefaults?
    static let lastCheckedKey = "about.lastChecked"

    init(rpc: DaemonRPCTransport, defaults: UserDefaults? = nil) {
        self.rpc = rpc
        self.defaults = defaults
        lastCheckedAt = defaults?.object(forKey: Self.lastCheckedKey) as? Date
    }

    /// One RPC. A failure becomes the problem line and nil; never a crash or an empty list that reads as "nothing".
    @discardableResult
    func ask(_ method: String, _ params: [String: Any] = [:], wait: Int? = nil) async -> [String: Any]? {
        do {
            let reply: [String: Any]
            if let wait { reply = try await rpc.call(method, params: params, wait: wait) }
            else { reply = try await rpc.call(method, params: params) }
            problem = nil
            return reply
        } catch {
            problem = ErrorWords.shown(error, otherwise: ErrorWords.noAnswer)
            return nil
        }
    }

    func refresh(_ section: FERBSection) async {
        note = nil
        switch section {
        case .today: await loadTasks(); await loadStopState()
        case .history: await loadTasks()
        case .week: await loadSchedules()
        case .memory: await loadMemory(); await loadNotices()      // Noticed along the way lives in Memory now
        case .settings: await loadSettings()
        }
    }

    // MARK: Tasks

    func loadTasks(more: Bool = false) async {
        // APP-1183: each row with its sites and the thing it came to
        var params: [String: Any] = ["cards": true]
        if more, let last = tasks.last, !last.createdAtText.isEmpty { params["before"] = last.createdAtText }
        guard let reply = await ask("tasks.list", params) else { return }
        let rows = (reply["tasks"] as? [[String: Any]] ?? []).compactMap(TaskHistoryRow.init)
        tasks = more ? tasks + rows : rows
        moreTasks = reply["more"] as? Bool ?? false
    }

    func loadStopState() async {
        guard let reply = await ask("ping") else { return }
        stopped = reply["stopped"] as? Bool ?? false
        stopFacts = stopped ? StopFacts(reply) : nil
    }

    func setVerdict(_ row: TaskHistoryRow, _ verdict: String) async {
        guard await ask("verdict.set", ["task_id": row.id, "verdict": verdict]) != nil else { return }
        await loadTasks()
    }

    /// Exactly this task: `task.stop` with no ids stops every running task.
    func stop(_ row: TaskHistoryRow) async {
        guard row.isRunning else { return }
        guard await ask("task.stop", ["task_ids": [row.id]]) != nil else { return }
        await loadTasks()
    }

    func stopEverything() async {
        guard await ask("stop.engage") != nil else { return }
        stopped = true
        await loadStopState()
    }

    func resumeEverything() async {
        guard await ask("stop.lift") != nil else { return }
        stopped = false
        stopFacts = nil
    }

    static let recordNotOpened = "FERB couldn’t open this task’s record. Try again in a moment."

    func inspect(_ row: TaskHistoryRow) async {
        guard let trace = await ask("trace.get", ["task_id": row.id]) else { return }
        do { open(try await records.write(trace)) } catch { problem = ErrorWords.shown(error, otherwise: FERBWindowStore.recordNotOpened) }
    }

    // MARK: Week ahead (schedules and reminders)

    func loadSchedules() async {
        if let reply = await ask("schedules.list") {
            schedules = (reply["schedules"] as? [[String: Any]] ?? []).compactMap(ScheduleRow.init)
        }
        if let reply = await ask("reminders.list") {
            reminders = (reply["pending"] as? [[String: Any]] ?? []).compactMap(ReminderRow.init)
        }
    }

    func change(_ schedule: ScheduleRow, _ action: String) async {
        guard let reply = await ask("schedules.change", ["id": schedule.id, "action": action]) else { return }
        await loadSchedules()
        note = reply["text"] as? String
    }

    func cancel(_ reminder: ReminderRow) async {
        guard await ask("reminders.cancel", ["id": reminder.id]) != nil else { return }
        await loadSchedules()
    }

    // MARK: Noticed along the way (on the Memory page)

    func loadNotices() async {
        guard let reply = await ask("notices.list") else { return }
        notices = (reply["notices"] as? [[String: Any]] ?? []).compactMap(NoticeRow.init)
    }

    // MARK: Memory

    func loadMemory() async {
        // `said`: the message each memory was kept from and the last request that had it in hand (WN-G26, WN-G27; e1 §8)
        var params: [String: Any] = ["status": "active", "said": true]
        if let memoryFilter { params["imported_from"] = memoryFilter }
        if let reply = await ask("memory.list", params) {
            activeMemory = (reply["items"] as? [[String: Any]] ?? []).compactMap(MemoryRow.init)
        }
        if let reply = await ask("memory.profile", [:]) { coreProfile = CoreProfileView(reply) }
        if let reply = await ask("memory.import.lines", [:]) {
            let lines = (reply["lines"] as? [[String: Any]] ?? []).compactMap(ImportedLine.init)
            importedLines = Dictionary(lines.map { ($0.itemId, $0) }, uniquingKeysWith: { _, new in new })
        }
        await loadImportStatus()
    }

    /// The owner's word on where an imported memory applies: "general" or a project's name (MEM-443).
    func setScope(_ item: MemoryRow, _ scope: String) async {
        guard await ask("memory.import.scope", ["item_id": item.id, "scope": scope]) != nil else { return }
        await loadMemory()
    }

    /// The owner's answer to an imported memory's offer: done, not interested, or open (MEM-444).
    func answerOffer(_ item: MemoryRow, _ answer: String) async {
        guard await ask("memory.import.offer", ["item_id": item.id, "answer": answer]) != nil else { return }
        await loadMemory()
    }

    // MARK: Memory import (kb area memory)

    /// What the import would read and how many model calls it takes; nothing is sent yet.
    func estimateImport(_ source: MemoryImportSource, path: String = "") async {
        importEstimate = nil
        guard let reply = await ask("memory.import.estimate", ["source": source.rawValue, "path": path],
                                    wait: Self.runtimeWait) else { return }
        importEstimate = MemoryImportEstimate(source: source.rawValue, path: path, reply: reply)
    }

    func startImport() async {
        guard let estimate = importEstimate else { return }
        guard await ask("memory.import.start", ["source": estimate.source, "path": estimate.path],
                        wait: Self.runtimeWait) != nil else { return }
        importEstimate = nil
        await loadImportStatus()
    }

    /// MEM-466: "Bring in what's new": FERB reads what's new in Claude Code and Codex now, because the owner asked
    /// (no model reads them otherwise); its line goes under the page.
    func bringInWhatsNew() async {
        guard let reply = await ask("memory.import.start", ["source": MemoryImportSwitch.codingAssistants],
                                    wait: Self.runtimeWait) else { return }
        note = reply["said"] as? String
        await loadImportStatus()
    }

    func cancelImport() async {
        guard await ask("memory.import.cancel") != nil else { return }
        await loadImportStatus()
    }

    /// What FERB said about the last switch the owner turned (MEM-459).
    @Published var importSwitchSaid: String?
    /// The switch he turned last (its answer shows beside it when off, window.memory.import).
    @Published var importSwitchTurned: MemoryImportSwitch?

    /// The owner's switch for bringing in what his coding assistants know (`local`) or what ChatGPT and Claude know
    /// (`sites`) (MEM-459): on starts it, off stops it; the daemon changes the setting with what it does.
    func importSwitch(_ which: MemoryImportSwitch) -> Binding<Bool> {
        Binding(get: { self.settings.bool(which.setting) }, set: { on in Task { await self.setImportSwitch(which, on) } })
    }

    func setImportSwitch(_ which: MemoryImportSwitch, _ on: Bool) async {
        let before = settings.values[which.setting]
        settings.values[which.setting] = .bool(on)
        guard let reply = await ask("memory.import.switch", ["which": which.rawValue, "on": on]) else {
            settings.values[which.setting] = before
            return
        }
        importSwitchSaid = reply["said"] as? String
        importSwitchTurned = which
        await loadImportStatus()
    }

    /// MEM-478: the owner paused bringing in what other assistants know: its switches and controls stay hidden while the
    /// daemon's status says so (and until it has answered).
    @Published var importPaused = true

    func loadImportStatus() async {
        guard let reply = await ask("memory.import.status") else { return }
        importPaused = reply["paused"] as? Bool ?? false
        let wasRunning = (importStatus?.running ?? false) || importLive != nil
        importStatus = MemoryImportStatus(reply["current"] as? [String: Any])
        importLive = MemoryImportCard(reply["live"])
        importRuns = MemoryImportLastRun.lines(reply["runs"] as? [[String: Any]] ?? [])
        if wasRunning && !(importStatus?.running ?? false) && importLive == nil { await loadMemory() }
    }

    /// The core profile (always in FERB's prompts): add an item to it or take one out; the memory itself stays.
    func setInProfile(_ item: MemoryRow, _ on: Bool) async {
        guard await ask("memory.profile", ["op": on ? "add" : "remove", "id": item.id]) != nil else { return }
        await loadMemory()
    }

    /// A memory to open with its Change panel when Memory shows next (a request page's "From memory" Change).
    @Published var memoryOpened: String?

    /// The kept part of a message put back (a request page's Undo, WN-G4): FERB stops using that memory, as Not right.
    func retractMemory(_ id: String) async -> Bool {
        guard !id.isEmpty, await ask("memory.retract", ["id": id, "reason": "the owner, in FERB's window"]) != nil else {
            return false
        }
        return true
    }

    /// The chat's one way to carry a stopped request on (`NotchModel.carryOn`, e1 §6 `chat.send {carry_on}`).
    var carryOnRequest: ((_ taskID: String, _ words: String) -> Void)?

    /// A stopped request carried on from where it was (WN-G7; e1 §6: the same task goes on, its done steps not run
    /// again), as the chat's Do the rest does: the button's words go as his message, FERB's refusal comes back there.
    func carryOn(_ row: TaskHistoryRow) async {
        carryOnRequest?(row.id, "Carry on")
        await loadTasks()
    }

    func retract(_ item: MemoryRow) async {
        guard await ask("memory.retract", ["id": item.id, "reason": "the owner, in FERB's window"]) != nil else { return }
        await loadMemory()
    }

    /// Forget is permanent: first the daemon's own list of what would go, for the owner to read.
    func forgetPreview(_ item: MemoryRow) async -> [String]? {
        guard let reply = await ask("memory.forget", ["id": item.id]) else { return nil }
        return reply["will_delete"] as? [String] ?? []
    }

    /// Only after the owner's Forget on that list.
    func forget(_ item: MemoryRow) async {
        guard await ask("memory.forget", ["id": item.id, "confirm": true]) != nil else { return }
        await loadMemory()
    }

    // MARK: About (DMN-6)

    func loadAbout() async {
        if let reply = await ask("about.get", [:], wait: Self.runtimeWait) { about = AboutDocument(reply) }
    }

    // MARK: Data: Restore and saved secrets (APP-2)

    func loadRestore() async {
        guard let reply = await ask("recovery.list") else { return }
        restoreRows = (reply["records"] as? [[String: Any]] ?? []).compactMap(RestoreRow.init)
        let days = (reply["days"] as? NSNumber)?.intValue ?? 0
        let total = (reply["total"] as? NSNumber)?.intValue ?? restoreRows.count
        restoreLine = "Copies of changed files are kept \(days) days; items moved to the Trash while they are still there."
            + (total > restoreRows.count ? " Showing the newest \(restoreRows.count) of \(total)." : "")
    }

    /// Puts one back; never over a change made since (then the earlier version goes beside it, and the note says so).
    func restore(_ row: RestoreRow) async {
        guard let reply = await ask("recovery.restore", ["id": row.id]) else { return }
        let was = reply["original"] as? String ?? row.original, now = reply["restored_to"] as? String ?? ""
        note = reply["in_place"] as? Bool == true ? "Put back \(was)."
            : "\(was) has changed since, so the earlier version was put beside it as \(now)."
        await loadRestore()
    }

    func loadSecrets() async {
        guard let reply = await ask("secrets.saved") else { return }
        savedSecrets = (reply["entries"] as? [[String: Any]] ?? []).compactMap(SavedSecretRow.init)
    }

    /// Only after the owner's Delete in the one question the page asks (permanent).
    func deleteSecret(_ row: SavedSecretRow) async {
        guard await ask("secrets.delete", ["place": row.place, "name": row.name]) != nil else { return }
        note = "Deleted “\(row.name)” for \(row.place)."
        await loadSecrets()
    }

    /// GATE-602: let the AI see a saved ID, or hide it again (owner GATE-601: it lasts until changed here).
    func setShown(_ row: SavedSecretRow, _ shown: Bool) async {
        guard await ask(shown ? "secrets.unmask" : "secrets.mask", ["name": row.name]) != nil else { return }
        note = shown ? "FERB can read “\(row.name)” now." : "“\(row.name)” is sealed again: FERB fills it in without reading it."
        await loadSecrets()
    }

    // MARK: Project folders (FERB.app-only `projects.list` / `projects.remove`)

    func loadProjects() async {
        guard let reply = await ask("projects.list") else { return }
        projects = (reply["projects"] as? [[String: Any]] ?? []).compactMap(ProjectFolderRow.init)
    }

    func removeProject(_ row: ProjectFolderRow) async {
        guard await ask("projects.remove", ["folder": row.folder]) != nil else { return }
        await loadProjects()
    }

    // MARK: Settings (AI, Permissions and Browsers are plan C's SetupModel)

    func loadSettings() async {
        if let reply = await ask("settings.get") {
            settings = SettingsSnapshot(reply)
            settingsKnown = true
        } else { settingsKnown = false }
        await loadBanners()
        if let reply = await ask("sense.status") {
            recordingPaused = reply["paused"] as? Bool ?? false
            watchers = reply["watchers"] as? [String] ?? []
        }
    }

    /// Shown at once; put back if FERB refuses, and then shows what FERB stored (it may normalize it).
    @discardableResult
    func set(_ key: String, _ value: SettingValue) async -> Bool {
        let before = settings.values[key]
        settings.values[key] = value
        guard let reply = await ask("settings.set", ["key": key, "value": value.json]) else {
            settings.values[key] = before
            return false
        }
        if let stored = reply["value"].flatMap(SettingValue.init) { settings.values[key] = stored }
        return true
    }

    func toggle(_ key: String) -> Binding<Bool> {
        Binding(get: { self.settings.bool(key) }, set: { on in Task { await self.set(key, .bool(on)) } })
    }

    /// Plan D's banner switches (config `[banners]`, through `notifications.categories`).
    func loadBanners() async {
        guard let reply = await ask("notifications.categories") else { bannersKnown = false; return }
        banners = reply["categories"] as? [String: Bool] ?? [:]
        bannersKnown = true
    }

    func setBanner(_ category: BannerCategory, _ on: Bool) async {
        guard let reply = await ask("notifications.categories", ["set": [category.rawValue: on]]) else { return }
        banners = reply["categories"] as? [String: Bool] ?? banners
    }

    func banner(_ category: BannerCategory) -> Binding<Bool> {
        Binding(get: { self.banners[category.rawValue] ?? true },
                set: { on in Task { await self.setBanner(category, on) } })
    }

    func checkRuntime(_ name: String) async {
        guard !checkingRuntime else { return }
        checkingRuntimeName = name
        checkResults[name] = nil
        defer { checkingRuntimeName = nil }
        // T-1069: the call shapes FERB really makes, one line each (a few cents at most)
        guard let reply = await ask("runtimes.check_calls", ["runtime": name], wait: Self.checkWait) else {
            checkResults[name] = CheckResult(lines: [], summary: problem ?? "The check didn't finish.", at: Date())
            return
        }
        let report = ConnectionCheck(reply: reply)
        checkResults[name] = CheckResult(lines: report.lines, summary: report.summary, at: Date())
    }

    func pauseRecording(_ paused: Bool) async {
        guard let reply = await ask(paused ? "sense.pause" : "sense.resume") else { return }
        recordingPaused = reply["paused"] as? Bool ?? paused
    }

    func checkHealth() async {
        guard !checkingHealth else { return }
        checkingHealth = true
        health = []
        healthProblem = nil
        defer { checkingHealth = false }
        guard let reply = await ask("doctor.check", ["selftest": true], wait: Self.healthWait) else {
            healthProblem = problem
            return
        }
        health = HealthLine.lines(reply)
        lastCheckedAt = Date()
        defaults?.set(lastCheckedAt, forKey: Self.lastCheckedKey)
    }

    /// Send diagnostics to developer (owner 2026-10-27): FERB writes the diagnostic file (secrets removed) and the
    /// page offers View and Send, as a failure report does; nothing leaves the Mac until the owner presses Send.
    func prepareDiagnostic(appVersion: String?) async {
        diagnostic = .preparing
        var params: [String: Any] = ["send": true]
        if let appVersion { params["app_version"] = appVersion }
        guard let reply = await ask("reports.diagnostic", params, wait: Self.diagnosticWait),
              let report = FailureReport(reply) else {
            diagnostic = .failed(problem ?? "FERB couldn't write the diagnostic file.")
            return
        }
        diagnostic = .ready(report)
    }

    /// Send, or Send again after it couldn't: one try (`reports.send`).
    func sendDiagnostic(appVersion: String?) async {
        guard let report = diagnostic?.report, diagnostic != .sending(report) else { return }
        diagnostic = .sending(report)
        diagnostic = await ReportSender.send(report, appVersion: appVersion, rpc: rpc)
    }

    func exportDiagnostic(appVersion: String?) async -> URL? {
        var params: [String: Any] = [:]
        if let appVersion { params["app_version"] = appVersion }
        guard let reply = await ask("reports.diagnostic", params, wait: Self.diagnosticWait),
              let path = reply["path"] as? String else { return nil }
        return URL(fileURLWithPath: path)
    }
}

/// One connection's last Check (RUN-439).
struct CheckResult: Equatable {
    let lines: [ConnectionCheck.Line]
    let summary: String
    /// When the result was taken (APP-882: the page says so beside it).
    var at = Date()
}
