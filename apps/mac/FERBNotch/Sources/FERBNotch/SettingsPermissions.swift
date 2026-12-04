import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → Permissions (T-1369): every permission still missing in one amber card, each with its own way to allow it;
// everything already allowed as one row, one step in. Every permission FERB asks at setup is required, Location too
// (APP-508, APP-925); only a system-confirmed grant ticks a row (APP-510). The quick ones, which need no restart, are
// allowed together from the card's first row (APP-613); one that needs a restart says so and restarts FERB, never while
// a task runs (APP-921). Each row's line is FERB's own reason (PermissionCopy, APP-884's status words).

/// The permissions' lines, one line each.
enum PermissionLines {
    static let restartNeeded = "On in macOS; FERB needs a restart to use it."
    static let switchOn = "Switch FERB on in System Settings; this row notices by itself"
    static let banner = "Click Allow on FERB’s banner at the top right (under Options)"
    static let restarting = "Restarting FERB…"
    static let restartFailed = "FERB couldn’t restart its background part. Try again."
    static let restartsAfterTasks = "FERB restarts its background service for this when no task is running."

    /// "Screen Recording is off", "Location isn't allowed yet".
    static func off(_ row: PermissionRow) -> String {
        let label = PermissionCopy.label(row.id)
        let plural = row.id == "notifications"
        if row.status == .notDetermined { return label + (plural ? " aren’t allowed yet" : " isn’t allowed yet") }
        return label + (plural ? " are off" : " is off")
    }

    /// What a grant's wait is doing now (APP-679), on its row.
    static func waiting(_ step: GrantWait.Step, _ row: PermissionRow) -> String {
        switch step {
        case .asking: return "Answer macOS’s question about \(PermissionCopy.label(row.id))"
        case .opening: return "Opening System Settings"
        case .waitingForSwitch: return switchOn
        case .checking: return "Checking with macOS"
        case .restarting: return "Restarting FERB"
        case .startingService: return "Starting FERB’s background service"
        }
    }

    /// A permission's reason as Settings shows it, on one line: FERB's own (PermissionCopy), Paste's and Microphone's
    /// shortened as the lab writes them (re.window.permissions).
    static func reason(_ id: String) -> String {
        switch id {
        case "clipboard": return "FERB keeps what you copy on this Mac for 7 days."
        case "microphone": return "Your voice, and an app FERB listens to, into text on this Mac."
        default: return PermissionCopy.reason(id)
        }
    }

    /// What FERB can't do while a permission is off, for In place: the row's title when it is the one thing wrong
    /// ("FERB can’t see your screen"), the title among several ("Let FERB see your screen"), and the end of its line
    /// ("Screen Recording is off, so FERB can’t look at pages for you").
    static func consequence(_ id: String) -> (cant: String, let: String, so: String) {
        switch id {
        case "accessibility": return ("FERB can’t click or type for you", "Let FERB click and type", "FERB can’t use apps for you")
        case "screen_recording": return ("FERB can’t see your screen", "Let FERB see your screen", "FERB can’t look at pages for you")
        case "full_disk_access": return ("FERB can’t reach your files", "Let FERB reach your files", "FERB can’t read or tidy your files")
        case "input_monitoring": return ("FERB can’t tell when you’re typing", "Let FERB notice your typing",
                                         "FERB can’t stay out of your way")
        case "clipboard": return ("FERB can’t use what you copy", "Let FERB use what you copy", "FERB can’t paste what you copied")
        case "notifications": return ("FERB can’t tell you things", "Let FERB tell you things", "FERB can’t tell you when it needs you")
        case "microphone": return ("FERB can’t hear you", "Let FERB hear you", "you can’t speak to FERB")
        case "location": return ("FERB doesn’t know your city", "Let FERB know your city", "FERB doesn’t know your city")
        default: return (PermissionCopy.label(id) + " is off", "Allow " + PermissionCopy.label(id), PermissionCopy.reason(id))
        }
    }

    static func number(_ count: Int) -> String {
        ["None", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"][min(max(count, 0), 8)]
    }
}

extension PermissionsReport {
    /// Missing and allowable now: off or not asked yet, and not waiting on something else first.
    static func open(_ setup: SetupModel) -> [PermissionRow] { missing(setup).filter { $0.blocked.isEmpty } }
    /// Missing but waiting on something first (macOS manages it, or FERB's sandbox must work first).
    static func blocked(_ setup: SetupModel) -> [PermissionRow] { missing(setup).filter { !$0.blocked.isEmpty } }
    /// Rows FERB couldn't read: its background part isn't running, or macOS gave no answer.
    static func unreadable(_ setup: SetupModel) -> [PermissionRow] {
        setup.setupRows.filter { $0.status == .targetNotRunning || $0.status == .unknown }
    }
    static func allowed(_ setup: SetupModel) -> [PermissionRow] { setup.setupRows.filter { $0.status == .granted } }
}

struct PermissionsTab: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    /// The last restart from this page didn't bring FERB back.
    @State private var restartFailed = false

    var body: some View {
        if setup.permissions == nil && !setup.daemonSilent {
            ListCard {
                ListRow("Asking macOS what FERB is allowed to do",
                        note: .working("Four of these are read by FERB’s background part"))
            }
            SettingsLoadingCard(names: ["Screen Recording", "Location", "Notifications"])
            SettingsLoadingCard(names: ["Allowed"])
        } else {
            page
        }
    }

    @ViewBuilder private var page: some View {
        let silent = setup.daemonSilent
        let open = PermissionsReport.open(setup)
        let others = PermissionsReport.blocked(setup) + PermissionsReport.unreadable(setup)
        let allowed = PermissionsReport.allowed(setup)
        if silent {
            ListCard { ListRow("FERB isn’t answering right now", note: .working("This tab updates when it’s back")) }
        }
        if open.isEmpty && others.isEmpty && !silent {
            ListCard { ListRow("FERB has every permission it needs", "Take any back in System Settings › Privacy & Security") }
        }
        let card = cardRows(open)
        if !card.isEmpty {
            ListCard(tint: silent ? .none : .asks) {
                if setup.allowingAll || !SetupModel.quickPermissionOrder(setup.setupRows).isEmpty { quickRow(first: true, silent: silent) }
                ForEach(card) { row in permissionRow(row, silent: silent) }
            }
            .opacity(silent ? 0.45 : 1)
        }
        ListCard {
            ForEach(others) { row in
                ListRow(PermissionCopy.label(row.id), note: otherNote(row)) {
                    if row.blocked.isEmpty {
                        RowValue(PermissionCopy.status(row.status))
                    } else {
                        // held until FERB's sandbox and proxy work: the reason on the line, Allow dimmed (APP-1192)
                        Button("Allow") {}.buttonStyle(.ferb(.regular, compact: true)).disabled(true)
                    }
                }
            }
            SettingsLinkRow(action: { selection.open(.allowed) }) {
                ListRow("Allowed", dimmed: silent) {
                    // not answering: no count, since FERB.app's own rows alone would read as the whole list (APP-884)
                    RowChevron(silent ? nil : allowed.count == setup.setupRows.count && !allowed.isEmpty
                               ? "All \(PermissionLines.number(allowed.count).lowercased())" : PermissionLines.number(allowed.count))
                }
            }
            .disabled(allowed.isEmpty || silent)
        }
        .opacity(silent ? 0.45 : 1)
    }

    /// The amber card's rows: every one still missing, and while the quick ones are being set up, each of them in
    /// its place to the end of the run (one allowed meanwhile says "On" there).
    private func cardRows(_ open: [PermissionRow]) -> [PermissionRow] {
        guard setup.allowingAll, !setup.quickSequence.isEmpty else { return open }
        let order = SetupModel.allowAllSequence
        let kept = setup.setupRows.filter { row in setup.quickSequence.contains(row.id) && !open.contains { $0.id == row.id } }
        return (open + kept).sorted { (order.firstIndex(of: $0.id) ?? 99) < (order.firstIndex(of: $1.id) ?? 99) }
    }

    /// The quick one after the one macOS is asking about now, while they are set up together.
    private var nextQuick: String? {
        guard setup.allowingAll, let asking = setup.quickAsking, let at = setup.quickSequence.firstIndex(of: asking),
              at + 1 < setup.quickSequence.count else { return nil }
        return setup.quickSequence[at + 1]
    }

    // MARK: The quick ones, together (APP-613)

    private func quickRow(first: Bool, silent: Bool) -> some View {
        let quick = SetupModel.quickPermissionOrder(setup.setupRows).map(PermissionCopy.label)
        return ListRow("Set up quick permissions", note: setup.allowingAll ? .working("Follow the permission prompts…")
                       : .plain(joinedWords(quick) + ": macOS asks about each in turn")) {
            Button("Set Up") { Task { await setup.allowQuickPermissions() } }
                .buttonStyle(.ferb(first && !setup.allowingAll && !silent ? .primary : .regular, compact: true))
                .disabled(setup.allowingAll || silent)
        }
    }

    // MARK: One missing permission

    private func permissionRow(_ row: PermissionRow, silent: Bool) -> some View {
        ListRow(PermissionCopy.label(row.id), note: note(row)) { control(row, silent: silent) }
            .help(PermissionLines.reason(row.id) + (row.id == "full_disk_access" ? "\n" + (setup.permissions?.grantTarget ?? "") : ""))
    }

    private func note(_ row: PermissionRow) -> RowNote {
        if setup.allowingAll && setup.quickSequence.contains(row.id) {
            if row.status == .granted { return .done("On") }
            if row.id == "notifications" && setup.notificationHint { return .asks(PermissionLines.banner) }
            if setup.quickAsking == row.id { return .working("Answer macOS’s question about \(PermissionCopy.label(row.id))") }
            if nextQuick == row.id { return .plain(PermissionLines.reason(row.id)) }
        }
        if row.id == "notifications" && setup.notificationHint { return .asks(PermissionLines.banner) }
        if let wait = setup.grantWait, wait.id == row.id { return .working(PermissionLines.waiting(wait.step, row)) }
        if setup.restarting && (row.restartNeeded || setup.askedRestart.contains(row.id)) { return .working(PermissionLines.restarting) }
        if restartFailed && (row.restartNeeded || setup.askedRestart.contains(row.id)) {
            return .failed(PermissionLines.restartFailed)
        }
        if row.restartNeeded { return .asks(PermissionLines.restartNeeded) }
        if setup.restartAfterTasks.contains(row.id) { return .plain(PermissionLines.restartsAfterTasks) }     // APP-921
        if setup.askedRows.contains(row.id) {
            if row.id == "full_disk_access" { return .working("Drag FERB from the Finder window into the list") }
            if row.process == "daemon" { return .working(PermissionLines.switchOn) }
        }
        return .plain(PermissionCopy.status(row.status) + ". " + PermissionLines.reason(row.id))
    }

    @ViewBuilder private func control(_ row: PermissionRow, silent: Bool) -> some View {
        if setup.allowingAll && setup.quickSequence.contains(row.id)
            && (row.status == .granted || setup.quickAsking == row.id || (row.id == "notifications" && setup.notificationHint)) {
            EmptyView()
        } else if nextQuick == row.id {
            RowValue("Next", color: Tone.textFaint)
        } else if setup.restarting && (row.restartNeeded || setup.askedRestart.contains(row.id)) {
            EmptyView()
        } else if restartFailed && (row.restartNeeded || setup.askedRestart.contains(row.id)) {
            ActionButton("Try Again", compact: true) { restart() }
        } else if row.restartNeeded {
            Button("Restart FERB") { restart() }.buttonStyle(.ferb(.primary, compact: true)).disabled(silent)
        } else if setup.grantWait?.id == row.id || (setup.askedRows.contains(row.id) && row.process == "daemon") {
            Button(row.id == "full_disk_access" ? "Show FERB" : "Not in the list?", action: setup.showAgentApp)
                .buttonStyle(.ferb(.quiet, compact: true))
        } else {
            Button("Allow") { Task { await setup.grant(row) } }
                .buttonStyle(.ferb(.regular, compact: true))
                .disabled(silent || setup.allowingAll)
        }
    }

    private func otherNote(_ row: PermissionRow) -> RowNote {
        if !row.blocked.isEmpty { return .plain(row.blocked) }
        if row.status == .targetNotRunning { return .plain("FERB’s background part isn’t running, so it can’t be read") }
        return .plain(PermissionLines.reason(row.id))
    }

    private func restart() {
        restartFailed = false
        Task { restartFailed = !(await setup.restartService()) }
    }
}

// MARK: - Permissions › Allowed

/// What FERB is allowed to do, each with FERB's own reason for it.
struct AllowedPermissionsPage: View {
    @ObservedObject var setup: SetupModel

    var body: some View {
        let allowed = PermissionsReport.allowed(setup)
        if allowed.isEmpty {
            ListCard { ListRow("Nothing is allowed yet", dimmed: true) }
        } else {
            let first = Array(allowed.prefix(4)), rest = Array(allowed.dropFirst(4))
            ListCard { ForEach(first) { row in line(row) } }
            if !rest.isEmpty { ListCard { ForEach(rest) { row in line(row) } } }
        }
    }

    private func line(_ row: PermissionRow) -> some View {
        ListRow(PermissionCopy.label(row.id), note: .plain(PermissionLines.reason(row.id))) {
            RowValue(PermissionCopy.status(row.status))
        }
        .help(PermissionCopy.reason(row.id))
    }
}
