import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → Data (T-1369; today's Privacy, Data and Stored data): what FERB keeps, what it notices, and the ways out,
// in three cards; every list (files to put back, saved secrets and cards, project folders, the apps and sites FERB
// ignores, how long records are kept, the database's tables) is one step in. Every action is the store's (APP-2,
// STORE-402, STORE-422..425, GATE-602, MEM-459) and everything that can't be undone asks first.

/// The Data tab's facts, as FERB last reported them.
@MainActor
enum DataLines {
    /// A one-time clean-up waits for the owner's OK (STORE-402): from FERB's health check, or its self-description.
    static func cleanupWaits(_ store: FERBWindowStore) -> Bool {
        store.health.contains { $0.name == "Database" && !$0.ok }
            || store.about?.health.contains { $0.name == "Database" && !$0.note.isEmpty } == true
    }

    /// The database's size, from FERB's self-description.
    static func databaseSize(_ store: FERBWindowStore) -> String? {
        store.about?.health.first { $0.name == "Database" }?.value
    }

    static let retentionKeys = ["sense.trail_retention_days", "retention.trace_days", "retention.evidence_days",
                                "retention.recovery_days", "retention.resource_days", "retention.operational_days"]

    /// "Chats until you delete them; records for 7 to 90 days".
    static func keeping(_ store: FERBWindowStore) -> String? {
        let days = retentionKeys.filter(store.settings.has).map(store.settings.int)
        guard let low = days.min(), let high = days.max() else { return nil }
        return "Chats until you delete them; records for " + (low == high ? "\(low) days" : "\(low) to \(high) days")
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(n.formatted(.number.grouping(.automatic))) \(many)"
    }

    /// What FERB's watchers record, in the owner's words (window.data: "apps and windows, browser pages, files you
    /// save"), in order and once each; a watcher with no words here isn't named.
    static func recording(_ watchers: [String]) -> String {
        let words: [String: String] = [
            "app_focus": "apps and windows", "windows": "apps and windows", "window": "apps and windows",
            "workspace": "apps and windows", "browser_tabs": "browser pages", "browser_tab": "browser pages",
            "files": "files you save", "file": "files you save", "clipboard": "what you copy",
            "app_installs": "apps you install", "app_install": "apps you install",
            "notifications": "notifications", "notification": "notifications",
        ]
        var said: [String] = []
        for watcher in watchers { if let word = words[watcher], !said.contains(word) { said.append(word) } }
        return said.isEmpty ? "nothing" : said.joined(separator: ", ")
    }

    /// The import switches the owner has on (MEM-459), in two words.
    static func assistants(_ store: FERBWindowStore) -> String {
        if store.importPaused { return "Paused" }
        let local = store.settings.bool(MemoryImportSwitch.local.setting), sites = store.settings.bool(MemoryImportSwitch.sites.setting)
        switch (local, sites) {
        case (true, true): return "Both"
        case (true, false): return "Coding assistants"
        case (false, true): return "ChatGPT and Claude"
        default: return "Off"
        }
    }
}

struct DataTab: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    let actions: FERBAppActions
    @State private var pausing = false
    @State private var titlesSaid: RowNote?
    @State private var freshAsked = false
    @State private var freshSaid: RowNote?
    @State private var asked = false

    var body: some View {
        Group {
            if !store.settingsKnown {
                SettingsWait(words: asked ? "FERB isn’t answering yet" : "Asking FERB what it keeps",
                             detail: asked ? "This fills in as soon as it’s back. Nothing here is from before." : nil, working: !asked)
                SettingsSkeleton(rows: 4, control: 64)
                SettingsSkeleton(rows: 4, control: 34)
            } else {
                keeps
                notices
                waysOut
            }
        }
        .task {
            await store.loadSettings()
            asked = true
            await store.loadImportStatus()                   // MEM-478: whether the import's switches show
            await store.loadRestore()
            await store.loadSecrets()
            await store.loadProjects()
            await store.loadAbout()
            await store.checkHealth()                        // the one-time clean-up's flag (STORE-402)
        }
        .settingsAsk(freshAsked ? SettingsAsk(
            id: "fresh", title: "Start a fresh conversation?",
            message: "FERB stops reading your earlier messages when it plans, and your chat shows where. They stay in your chat history and in Everything FERB stores; delete a turn there to remove it. What FERB remembers about you (Memory) stays.",
            confirm: "Start Fresh", working: "Starting", destructive: false,
            onCancel: { freshAsked = false },
            act: {
                await models.stored.startFresh()
                freshSaid = models.stored.problem.map { .failed($0) }
                    ?? .done("A fresh conversation started: FERB no longer reads the earlier messages.")
                freshAsked = false
            }) : nil)
    }

    // MARK: What FERB keeps

    private var keeps: some View {
        ListCard {
            SettingsLinkRow(action: { selection.open(.everythingStored) }) {
                ListRow("Everything FERB stores", "Your chats, memory, tasks and records, as stored") {
                    RowChevron(DataLines.databaseSize(store))
                }
            }
            SettingsLinkRow(action: { selection.open(.keeping) }) {
                ListRow("How long FERB keeps things", DataLines.keeping(store)) { RowChevron() }
            }
            SettingsLinkRow(action: { selection.open(.secrets) }) {
                ListRow("Saved secrets and cards", "Names only: FERB never shows a saved value") {
                    RowChevron(store.savedSecrets.isEmpty ? "None" : "\(store.savedSecrets.count)")
                }
            }
            SettingsLinkRow(action: { selection.open(.projects) }) {
                ListRow("Project folders", "Folders whose code FERB may publish") {
                    RowChevron(store.projects.isEmpty ? "None" : "\(store.projects.count)")
                }
            }
        }
    }

    // MARK: What FERB notices

    private var notices: some View {
        let paused = store.recordingPaused
        let apps = store.settings.strings("privacy.exclude_apps").count, sites = store.settings.strings("privacy.exclude_domains").count
        return ListCard {
            ListRow("Record what happens on this Mac", note: recordNote) {
                FerbSwitch("Record what happens on this Mac", isOn: Binding(get: { !store.recordingPaused }, set: { on in
                    pausing = true
                    Task {
                        await store.pauseRecording(!on)
                        pausing = false
                    }
                }))
                .disabled(pausing)
            }
            if store.settings.has("sense.window_titles") {
                ListRow("Record window titles", note: titlesSaid ?? .plain("A document’s name, a page’s title. Off: only the app."),
                        dimmed: paused) {
                    FerbSwitch("Record window titles", isOn: Binding(get: { store.settings.bool("sense.window_titles") }, set: { on in
                        Task {
                            titlesSaid = await store.set("sense.window_titles", .bool(on)) ? RowSaid.saved
                                : .failed("FERB isn’t answering, so this wasn’t saved. Try again.")
                        }
                    }))
                    .opacity(paused ? 0.45 : 1)
                }
            }
            SettingsLinkRow(action: { selection.open(.ignores) }) {
                ListRow("Apps and sites FERB ignores") {
                    RowChevron(DataLines.count(apps, "app", "apps") + ", " + DataLines.count(sites, "site", "sites"))
                }
            }
            SettingsLinkRow(action: { selection.open(.assistants) }) {
                ListRow("Bring in what other assistants know", dimmed: store.importPaused) {
                    RowChevron(DataLines.assistants(store))
                }
            }
            // MEM-478: paused, the import's switches stay out of reach
            .disabled(store.importPaused)
        }
        .animation(Motion.quick, value: paused)
    }

    private var recordNote: RowNote {
        if pausing { return .working(store.recordingPaused ? "Resuming" : "Pausing") }
        if store.recordingPaused { return .plain("Paused. FERB notices nothing new; what it has stays.") }
        // APP-941: Jev is gone (owner, 2026-11-17); its idle batcher's name is never shown
        let watchers = store.watchers.filter { $0 != "jev_batches" }
        return .plain("Recording now: " + DataLines.recording(watchers))
    }

    // MARK: The ways out

    private var waysOut: some View {
        let waits = DataLines.cleanupWaits(store)
        let days = store.settings.has("retention.recovery_days") ? store.settings.int("retention.recovery_days") : nil
        return ListCard(tint: waits ? .asks : .none) {
            if waits {
                ListRow("Clean up data FERB no longer uses", note: .asks("A one-time clean-up waits for your OK")) {
                    ActionButton("Review…", rank: .primary, compact: true) { selection.open(.cleanup) }
                }
            } else {
                SettingsLinkRow(action: { selection.open(.cleanup) }) {
                    ListRow("Clean up data FERB no longer uses") { RowChevron(store.health.isEmpty ? nil : "Nothing to clean up") }
                }
            }
            SettingsLinkRow(action: { selection.open(.putBack) }) {
                ListRow("Put back a file FERB changed", days.map { "Copies are kept \($0) days" }) {
                    RowChevron(store.restoreRows.isEmpty ? "Nothing" : DataLines.count(store.restoreRows.count, "file", "files"))
                }
            }
            if actions.freshConversation != nil {
                ListRow("Start a fresh conversation", note: freshSaid ?? .plain("FERB stops reading your earlier messages; they stay")) {
                    Button("Start Fresh…") { freshAsked = true }.buttonStyle(.ferb(.regular, compact: true))
                }
            }
        }
    }
}

// MARK: - Data › How long FERB keeps things

/// The six retention settings (owner decisions, each a number of days, at least 1), with what is kept until the owner
/// removes it (ferb-store's retention rules: chats, memory, saved secrets).
struct KeepingPage: View {
    @ObservedObject var store: FERBWindowStore

    var body: some View {
        ListCard {
            ListRow("Your chats", "In FERB’s database on this Mac") { RowValue("Until you delete them") }
            ListRow("What FERB remembers about you", "In FERB’s database on this Mac") { RowValue("Until you forget it") }
            ListRow("Saved secrets and cards", "In your Keychain") { RowValue("Until you delete them") }
        }
        if store.settingsKnown {
            ListCard("Records of what you do") {
                DaysRow(title: "Activity trail", line: "What you did on this Mac, minute by minute", key: "sense.trail_retention_days", store: store)
                DaysRow(title: "Screenshots and evidence", line: "What FERB saw while it worked",
                        key: "retention.evidence_days", store: store)
                DaysRow(title: "Recovery copies", line: "Copies of files FERB changed, so you can put them back",
                        key: "retention.recovery_days", store: store)
            }
            ListCard("Records of FERB’s own work") {
                DaysRow(title: "Task traces", line: "Everything FERB did for each task", key: "retention.trace_days", store: store)
                DaysRow(title: "Resource log", line: "How much of your Mac FERB used", key: "retention.resource_days", store: store)
                DaysRow(title: "Operational records", line: "FERB’s own housekeeping", key: "retention.operational_days", store: store)
            }
        } else {
            SettingsWait(words: "FERB isn’t answering yet", detail: "The number of days shows here as soon as it’s back.", working: false)
            SettingsSkeleton(rows: 3, control: 96)
        }
    }
}

// MARK: - Data › Apps and sites FERB ignores

struct IgnoresPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var draft: PrivacySettingsDraft

    var body: some View {
        if store.settingsKnown {
            IgnoreList(caption: "Apps FERB ignores", key: "privacy.exclude_apps", addTitle: "Add an app",
                       placeholder: "App name or bundle id",
                       line: "Nothing in it is recorded, not even that you used it",
                       addedLine: { "Added. FERB records nothing in \($0) now." }, store: store, draft: draft.apps)
            IgnoreList(caption: "Sites FERB ignores", key: "privacy.exclude_domains", addTitle: "Add a site",
                       placeholder: "bank.example.com",
                       line: "Pages on it are never read. Subdomains are included.",
                       addedLine: { "Added. FERB records nothing on \($0) now." }, store: store, draft: draft.sites)
        } else {
            SettingsWait(words: "FERB isn’t answering yet", detail: "The lists show here as soon as it’s back.", working: false)
            SettingsSkeleton(rows: 3, control: 60)
        }
    }
}

// MARK: - Data › Bring in what other assistants know (MEM-459)

struct AssistantsPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    /// The switch the owner turned last: FERB's answer is said on its line.
    @State private var turned: MemoryImportSwitch?

    var body: some View {
        Group {
            if store.importPaused {
                ListCard { ListRow("Bringing in what other assistants know is paused", dimmed: true) }
            } else {
                ListCard {
                    ForEach(MemoryImportSwitch.allCases) { which in
                        ListRow(which.title, note: note(which)) {
                            if store.settingsKnown && store.settings.has(which.setting) {
                                FerbSwitch(which.title, isOn: Binding(get: { store.settings.bool(which.setting) }, set: { on in
                                    turned = which
                                    Task { await store.setImportSwitch(which, on) }
                                }))
                            } else {
                                Skeleton(width: 34, height: 20, radius: 10)
                            }
                        }
                        .help(which.detail)
                    }
                }
                ListCard {
                    SettingsLinkRow(action: { selection.place = WindowPlace(section: .memory) }) {
                        ListRow("What they brought in", "Yours to look at and take out again") { RowChevron("In Memory") }
                    }
                }
            }
        }
        .task { await store.loadImportStatus() }
    }

    private func note(_ which: MemoryImportSwitch) -> RowNote {
        if turned == which, let said = store.importSwitchSaid { return .done(said) }
        // FERB's last answer for that switch's sources, when it has one (window.privacy: Other assistants)
        let sources = which == .local ? ["claude_code", "codex"] : ["chatgpt", "claude"]
        if let run = store.importRuns.first(where: { sources.contains($0.source) }) { return .plain(run.name + ": " + run.line) }
        switch which {
        case .local: return .plain("Claude Code and Codex on this Mac: read once, when you say yes")
        case .sites: return .plain("FERB asks each for a copy of your data, reads your last month, then deletes it")
        }
    }
}

// MARK: - Data › Put back a file FERB changed (APP-2)

struct PutBackPage: View {
    @ObservedObject var store: FERBWindowStore
    @State private var asking: RestoreRow?
    /// The rows put back while the page showed, kept with what came of it.
    @State private var done: [String: (row: RestoreRow, note: RowNote)] = [:]

    var body: some View {
        Group {
            if store.restoreRows.isEmpty && done.isEmpty {
                ListCard {
                    ListRow("Nothing to put back", "When FERB changes or deletes one of your files, a copy is kept here", dimmed: true)
                }
            } else {
                ListCard {
                    ForEach(rows) { row in
                        ListRow(Self.name(row.original), note: done[row.id]?.note ?? .plain(Self.line(row))) {
                            if row.restorable && done[row.id] == nil {
                                Button("Restore…") { asking = row }.buttonStyle(.ferb(.regular, compact: true))
                            }
                        }
                        .help(row.original)
                    }
                }
            }
        }
        .task { await store.loadRestore() }
        .settingsAsk(asking.map { row in
            SettingsAsk(id: "restore:" + row.id, title: "Put back “\(Self.name(row.original))”?",
                        message: "FERB puts back the copy from \(row.at?.formatted(date: .abbreviated, time: .shortened) ?? "before it changed it") in \(Self.folder(row.original)). If the file has changed since, the copy goes beside it instead, so nothing is lost.",
                        confirm: "Put Back", working: "Putting back", destructive: false,
                        onCancel: { asking = nil },
                        act: {
                            store.note = nil
                            await store.restore(row)
                            let note: RowNote = store.note.map { .done($0) } ?? .failed(store.problem ?? "FERB couldn’t put it back.")
                            done[row.id] = (row, note)
                            asking = nil
                        })
        })
    }

    /// Today's rows, with the ones put back here kept in their place.
    private var rows: [RestoreRow] {
        var all = store.restoreRows
        for (id, entry) in done where !all.contains(where: { $0.id == id }) { all.insert(entry.row, at: 0) }
        return all
    }

    static func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
    static func folder(_ path: String) -> String {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
        return folder.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }

    static func line(_ row: RestoreRow) -> String {
        // window.data: Files to put back ("Overwritten today at 10:14 · ~/Documents")
        if !row.restorable {
            return "In the disk snapshot" + (row.at.map { " of " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
                + ": open it from Time Machine"
        }
        let when = row.at.map { UpdateWhen.said($0) }
        return [row.what + (when.map { " " + $0 } ?? ""), folder(row.original)].joined(separator: " · ")
    }
}

// MARK: - Data › Saved secrets and cards (APP-2, GATE-602, GATE-603)

struct SecretsPage: View {
    @ObservedObject var store: FERBWindowStore
    @State private var deleting: SavedSecretRow?
    @State private var said: [String: RowNote] = [:]
    @State private var gone: [String: SavedSecretRow] = [:]

    var body: some View {
        Group {
            if store.savedSecrets.isEmpty && gone.isEmpty {
                ListCard {
                    ListRow("Nothing saved", "When you give FERB a card or a password, it asks before keeping it", dimmed: true)
                }
            } else {
                ListCard {
                    ForEach(rows) { row in
                        let deleted = gone[row.id] != nil
                        ListRow(row.name, note: said[row.id] ?? .plain(Self.line(row)), dimmed: deleted) {
                            if deleted {
                                EmptyView()
                            } else if row.isIdentifier {
                                SettingsPicker(shown: row.shown ? "FERB can read it" : "Sealed", label: row.name,
                                               selection: Binding(get: { row.shown }, set: { shown in
                                                   Task {
                                                       await store.setShown(row, shown)
                                                       said[row.id] = store.note.map { .done($0) } ?? store.problem.map { .failed($0) }
                                                   }
                                               }),
                                               choices: [SettingsChoice(false, "Sealed"), SettingsChoice(true, "FERB can read it")],
                                               actions: [SettingsMenuAction("Delete…", destructive: true) { deleting = row }])
                            } else {
                                Button("Delete…") { deleting = row }.buttonStyle(.ferb(.destructive, compact: true))
                            }
                        }
                    }
                }
            }
        }
        .task { await store.loadSecrets() }
        // Permanent: asked once here.
        .settingsAsk(deleting.map { row in
            SettingsAsk(id: "deleteSecret:" + row.id, title: "Delete this saved secret?",
                        message: "“\(row.name)” for \(row.place) is deleted from your Keychain. This can’t be undone; FERB asks you again the next time it needs it.",
                        confirm: "Delete", working: "Deleting",
                        onCancel: { deleting = nil },
                        act: {
                            store.note = nil
                            await store.deleteSecret(row)
                            if let note = store.note {
                                gone[row.id] = row
                                said[row.id] = .done(note)
                            } else {
                                said[row.id] = .failed(store.problem ?? "FERB couldn’t delete it.")
                            }
                            deleting = nil
                        })
        })
    }

    private var rows: [SavedSecretRow] {
        var all = store.savedSecrets
        for (id, row) in gone where !all.contains(where: { $0.id == id }) { all.append(row) }
        return all
    }

    /// "Card number · amazon.co.uk · can’t be used any more"; never a value.
    static func line(_ row: SavedSecretRow) -> String {
        // window.data: Secrets and cards ("ID · any site · FERB fills it in without reading it")
        if row.isIdentifier {
            return ["ID", "any site", row.shown ? "FERB can read it" : "FERB fills it in without reading it"].joined(separator: " · ")
        }
        let kind = row.kindLabel.prefix(1).uppercased() + row.kindLabel.dropFirst()
        return [kind, row.place].joined(separator: " · ") + (row.unusable ? " · can’t be used any more" : "")
    }
}

// MARK: - Data › Project folders

/// Each folder whose git repository the owner let FERB publish, with every standing permission it holds, one row each
/// (HAND-642): where it publishes, where it gets from, which hosts use the owner's GitHub CLI login; then Remove.
struct ProjectsPage: View {
    @ObservedObject var store: FERBWindowStore
    @State private var removing: ProjectFolderRow?

    var body: some View {
        Group {
            if store.projects.isEmpty {
                ListCard {
                    ListRow("No project folders", "FERB asks the first time it publishes a folder, then lists it here", dimmed: true)
                }
            } else {
                ForEach(store.projects) { row in
                    ListCard(row.shown) {
                        ForEach(row.destinations, id: \.self) { ListRow("Publishes to \($0)") }
                        ForEach(row.sources, id: \.self) { ListRow("Gets from \($0)") }
                        ForEach(row.ghHosts, id: \.self) { ListRow("Uses your GitHub CLI login for \($0)") }
                        ListRow("Remove this folder", "FERB asks again before it next publishes it") {
                            Button("Remove…") { removing = row }.buttonStyle(.ferb(.regular, compact: true))
                        }
                    }
                    .textSelection(.enabled)
                }
            }
        }
        .task { await store.loadProjects() }
        .settingsAsk(removing.map { row in
            SettingsAsk(id: "removeProject:" + row.folder, title: "Remove \(row.shown)?",
                        message: "FERB forgets that it may publish this folder, and asks you again before it next does.",
                        confirm: "Remove", working: "Removing", destructive: false,
                        onCancel: { removing = nil },
                        act: { await store.removeProject(row); removing = nil })
        })
    }
}

// MARK: - Data › Clean up (STORE-402)

/// The one-time clean-up, on its own page: the card that asks stays at the top and answers on its own line; what it
/// removes is listed under it. `ferb setup --cleanup` lists what it removes; OK runs it with the digest of exactly that
/// list (`--ok`), the daemon stopped meanwhile; then the result.
struct CleanupPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var cleanup: CleanupRunner
    let actions: FERBAppActions

    private var waits: Bool { DataLines.cleanupWaits(store) }

    var body: some View {
        Group {
            if actions.runFerb == nil {
                SettingsTestCopy(detail: "This is run from the installed FERB.app.")
                ListCard { ListRow("Clean up data FERB no longer uses", dimmed: true) }
            } else {
                ListCard(tint: tint) {
                    ListRow("Clean up data FERB no longer uses", note: note) { control }
                }
                if let plan = cleanup.plan, !plan.nothingToDo, showsPlan {
                    ListCard("What it removes") {
                        ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                            // ST-G45: while it runs, a step gone by is ticked, the one at work counts, the rest wait dim
                            let at = cleanup.phase == .running ? cleanup.progress?.step : nil
                            ListRow(step.what.prefix(1).uppercased() + step.what.dropFirst(),
                                    dimmed: cleanup.phase == .running && (at.map { index > $0 } ?? true)) {
                                HStack(spacing: 6) {
                                    if let at, index < at {
                                        Tick(size: 10, color: Lamp.green).transition(.swap)
                                        RowValue("Removed")
                                    } else if let count = cleanup.progress, at == index {
                                        RowValue(count.done.formatted(.number.grouping(.automatic)) + " of "
                                                 + count.total.formatted(.number.grouping(.automatic)))
                                        Spinner(size: 10, color: Tone.textDim)
                                    } else {
                                        RowValue(DataLines.count(step.rows, "row", "rows"))
                                    }
                                }
                            }
                        }
                        if plan.compact { ListRow("Then the database is compacted", dimmed: cleanup.phase == .running) { RowValue("Once") } }
                    }
                    .transition(.arrive)
                    // window.data.cleanup: what is never touched and the disk it needs are said with the plan; while it
                    // runs only the database's size stays
                    let asking = { if case .plan = cleanup.phase { return true } else { return false } }()
                    ListCard {
                        if asking { ListRow("Never touched", "Your memory, tasks, chats, schedules and recent traces") }
                        ListRow("FERB’s database", note: !asking ? nil : .plain(plan.compact
                                ? "Compacting needs up to \(shownBytes(plan.needed)) free; \(shownBytes(plan.free)) is free now"
                                : "Already compacted")) {
                            RowValue(shownBytes(plan.bytes))
                        }
                    }
                } else if let size = DataLines.databaseSize(store) {
                    ListCard { ListRow("FERB’s database") { RowValue(size) } }
                }
            }
        }
        .animation(Motion.move, value: cleanup.phase)
        .task { if store.health.isEmpty { await store.checkHealth() } }
    }

    private var showsPlan: Bool {
        switch cleanup.phase {
        case .plan, .running: return true
        default: return false
        }
    }

    private var tint: CardTint {
        switch cleanup.phase {
        case .failed: return .failed
        case .plan(let plan): return plan.nothingToDo ? .none : .asks
        case .idle, .reading: return waits ? .asks : .none
        default: return .none
        }
    }

    private var note: RowNote {
        switch cleanup.phase {
        case .idle:
            return waits ? .asks("A one-time clean-up of data FERB no longer uses waits for your OK.")
                : .plain("FERB tidies its database by itself; a bigger clean-up shows here")
        case .reading: return .working("Reading FERB’s database")
        case .plan(let plan):
            return plan.nothingToDo ? .done("Nothing to clean up.")
                : .asks("\(plan.rows) rows. FERB stops while it runs (a few minutes) and starts again by itself.")
        case .running:
            // ST-G45: the step at work and its count, as the lab's running state says it
            if let count = cleanup.progress, let plan = cleanup.plan, plan.steps.indices.contains(count.step) {
                let what = plan.steps[count.step].what
                return .working("Removing " + what.prefix(1).lowercased() + what.dropFirst() + ": "
                                + count.done.formatted(.number.grouping(.automatic)) + " of "
                                + DataLines.count(count.total, "row", "rows"))
            }
            return .working(workingWords(cleanup.lines.last ?? "Cleaning up…"))
        case .done(let result): return result.problem == nil && !result.refused ? .done(result.line) : .failed(result.line)
        case .failed(let why): return .failed(why)
        }
    }

    @ViewBuilder private var control: some View {
        switch cleanup.phase {
        case .idle:
            if !waits && !store.health.isEmpty {
                RowValue("Nothing to clean up")   // window.data.cleanup: Nothing waiting (a value, no button)
            } else {
                ActionButton("Show What It Removes", rank: waits ? .primary : .regular, compact: true) { cleanup.preview(with: actions) }
            }
        case .reading: ActionButton("Show What It Removes", phase: .working("Reading"), compact: true)
        case .plan(let plan):
            if plan.nothingToDo {
                Button("Check Again") { cleanup.preview(with: actions) }.buttonStyle(.ferb(.regular, compact: true))
            } else {
                ActionButton("OK, Clean Up", rank: .primary, compact: true) { cleanup.apply(plan, with: actions) }
            }
        case .running:
            if let count = cleanup.progress, let steps = cleanup.plan?.steps.count, steps > 0 {
                let fraction = count.fraction(of: steps)
                HStack(spacing: Space.s) {
                    ProgressBar(fraction).frame(width: 120)
                    Text("\(Int((fraction * 100).rounded()))%").ink(.note, .dim).monospacedDigit()
                        .frame(width: 32, alignment: .trailing)
                }
            } else {
                Spinner(size: 12, color: Tone.textDim)
            }
        case .done: Button("Check Again") { cleanup.preview(with: actions) }.buttonStyle(.ferb(.regular, compact: true))
        case .failed: ActionButton("Try Again", rank: .primary, compact: true) { cleanup.preview(with: actions) }
        }
    }
}
