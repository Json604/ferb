import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → About (T-1369; today's About and Advanced): the version, FERB's self-description (DMN-6, one step in), where
// updates are, what FERB's model calls cost; how to do things (four pages one step in, from FERB.app's own guide,
// AppGuide); the sounds' credits (APP-525); and Advanced, one step in: checking FERB, its logs, the diagnostic file,
// the command-line tool and uninstalling, last and alone.

struct AboutTab: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        ListCard {
            ListRow("Version") { RowValue(store.about?.version.isEmpty == false ? store.about!.version : (actions.appVersion ?? "")) }
            SettingsLinkRow(action: { selection.open(.itself) }) {
                ListRow("What FERB knows about itself", "Its models, what it keeps and where, your settings, its health") { RowChevron() }
            }
            SettingsLinkRow(action: { withAnimation(Motion.panel) { selection.settingsTab = .general } }) {
                ListRow("Check for updates") { RowChevron("In General") }
            }
            ListRow("What FERB’s model calls cost", note: costNote) {
                if let week = store.about?.cost.first(where: { $0.name == "Last 7 days" }) {
                    RowValue(week.value + " this week")
                } else {
                    Skeleton(width: 96, height: 12)
                }
            }
        }
        ListCard("How to") {
            ForEach([SettingsInside.shortcuts, .everyday, .settingUp, .upkeep], id: \.id) { page in
                SettingsLinkRow(action: { selection.open(page) }) { ListRow(page.title) { RowChevron() } }
            }
        }
        ListCard {
            SettingsLinkRow(action: { selection.open(.acknowledgements) }) {
                ListRow("Acknowledgements", "The two sounds FERB borrows, and their licence") { RowChevron() }
            }
            SettingsLinkRow(action: { selection.open(.advanced) }) {
                ListRow("Advanced", "Checking FERB, diagnostics, logs and uninstalling") { RowChevron() }
            }
        }
        .task { await store.loadAbout() }
    }

    private var costNote: RowNote {
        guard let about = store.about else {
            return .working(store.problem == nil ? "Asking FERB" : "FERB isn’t answering yet; this fills in when it does")
        }
        let month = about.cost.first { $0.name == "Last 30 days" }
        let basis = about.cost.first?.note ?? ""
        return .plain([month.map { "\($0.value) in the last 30 days" }, basis.isEmpty ? nil : basis]
            .compactMap { $0 }.joined(separator: " · "))
    }
}

// MARK: - About › What FERB knows about itself (DMN-6)

/// FERB's self-description from the daemon (`about.get`), built from code and config, the same FERB reads when the
/// owner asks it about itself: the model for each step and FERB's own account; what it keeps about the owner, where
/// and for how long; the owner's settings (FERB.app's own included, APP-728), permissions and health.
struct AboutItselfPage: View {
    @ObservedObject var store: FERBWindowStore

    var body: some View {
        Group {
            if let about = store.about {
                ListCard("FERB") {
                    // one row when every step runs the same model (window.about: What FERB knows about itself)
                    if let same = AboutItselfLines.sameModel(about) {
                        ListRow("Model for each step", AboutItselfLines.steps(about)) { RowValue(same) }
                    } else {
                        ForEach(about.models) { line in
                            ListRow("Model for the \(line.name)") { RowValue(line.value) }
                        }
                    }
                    ForEach(about.account) { line in
                        ListRow("FERB’s own account", line.value == "not set up" ? nil : "Used for its own sign-ups and codes") {
                            RowValue(line.value)
                        }
                        .help(line.note)
                    }
                }
                ListCard("What FERB keeps about you, where, and for how long") {
                    if let kept = AboutItselfLines.kept(about) {
                        ForEach(kept, id: \.0) { row in ListRow(row.0, row.1) }
                    } else {
                        ForEach(about.records) { line in
                            SettingsReadingRow(title: line.name.prefix(1).uppercased() + line.name.dropFirst(),
                                               line: "\(line.value) · \(line.note)")
                        }
                    }
                }
                ListCard {
                    ListRow("Your settings", "FERB’s and FERB.app’s own, as FERB reads them now") {
                        RowValue("\(about.settings.count + about.appSettings.count)")
                    }
                    .help((about.settings + about.appSettings).map { "\($0.name): \($0.value)" }.joined(separator: "\n"))
                    ListRow("Permissions", note: AboutItselfLines.permissionsOff(about).map { .plain($0) }) {
                        RowValue(AboutItselfLines.permissions(about))
                    }
                    ListRow("Health", note: .plain(AboutItselfLines.health(about))) {
                        RowValue(about.health.contains { !$0.note.isEmpty } ? "Needs you" : "Fine")
                    }
                }
            } else {
                SettingsWait(words: store.problem == nil ? "Asking FERB about itself" : "FERB isn’t answering yet",
                             working: store.problem == nil)
                SettingsSkeleton(rows: 2, control: 120)
                SettingsSkeleton(rows: 4, control: 0)
            }
        }
        .task { await store.loadAbout() }
    }
}

/// The self-description's rows in the settings lab's words (window.about: What FERB knows about itself, ST-G54).
enum AboutItselfLines {
    /// The model every step runs, when they all run the same one.
    static func sameModel(_ about: AboutDocument) -> String? {
        let values = Set(about.models.map(\.value))
        return values.count == 1 ? values.first : nil
    }

    /// "Planner, worker and checker".
    static func steps(_ about: AboutDocument) -> String {
        let names = about.models.map(\.name)
        let order = ["planner", "worker", "checker"]
        let sorted = names.sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }
        let said = joinedWords(sorted)
        return said.prefix(1).uppercased() + said.dropFirst()
    }

    /// Four kinds of what FERB keeps, from its own settings' values; nil when FERB didn't send them.
    static func kept(_ about: AboutDocument) -> [(String, String)]? {
        func days(_ key: String) -> String? { about.settings.first { $0.name == key }.map { "\($0.value) days" } }
        guard let trail = days("sense.trail_retention_days"), let traces = days("retention.trace_days") else { return nil }
        return [("What happens on this Mac", "On this Mac · \(trail)"),
                ("Task traces", "On this Mac · \(traces)"),
                ("Memory", "On this Mac · until you forget it"),
                ("Saved secrets and cards", "Your Keychain · until you delete them. The rest: Data › How long FERB keeps things")]
    }

    /// "All eight on", or "6 of 8 on".
    static func permissions(_ about: AboutDocument) -> String {
        let on = about.permissions.filter { $0.value == "granted" }.count
        let words = ["none", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        if on == about.permissions.count {
            return "All \(about.permissions.count < words.count ? words[about.permissions.count] : "\(about.permissions.count)") on"
        }
        return "\(on) of \(about.permissions.count) on"
    }

    /// The ones that are off, by name; nil when all are on.
    static func permissionsOff(_ about: AboutDocument) -> String? {
        let off = about.permissions.filter { $0.value != "granted" }.map { $0.name.prefix(1).uppercased() + $0.name.dropFirst() }
        return off.isEmpty ? nil : joinedWords(off) + " " + (off.count == 1 ? "is" : "are") + " off"
    }

    /// "Database 412 MB · CPU 2% · memory 280 MB".
    static func health(_ about: AboutDocument) -> String {
        about.health.map { line in
            switch line.name {
            case "CPU, last day":
                let share = Double(line.value.split(separator: "%").first ?? "") ?? 0
                return "CPU \(Int(share.rounded()))%"
            case "Memory now": return "memory " + line.value
            default: return "\(line.name) \(line.value)"
            }
        }.joined(separator: " · ")
    }
}

// MARK: - About › the how-tos (AppGuide)

/// FERB.app's guide (AppGuide.howtos, the words FERB itself reads, APP-728), as three pages: each how-to a name and,
/// under it, where to go.
enum HowToPages {
    /// The three pages as the lab lists them (window.about: Everyday things, Setting up and connecting, Privacy and
    /// upkeep, ST-G56): two cards each, one line per how-to. The places are FERB's real ones (the window's Today and
    /// Week ahead, as the re.window screens draw it; Settings' own row names), so each path leads where it says. FERB's
    /// own guide (AppGuide.howtos, APP-728) is unchanged: it is what FERB reads.
    struct Line { let title: String; let steps: String }

    static func cards(_ page: SettingsInside) -> [[Line]] {
        func h(_ title: String, _ steps: String) -> Line { Line(title: title, steps: steps) }
        switch page.id {
        case SettingsInside.settingUp.id:
            let menuBar = MenuBarGuide.howtos.map { h($0.title.replacingOccurrences(of: "'", with: "’"), $0.steps) }
            return [[
                h("Choose which AI FERB uses", "Settings → AI"),
                h("Grant or check permissions", "Settings → Permissions"),
                h("Connect a browser profile", "Settings → Browsers → Add to… or Pair"),
                h("Give FERB its own Google account", "Settings → Browsers → FERB’s own Google account"),
                h("Choose which notifications FERB posts", "Settings → Sound"),
            ], [
                h("Rename or remove a paired phone", "Settings → Phone → the phone → Rename or Remove…"),
                h("Set up your own relay for the phone", "Settings → Phone → Your own relay: paste, Test, Use this relay"),
                h("Find FERB’s menu bar icon", "Top right of the screen: " + MenuBarMark.style.described.replacingOccurrences(of: "'", with: "’")),
            ] + menuBar.dropFirst()]
        case SettingsInside.upkeep.id:
            return [[
                h("Make FERB ignore an app or a site", "Settings → Data → Apps and sites FERB ignores"),
                h("Pause recording what happens on this Mac", "Settings → Data → Record what happens on this Mac"),
                h("Change how long FERB keeps records", "Settings → Data → How long FERB keeps things"),
                h("Put back a file FERB changed or moved to the Trash", "Settings → Data → Put back a file FERB changed"),
                h("Delete a saved secret or card", "Settings → Data → Saved secrets and cards"),
            ], [
                h("Clean up data FERB no longer uses", "Settings → Data → Clean up"),
                h("See everything FERB keeps about you", "Settings → Data → Everything FERB stores"),
                h("Check FERB’s health or send diagnostics", "Settings → About → Advanced"),
                h("Uninstall FERB", "Settings → About → Advanced → Uninstall FERB…"),
            ]]
        default:
            return [[
                h("Talk to FERB", "Type in the notch, or hold right ⌘ and ⌥ to dictate"),
                h("Open FERB in a window instead of the notch", "Settings → Notch → Open FERB in → Window"),
                h("Stop everything FERB is doing", "Today → Stop everything. Resume FERB undoes it."),
                h("Stop one task", "Today → the task → Stop"),
                h("Watch FERB work", "In the notch, click a round picture beside the running tasks"),
            ], [
                h("Change schedules and reminders", "Week ahead, in this window"),
                h("See or change what FERB remembers", "Memory: Always on, Not right, Forget…"),
                h("Import memory from ChatGPT, Claude, Gemini, Claude Code or Codex", "Memory → Bring in what other assistants know"),
                h("Use FERB from a phone", "Settings → Phone → Pair a phone, then scan the code on the phone"),
            ]]
        }
    }
}

struct HowToPage: View {
    let page: SettingsInside

    var body: some View {
        let cards = HowToPages.cards(page)
        ForEach(cards.indices, id: \.self) { index in
            ListCard {
                ForEach(cards[index], id: \.title) { howto in
                    SettingsReadingRow(title: howto.title, line: howto.steps)
                }
            }
        }
    }
}

/// The shortcuts as keycaps (window.about: Keyboard shortcuts). Opening FERB reads the owner's own choice, as
/// AppGuide.openKeys does for FERB's guide: double-tap right ⌥, his own combination, both, or neither.
struct ShortcutsPage: View {
    @AppStorage(AppSettings.doubleTap.key) private var doubleTap = true

    var body: some View {
        ListCard {
            let combo = KeyCombo.saved(in: .standard).map { SettingsShortcutWell.keycaps($0.display) }
            let groups = (doubleTap ? [["right ⌥"]] : []) + (combo.map { [$0] } ?? [])
            ListRow("Open or close FERB", doubleTap ? "Double-tap" : (groups.isEmpty ? AppGuide.openKeys(.standard) : nil)) {
                if !groups.isEmpty { SettingsKeys(groups: groups) }
            }
            ListRow("Dictate", "Hold both keys while you speak") { SettingsKeys(["right ⌘", "⌥"]) }
            ListRow("Send what you typed") { SettingsKeys(["Return"]) }
            ListRow("Start a new line") { SettingsKeys(["⇧", "Return"]) }
            ListRow("Open Settings", "In FERB’s window; the menu bar icon opens the window") { SettingsKeys(["⌘", ","]) }
        }
    }
}

/// The credit Creative Commons Attribution asks for (APP-525; Resources/Sounds/CREDITS.md): two of FERB's sounds are
/// Google's.
struct AcknowledgementsPage: View {
    var body: some View {
        ListCard {
            ListRow("FERB’s sounds", "Made for FERB from code, except two from Google’s Material Design")
        }
        ListCard("From Material Design’s sound resources, by Google") {
            ListRow("First-launch sound", "Material’s “hero”: leading silence trimmed, levelled to −24 LUFS")
            ListRow("Notification sound", "“Notification, high intensity”: trimmed, levelled, a small room added")
            ListRow("Subtle notification sound", "The same, also low-passed at 3 kHz")
        }
        ListCard {
            ListRow("Licence", "Creative Commons Attribution 4.0 International (CC BY 4.0)") {
                SettingsLink(address: "creativecommons.org", url: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
            ListRow("Source") {
                SettingsLink(address: "github.com/nana-4/materia-sound-theme", url: URL(string: "https://github.com/nana-4/materia-sound-theme")!)
            }
        }
    }
}

// MARK: - About › Advanced

/// Checking FERB, its logs, the diagnostic file (nothing leaves the Mac until the owner presses Send, owner
/// 2026-10-27), the command-line tool, and removing FERB, last and alone; both uninstalls ask first (APP-2, APP-5).
struct AdvancedPage: View {
    @ObservedObject var store: FERBWindowStore
    let actions: FERBAppActions
    @ObservedObject var output: FerbOutput
    @State private var asking: Asking?
    @State private var exported: RowNote?
    @State private var checked = false
    /// When the diagnostic file went, for its line.
    @State private var sentAt: Date?
    /// What the last command run here was, so its lines go on its own row.
    @State private var ran: Ran?

    enum Asking: Equatable { case send, uninstall, purge }
    enum Ran { case tool, uninstall }

    private var logs: URL { actions.logsDirectory }

    var body: some View {
        ListCard {
            ListRow("Check that FERB is working", note: checkNote) {
                ActionButton(checked || !store.health.isEmpty ? "Check Again" : "Check",
                             phase: store.checkingHealth ? .working("Checking") : .idle, compact: true) {
                    checked = true
                    Task { await store.checkHealth() }
                }
            }
            .help(store.health.map { "\($0.name): \($0.ok ? "OK" : $0.detail)" }.joined(separator: "\n"))
            ListRow("FERB’s use of this Mac", "Processor over the last day, memory now") {
                RowValue(use ?? "")
            }
            ListRow("FERB’s logs", "What FERB’s parts wrote while they worked") {
                Button("Open Folder") { NSWorkspace.shared.open(logs) }.buttonStyle(.ferb(.regular, compact: true))
            }
        }
        ListCard {
            ListRow("Export a diagnostic file", note: exported ?? .plain("Secrets removed, saved where you choose")) {
                Button("Export…") {
                    Task {
                        if let written = await store.exportDiagnostic(appVersion: actions.appVersion) {
                            // where he chooses (window.advanced); Cancel leaves the file where FERB wrote it, unsaid
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = written.lastPathComponent
                            guard AppWindowPresentation.runModal(panel) == .OK, let url = panel.url else { return }   // on this Space (APP-796)
                            do {
                                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                                try FileManager.default.copyItem(at: written, to: url)
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                                exported = .done("Saved, and shown in Finder.")
                            } catch {
                                exported = .failed("FERB couldn’t save it there. Try another folder.")
                            }
                        } else {
                            exported = .failed(store.problem ?? "FERB couldn’t write the diagnostic file.")
                        }
                    }
                }
                .buttonStyle(.ferb(.regular, compact: true))
            }
            ListRow("Send diagnostics to FERB’s developer", note: sendNote) {
                ActionButton(store.diagnostic?.isUnsent == true ? "Send Again" : "Send…", phase: sendPhase, compact: true) { send() }
            }
            if actions.runFerb != nil {
                ListRow("The ferb command", note: toolNote) {
                    ActionButton("Install", phase: ran == .tool && output.running ? .working("Installing")
                                    : (ran == .tool && output.status == 0 ? .done("Installed") : .idle), compact: true) {
                        ran = .tool
                        output.run(["setup", "--cli"], with: actions)
                    }
                    .disabled(output.running)
                }
                .help(ran == .tool ? output.lines.joined(separator: "\n") : "")
            }
        }
        if actions.runFerb != nil {
            ListCard {
                ListRow("Uninstall FERB", note: uninstallNote) {
                    ActionButton(ran == .uninstall && output.status.map { $0 != 0 } == true ? "Try Again" : "Uninstall…", phase: ran == .uninstall && output.running ? .working("Uninstalling") : .idle,
                                 rank: .destructive, compact: true) { asking = .uninstall }
                        .disabled(output.running)
                }
                .help(ran == .uninstall ? output.lines.joined(separator: "\n") : "")
                ListRow("Uninstall FERB and delete all its data", "Also deletes ~/.ferb and every FERB item in your Keychain") {
                    Button("Delete All…") { asking = .purge }.buttonStyle(.ferb(.destructive, compact: true)).disabled(output.running)
                }
            }
        }
        Color.clear.frame(height: 0)
            .task { await store.loadAbout() }
            .settingsAsk(ask)
    }

    private var use: String? {
        guard let health = store.about?.health else { return nil }
        // "3% of a core · 184 MB" (window.advanced)
        let cpu: String? = health.first { $0.name == "CPU, last day" }.map { line in
            "\(Int((Double(line.value.split(separator: "%").first ?? "") ?? 0).rounded()))% of a core"
        }
        let memory = health.first { $0.name == "Memory now" }?.value
        let parts = [cpu, memory].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var checkNote: RowNote {
        if store.checkingHealth { return .working("Checking the service, browser, database and permissions") }
        if let problem = store.healthProblem { return .failed(problem) }
        guard !store.health.isEmpty else {
            if let at = store.about?.checkedAt ?? store.lastCheckedAt { return .plain("Last checked " + UpdateWhen.said(at)) }
            return .plain("Checks the service, browser, database and permissions")
        }
        let failing = store.health.filter { !$0.ok }
        if failing.isEmpty { return .done("All well: " + joinedWords(store.health.map { $0.name.lowercased() }) + ".") }
        let first = "\(failing[0].name): \(failing[0].detail)"
        return .failed(failing.count == 1 ? first : first + " (and \(failing.count - 1) more)")
    }

    private var sendPhase: ActionPhase {
        switch store.diagnostic {
        case .preparing?: return .working("Preparing")
        case .sending?: return .working("Sending")
        default: return .idle
        }
    }

    private var sendNote: RowNote {
        switch store.diagnostic {
        case .preparing?: return .working("Preparing the file, with secrets removed")
        case .ready?: return .plain("Ready, with secrets removed")
        case .sending?: return .working("Sending")
        case .sent?: return .done("Sent " + UpdateWhen.said(sentAt ?? Date()) + ". Thank you.")
        case .unsent(_, let reason)?: return .failed("Couldn’t send: " + reason)
        case .failed(let reason)?: return .failed(reason)
        case nil: return .plain("You see the file first; nothing goes until you press Send")
        }
    }

    private func send() {
        switch store.diagnostic {
        case .ready?, .unsent?: asking = .send
        case .preparing?, .sending?: break
        default:
            Task {
                await store.prepareDiagnostic(appVersion: actions.appVersion)
                if store.diagnostic?.report != nil { asking = .send }
            }
        }
    }

    private var toolNote: RowNote {
        if ran == .tool {
            if output.running { return .working(workingWords(output.lines.last ?? "Installing")) }
            if let status = output.status, let last = output.lines.last {
                return status == 0 ? .done(last) : .failed(last)
            }
        }
        return .plain("Talk to FERB from Terminal: ferb ask, ferb status, ferb setup")
    }

    private var uninstallNote: RowNote {
        if ran == .uninstall {
            if output.running { return .working(workingWords(output.lines.last ?? "Stopping FERB’s background service")) }
            if let last = output.lines.last { return output.status == 0 ? .done(last) : .failed(last) }
        }
        return .plain("Removes FERB’s service and links. Your data in ~/.ferb stays.")
    }

    private var ask: SettingsAsk? {
        switch asking {
        case .send?:
            guard let report = store.diagnostic?.report else { return nil }
            return SettingsAsk(id: "sendDiagnostic", title: "Send this diagnostic file to FERB’s developer?",
                               message: "It was written on this Mac with secrets removed. View it to see exactly what goes; nothing is sent until you press Send.",
                               confirm: "Send", working: "Sending", destructive: false,
                               other: (title: "View File", run: { store.open(report.file) }),
                               onCancel: { asking = nil },
                               act: {
                                   await store.sendDiagnostic(appVersion: actions.appVersion)
                                   if store.diagnostic == .sent { sentAt = Date() }
                                   asking = nil
                               })
        case .uninstall?:
            return SettingsAsk(id: "uninstall", title: "Uninstall FERB?",
                               message: "FERB stops its background service and removes its browser connection, its login item and the ferb link. Your data in ~/.ferb stays. Then quit FERB and drag it to the Trash.",
                               confirm: "Uninstall", working: "Uninstalling",
                               onCancel: { asking = nil },
                               act: { ran = .uninstall; output.uninstall(with: actions); asking = nil })
        case .purge?:
            // Permanent (APP-2): asked once here; the command then runs without another question.
            return SettingsAsk(id: "purge", title: "Uninstall FERB and delete everything?",
                               message: "This can’t be undone. FERB stops and deletes ~/.ferb (its memory, history, settings and FERB’s own browser data) and every FERB item in your Keychain: API keys, the secrets and cards you saved, and FERB’s sign-ins. Then quit FERB and drag it to the Trash.",
                               confirm: "Delete Everything", working: "Deleting",
                               onCancel: { asking = nil },
                               act: { ran = .uninstall; output.uninstall(with: actions, purge: true); asking = nil })
        case nil:
            return nil
        }
    }
}
